import Foundation
import AppKit
import ApplicationServices
import Combine

public struct FocusedInputSnapshot: Equatable, Sendable {
    public let clause: String
    public let rawLine: String
    public let isSecureField: Bool
    public let appBundleId: String?
    public let appName: String?
}

@MainActor
public final class InputObserver {
    private let pipeline: TranslationPipeline
    private let accessibility: AccessibilityHelper

    private var globalKeyMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?
    private var trustCancellable: AnyCancellable?
    private var coalesceTask: Task<Void, Never>?
    private var enterCheckTask: Task<Void, Never>?
    private var activePollTask: Task<Void, Never>?

    private var lastNonEmptyClause: String = ""
    private var lastRawLine: String = ""
    private var lastAppBundleId: String?
    private var lastAppName: String?
    private var lastActivityTime: Date = .distantPast
    private var lastDeleteKeyTime: Date = .distantPast
    private var isRunning: Bool = false

    private static let chromiumKeywords = [
        "chrome", "chromium", "edge", "arc", "brave", "electron",
        "vscode", "code", "cursor", "slack", "discord", "feishu", "lark", "notion", "dingtalk"
    ]

    public init(pipeline: TranslationPipeline, accessibility: AccessibilityHelper) {
        self.pipeline = pipeline
        self.accessibility = accessibility
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true

        // Watch active app switches so Chromium/Electron apps expose accessibility text
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            Task { @MainActor in
                self?.handleAppActivated(app)
            }
        }

        if let current = NSWorkspace.shared.frontmostApplication {
            handleAppActivated(current)
        }

        installKeyMonitor()

        // Re-install global key monitor automatically the moment Accessibility permission flips ON
        trustCancellable = accessibility.$isTrusted
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] trusted in
                guard let self, trusted else { return }
                self.installKeyMonitor()
                if let current = NSWorkspace.shared.frontmostApplication {
                    self.handleAppActivated(current)
                }
            }
    }

    private func installKeyMonitor() {
        if let existing = globalKeyMonitor {
            NSEvent.removeMonitor(existing)
            globalKeyMonitor = nil
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags
            Task { @MainActor in
                self?.handleGlobalKeyDown(keyCode: keyCode, modifiers: modifiers)
            }
        }
    }

    public func stop() {
        isRunning = false
        trustCancellable?.cancel()
        trustCancellable = nil
        if let monitor = globalKeyMonitor {
            NSEvent.removeMonitor(monitor)
            globalKeyMonitor = nil
        }
        if let obs = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            workspaceObserver = nil
        }
        coalesceTask?.cancel()
        enterCheckTask?.cancel()
        activePollTask?.cancel()
    }

    private func handleAppActivated(_ app: NSRunningApplication) {
        guard accessibility.isTrusted else { return }
        let bundleId = app.bundleIdentifier?.lowercased() ?? ""
        let name = app.localizedName?.lowercased() ?? ""

        // Enable manual accessibility tree for Chromium/Electron apps gently
        let looksLikeChromium = Self.chromiumKeywords.contains { kw in
            bundleId.contains(kw) || name.contains(kw)
        }
        if looksLikeChromium {
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }

        // Reset tracked utterance & purge context cleanly when switching into sensitive/disallowed apps
        lastNonEmptyClause = ""
        lastRawLine = ""
        if !pipeline.sceneDetector.isAllowed(
            bundleId: app.bundleIdentifier,
            appName: app.localizedName,
            useWhitelist: pipeline.settings.useAppWhitelist,
            whitelistEntries: pipeline.settings.parsedWhitelistEntries
        ) {
            pipeline.clearContextHistory()
            pipeline.hideImmediately()
        }
    }

    private func handleGlobalKeyDown(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        guard pipeline.settings.isEnabled else { return }
        guard accessibility.isTrusted else { return }

        // Ignore command shortcuts (Cmd+C, Cmd+V, Cmd+Tab, etc.)
        if modifiers.contains(.command) || modifiers.contains(.control) {
            return
        }

        // Skip observing SubType's own window (Playground drives the pipeline directly)
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier == Bundle.main.bundleIdentifier {
            return
        }

        lastActivityTime = Date()
        startShortActivePolling()

        // Track Backspace (51) / ForwardDelete (117) so deleting text down to empty is never misread as "Send"
        if keyCode == 51 || keyCode == 117 {
            lastDeleteKeyTime = Date()
        }

        // Return (36) or Numpad Enter (76)
        let isEnterKey = (keyCode == 36 || keyCode == 76)
        if isEnterKey && !modifiers.contains(.shift) {
            let snapshotBeforeEnter = readFocusedInput()
            let candidateToCommit = (snapshotBeforeEnter?.clause.isEmpty == false)
                ? snapshotBeforeEnter!.clause
                : lastNonEmptyClause
            let bid = snapshotBeforeEnter?.appBundleId ?? lastAppBundleId
            let aname = snapshotBeforeEnter?.appName ?? lastAppName

            enterCheckTask?.cancel()
            enterCheckTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 55_000_000) // 55ms crisp verify for app send/newline
                guard let self, !Task.isCancelled else { return }
                let after = self.readFocusedInput()
                let cleared = (after == nil || after?.clause.isEmpty == true)
                let changedLine = (after?.rawLine != self.lastRawLine)

                if !candidateToCommit.isEmpty && (cleared || changedLine) {
                    self.pipeline.handleCommitOrSend(
                        committedClause: candidateToCommit,
                        appBundleId: bid,
                        appName: aname
                    )
                    self.lastNonEmptyClause = ""
                    self.lastRawLine = after?.rawLine ?? ""
                } else if let after {
                    self.dispatchSnapshot(after)
                }
            }
            return
        }

        // Regular keystroke: crisp 28ms coalesce keeps latency ultra-low while avoiding UI thrash
        coalesceTask?.cancel()
        coalesceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 28_000_000)
            guard let self, !Task.isCancelled else { return }
            if let snapshot = self.readFocusedInput() {
                self.dispatchSnapshot(snapshot)
            }
        }
    }

    /// Brief low-frequency poll only for 3.5 seconds after recent typing (catches IME candidate mouse clicks)
    private func startShortActivePolling() {
        guard activePollTask == nil else { return }
        activePollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 220_000_000)
                if Date().timeIntervalSince(self.lastActivityTime) > 3.5 {
                    break
                }
                if let front = NSWorkspace.shared.frontmostApplication,
                   front.bundleIdentifier == Bundle.main.bundleIdentifier {
                    continue
                }
                if let snapshot = self.readFocusedInput() {
                    self.dispatchSnapshot(snapshot)
                }
            }
            self?.activePollTask = nil
        }
    }

    private func dispatchSnapshot(_ snapshot: FocusedInputSnapshot) {
        lastAppBundleId = snapshot.appBundleId
        lastAppName = snapshot.appName

        if snapshot.isSecureField {
            lastNonEmptyClause = ""
            lastRawLine = ""
            pipeline.handleTypingUpdate(
                rawClause: "",
                appBundleId: snapshot.appBundleId,
                appName: snapshot.appName,
                isSecureField: true
            )
            return
        }

        // Detect chat-box clear (e.g. clicked Send button with mouse), while ignoring Backspace deletions!
        if snapshot.clause.isEmpty && !lastNonEmptyClause.isEmpty {
            let committed = lastNonEmptyClause
            let wasRecentDelete = Date().timeIntervalSince(lastDeleteKeyTime) < 0.45
            let isLikelySend = !wasRecentDelete && PrivacyShield.chineseCharacterCount(committed) >= 2
            lastNonEmptyClause = ""
            lastRawLine = ""
            if isLikelySend {
                pipeline.handleCommitOrSend(
                    committedClause: committed,
                    appBundleId: snapshot.appBundleId,
                    appName: snapshot.appName
                )
            } else {
                pipeline.handleTypingUpdate(
                    rawClause: "",
                    appBundleId: snapshot.appBundleId,
                    appName: snapshot.appName,
                    isSecureField: false
                )
            }
            return
        }

        if !snapshot.clause.isEmpty {
            lastNonEmptyClause = snapshot.clause
            lastRawLine = snapshot.rawLine
        }

        pipeline.handleTypingUpdate(
            rawClause: snapshot.clause,
            appBundleId: snapshot.appBundleId,
            appName: snapshot.appName,
            isSecureField: false
        )
    }

    // MARK: - Accessibility Element Inspection

    private func readFocusedInput() -> FocusedInputSnapshot? {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return nil }
        let bundleId = frontApp.bundleIdentifier
        let appName = frontApp.localizedName

        // Prefer querying focused element from system-wide, fall back to frontmost application
        var focusedObj: CFTypeRef?
        let sysWide = AXUIElementCreateSystemWide()
        var err = AXUIElementCopyAttributeValue(sysWide, kAXFocusedUIElementAttribute as CFString, &focusedObj)
        if err != .success || focusedObj == nil {
            let appEl = AXUIElementCreateApplication(frontApp.processIdentifier)
            err = AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focusedObj)
        }
        guard err == .success, let rawElement = focusedObj else {
            return nil
        }
        let element = rawElement as! AXUIElement

        let role = Self.copyStringAttr(element, kAXRoleAttribute as CFString) ?? ""
        let subrole = Self.copyStringAttr(element, kAXSubroleAttribute as CFString) ?? ""
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            return FocusedInputSnapshot(
                clause: "",
                rawLine: "",
                isSecureField: true,
                appBundleId: bundleId,
                appName: appName
            )
        }

        // Read generous window of text before the cursor so long Chinese sentences aren't clipped
        guard let windowText = Self.readTextBeforeCaret(element: element, maxChars: 260) else {
            return nil
        }

        let (rawLine, clause) = Self.extractCurrentClause(from: windowText)
        return FocusedInputSnapshot(
            clause: clause,
            rawLine: rawLine,
            isSecureField: false,
            appBundleId: bundleId,
            appName: appName
        )
    }

    private static func copyStringAttr(_ element: AXUIElement, _ attr: CFString) -> String? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attr, &value)
        guard status == .success, let str = value as? String else { return nil }
        return str
    }

    private static func readSelectedRange(_ element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value)
        guard status == .success, let cfVal = value, CFGetTypeID(cfVal) == AXValueGetTypeID() else {
            return nil
        }
        let axVal = cfVal as! AXValue
        guard AXValueGetType(axVal) == .cfRange else { return nil }
        var range = CFRange(location: 0, length: 0)
        if AXValueGetValue(axVal, .cfRange, &range) {
            return range
        }
        return nil
    }

    private static func readTextBeforeCaret(element: AXUIElement, maxChars: Int) -> String? {
        // Fast path: parameterized range around caret (avoids copying multi-MB documents)
        if let selRange = readSelectedRange(element), selRange.location >= 0 {
            let endLoc = selRange.location + max(0, selRange.length)
            if endLoc == 0 { return "" }
            let startLoc = max(0, endLoc - maxChars)
            var sliceRange = CFRange(location: startLoc, length: endLoc - startLoc)
            if let axRange = AXValueCreate(.cfRange, &sliceRange) {
                var outRef: CFTypeRef?
                let res = AXUIElementCopyParameterizedAttributeValue(
                    element,
                    kAXStringForRangeParameterizedAttribute as CFString,
                    axRange,
                    &outRef
                )
                if res == .success, let slice = outRef as? String {
                    return slice
                }
            }
        }

        // Fallback: read AXValue directly (bounded for safety)
        guard let full = copyStringAttr(element, kAXValueAttribute as CFString) else {
            return nil
        }
        if let selRange = readSelectedRange(element), selRange.location >= 0 {
            let utf16 = full.utf16
            let endOffset = min(utf16.count, selRange.location + max(0, selRange.length))
            let startOffset = max(0, endOffset - maxChars)
            if let startIdx = utf16.index(utf16.startIndex, offsetBy: startOffset, limitedBy: utf16.endIndex),
               let endIdx = utf16.index(utf16.startIndex, offsetBy: endOffset, limitedBy: utf16.endIndex) {
                return String(full[startIdx..<endIdx])
            }
        }
        if full.count <= maxChars {
            return full
        }
        return String(full.suffix(maxChars))
    }

    /// Extracts the active sentence/clause right before the user's cursor.
    public static func extractCurrentClause(from windowText: String) -> (rawLine: String, clause: String) {
        if windowText.isEmpty { return ("", "") }

        // If the text ends with a newline, the user just started an empty new line
        if windowText.hasSuffix("\n") || windowText.hasSuffix("\r") {
            return ("", "")
        }

        // Take only the current line
        let line: String
        if let lastNL = windowText.lastIndex(where: { $0 == "\n" || $0 == "\r" }) {
            line = String(windowText[windowText.index(after: lastNL)...])
        } else {
            line = windowText
        }

        let trimmedLine = line.trimmingCharacters(in: .whitespaces)
        guard !trimmedLine.isEmpty else { return (line, "") }

        // Find the latest sentence boundary BEFORE the final character
        // (Keeping final punctuation allows immediate trigger when user types `。` or `？`)
        let boundaries: Set<Character> = ["。", "！", "？", "!", "?", "；", ";"]
        let searchEnd = trimmedLine.index(before: trimmedLine.endIndex)
        var clauseStart = trimmedLine.startIndex

        var idx = searchEnd
        while idx > trimmedLine.startIndex {
            idx = trimmedLine.index(before: idx)
            if boundaries.contains(trimmedLine[idx]) {
                clauseStart = trimmedLine.index(after: idx)
                break
            }
        }

        var clause = String(trimmedLine[clauseStart...]).trimmingCharacters(in: .whitespaces)
        if clause.count > 180 {
            clause = String(clause.suffix(180))
        }
        return (line, clause)
    }
}
