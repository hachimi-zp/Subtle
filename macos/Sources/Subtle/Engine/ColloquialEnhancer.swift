import Foundation

/// Improves free machine translation (L2 / L2.5) quality on Chinese slang, interjections,
/// and multi-clause banter when L3 AI LLM (e.g. DeepSeek) is not configured.
public enum ColloquialEnhancer {
    /// Standalone interjections/clauses that MT famously mangles literally (e.g. 我去 -> "I'll go").
    private static let standaloneClauseMap: [String: String] = [
        "我去": "Whoa",
        "我靠": "Whoa",
        "卧槽": "Whoa",
        "我天": "Oh man",
        "天哪": "Oh my gosh",
        "天呐": "Oh my gosh",
        "哇塞": "Whoa",
        "真的假的": "[[For real]]?",
        "真的吗": "[[For real]]?",
        "不是吧": "[[No way]]?",
        "不会吧": "[[No way]]?",
        "真开播了": "he actually [[went live]]!",
        "真开了": "he actually [[went live]]!",
        "真的开播了": "he actually [[went live]]!",
        "还真开了": "he actually [[went live]]!",
        "开播了": "is [[live]]!",
        "下播了": "just ended the stream",
        "笑死": "[[I'm dying]]",
        "笑死我了": "[[I'm dying]]",
        "笑死了": "[[I'm dying]]",
        "好家伙": "Good grief",
        "有一说一": "[[To be fair]]",
        "说实话": "[[Honestly]]",
        "老实说": "[[Honestly]]",
        "讲真": "[[For real]]",
        "绝了": "[[Unbelievable]]!",
        "离谱": "That's [[wild]]",
        "太离谱了": "That's [[ridiculous]]",
        "牛逼": "[[Insane]]!",
        "太强了": "That's [[next level]]!",
        "稳了": "It's [[in the bag]]!",
        "麻了": "I'm [[so over it]]",
        "人麻了": "I'm [[so over it]]",
        "破防了": "That [[hit a nerve]]",
        "上头了": "I'm [[totally hooked]]",
        "真香": "Okay, it's [[actually awesome]]",
        "算了": "[[Never mind]]",
        "算了吧": "[[Forget it]]",
        "行吧": "[[Fair enough]]",
        "没毛病": "[[Makes total sense]]",
        "有道理": "[[Fair point]]",
        "确实": "[[True that]]",
        "懂了": "[[Gotcha]]",
        "搞定了": "[[All set]]",
        "完蛋了": "We're [[screwed]]",
        "完了": "Oh no"
    ]

    /// Pre-MT slang normalizations for clauses that still go to free machine translation.
    private static let preMTReplacements: [(String, String)] = [
        ("放鸽子", "取消约会"),
        ("鸽了", "临时取消不去了"),
        ("emo了", "心情很低落"),
        ("摸鱼", "上班偷懒"),
        ("摆烂", "放弃不管了"),
        ("内卷", "过度竞争"),
        ("拉胯", "表现很差"),
        ("踩坑", "遇到麻烦问题"),
        ("避坑", "避免遇到坑"),
        ("兜底", "负责处理好"),
        ("拉齐", "达成一致"),
        ("对齐", "沟通一致")
    ]

    /// Post-MT cleanup fixes for common stiff literalisms returned by Google/Apple MT.
    private static let postMTReplacements: [(String, String)] = [
        ("is on the air", "is live"),
        ("on the air", "live"),
        ("started live broadcast", "went live"),
        ("live broadcast", "live stream"),
        ("it's real or fake", "for real?"),
        ("real or fake", "for real?"),
        ("I'll go,", "Whoa,"),
        ("I'm going,", "Whoa,")
    ]

    private struct ClausePiece {
        let text: String
        let trailingPunct: String
    }

    /// Translates multi-clause Chinese using curated slang hits + MT for remaining clauses,
    /// producing far more natural English than raw machine translation.
    public static func translateEnhanced(
        _ input: String,
        lexicon: LocalLexicon,
        mtTranslate: (String) async -> String?
    ) async -> String? {
        let pieces = splitClauses(input)
        guard !pieces.isEmpty else { return nil }

        // Fast path: if no sub-clause triggers curated slang/phrase stitching, send the whole sentence in ONE MT call
        // (3x faster, avoids rate limits, and preserves natural cross-clause grammar & capitalization).
        let needsClauseStitching = pieces.contains { piece in
            let core = piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if standaloneClauseMap[core] != nil { return true }
            if (core.hasSuffix("开播了") && core.count > 3) ||
               (core.hasSuffix("下播了") && core.count > 3) ||
               (core.hasSuffix("鸽了") && core.count > 2) {
                return true
            }
            if pieces.count > 1, lexicon.matchPhrase(core) != nil {
                lexicon.finishPhraseUtterance()
                return true
            }
            return false
        }

        if !needsClauseStitching {
            let prepped = applyPreMT(input)
            guard let rawMT = await mtTranslate(prepped) else { return nil }
            let polished = applyPostMT(rawMT).trimmingCharacters(in: .whitespacesAndNewlines)
            return polished.isEmpty ? nil : polished
        }

        // If single clause, handle special patterns or pass cleanly through MT + polish
        var translatedPieces: [String] = []
        var usedHighlight = false

        for piece in pieces {
            let core = piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if core.isEmpty { continue }

            let punct = mapPunctuation(piece.trailingPunct)
            var rendered: String?

            // 1. Standalone slang/interjection exact hit
            if let direct = standaloneClauseMap[core] {
                rendered = direct
            }
            // 2. Curated phrase bank hit for sub-clause (in multi-clause sentences)
            else if pieces.count > 1, let phrase = lexicon.matchPhrase(core) {
                rendered = phrase.englishVariant
                lexicon.finishPhraseUtterance()
            }
            // 3. Common streaming/banter suffix patterns like "康神开播了" -> "<Subject> is live!"
            else if core.hasSuffix("开播了") && core.count > 3 {
                let subjectZh = String(core.dropLast(3))
                let subjectEn = await mtTranslate(subjectZh) ?? subjectZh
                rendered = "\(cleanTrailingPunct(subjectEn)) is [[live]]"
            } else if core.hasSuffix("下播了") && core.count > 3 {
                let subjectZh = String(core.dropLast(3))
                let subjectEn = await mtTranslate(subjectZh) ?? subjectZh
                rendered = "\(cleanTrailingPunct(subjectEn)) ended the stream"
            } else if core.hasSuffix("鸽了") && core.count > 2 {
                let subjectZh = String(core.dropLast(2))
                let subjectEn = await mtTranslate(subjectZh) ?? subjectZh
                rendered = "\(cleanTrailingPunct(subjectEn)) [[bailed]]"
            }

            if var hit = rendered {
                // Keep at most ONE [[highlight]] across the whole stitched sentence
                if hit.contains("[[") {
                    if usedHighlight {
                        hit = hit.replacingOccurrences(of: "[[", with: "").replacingOccurrences(of: "]]", with: "")
                    } else {
                        usedHighlight = true
                    }
                }
                translatedPieces.append(attachPunctuation(hit, punct: punct))
                continue
            }

            // 4. Fallback to MT with slang pre-normalization & post-polish
            let prepped = applyPreMT(core)
            guard let rawMT = await mtTranslate(prepped) else {
                return nil
            }
            let polished = applyPostMT(rawMT)
            translatedPieces.append(attachPunctuation(polished, punct: punct))
        }

        let joined = translatedPieces
            .joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return joined.isEmpty ? nil : joined
    }

    private static func splitClauses(_ text: String) -> [ClausePiece] {
        let delimiters: Set<Character> = ["，", "。", "！", "？", "；", ",", ".", "!", "?", ";"]
        var result: [ClausePiece] = []
        var current = ""

        for ch in text {
            if delimiters.contains(ch) {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    result.append(ClausePiece(text: trimmed, trailingPunct: String(ch)))
                }
                current = ""
            } else {
                current.append(ch)
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            result.append(ClausePiece(text: tail, trailingPunct: ""))
        }
        return result
    }

    private static func mapPunctuation(_ zhPunct: String) -> String {
        switch zhPunct {
        case "，", ",": return ","
        case "。", ".": return "."
        case "！", "!": return "!"
        case "？", "?": return "?"
        case "；", ";": return ";"
        default: return ""
        }
    }

    private static func attachPunctuation(_ english: String, punct: String) -> String {
        let trimmed = english.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        // If our curated phrase already ends with ? or !, keep its stronger punctuation
        if let last = trimmed.last, "?!".contains(last) {
            return trimmed
        }
        if punct.isEmpty {
            return trimmed
        }
        let stripped = cleanTrailingPunct(trimmed)
        return stripped + punct
    }

    private static func cleanTrailingPunct(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = s.last, ".,;:!?。，；：！？".contains(last) {
            s.removeLast()
        }
        return s
    }

    private static func applyPreMT(_ text: String) -> String {
        var out = text
        for (src, dst) in preMTReplacements {
            if out.contains(src) {
                out = out.replacingOccurrences(of: src, with: dst)
            }
        }
        return out
    }

    private static func applyPostMT(_ text: String) -> String {
        var out = text
        for (src, dst) in postMTReplacements {
            out = out.replacingOccurrences(of: src, with: dst, options: .caseInsensitive)
        }
        return out
    }
}
