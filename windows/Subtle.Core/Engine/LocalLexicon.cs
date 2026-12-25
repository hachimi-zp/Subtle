using System.Text.Json;
using System.Text.Json.Serialization;
using Subtle.Core.Models;

namespace Subtle.Core.Engine;

public sealed record WordMatch(string Chinese, string Gloss);

public sealed record PhraseMatch(
    string Chinese,
    string EnglishVariant,
    SceneKind Scene,
    int VariantIndex,
    int TotalVariants
);

internal sealed class StopwordsFile
{
    [JsonPropertyName("words")]
    public List<string>? Words { get; set; }
}

internal sealed class PhrasesFile
{
    [JsonPropertyName("entries")]
    public List<Entry>? Entries { get; set; }

    internal sealed class Entry
    {
        [JsonPropertyName("zh")]
        public List<string>? Zh { get; set; }

        [JsonPropertyName("scene")]
        public string? Scene { get; set; }

        [JsonPropertyName("variants")]
        public List<string>? Variants { get; set; }
    }
}

public sealed class LocalLexicon
{
    private sealed record PhraseGroup(int Id, SceneKind Scene, IReadOnlyList<string> Variants);

    private static readonly char[] TrimPunctChars = " \t\r\n，。！？、；：,.!?;:~～…·\"'“”‘’".ToCharArray();
    private static readonly char[] ModalParticles = "了的吧啊呢吗呀哦啦嘛哈呗".ToCharArray();

    private Dictionary<string, string> _dictionary = new();
    private HashSet<string> _stopwords = new();
    private Dictionary<string, PhraseGroup> _phraseLookup = new();
    private readonly object _phraseLock = new();
    private readonly Dictionary<int, int> _rotationCursor = new();
    private int? _activePhraseGroupId;
    private int? _activeVariantIndex;

    public int DictionaryCount => _dictionary.Count;
    public int PhraseGroupCount { get; private set; }

    public void Load(string? dictionaryPath, string? phrasesPath, string? stopwordsPath)
    {
        var dict = new Dictionary<string, string>(85_000);
        if (!string.IsNullOrWhiteSpace(dictionaryPath) && File.Exists(dictionaryPath))
        {
            foreach (var line in File.ReadLines(dictionaryPath))
            {
                var tab = line.IndexOf('\t');
                if (tab <= 0 || tab >= line.Length - 1) continue;
                var key = line[..tab];
                var val = line[(tab + 1)..];
                if (!string.IsNullOrEmpty(key) && !string.IsNullOrEmpty(val))
                {
                    dict[key] = val;
                }
            }
        }
        _dictionary = dict;

        var stops = new HashSet<string>();
        if (!string.IsNullOrWhiteSpace(stopwordsPath) && File.Exists(stopwordsPath))
        {
            try
            {
                var parsed = JsonSerializer.Deserialize<StopwordsFile>(File.ReadAllText(stopwordsPath));
                if (parsed?.Words is not null)
                {
                    foreach (var w in parsed.Words) stops.Add(w);
                }
            }
            catch { }
        }
        _stopwords = stops;

        var pLookup = new Dictionary<string, PhraseGroup>();
        var gCount = 0;
        if (!string.IsNullOrWhiteSpace(phrasesPath) && File.Exists(phrasesPath))
        {
            try
            {
                var parsed = JsonSerializer.Deserialize<PhrasesFile>(File.ReadAllText(phrasesPath));
                if (parsed?.Entries is not null)
                {
                    for (var i = 0; i < parsed.Entries.Count; i++)
                    {
                        var entry = parsed.Entries[i];
                        if (entry.Variants is null || entry.Variants.Count == 0 || entry.Zh is null) continue;
                        var group = new PhraseGroup(i, SceneKindExtensions.Parse(entry.Scene), entry.Variants);
                        foreach (var trigger in entry.Zh)
                        {
                            var norm = NormalizeClause(trigger);
                            if (!string.IsNullOrEmpty(norm))
                            {
                                pLookup[norm] = group;
                            }
                        }
                        gCount++;
                    }
                }
            }
            catch { }
        }
        _phraseLookup = pLookup;
        PhraseGroupCount = gCount;
    }

    public static string NormalizeClause(string? text) => (text ?? "").Trim(TrimPunctChars);

    public PhraseMatch? MatchPhrase(string clause)
    {
        var normalized = NormalizeClause(clause);
        if (string.IsNullOrEmpty(normalized) || !_phraseLookup.TryGetValue(normalized, out var group))
        {
            return null;
        }

        var count = group.Variants.Count;
        int idx;
        lock (_phraseLock)
        {
            if (_activePhraseGroupId == group.Id && _activeVariantIndex.HasValue)
            {
                idx = _activeVariantIndex.Value;
            }
            else
            {
                idx = (_rotationCursor.TryGetValue(group.Id, out var c) ? c : 0) % count;
                _activePhraseGroupId = group.Id;
                _activeVariantIndex = idx;
            }
        }

        return new PhraseMatch(normalized, group.Variants[idx], group.Scene, idx, count);
    }

    public void FinishPhraseUtterance()
    {
        lock (_phraseLock)
        {
            if (_activePhraseGroupId.HasValue && _activeVariantIndex.HasValue)
            {
                _rotationCursor[_activePhraseGroupId.Value] = _activeVariantIndex.Value + 1;
            }
            _activePhraseGroupId = null;
            _activeVariantIndex = null;
        }
    }

    public WordMatch? MatchTrailingWord(string text, bool filterStopwords)
    {
        var trimmed = NormalizeClause(text);
        if (string.IsNullOrEmpty(trimmed)) return null;

        var direct = MatchExactSuffix(trimmed, filterStopwords);
        if (direct is not null) return direct;

        var stripped = trimmed.TrimEnd(ModalParticles);
        if (stripped != trimmed && !string.IsNullOrEmpty(stripped))
        {
            return MatchExactSuffix(stripped, filterStopwords);
        }
        return null;
    }

    private WordMatch? MatchExactSuffix(string text, bool filterStopwords)
    {
        var cjk = new List<char>(6);
        for (var i = text.Length - 1; i >= 0 && cjk.Count < 6; i--)
        {
            var ch = text[i];
            if (ch >= '\u4E00' && ch <= '\u9FFF')
            {
                cjk.Add(ch);
            }
            else
            {
                break;
            }
        }
        if (cjk.Count < 2) return null;
        cjk.Reverse();
        var tail = new string(cjk.ToArray());

        for (var len = Math.Min(6, tail.Length); len >= 2; len--)
        {
            var candidate = tail[^len..];
            if (filterStopwords && _stopwords.Contains(candidate))
            {
                if (_dictionary.ContainsKey(candidate)) return null;
                continue;
            }
            if (_dictionary.TryGetValue(candidate, out var gloss))
            {
                return new WordMatch(candidate, gloss);
            }
        }
        return null;
    }

    public string? ExtractSentenceKeywordsGloss(string text)
    {
        var clean = NormalizeClause(text);
        if (clean.Length < 2) return null;

        var results = new List<string>(3);
        var seen = new HashSet<string>();
        var idx = 0;

        while (idx < clean.Length && results.Count < 3)
        {
            var matched = false;
            var maxLen = Math.Min(6, clean.Length - idx);
            for (var len = maxLen; len >= 2; len--)
            {
                var word = clean.Substring(idx, len);
                if (_stopwords.Contains(word))
                {
                    if (_dictionary.ContainsKey(word))
                    {
                        idx += len;
                        matched = true;
                        break;
                    }
                    continue;
                }
                if (_dictionary.TryGetValue(word, out var gloss) && seen.Add(word))
                {
                    var first = gloss.Split(" · ")[0];
                    results.Add($"{word}: {first}");
                    idx += len;
                    matched = true;
                    break;
                }
            }
            if (!matched) idx++;
        }

        return results.Count == 0 ? null : string.Join("  ·  ", results);
    }
}
