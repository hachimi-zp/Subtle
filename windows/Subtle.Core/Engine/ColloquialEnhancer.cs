using System.Text.RegularExpressions;

namespace Subtle.Core.Engine;

public static class ColloquialEnhancer
{
    private static readonly Dictionary<string, string> StandaloneClauseMap = new()
    {
        ["我去"] = "Whoa",
        ["我靠"] = "Whoa",
        ["卧槽"] = "Whoa",
        ["我天"] = "Oh man",
        ["天哪"] = "Oh my gosh",
        ["天呐"] = "Oh my gosh",
        ["哇塞"] = "Whoa",
        ["真的假的"] = "[[For real]]?",
        ["真的吗"] = "[[For real]]?",
        ["不是吧"] = "[[No way]]?",
        ["不会吧"] = "[[No way]]?",
        ["真开播了"] = "he actually [[went live]]!",
        ["真开了"] = "he actually [[went live]]!",
        ["真的开播了"] = "he actually [[went live]]!",
        ["还真开了"] = "he actually [[went live]]!",
        ["开播了"] = "is [[live]]!",
        ["下播了"] = "just ended the stream",
        ["笑死"] = "[[I'm dying]]",
        ["笑死我了"] = "[[I'm dying]]",
        ["笑死了"] = "[[I'm dying]]",
        ["好家伙"] = "Good grief",
        ["有一说一"] = "[[To be fair]]",
        ["说实话"] = "[[Honestly]]",
        ["老实说"] = "[[Honestly]]",
        ["讲真"] = "[[For real]]",
        ["绝了"] = "[[Unbelievable]]!",
        ["离谱"] = "That's [[wild]]",
        ["太离谱了"] = "That's [[ridiculous]]",
        ["牛逼"] = "[[Insane]]!",
        ["太强了"] = "That's [[next level]]!",
        ["稳了"] = "It's [[in the bag]]!",
        ["麻了"] = "I'm [[so over it]]",
        ["人麻了"] = "I'm [[so over it]]",
        ["破防了"] = "That [[hit a nerve]]",
        ["上头了"] = "I'm [[totally hooked]]",
        ["真香"] = "Okay, it's [[actually awesome]]",
        ["算了"] = "[[Never mind]]",
        ["算了吧"] = "[[Forget it]]",
        ["行吧"] = "[[Fair enough]]",
        ["没毛病"] = "[[Makes total sense]]",
        ["有道理"] = "[[Fair point]]",
        ["确实"] = "[[True that]]",
        ["懂了"] = "[[Gotcha]]",
        ["搞定了"] = "[[All set]]",
        ["完蛋了"] = "We're [[screwed]]",
        ["完了"] = "Oh no"
    };

    private static readonly (string Src, string Dst)[] PreMtReplacements =
    [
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
    ];

    private static readonly (string Src, string Dst)[] PostMtReplacements =
    [
        ("is on the air", "is live"),
        ("on the air", "live"),
        ("started live broadcast", "went live"),
        ("live broadcast", "live stream"),
        ("it's real or fake", "for real?"),
        ("real or fake", "for real?"),
        ("I'll go,", "Whoa,"),
        ("I'm going,", "Whoa,")
    ];

    private sealed record ClausePiece(string Text, string TrailingPunct);

    public static async Task<string?> TranslateEnhancedAsync(
        string input,
        LocalLexicon lexicon,
        Func<string, Task<string?>> mtTranslate)
    {
        var pieces = SplitClauses(input);
        if (pieces.Count == 0) return null;

        // Fast path: if no sub-clause triggers curated slang/phrase stitching, translate the whole sentence in ONE call
        var needsClauseStitching = false;
        foreach (var piece in pieces)
        {
            var core = piece.Text.Trim();
            if (StandaloneClauseMap.ContainsKey(core) ||
                (core.EndsWith("开播了", StringComparison.Ordinal) && core.Length > 3) ||
                (core.EndsWith("下播了", StringComparison.Ordinal) && core.Length > 3) ||
                (core.EndsWith("鸽了", StringComparison.Ordinal) && core.Length > 2))
            {
                needsClauseStitching = true;
                break;
            }
            if (pieces.Count > 1 && lexicon.MatchPhrase(core) is not null)
            {
                lexicon.FinishPhraseUtterance();
                needsClauseStitching = true;
                break;
            }
        }

        if (!needsClauseStitching)
        {
            var prepped = ApplyPreMt(input);
            var rawMt = await mtTranslate(prepped);
            if (rawMt is null) return null;
            var polished = ApplyPostMt(rawMt).Trim();
            return string.IsNullOrEmpty(polished) ? null : polished;
        }

        var translatedPieces = new List<string>(pieces.Count);
        var usedHighlight = false;

        foreach (var piece in pieces)
        {
            var core = piece.Text.Trim();
            if (string.IsNullOrEmpty(core)) continue;

            var punct = MapPunctuation(piece.TrailingPunct);
            string? rendered = null;

            if (StandaloneClauseMap.TryGetValue(core, out var direct))
            {
                rendered = direct;
            }
            else if (pieces.Count > 1 && lexicon.MatchPhrase(core) is { } phrase)
            {
                rendered = phrase.EnglishVariant;
                lexicon.FinishPhraseUtterance();
            }
            else if (core.EndsWith("开播了", StringComparison.Ordinal) && core.Length > 3)
            {
                var subjectZh = core[..^3];
                var subjectEn = await mtTranslate(subjectZh) ?? subjectZh;
                rendered = $"{CleanTrailingPunct(subjectEn)} is [[live]]";
            }
            else if (core.EndsWith("下播了", StringComparison.Ordinal) && core.Length > 3)
            {
                var subjectZh = core[..^3];
                var subjectEn = await mtTranslate(subjectZh) ?? subjectZh;
                rendered = $"{CleanTrailingPunct(subjectEn)} ended the stream";
            }
            else if (core.EndsWith("鸽了", StringComparison.Ordinal) && core.Length > 2)
            {
                var subjectZh = core[..^2];
                var subjectEn = await mtTranslate(subjectZh) ?? subjectZh;
                rendered = $"{CleanTrailingPunct(subjectEn)} [[bailed]]";
            }

            if (rendered is not null)
            {
                if (rendered.Contains("[[", StringComparison.Ordinal))
                {
                    if (usedHighlight)
                    {
                        rendered = rendered.Replace("[[", "", StringComparison.Ordinal).Replace("]]", "", StringComparison.Ordinal);
                    }
                    else
                    {
                        usedHighlight = true;
                    }
                }
                translatedPieces.Add(AttachPunctuation(rendered, punct));
                continue;
            }

            var prepped = ApplyPreMt(core);
            var rawMt = await mtTranslate(prepped);
            if (rawMt is null) return null;
            var polished = ApplyPostMt(rawMt);
            translatedPieces.Add(AttachPunctuation(polished, punct));
        }

        var joined = string.Join(" ", translatedPieces).Replace("  ", " ", StringComparison.Ordinal).Trim();
        return string.IsNullOrEmpty(joined) ? null : joined;
    }

    private static List<ClausePiece> SplitClauses(string text)
    {
        const string delimiters = "，。！？；,.!?;";
        var result = new List<ClausePiece>();
        var current = new System.Text.StringBuilder();

        foreach (var ch in text)
        {
            if (delimiters.Contains(ch))
            {
                var trimmed = current.ToString().Trim();
                if (!string.IsNullOrEmpty(trimmed))
                {
                    result.Add(new ClausePiece(trimmed, ch.ToString()));
                }
                current.Clear();
            }
            else
            {
                current.Append(ch);
            }
        }

        var tail = current.ToString().Trim();
        if (!string.IsNullOrEmpty(tail))
        {
            result.Add(new ClausePiece(tail, ""));
        }
        return result;
    }

    private static string MapPunctuation(string zhPunct) => zhPunct switch
    {
        "，" or "," => ",",
        "。" or "." => ".",
        "！" or "!" => "!",
        "？" or "?" => "?",
        "；" or ";" => ";",
        _ => ""
    };

    private static string AttachPunctuation(string english, string punct)
    {
        var trimmed = english.Trim();
        if (string.IsNullOrEmpty(trimmed)) return "";
        if (trimmed[^1] is '?' or '!') return trimmed;
        if (string.IsNullOrEmpty(punct)) return trimmed;
        return CleanTrailingPunct(trimmed) + punct;
    }

    private static string CleanTrailingPunct(string text)
    {
        return text.Trim().TrimEnd('.', ',', ';', ':', '!', '?', '。', '，', '；', '：', '！', '？');
    }

    private static string ApplyPreMt(string text)
    {
        var outStr = text;
        foreach (var (src, dst) in PreMtReplacements)
        {
            if (outStr.Contains(src, StringComparison.Ordinal))
            {
                outStr = outStr.Replace(src, dst, StringComparison.Ordinal);
            }
        }
        return outStr;
    }

    private static string ApplyPostMt(string text)
    {
        var outStr = text;
        foreach (var (src, dst) in PostMtReplacements)
        {
            outStr = Regex.Replace(outStr, Regex.Escape(src), dst, RegexOptions.IgnoreCase);
        }
        return outStr;
    }
}
