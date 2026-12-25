import Foundation

public enum SceneKind: String, Codable, CaseIterable, Sendable {
    case casual
    case work
    case tech
    case general

    public var chineseLabel: String {
        switch self {
        case .casual: return "口语"
        case .work: return "职场"
        case .tech: return "技术"
        case .general: return "日常"
        }
    }

    public var systemImage: String {
        switch self {
        case .casual: return "bubble.left.fill"
        case .work: return "briefcase.fill"
        case .tech: return "chevron.left.forwardslash.chevron.right"
        case .general: return "sparkles"
        }
    }
}

private struct AppScenesFile: Decodable {
    struct SceneEntry: Decodable {
        let label: String
        let bundleIds: [String]
        let appNameKeywords: [String]
    }
    let scenes: [String: SceneEntry]
    let ignoredBundleIds: [String]
}

public final class AppSceneDetector: Sendable {
    private let bundleToScene: [String: SceneKind]
    private let keywordRules: [(String, SceneKind)]
    private let ignoredBundles: Set<String>

    public init(dataURL: URL?) {
        var bMap: [String: SceneKind] = [:]
        var kRules: [(String, SceneKind)] = []
        var ignored: Set<String> = [
            "com.1password.1password",
            "com.agilebits.onepassword7",
            "com.bitwarden.desktop",
            "com.apple.keychainaccess",
            "com.apple.Passwords",
            "com.apple.systempreferences",
            "com.apple.SystemSettings"
        ]

        if let url = dataURL,
           let data = try? Data(contentsOf: url),
           let parsed = try? JSONDecoder().decode(AppScenesFile.self, from: data) {
            for (rawKey, entry) in parsed.scenes {
                guard let kind = SceneKind(rawValue: rawKey) else { continue }
                for bid in entry.bundleIds {
                    bMap[bid.lowercased()] = kind
                }
                for kw in entry.appNameKeywords {
                    kRules.append((kw.lowercased(), kind))
                }
            }
            for bid in parsed.ignoredBundleIds {
                ignored.insert(bid.lowercased())
            }
        }

        self.bundleToScene = bMap
        self.keywordRules = kRules
        self.ignoredBundles = ignored
    }

    public func isIgnored(bundleId: String?) -> Bool {
        guard let bid = bundleId?.lowercased(), !bid.isEmpty else { return false }
        return ignoredBundles.contains(bid)
    }

    /// Evaluates both the mandatory privacy blacklist and optional user app whitelist.
    public func isAllowed(
        bundleId: String?,
        appName: String?,
        useWhitelist: Bool,
        whitelistEntries: [String]
    ) -> Bool {
        if isIgnored(bundleId: bundleId) { return false }
        guard useWhitelist else { return true }

        let bid = (bundleId ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = (appName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if bid.isEmpty && name.isEmpty { return false }

        for raw in whitelistEntries {
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if entry.isEmpty { continue }
            if bid == entry || bid.contains(entry) || name.contains(entry) {
                return true
            }
        }
        return false
    }

    public func detect(bundleId: String?, appName: String?) -> SceneKind {
        if let bid = bundleId?.lowercased(), let matched = bundleToScene[bid] {
            return matched
        }
        if let name = appName?.lowercased(), !name.isEmpty {
            for (kw, kind) in keywordRules {
                if name.contains(kw) {
                    return kind
                }
            }
        }
        return .general
    }
}
