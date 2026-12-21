import Foundation

public struct WordMatch: Equatable, Sendable {
    public let chinese: String
    public let gloss: String
}

public struct PhraseMatch: Equatable, Sendable {
    public let chinese: String
    public let englishVariant: String
    public let scene: SceneKind
    public let variantIndex: Int
    public let totalVariants: Int
}

private struct StopwordsFile: Decodable {
    let words: [String]
}

private struct PhrasesFile: Decodable {
    struct Entry: Decodable {
        let zh: [String]
        let scene: String
        let variants: [String]
    }
    let entries: [Entry]
}

public final class LocalLexicon {
    private struct PhraseGroup {
        let id: Int
        let scene: SceneKind
        let variants: [String]
    }

    private var dictionary: [String: String] = [:]
    private var stopwords: Set<String> = []
    private var phraseLookup: [String: PhraseGroup] = [:]
    private var rotationCursor: [Int: Int] = [:]
    private var activePhraseGroupId: Int?
    private var activeVariantIndex: Int?

    public private(set) var dictionaryCount: Int = 0
    public private(set) var phraseGroupCount: Int = 0

    public init() {}

    public func load(dictionaryURL: URL?, phrasesURL: URL?, stopwordsURL: URL?) {
        var dict: [String: String] = [:]
        if let url = dictionaryURL, let content = try? String(contentsOf: url, encoding: .utf8) {
            dict.reserveCapacity(85_000)
            content.enumerateLines { line, _ in
                guard let tab = line.firstIndex(of: "\t") else { return }
                let key = String(line[..<tab])
                let val = String(line[line.index(after: tab)...])
                if !key.isEmpty && !val.isEmpty {
                    dict[key] = val
                }
            }
        }
        self.dictionary = dict
        self.dictionaryCount = dict.count

        var stops: Set<String> = []
        if let url = stopwordsURL,
           let data = try? Data(contentsOf: url),
           let parsed = try? JSONDecoder().decode(StopwordsFile.self, from: data) {
            stops = Set(parsed.words)
        }
        self.stopwords = stops

        var pLookup: [String: PhraseGroup] = [:]
        var gCount = 0
        if let url = phrasesURL,
           let data = try? Data(contentsOf: url),
           let parsed = try? JSONDecoder().decode(PhrasesFile.self, from: data) {
            for (idx, entry) in parsed.entries.enumerated() where !entry.variants.isEmpty {
                let group = PhraseGroup(
                    id: idx,
                    scene: SceneKind(rawValue: entry.scene) ?? .general,
                    variants: entry.variants
                )
                for trigger in entry.zh {
                    let norm = Self.normalizeClause(trigger)
                    if !norm.isEmpty {
                        pLookup[norm] = group
                    }
                }
                gCount += 1
            }
        }
        self.phraseLookup = pLookup
        self.phraseGroupCount = gCount
    }

    public static func normalizeClause(_ text: String) -> String {
        let trimSet = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "，。！？、；：,.!?;:~～…·\"'“”‘’"))
        return text.trimmingCharacters(in: trimSet)
    }

    /// Matches curated high-frequency colloquial phrases.
    /// Keeps the variant stable during one active utterance; call `finishPhraseUtterance()` after send/clear so the next occurrence rotates silently.
    public func matchPhrase(_ clause: String) -> PhraseMatch? {
        let normalized = Self.normalizeClause(clause)
        guard !normalized.isEmpty, let group = phraseLookup[normalized] else {
            return nil
        }

        let count = group.variants.count
        let idx: Int
        if activePhraseGroupId == group.id, let currentIdx = activeVariantIndex {
            idx = currentIdx
        } else {
            idx = (rotationCursor[group.id] ?? 0) % count
            activePhraseGroupId = group.id
            activeVariantIndex = idx
        }

        return PhraseMatch(
            chinese: normalized,
            englishVariant: group.variants[idx],
            scene: group.scene,
            variantIndex: idx,
            totalVariants: count
        )
    }

    /// Advances the silent rotation cursor once the current phrase utterance has been committed/cleared.
    public func finishPhraseUtterance() {
        if let gid = activePhraseGroupId, let idx = activeVariantIndex {
            rotationCursor[gid] = idx + 1
        }
        activePhraseGroupId = nil
        activeVariantIndex = nil
    }

    /// Extracts the longest matching word (length 6 down to 2) at the trailing edge of the user's current typing.
    /// Automatically strips trailing modal particles (了/的/吧/啊/呢/吗/呀/哦/啦/嘛) so phrases like "别妥协了" still match "妥协".
    public func matchTrailingWord(in text: String, filterStopwords: Bool) -> WordMatch? {
        let trimmed = Self.normalizeClause(text)
        guard !trimmed.isEmpty else { return nil }

        if let direct = matchExactSuffix(in: trimmed, filterStopwords: filterStopwords) {
            return direct
        }

        // Retry after trimming trailing modal particles
        let particles = CharacterSet(charactersIn: "了的吧啊呢吗呀哦啦嘛哈呗")
        let stripped = trimmed.trimmingCharacters(in: particles)
        if stripped != trimmed && !stripped.isEmpty {
            return matchExactSuffix(in: stripped, filterStopwords: filterStopwords)
        }
        return nil
    }

    private func matchExactSuffix(in text: String, filterStopwords: Bool) -> WordMatch? {
        var cjkChars: [Character] = []
        for ch in text.reversed() {
            guard let scalar = ch.unicodeScalars.first,
                  (0x4E00...0x9FFF).contains(scalar.value) else {
                break
            }
            cjkChars.append(ch)
            if cjkChars.count >= 6 { break }
        }
        guard cjkChars.count >= 2 else { return nil }
        let tail = Array(cjkChars.reversed())

        let maxLen = min(6, tail.count)
        for length in stride(from: maxLen, through: 2, by: -1) {
            let candidate = String(tail[(tail.count - length)..<tail.count])
            if filterStopwords && stopwords.contains(candidate) {
                if dictionary[candidate] != nil {
                    return nil
                }
                continue
            }
            if let gloss = dictionary[candidate] {
                return WordMatch(chinese: candidate, gloss: gloss)
            }
        }
        return nil
    }

    /// Last-resort pure-offline gloss extraction across the whole sentence when no sentence engine is available.
    public func extractSentenceKeywordsGloss(in text: String) -> String? {
        let chars = Array(Self.normalizeClause(text))
        guard chars.count >= 2 else { return nil }

        var results: [String] = []
        var seen: Set<String> = []
        var idx = 0
        while idx < chars.count && results.count < 3 {
            var matched = false
            let maxLen = min(6, chars.count - idx)
            if maxLen >= 2 {
                for len in stride(from: maxLen, through: 2, by: -1) {
                    let word = String(chars[idx..<(idx + len)])
                    if stopwords.contains(word) {
                        if dictionary[word] != nil {
                            idx += len
                            matched = true
                            break
                        }
                        continue
                    }
                    if let gloss = dictionary[word], !seen.contains(word) {
                        seen.insert(word)
                        let firstMeaning = gloss.components(separatedBy: " · ").first ?? gloss
                        results.append("\(word): \(firstMeaning)")
                        idx += len
                        matched = true
                        break
                    }
                }
            }
            if !matched {
                idx += 1
            }
        }
        return results.isEmpty ? nil : results.joined(separator: "  ·  ")
    }
}
