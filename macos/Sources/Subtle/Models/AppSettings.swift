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
    case zhipu
    case siliconflow
    case qwen
    case kimi
    case doubao
    case openai
    case gemini
    case ollama
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deepseek: return "DeepSeek（精翻推荐 · 极低成本）"
        case .zhipu: return "智谱 GLM-4-Flash（官方免费可用）"
        case .siliconflow: return "硅基流动 SiliconFlow（有免费额度）"
        case .qwen: return "通义千问 Qwen"
        case .kimi: return "月之暗面 Kimi"
        case .doubao: return "字节豆包 Doubao"
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .ollama: return "Ollama（纯本地免费，无需 Key）"
        case .custom: return "自定义 OpenAI 兼容接口"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com/v1"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        case .siliconflow: return "https://api.siliconflow.cn/v1"
        case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .kimi: return "https://api.moonshot.cn/v1"
        case .doubao: return "https://ark.cn-beijing.volces.com/api/v3"
        case .openai: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .ollama: return "http://127.0.0.1:11434/v1"
        case .custom: return ""
        }
    }

    public var defaultModel: String {
        switch self {
        case .deepseek: return "deepseek-chat"
        case .zhipu: return "glm-4-flash"
        case .siliconflow: return "Qwen/Qwen2.5-7B-Instruct"
        case .qwen: return "qwen-turbo"
        case .kimi: return "moonshot-v1-8k"
        case .doubao: return "doubao-1-5-lite-32k-250115"
        case .openai: return "gpt-4o-mini"
        case .gemini: return "gemini-2.5-flash"
        case .ollama: return "qwen2.5:3b"
        case .custom: return ""
        }
    }

    public var apiKeyPortalURL: String? {
        switch self {
        case .deepseek: return "https://platform.deepseek.com/api_keys"
        case .zhipu: return "https://open.bigmodel.cn/usercenter/apikeys"
        case .siliconflow: return "https://cloud.siliconflow.cn/account/ak"
        case .qwen: return "https://bailian.console.aliyun.com/?apiKey=1"
        case .kimi: return "https://platform.moonshot.cn/console/api-keys"
        case .doubao: return "https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey"
        case .openai: return "https://platform.openai.com/api-keys"
        case .gemini: return "https://aistudio.google.com/apikey"
        case .ollama, .custom: return nil
        }
    }

    public var shortGuideHint: String {
        switch self {
        case .deepseek: return "推荐首选：登录后点「创建 API key」复制，粘贴到下方点测试即可（日常打字每月仅几毛钱）。"
        case .zhipu: return "零成本入门：注册智谱开放平台，glm-4-flash 免费可用，复制 API Key 粘贴到下方即可。"
        case .siliconflow: return "注册送免费额度：打开硅基流动控制台创建密钥，复制粘贴到下方点测试。"
        case .ollama: return "纯本地离线运行，无需 API Key（确保本机已安装并启动 Ollama 且拉取了对应模型）。"
        case .custom: return "填写任意兼容 OpenAI Chat Completions 协议的接口地址、模型名和密钥。"
        default: return "点击右侧直达官网创建 API Key，复制到下方输入框后点击「测试连接并启用」。"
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
        static let enableContextMemory = "subtype.enableContextMemory"
        static let enableBorrowHotkeys = "subtype.enableBorrowHotkeys"
        static let showChineseSource = "subtype.showChineseSource"
        static let enableAppleOfflineL2 = "subtype.enableAppleOfflineL2"
        static let localOnlyMode = "subtype.v5.localOnlyMode"
        static let useAppWhitelist = "subtype.v5.useAppWhitelist"
        static let appWhitelistText = "subtype.v5.appWhitelistText"
        static let enableWeeklyReviewReminder = "subtype.v5.enableWeeklyReviewReminder"
        static let lastWeeklyReviewMs = "subtype.v5.lastWeeklyReviewMs"
        static let enableFreeOnlineFallback = "subtype.enableFreeOnlineFallback"
        static let enableLLML3 = "subtype.enableLLML3"
        static let llmPreset = "subtype.llmPreset"
        static let llmBaseURL = "subtype.llmBaseURL"
        static let llmModel = "subtype.llmModel"
        static let llmAPIKey = "subtype.llmAPIKey"
    }

    public static let defaultMacWhitelistText = "WeChat, 微信, Feishu, 飞书, Lark, DingTalk, 钉钉, QQ, Notes, 备忘录, Slack, Code"

    private let defaults: UserDefaults
    private let useSystemKeychain: Bool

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
    @Published public var boxOpacity: Double {
        didSet { defaults.set(boxOpacity, forKey: Key.boxOpacity) }
    }
    @Published public var opacity: Double {
        didSet { defaults.set(opacity, forKey: Key.opacity) }
    }
    @Published public var displayDurationSeconds: Double {
        didSet { defaults.set(displayDurationSeconds, forKey: Key.displayDurationSeconds) }
    }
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
    /// When true, L3 AI includes the last 2 turns from the same app for natural pronoun/context continuity.
    @Published public var enableContextMemory: Bool {
        didSet { defaults.set(enableContextMemory, forKey: Key.enableContextMemory) }
    }
    /// When true, Option+Shift+C copies the current English subtitle and Option+Shift+V pastes it directly.
    @Published public var enableBorrowHotkeys: Bool {
        didSet { defaults.set(enableBorrowHotkeys, forKey: Key.enableBorrowHotkeys) }
    }
    @Published public var showChineseSource: Bool {
        didSet { defaults.set(showChineseSource, forKey: Key.showChineseSource) }
    }
    @Published public var enableAppleOfflineL2: Bool {
        didSet { defaults.set(enableAppleOfflineL2, forKey: Key.enableAppleOfflineL2) }
    }
    /// Privacy-first default: true keeps all typed text strictly on-device (blocks cloud APIs & free online MT).
    @Published public var localOnlyMode: Bool {
        didSet { defaults.set(localOnlyMode, forKey: Key.localOnlyMode) }
    }
    /// When true, Subtle only activates inside apps listed in `appWhitelistText`.
    @Published public var useAppWhitelist: Bool {
        didSet { defaults.set(useAppWhitelist, forKey: Key.useAppWhitelist) }
    }
    @Published public var appWhitelistText: String {
        didSet { defaults.set(appWhitelistText, forKey: Key.appWhitelistText) }
    }
    /// Opt-in gentle weekly review banner (default off).
    @Published public var enableWeeklyReviewReminder: Bool {
        didSet { defaults.set(enableWeeklyReviewReminder, forKey: Key.enableWeeklyReviewReminder) }
    }
    @Published public var lastWeeklyReviewMs: Int64 {
        didSet { defaults.set(lastWeeklyReviewMs, forKey: Key.lastWeeklyReviewMs) }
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
        didSet {
            if useSystemKeychain {
                KeychainStore.save(llmAPIKey)
                defaults.removeObject(forKey: Key.llmAPIKey)
            } else {
                defaults.set(llmAPIKey, forKey: Key.llmAPIKey)
            }
        }
    }

    public var parsedWhitelistEntries: [String] {
        appWhitelistText
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "\n" || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public var isLocalLoopbackLLM: Bool {
        let raw = llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let host = URL(string: raw)?.host?.lowercased() else { return false }
        let cleanHost = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return cleanHost == "localhost" || cleanHost == "127.0.0.1" || cleanHost == "::1"
    }

    public var isLLMConfigured: Bool {
        guard enableLLML3 else { return false }
        if localOnlyMode && !isLocalLoopbackLLM { return false }
        let urlOK = !llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let modelOK = !llmModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if llmPreset.requiresAPIKey {
            return urlOK && modelOK && !llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return urlOK && modelOK
    }

    public var isWeeklyReviewDue: Bool {
        guard enableWeeklyReviewReminder else { return false }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return (nowMs - lastWeeklyReviewMs) >= (7 * 24 * 3600 * 1000)
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.useSystemKeychain = (defaults === UserDefaults.standard)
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
        self.enableContextMemory = defaults.object(forKey: Key.enableContextMemory) as? Bool ?? true
        self.enableBorrowHotkeys = defaults.object(forKey: Key.enableBorrowHotkeys) as? Bool ?? true
        self.showChineseSource = defaults.object(forKey: Key.showChineseSource) as? Bool ?? true
        self.enableAppleOfflineL2 = defaults.object(forKey: Key.enableAppleOfflineL2) as? Bool ?? true
        self.enableFreeOnlineFallback = defaults.object(forKey: Key.enableFreeOnlineFallback) as? Bool ?? true
        let savedEnableL3 = defaults.object(forKey: Key.enableLLML3) as? Bool ?? false
        self.enableLLML3 = savedEnableL3
        // Privacy-first default: local-only on new installs (preserves already-enabled L3 users seamlessly)
        if let savedLocal = defaults.object(forKey: Key.localOnlyMode) as? Bool {
            self.localOnlyMode = savedLocal
        } else {
            self.localOnlyMode = !savedEnableL3
        }
        self.useAppWhitelist = defaults.object(forKey: Key.useAppWhitelist) as? Bool ?? false
        self.appWhitelistText = defaults.string(forKey: Key.appWhitelistText) ?? Self.defaultMacWhitelistText
        self.enableWeeklyReviewReminder = defaults.object(forKey: Key.enableWeeklyReviewReminder) as? Bool ?? false
        self.lastWeeklyReviewMs = (defaults.object(forKey: Key.lastWeeklyReviewMs) as? NSNumber)?.int64Value ?? 0

        let savedPreset = LLMPreset(rawValue: defaults.string(forKey: Key.llmPreset) ?? "") ?? .deepseek
        self.llmPreset = savedPreset
        self.llmBaseURL = defaults.string(forKey: Key.llmBaseURL) ?? savedPreset.defaultBaseURL
        self.llmModel = defaults.string(forKey: Key.llmModel) ?? savedPreset.defaultModel

        if self.useSystemKeychain {
            if let kcSecret = KeychainStore.load(), !kcSecret.isEmpty {
                self.llmAPIKey = kcSecret
                defaults.removeObject(forKey: Key.llmAPIKey)
            } else if let legacy = defaults.string(forKey: Key.llmAPIKey), !legacy.isEmpty {
                // One-time transparent migration from plaintext UserDefaults to macOS Keychain
                self.llmAPIKey = legacy
                KeychainStore.save(legacy)
                defaults.removeObject(forKey: Key.llmAPIKey)
            } else {
                self.llmAPIKey = ""
            }
        } else {
            self.llmAPIKey = defaults.string(forKey: Key.llmAPIKey) ?? ""
        }
    }
}
