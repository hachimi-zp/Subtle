import Foundation

public enum DisplayTier: String, Equatable, Sendable {
    case saved             // Personal vault natural recall ("★ 复现")
    case word              // L1 local dictionary word gloss
    case phrase            // L1 curated colloquial phrase with silent rotation
    case offlineSentence   // L2 Apple on-device offline translation
    case onlineSentence    // L2.5 zero-config free online sentence fallback
    case idiomaticSentence // L3 LLM context-aware idiomatic translation

    public var badgeText: String {
        switch self {
        case .saved: return "★ 复现"
        case .word: return "词"
        case .phrase: return "地道"
        case .offlineSentence: return "离线"
        case .onlineSentence: return "整句"
        case .idiomaticSentence: return "AI"
        }
    }
}

public struct TextSegment: Identifiable, Equatable, Sendable {
    public let id: Int
    public let text: String
    public let isHighlighted: Bool

    public init(id: Int, text: String, isHighlighted: Bool) {
        self.id = id
        self.text = text
        self.isHighlighted = isHighlighted
    }
}

public struct SubtitlePayload: Equatable, Sendable {
    public let sourceChinese: String
    public let englishRaw: String
    public let segments: [TextSegment]
    public let tier: DisplayTier
    public let scene: SceneKind
    public let isAfterglow: Bool
    public let isStreaming: Bool

    public init(
        sourceChinese: String,
        englishRaw: String,
        tier: DisplayTier,
        scene: SceneKind,
        isAfterglow: Bool = false,
        isStreaming: Bool = false
    ) {
        self.sourceChinese = sourceChinese
        self.englishRaw = englishRaw
        self.segments = SubtitlePayload.parseHighlightedText(englishRaw)
        self.tier = tier
        self.scene = scene
        self.isAfterglow = isAfterglow
        self.isStreaming = isStreaming
    }

    /// Parses single-chunk `[[highlighted phrase]]` syntax cleanly.
    /// Also gracefully handles incomplete streaming `[[...` without flashing raw brackets.
    public static func parseHighlightedText(_ raw: String) -> [TextSegment] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip outer quotes if an LLM accidentally wrapped the sentence
        if cleaned.count >= 2,
           (cleaned.hasPrefix("\"") && cleaned.hasSuffix("\"")) ||
           (cleaned.hasPrefix("“") && cleaned.hasSuffix("”")) {
            cleaned = String(cleaned.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Normalize markdown **bold** to [[...]] if an LLM uses markdown instead
        if !cleaned.contains("[[") && cleaned.contains("**") {
            var replaced = ""
            var inside = false
            var idx = cleaned.startIndex
            while idx < cleaned.endIndex {
                if cleaned[idx...].hasPrefix("**") {
                    replaced += inside ? "]]" : "[["
                    inside.toggle()
                    idx = cleaned.index(idx, offsetBy: 2)
                } else {
                    replaced.append(cleaned[idx])
                    idx = cleaned.index(after: idx)
                }
            }
            cleaned = replaced
        }

        var segments: [TextSegment] = []
        var nextId = 0
        var cursor = cleaned.startIndex

        while cursor < cleaned.endIndex {
            if let openRange = cleaned.range(of: "[[", range: cursor..<cleaned.endIndex) {
                if cursor < openRange.lowerBound {
                    let prefix = String(cleaned[cursor..<openRange.lowerBound])
                    if !prefix.isEmpty {
                        segments.append(TextSegment(id: nextId, text: prefix, isHighlighted: false))
                        nextId += 1
                    }
                }
                let contentStart = openRange.upperBound
                if let closeRange = cleaned.range(of: "]]", range: contentStart..<cleaned.endIndex) {
                    let inner = String(cleaned[contentStart..<closeRange.lowerBound])
                    if !inner.isEmpty {
                        segments.append(TextSegment(id: nextId, text: inner, isHighlighted: true))
                        nextId += 1
                    }
                    cursor = closeRange.upperBound
                } else {
                    // Streaming in progress: open bracket arrived before closing bracket
                    let partial = String(cleaned[contentStart..<cleaned.endIndex])
                        .replacingOccurrences(of: "]", with: "")
                    if !partial.isEmpty {
                        segments.append(TextSegment(id: nextId, text: partial, isHighlighted: true))
                        nextId += 1
                    }
                    break
                }
            } else {
                let tail = String(cleaned[cursor..<cleaned.endIndex])
                    .replacingOccurrences(of: "]]", with: "")
                if !tail.isEmpty {
                    segments.append(TextSegment(id: nextId, text: tail, isHighlighted: false))
                }
                break
            }
        }

        return segments
    }
}
