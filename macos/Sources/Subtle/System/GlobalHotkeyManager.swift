import Foundation
import AppKit
import Carbon

/// Registers silent, zero-conflict global hotkeys on macOS:
/// - Option+Shift+C: Copy current English subtitle to clipboard
/// - Option+Shift+V: Paste current English subtitle directly into the active input field
/// - Option+Shift+S: Save current expression into local Personal Vault ("一句收藏")
@MainActor
public final class GlobalHotkeyManager {
    private static let signature: OSType = 0x5342544C // 'SBTL'
    private static let copyHotkeyID: UInt32 = 1
    private static let pasteHotkeyID: UInt32 = 2
    private static let saveHotkeyID: UInt32 = 3

    private var copyRef: EventHotKeyRef?
    private var pasteRef: EventHotKeyRef?
    private var saveRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let pipeline: TranslationPipeline

    private static weak var activeInstance: GlobalHotkeyManager?

    public init(pipeline: TranslationPipeline) {
        self.pipeline = pipeline
        Self.activeInstance = self
    }

    public func register() {
        guard handlerRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, eventRef, _ in
            guard let eventRef else { return noErr }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if err == noErr {
                let id = hotKeyID.id
                Task { @MainActor in
                    GlobalHotkeyManager.activeInstance?.handleHotkey(id: id)
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &handlerRef
        )

        let mods = UInt32(optionKey | shiftKey)
        // ANSI keyCode: C = 8, V = 9
        RegisterEventHotKey(
            UInt32(kVK_ANSI_C),
            mods,
            EventHotKeyID(signature: Self.signature, id: Self.copyHotkeyID),
            GetApplicationEventTarget(),
            0,
            &copyRef
        )
        RegisterEventHotKey(
            UInt32(kVK_ANSI_V),
            mods,
            EventHotKeyID(signature: Self.signature, id: Self.pasteHotkeyID),
            GetApplicationEventTarget(),
            0,
            &pasteRef
        )
        RegisterEventHotKey(
            UInt32(kVK_ANSI_S),
            mods,
            EventHotKeyID(signature: Self.signature, id: Self.saveHotkeyID),
            GetApplicationEventTarget(),
            0,
            &saveRef
        )
    }

    public func unregister() {
        if let ref = copyRef {
            UnregisterEventHotKey(ref)
            copyRef = nil
        }
        if let ref = pasteRef {
            UnregisterEventHotKey(ref)
            pasteRef = nil
        }
        if let ref = saveRef {
            UnregisterEventHotKey(ref)
            saveRef = nil
        }
        if let h = handlerRef {
            RemoveEventHandler(h)
            handlerRef = nil
        }
    }

    private func handleHotkey(id: UInt32) {
        guard pipeline.settings.enableBorrowHotkeys else { return }
        if id == Self.saveHotkeyID {
            _ = pipeline.saveCurrentExpression()
            return
        }
        guard let english = pipeline.currentPlainEnglish(), !english.isEmpty else { return }

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(english, forType: .string)

        if id == Self.copyHotkeyID {
            pipeline.flashActionToast("已复制 ✓")
        } else if id == Self.pasteHotkeyID {
            pipeline.flashActionToast("已粘贴上屏 ✓")
            // Synthesize Cmd+V cleanly into the currently focused external app
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                Self.sendCommandV()
            }
        }
    }

    private static func sendCommandV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let vKey: CGKeyCode = CGKeyCode(kVK_ANSI_V)
        if let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true),
           let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false) {
            keyDown.flags = .maskCommand
            keyUp.flags = .maskCommand
            keyDown.post(tap: .cghidEventTap)
            keyUp.post(tap: .cghidEventTap)
        }
    }

    deinit {
        if let ref = copyRef { UnregisterEventHotKey(ref) }
        if let ref = pasteRef { UnregisterEventHotKey(ref) }
        if let ref = saveRef { UnregisterEventHotKey(ref) }
        if let h = handlerRef { RemoveEventHandler(h) }
    }
}
