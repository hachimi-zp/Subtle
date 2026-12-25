import Foundation
import Combine

public struct SavedExpression: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let chinese: String
    public let english: String
    public let scene: SceneKind
    public let savedAtMs: Int64
    public var seenCount: Int
    public var lastSeenAtMs: Int64

    public var plainEnglish: String {
        SubtitlePayload.parseHighlightedText(english).map(\.text).joined()
    }

    public init(
        id: String = UUID().uuidString,
        chinese: String,
        english: String,
        scene: SceneKind,
        savedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        seenCount: Int = 0,
        lastSeenAtMs: Int64 = 0
    ) {
        self.id = id
        self.chinese = chinese
        self.english = english
        self.scene = scene
        self.savedAtMs = savedAtMs
        self.seenCount = seenCount
        self.lastSeenAtMs = lastSeenAtMs
    }
}

public struct VaultMatch: Sendable {
    public let expression: SavedExpression
    public let isFuzzySimilar: Bool
}

/// Local personal expression vault powering:
/// 1) One-key save ("一句收藏")
/// 2) Natural reappearance when typing the same or similar Chinese later ("自然复现")
/// 3) Smart rotation across multiple saved English variants ("重复表达智能轮换")
/// 4) Calm, opt-in weekly review digest ("每周表达回顾")
@MainActor
public final class PersonalVault: ObservableObject {
    @Published public private(set) var items: [SavedExpression] = []

    private let storageURL: URL?
    private var activeMatchClause: String = ""
    private var activeMatchId: String?

    public init(storageURL: URL? = nil) {
        self.storageURL = storageURL ?? PersonalVault.defaultStorageURL()
        load()
    }

    nonisolated public static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("Subtle", isDirectory: true)
            .appendingPathComponent("personal_vault.json")
    }

    public func load() {
        guard let url = storageURL,
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([SavedExpression].self, from: data) else {
            return
        }
        items = decoded
    }

    private func save() {
        guard let url = storageURL else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(items)
            try data.write(to: url, options: .atomic)
        } catch {
            // Non-fatal persistence error
        }
    }

    /// Saves a favorite expression locally. Deduplicates identical (normalizedChinese, plainEnglish).
    /// Returns true if newly added, false if already saved.
    @discardableResult
    public func saveExpression(chinese: String, englishRaw: String, scene: SceneKind) -> Bool {
        let normZh = LocalLexicon.normalizeClause(chinese)
        let cleanEn = englishRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normZh.isEmpty, !cleanEn.isEmpty, cleanEn != "Translating…",
              !PrivacyShield.isSensitiveText(normZh) else {
            return false
        }
        let plainEn = SubtitlePayload.parseHighlightedText(cleanEn).map(\.text).joined().lowercased()
        if let existingIdx = items.firstIndex(where: {
            LocalLexicon.normalizeClause($0.chinese) == normZh &&
            $0.plainEnglish.lowercased() == plainEn
        }) {
            // Move to top as recently reinforced without duplicating
            var updated = items.remove(at: existingIdx)
            updated.lastSeenAtMs = Int64(Date().timeIntervalSince1970 * 1000)
            items.insert(updated, at: 0)
            save()
            return false
        }

        let entry = SavedExpression(
            chinese: normZh,
            english: cleanEn,
            scene: scene
        )
        items.insert(entry, at: 0)
        if items.count > 500 {
            items.removeLast(items.count - 500)
        }
        save()
        return true
    }

    public func remove(id: String) {
        items.removeAll { $0.id == id }
        save()
    }

    public func clearAll() {
        items.removeAll()
        activeMatchClause = ""
        activeMatchId = nil
        save()
    }

    /// Finds an exact or similar saved expression for natural reappearance.
    /// If multiple saved variants exist for the same Chinese, smartly picks the least-recently-seen one.
    public func matchForNaturalRecall(_ rawClause: String) -> VaultMatch? {
        let norm = LocalLexicon.normalizeClause(rawClause)
        guard !norm.isEmpty, !items.isEmpty else { return nil }

        // Keep stable selection during the exact same utterance to prevent subtitle flicker
        if norm == activeMatchClause, let activeId = activeMatchId,
           let found = items.first(where: { $0.id == activeId }) {
            return VaultMatch(expression: found, isFuzzySimilar: LocalLexicon.normalizeClause(found.chinese) != norm)
        }

        // 1. Exact normalized match (smartly rotates least-seen / least-recently-seen variant)
        let exactMatches = items.filter { LocalLexicon.normalizeClause($0.chinese) == norm }
        if !exactMatches.isEmpty {
            let best = exactMatches.min { a, b in
                if a.seenCount != b.seenCount { return a.seenCount < b.seenCount }
                return a.lastSeenAtMs < b.lastSeenAtMs
            }!
            activeMatchClause = norm
            activeMatchId = best.id
            return VaultMatch(expression: best, isFuzzySimilar: false)
        }

        // 2. Fuzzy similarity match for sentences >= 4 Chinese chars (natural recall on similar phrasing)
        let inputCjk = cjkChars(norm)
        guard inputCjk.count >= 4 else { return nil }

        var bestItem: SavedExpression?
        var bestScore: Double = 0.0
        for item in items {
            let itemNorm = LocalLexicon.normalizeClause(item.chinese)
            let itemCjk = cjkChars(itemNorm)
            guard itemCjk.count >= 3 else { continue }

            // Direct containment of a >= 4-char saved expression inside the typed sentence
            if itemNorm.count >= 4 && norm.contains(itemNorm) {
                let coverage = Double(itemCjk.count) / Double(inputCjk.count)
                let score = max(0.75, coverage)
                if score > bestScore {
                    bestScore = score
                    bestItem = item
                }
                continue
            }

            let score = diceSimilarity(inputCjk, itemCjk)
            if score >= 0.72 && score > bestScore {
                bestScore = score
                bestItem = item
            }
        }

        if let bestItem {
            activeMatchClause = norm
            activeMatchId = bestItem.id
            return VaultMatch(expression: bestItem, isFuzzySimilar: true)
        }
        return nil
    }

    public func markRecalled(id: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].seenCount += 1
        items[idx].lastSeenAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        save()
    }

    public func finishUtterance() {
        activeMatchClause = ""
        activeMatchId = nil
    }

    /// Returns up to `limit` expressions most worth a calm glance this week
    /// (prioritizing recently saved and least-reinforced items).
    public func weeklyReviewItems(limit: Int = 7) -> [SavedExpression] {
        guard !items.isEmpty else { return [] }
        let sevenDaysMs: Int64 = 7 * 24 * 3600 * 1000
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let recent = items.filter { (nowMs - $0.savedAtMs) <= sevenDaysMs }
        let pool = recent.isEmpty ? items : recent
        return Array(
            pool.sorted { a, b in
                if a.seenCount != b.seenCount { return a.seenCount < b.seenCount }
                return a.savedAtMs > b.savedAtMs
            }
            .prefix(limit)
        )
    }

    private func cjkChars(_ text: String) -> [Character] {
        text.filter { ch in
            ch.unicodeScalars.allSatisfy { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        }
    }

    private func diceSimilarity(_ a: [Character], _ b: [Character]) -> Double {
        guard !a.isEmpty && !b.isEmpty else { return 0 }
        var freqA: [Character: Int] = [:]
        for ch in a { freqA[ch, default: 0] += 1 }
        var overlap = 0
        for ch in b {
            if let rem = freqA[ch], rem > 0 {
                overlap += 1
                freqA[ch] = rem - 1
            }
        }
        return (2.0 * Double(overlap)) / Double(a.count + b.count)
    }
}
