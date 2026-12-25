import SwiftUI
import AppKit
import SubtleCore

@MainActor
final class MainWindowDelegate: NSObject, NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Hide instead of terminating so the subtitle bar keeps working silently
        sender.orderOut(nil)
        return false
    }
}

@MainActor
final class AppController {
    static let shared = AppController()

    let settings: AppSettings
    let lexicon: LocalLexicon
    let sceneDetector: AppSceneDetector
    let appleTranslator: AppleTranslator
    let llmTranslator: LLMTranslator
    let pipeline: TranslationPipeline
    let accessibility: AccessibilityHelper
    let launchAtLogin: LaunchAtLoginManager
    let inputObserver: InputObserver
    let hotkeyManager: GlobalHotkeyManager
    let subtitlePanel: SubtitlePanelController
    let router: WindowRouter

    private var mainWindow: NSWindow?
    private let windowDelegate = MainWindowDelegate()

    private init() {
        let settings = AppSettings()
        let lexicon = LocalLexicon()
        let resourceURL = Self.resolveDataDirectory()

        let dictURL = resourceURL?.appendingPathComponent("dictionary.tsv")
        let phrasesURL = resourceURL?.appendingPathComponent("phrases.json")
        let stopwordsURL = resourceURL?.appendingPathComponent("stopwords.json")
        let scenesURL = resourceURL?.appendingPathComponent("app_scenes.json")
        let promptsURL = resourceURL?.appendingPathComponent("prompts.json")

        lexicon.load(dictionaryURL: dictURL, phrasesURL: phrasesURL, stopwordsURL: stopwordsURL)

        let sceneDetector = AppSceneDetector(dataURL: scenesURL)
        let appleTranslator = AppleTranslator()
        let llmTranslator = LLMTranslator(promptsURL: promptsURL)
        let pipeline = TranslationPipeline(
            settings: settings,
            lexicon: lexicon,
            sceneDetector: sceneDetector,
            appleTranslator: appleTranslator,
            llmTranslator: llmTranslator
        )
        let accessibility = AccessibilityHelper()
        let launchAtLogin = LaunchAtLoginManager()
        let inputObserver = InputObserver(pipeline: pipeline, accessibility: accessibility)
        let hotkeyManager = GlobalHotkeyManager(pipeline: pipeline)
        let subtitlePanel = SubtitlePanelController(pipeline: pipeline, settings: settings)
        let router = WindowRouter()

        self.settings = settings
        self.lexicon = lexicon
        self.sceneDetector = sceneDetector
        self.appleTranslator = appleTranslator
        self.llmTranslator = llmTranslator
        self.pipeline = pipeline
        self.accessibility = accessibility
        self.launchAtLogin = launchAtLogin
        self.inputObserver = inputObserver
        self.hotkeyManager = hotkeyManager
        self.subtitlePanel = subtitlePanel
        self.router = router

        inputObserver.start()
        hotkeyManager.register()
    }

    func openMainWindow() {
        if let existing = mainWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = MainWindowView(
            settings: settings,
            pipeline: pipeline,
            accessibility: accessibility,
            appleTranslator: appleTranslator,
            launchAtLogin: launchAtLogin,
            router: router
        )
        let hosting = NSHostingController(rootView: contentView)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Subtle 潜幕"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.delegate = windowDelegate
        window.center()
        window.makeKeyAndOrderFront(nil)

        self.mainWindow = window
        NSApp.activate(ignoringOtherApps: true)
    }

    func openSettings() {
        openMainWindow()
        router.openSettings(section: 0)
    }

    func openOnboarding() {
        openMainWindow()
        router.showSettingsSheet = false
        router.showOnboardingSheet = true
    }

    private static func resolveDataDirectory() -> URL? {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("shared"),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("phrases.json").path) {
            return bundled
        }
        var candidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<6 {
            let probe = candidate.appendingPathComponent("shared")
            if FileManager.default.fileExists(atPath: probe.appendingPathComponent("phrases.json").path) {
                return probe
            }
            candidate.deleteLastPathComponent()
        }
        return nil
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        _ = AppController.shared
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            AppController.shared.openMainWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppController.shared.openMainWindow()
        return true
    }
}

@main
struct SubtleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ObservedObject private var settings = AppController.shared.settings

    var body: some Scene {
        MenuBarExtra {
            Button("打开主界面") {
                AppController.shared.openMainWindow()
            }

            Button("偏好设置…") {
                AppController.shared.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)

            Button("新手引导") {
                AppController.shared.openOnboarding()
            }

            Divider()

            Button("预览底部字幕效果") {
                AppController.shared.pipeline.showPreviewSample()
            }

            Button("复制当前英文字幕 (⌥⇧C)") {
                if let en = AppController.shared.pipeline.currentPlainEnglish() {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(en, forType: .string)
                    AppController.shared.pipeline.flashActionToast("已复制 ✓")
                }
            }

            Button("一句收藏当前表达 (⌥⇧S)") {
                _ = AppController.shared.pipeline.saveCurrentExpression()
            }

            Button("我的表达库与每周回顾") {
                AppController.shared.openMainWindow()
                AppController.shared.router.openSettings(section: 3)
            }

            Button("隐藏当前字幕") {
                AppController.shared.pipeline.hideImmediately()
            }

            Divider()

            Button(settings.isEnabled ? "暂停字幕显示" : "恢复字幕显示") {
                settings.isEnabled.toggle()
            }

            Divider()

            Button("退出 Subtle 潜幕") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        } label: {
            Image(systemName: settings.isEnabled ? "captions.bubble.fill" : "captions.bubble")
        }
    }
}
