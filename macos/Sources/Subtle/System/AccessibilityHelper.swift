import Foundation
import ApplicationServices
import AppKit
import Combine

@MainActor
public final class AccessibilityHelper: ObservableObject {
    @Published public private(set) var isTrusted: Bool = false
    private var pollTimer: Timer?

    public init() {
        self.isTrusted = AXIsProcessTrusted()
        startPollingIfNeeded()
    }

    public func refresh() {
        let nowTrusted = AXIsProcessTrusted()
        if nowTrusted != isTrusted {
            isTrusted = nowTrusted
        }
        if isTrusted {
            pollTimer?.invalidate()
            pollTimer = nil
        } else {
            startPollingIfNeeded()
        }
    }

    public func requestPermissionAndOpenSettings() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startPollingIfNeeded()
    }

    private func startPollingIfNeeded() {
        guard !isTrusted, pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    deinit {
        pollTimer?.invalidate()
    }
}
