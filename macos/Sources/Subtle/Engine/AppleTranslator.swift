import Foundation
import Translation
import Combine

public enum OfflineTranslationStatus: Equatable, Sendable {
    case checking
    case installed
    case downloadable
    case unsupported

    public var chineseDescription: String {
        switch self {
        case .checking: return "检测中…"
        case .installed: return "已就绪（免费离线可用）"
        case .downloadable: return "未下载中英离线语言包"
        case .unsupported: return "当前系统暂不支持离线翻译"
        }
    }
}

@MainActor
public final class AppleTranslator: ObservableObject {
    @Published public private(set) var status: OfflineTranslationStatus = .checking
    @Published public var downloadConfiguration: TranslationSession.Configuration?

    private let sourceLang = Locale.Language(identifier: "zh-Hans")
    private let targetLang = Locale.Language(identifier: "en")
    private var attachedSession: TranslationSession?
    private var cache: [String: String] = [:]

    public init() {}

    public func refreshStatus() async {
        if #available(macOS 15.0, *) {
            let availability = LanguageAvailability()
            let state = await availability.status(from: sourceLang, to: targetLang)
            switch state {
            case .installed:
                status = .installed
                if attachedSession == nil && downloadConfiguration == nil {
                    downloadConfiguration = TranslationSession.Configuration(source: sourceLang, target: targetLang)
                }
            case .supported:
                status = .downloadable
            case .unsupported:
                status = .unsupported
            @unknown default:
                status = .unsupported
            }
        } else {
            status = .unsupported
        }
    }

    /// Triggers SwiftUI's `.translationTask` in the settings window to prompt macOS's native offline language pack download.
    public func requestLanguagePackDownload() {
        if #available(macOS 15.0, *) {
            if downloadConfiguration == nil {
                downloadConfiguration = TranslationSession.Configuration(source: sourceLang, target: targetLang)
            } else {
                downloadConfiguration?.invalidate()
            }
        }
    }

    public func attachSession(_ session: TranslationSession) {
        self.attachedSession = session
        Task {
            do {
                try await session.prepareTranslation()
            } catch {
                // User cancelled download or pack not yet ready
            }
            await refreshStatus()
        }
    }

    public func translate(_ text: String) async throws -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let cached = cache[trimmed] {
            return cached
        }

        if status == .checking {
            await refreshStatus()
        }
        guard status == .installed else {
            return nil
        }

        if let session = attachedSession {
            let response = try await session.translate(trimmed)
            let out = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            storeCache(key: trimmed, value: out)
            return out
        }

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let session = TranslationSession(installedSource: sourceLang, target: targetLang)
            let response = try await session.translate(trimmed)
            let out = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            storeCache(key: trimmed, value: out)
            return out
        }
        #endif

        return nil
    }

    private func storeCache(key: String, value: String) {
        if cache.count > 300 {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = value
    }
}
