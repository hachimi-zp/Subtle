namespace Subtle.Core.Models;

public enum DisplayTier
{
    Saved,
    Word,
    Phrase,
    OnlineSentence,
    IdiomaticSentence
}

public static class DisplayTierExtensions
{
    public static string BadgeText(this DisplayTier tier) => tier switch
    {
        DisplayTier.Saved => "★ 复现",
        DisplayTier.Word => "词",
        DisplayTier.Phrase => "地道",
        DisplayTier.OnlineSentence => "整句",
        DisplayTier.IdiomaticSentence => "AI",
        _ => ""
    };
}

public sealed record TextSegment(string Text, bool IsHighlighted);

public sealed record SubtitlePayload(
    string SourceChinese,
    string EnglishRaw,
    IReadOnlyList<TextSegment> Segments,
    DisplayTier Tier,
    SceneKind Scene,
    bool IsAfterglow = false,
    bool IsStreaming = false
)
{
    public static SubtitlePayload Create(
        string sourceChinese,
        string englishRaw,
        DisplayTier tier,
        SceneKind scene,
        bool isAfterglow = false,
        bool isStreaming = false)
    {
        return new SubtitlePayload(
            sourceChinese,
            englishRaw,
            ParseHighlightedText(englishRaw),
            tier,
            scene,
            isAfterglow,
            isStreaming
        );
    }

    public static IReadOnlyList<TextSegment> ParseHighlightedText(string raw)
    {
        var cleaned = (raw ?? "").Trim();
        if (cleaned.Length >= 2 &&
            ((cleaned.StartsWith('"') && cleaned.EndsWith('"')) ||
             (cleaned.StartsWith('“') && cleaned.EndsWith('”'))))
        {
            cleaned = cleaned[1..^1].Trim();
        }

        // Convert markdown **bold** to [[...]] fallback
        if (!cleaned.Contains("[[", StringComparison.Ordinal) && cleaned.Contains("**", StringComparison.Ordinal))
        {
            var sb = new System.Text.StringBuilder(cleaned.Length);
            var inside = false;
            var i = 0;
            while (i < cleaned.Length)
            {
                if (i + 1 < cleaned.Length && cleaned[i] == '*' && cleaned[i + 1] == '*')
                {
                    sb.Append(inside ? "]]" : "[[");
                    inside = !inside;
                    i += 2;
                }
                else
                {
                    sb.Append(cleaned[i]);
                    i++;
                }
            }
            cleaned = sb.ToString();
        }

        var segments = new List<TextSegment>();
        var cursor = 0;
        while (cursor < cleaned.Length)
        {
            var openIdx = cleaned.IndexOf("[[", cursor, StringComparison.Ordinal);
            if (openIdx >= 0)
            {
                if (openIdx > cursor)
                {
                    segments.Add(new TextSegment(cleaned[cursor..openIdx], false));
                }
                var contentStart = openIdx + 2;
                var closeIdx = cleaned.IndexOf("]]", contentStart, StringComparison.Ordinal);
                if (closeIdx >= 0)
                {
                    var inner = cleaned[contentStart..closeIdx];
                    if (!string.IsNullOrEmpty(inner))
                    {
                        segments.Add(new TextSegment(inner, true));
                    }
                    cursor = closeIdx + 2;
                }
                else
                {
                    var partial = cleaned[contentStart..].Replace("]", "", StringComparison.Ordinal);
                    if (!string.IsNullOrEmpty(partial))
                    {
                        segments.Add(new TextSegment(partial, true));
                    }
                    break;
                }
            }
            else
            {
                var tail = cleaned[cursor..].Replace("]]", "", StringComparison.Ordinal);
                if (!string.IsNullOrEmpty(tail))
                {
                    segments.Add(new TextSegment(tail, false));
                }
                break;
            }
        }

        return segments;
    }
}
