import Foundation
import Combine
import SwiftUI

public enum DisplayStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case movieBar
    case compactPill

    public var id: String { rawValue }

    public var chineseTitle: String {
        switch self {
        case .movieBar: return "电影底部字幕条（推荐）"
        case .compactPill: return "轻量小胶囊"
        }
    }
}

public enum SubtitleFontStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case rounded
    case system
    case serif
    case monospaced
    case avenir
    case georgia
    case helvetica

    public var id: String { rawValue }

    public var chineseTitle: String {
        switch self {
        case .rounded: return "系统圆角体（默认）"
        case .system: return "系统黑体（清爽简洁）"
        case .serif: return "电影衬线体（New York）"
        case .monospaced: return "等宽极客体（SF Mono）"
        case .avenir: return "Avenir Next（柔和现代）"
        case .georgia: return "Georgia（经典美剧）"
        case .helvetica: return "Helvetica Neue（纪录片风）"
        }
    }

    public func englishFont(size: CGFloat, weight: Font.Weight = .medium) -> Font {
        switch self {
        case .rounded:
            return .system(size: size, weight: weight, design: .rounded)
        case .system:
            return .system(size: size, weight: weight, design: .default)
        case .serif:
            return .system(size: size, weight: weight, design: .serif)
        case .monospaced:
            return .system(size: size, weight: weight, design: .monospaced)
        case .avenir:
            return .custom(weight == .semibold ? "AvenirNext-DemiBold" : "AvenirNext-Medium", size: size)
        case .georgia:
            return .custom(weight == .semibold ? "Georgia-Bold" : "Georgia", size: size)
        case .helvetica:
            return .custom(weight == .semibold ? "HelveticaNeue-Medium" : "HelveticaNeue", size: size)
        }
    }

    public func chineseFont(size: CGFloat) -> Font {
        switch self {
        case .serif, .georgia:
            return .system(size: size, weight: .regular, design: .serif)
        case .monospaced:
            return .system(size: size, weight: .regular, design: .monospaced)
        case .rounded:
            return .system(size: size, weight: .regular, design: .rounded)
        default:
            return .system(size: size, weight: .regular, design: .default)
        }
    }
}

public enum LLMPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case deepseek
    case qwen
    case zhipu
    case openai
    case gemini
    case ollama
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deepseek: return "DeepSeek（性价比高）"
        case .qwen: return "通义千问 Qwen"
        case .zhipu: return "智谱 GLM"
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .ollama: return "Ollama（纯本地免费）"
        case .custom: return "自定义 OpenAI 兼容接口"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com/v1"
        case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        case .openai: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .ollama: return "http://127.0.0.1:11434/v1"
        case .custom: return ""
        }
    }

    public var defaultModel: String {
        switch self {
        case .deepseek: return "deepseek-chat"
        case .qwen: return "qwen-turbo"
        case .zhipu: return "glm-4-flash"
        case .openai: return "gpt-4o-mini"
        case .gemini: return "gemini-2.5-flash"
        case .ollama: return "qwen2.5:3b"
        case .custom: return ""
        }
    }

    public var requiresAPIKey: Bool {
        self != .ollama
    }
}

@MainActor
public final class AppSettings: ObservableObject {
    private enum Key {
        static let isEnabled = "subtype.isEnabled"
        static let hasCompletedOnboarding = "subtype.hasCompletedOnboarding"
        static let displayStyle = "subtype.displayStyle"
        static let fontStyle = "subtype.fontStyle"
        static let bottomOffset = "subtype.bottomOffset"
        static let fontSize = "subtype.fontSize"
        static let boxOpacity = "subtype.boxOpacity"
        static let opacity = "subtype.opacity"
        static let displayDurationSeconds = "subtype.displayDurationSeconds"
        static let keepSubtitlePinned = "subtype.v2.keepSubtitlePinned"
        static let pauseTriggerMs = "subtype.pauseTriggerMs"
        static let enableStopwordFilter = "subtype.enableStopwordFilter"
        static let enableSceneAdaptation = "subtype.enableSceneAdaptation"
        static let showChineseSource = "subtype.showChineseSource"
        static let enableAppleOfflineL2 = "subtype.enableAppleOfflineL2"
        static let enableFreeOnlineFallback = "subtype.enableFreeOnlineFallback"
        static let enableLLML3 = "subtype.enableLLML3"
        static let llmPreset = "subtype.llmPreset"
        static let llmBaseURL = "subtype.llmBaseURL"
        static let llmModel = "subtype.llmModel"
        static let llmAPIKey = "subtype.llmAPIKey"
    }

    private let defaults: UserDefaults

    @Published public var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Key.isEnabled) }
    }
    @Published public var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Key.hasCompletedOnboarding) }
    }
    @Published public var displayStyle: DisplayStyle {
        didSet { defaults.set(displayStyle.rawValue, forKey: Key.displayStyle) }
    }
    @Published public var fontStyle: SubtitleFontStyle {
        didSet { defaults.set(fontStyle.rawValue, forKey: Key.fontStyle) }
    }
    @Published public var bottomOffset: Double {
        didSet { defaults.set(bottomOffset, forKey: Key.bottomOffset) }
    }
    @Published public var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: Key.fontSize) }
    }
    /// Background opacity of the subtitle box itself (0.0 = pure floating text, 1.0 = solid dark bar).
    @Published public var boxOpacity: Double {
        didSet { defaults.set(boxOpacity, forKey: Key.boxOpacity) }
    }
    /// Overall opacity of the subtitle overlay.
    @Published public var opacity: Double {
        didSet { defaults.set(opacity, forKey: Key.opacity) }
    }
    /// How long (in seconds) the subtitle stays visible before fading out (2s ~ 30s, default 6s).
    @Published public var displayDurationSeconds: Double {
        didSet { defaults.set(displayDurationSeconds, forKey: Key.displayDurationSeconds) }
    }
    /// When true, the subtitle stays visible until the next text arrives or the user hides/pauses.
    @Published public var keepSubtitlePinned: Bool {
        didSet { defaults.set(keepSubtitlePinned, forKey: Key.keepSubtitlePinned) }
    }
    @Published public var pauseTriggerMs: Double {
        didSet { defaults.set(pauseTriggerMs, forKey: Key.pauseTriggerMs) }
    }
    @Published public var enableStopwordFilter: Bool {
        didSet { defaults.set(enableStopwordFilter, forKey: Key.enableStopwordFilter) }
    }
    @Published public var enableSceneAdaptation: Bool {
        didSet { defaults.set(enableSceneAdaptation, forKey: Key.enableSceneAdaptation) }
    }
    @Published public var showChineseSource: Bool {
        didSet { defaults.set(showChineseSource, forKey: Key.showChineseSource) }
    }
    @Published public var enableAppleOfflineL2: Bool {
        didSet { defaults.set(enableAppleOfflineL2, forKey: Key.enableAppleOfflineL2) }
    }
    @Published public var enableFreeOnlineFallback: Bool {
        didSet { defaults.set(enableFreeOnlineFallback, forKey: Key.enableFreeOnlineFallback) }
    }
    @Published public var enableLLML3: Bool {
        didSet { defaults.set(enableLLML3, forKey: Key.enableLLML3) }
    }
    @Published public var llmPreset: LLMPreset {
        didSet {
            defaults.set(llmPreset.rawValue, forKey: Key.llmPreset)
            if llmPreset != .custom {
                llmBaseURL = llmPreset.defaultBaseURL
                llmModel = llmPreset.defaultModel
            }
        }
    }
    @Published public var llmBaseURL: String {
        didSet { defaults.set(llmBaseURL, forKey: Key.llmBaseURL) }
    }
    @Published public var llmModel: String {
        didSet { defaults.set(llmModel, forKey: Key.llmModel) }
    }
    @Published public var llmAPIKey: String {
        didSet { defaults.set(llmAPIKey, forKey: Key.llmAPIKey) }
    }

    public var isLLMConfigured: Bool {
        guard enableLLML3 else { return false }
        let urlOK = !llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let modelOK = !llmModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if llmPreset.requiresAPIKey {
            return urlOK && modelOK && !llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return urlOK && modelOK
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Key.isEnabled) as? Bool ?? true
        self.hasCompletedOnboarding = defaults.object(forKey: Key.hasCompletedOnboarding) as? Bool ?? false
        self.displayStyle = DisplayStyle(rawValue: defaults.string(forKey: Key.displayStyle) ?? "") ?? .movieBar
        self.fontStyle = SubtitleFontStyle(rawValue: defaults.string(forKey: Key.fontStyle) ?? "") ?? .rounded
        self.bottomOffset = defaults.object(forKey: Key.bottomOffset) as? Double ?? 48
        self.fontSize = defaults.object(forKey: Key.fontSize) as? Double ?? 18
        self.boxOpacity = defaults.object(forKey: Key.boxOpacity) as? Double ?? 0.84
        self.opacity = defaults.object(forKey: Key.opacity) as? Double ?? 0.96
        self.displayDurationSeconds = defaults.object(forKey: Key.displayDurationSeconds) as? Double ?? 6.0
        self.keepSubtitlePinned = defaults.object(forKey: Key.keepSubtitlePinned) as? Bool ?? true
        self.pauseTriggerMs = defaults.object(forKey: Key.pauseTriggerMs) as? Double ?? 750
        self.enableStopwordFilter = defaults.object(forKey: Key.enableStopwordFilter) as? Bool ?? true
        self.enableSceneAdaptation = defaults.object(forKey: Key.enableSceneAdaptation) as? Bool ?? true
        self.showChineseSource = defaults.object(forKey: Key.showChineseSource) as? Bool ?? true
        self.enableAppleOfflineL2 = defaults.object(forKey: Key.enableAppleOfflineL2) as? Bool ?? true
        self.enableFreeOnlineFallback = defaults.object(forKey: Key.enableFreeOnlineFallback) as? Bool ?? true
        self.enableLLML3 = defaults.object(forKey: Key.enableLLML3) as? Bool ?? false

        let savedPreset = LLMPreset(rawValue: defaults.string(forKey: Key.llmPreset) ?? "") ?? .deepseek
        self.llmPreset = savedPreset
        self.llmBaseURL = defaults.string(forKey: Key.llmBaseURL) ?? savedPreset.defaultBaseURL
        self.llmModel = defaults.string(forKey: Key.llmModel) ?? savedPreset.defaultModel
        self.llmAPIKey = defaults.string(forKey: Key.llmAPIKey) ?? ""
    }
}
