import SwiftUI
import AppKit

/// Native multi-line NSTextView wrapper that respects macOS Chinese Pinyin IME `markedText`
/// so typing never jumps the cursor or aborts composition mid-word.
public struct PlaygroundTextEditor: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onCommittedTextChange: (String) -> Void
    let onSubmit: (String) -> Void

    public init(
        text: Binding<String>,
        placeholder: String,
        onCommittedTextChange: @escaping (String) -> Void,
        onSubmit: @escaping (String) -> Void
    ) {
        self._text = text
        self.placeholder = placeholder
        self.onCommittedTextChange = onCommittedTextChange
        self.onSubmit = onSubmit
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let textView = SubmitHandlingTextView()
        textView.delegate = context.coordinator
        textView.onReturnPressed = { [weak coordinator = context.coordinator] tv in
            coordinator?.handleReturn(tv)
        }
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.font = NSFont.systemFont(ofSize: 13.5)
        textView.textColor = NSColor.labelColor
        textView.insertionPointColor = NSColor.controlAccentColor
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 6, height: 7)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.placeholderString = placeholder

        scrollView.documentView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }

        // Critical: NEVER overwrite the NSTextView while Chinese Pinyin IME has active marked text!
        if textView.hasMarkedText() {
            return
        }
        if textView.string != text {
            textView.string = text
            textView.needsDisplay = true
        }
    }

    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PlaygroundTextEditor
        weak var textView: SubmitHandlingTextView?

        init(parent: PlaygroundTextEditor) {
            self.parent = parent
        }

        public func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? SubmitHandlingTextView else { return }
            tv.needsDisplay = true

            // Wait until Pinyin candidate is committed before pushing text updates to SwiftUI & pipeline
            if tv.hasMarkedText() {
                return
            }

            let current = tv.string
            if parent.text != current {
                parent.text = current
            }
            parent.onCommittedTextChange(current)
        }

        func handleReturn(_ tv: SubmitHandlingTextView) {
            if tv.hasMarkedText() {
                return
            }
            let current = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !current.isEmpty else { return }
            tv.string = ""
            tv.needsDisplay = true
            parent.text = ""
            parent.onSubmit(current)
        }
    }
}

final class SubmitHandlingTextView: NSTextView {
    var onReturnPressed: ((SubmitHandlingTextView) -> Void)?
    var placeholderString: String = ""

    override func doCommand(by selector: Selector) {
        if selector == #selector(insertNewline(_:)) {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            // Shift+Enter inserts a normal newline; plain Enter triggers Send
            if !flags.contains(.shift) && !hasMarkedText() {
                onReturnPressed?(self)
                return
            }
        }
        super.doCommand(by: selector)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !hasMarkedText() && !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 13.5),
                .foregroundColor: NSColor.placeholderTextColor
            ]
            let inset = textContainerInset
            let pad = textContainer?.lineFragmentPadding ?? 5
            let rect = NSRect(
                x: inset.width + pad,
                y: inset.height,
                width: max(0, bounds.width - (inset.width + pad) * 2),
                height: max(0, bounds.height - inset.height * 2)
            )
            placeholderString.draw(in: rect, withAttributes: attrs)
        }
    }
}
