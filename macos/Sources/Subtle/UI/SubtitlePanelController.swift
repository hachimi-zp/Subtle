import SwiftUI
import AppKit
import Combine

private final class NonActivatingSubtitlePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class SubtitlePanelController {
    private let panel: NonActivatingSubtitlePanel
    private let pipeline: TranslationPipeline
    private let settings: AppSettings
    private var cancellables: Set<AnyCancellable> = []

    private let panelWidth: CGFloat = 820
    private let panelHeight: CGFloat = 380

    public init(pipeline: TranslationPipeline, settings: AppSettings) {
        self.pipeline = pipeline
        self.settings = settings

        let rect = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        let panel = NonActivatingSubtitlePanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]

        let rootView = SubtitleBarView(pipeline: pipeline, settings: settings)
        let hostingView = NSHostingView(rootView: rootView)
        // Critical on macOS 13+: prevent NSHostingView from fighting our panel frame or expanding horizontally off-screen
        hostingView.sizingOptions = []
        hostingView.frame = rect
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView

        self.panel = panel
        bindEvents()
        repositionOnActiveScreen()
        panel.orderFrontRegardless()
    }

    private func bindEvents() {
        settings.$bottomOffset
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.repositionOnActiveScreen()
            }
            .store(in: &cancellables)

        // Only reorder panel on hidden -> visible transition so typing never interferes with macOS Pinyin IME
        pipeline.$isVisible
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] visible in
                guard let self, visible else { return }
                self.repositionOnActiveScreen()
                self.panel.orderFrontRegardless()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.repositionOnActiveScreen()
            }
            .store(in: &cancellables)
    }

    public func repositionOnActiveScreen() {
        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSApp.keyWindow?.screen
            ?? NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }

        let visible = screen.visibleFrame
        let x = visible.midX - panelWidth / 2
        let y = visible.minY + CGFloat(settings.bottomOffset)
        panel.setFrame(NSRect(x: x, y: y, width: panelWidth, height: panelHeight), display: false)
    }
}
