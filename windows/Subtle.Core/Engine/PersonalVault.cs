using System.Text.Json;
using System.Text.Json.Serialization;
using Subtle.Core.Models;

namespace Subtle.Core.Engine;

public sealed class SavedExpression
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public string Chinese { get; set; } = "";
    public string English { get; set; } = "";
    public SceneKind Scene { get; set; } = SceneKind.General;
    public long SavedAtMs { get; set; } = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
    public int SeenCount { get; set; }
    public long LastSeenAtMs { get; set; }

    [JsonIgnore]
    public string PlainEnglish => string.Concat(SubtitlePayload.ParseHighlightedText(English).Select(s => s.Text));
}

public sealed record VaultMatch(SavedExpression Expression, bool IsFuzzySimilar);

/// <summary>
/// Local personal expression vault supporting one-key save, natural reappearance,
/// smart variant rotation, and opt-in calm weekly review.
/// </summary>
public sealed class PersonalVault
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        Converters = { new JsonStringEnumConverter() }
    };

    private readonly string? _storagePath;
    private readonly object _lock = new();
    private readonly List<SavedExpression> _items = new();
    private string _activeMatchClause = "";
    private string? _activeMatchId;

    public event Action? VaultChanged;

    public PersonalVault(string? storagePath = null)
    {
        _storagePath = storagePath ?? DefaultStoragePath();
        Load();
    }

    public static string DefaultStoragePath()
    {
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        return Path.Combine(appData, "Subtle", "personal_vault.json");
    }

    public IReadOnlyList<SavedExpression> Items
    {
        get
        {
            lock (_lock)
            {
                return _items.ToList();
            }
        }
    }

    public void Load()
    {
        if (string.IsNullOrWhiteSpace(_storagePath) || !File.Exists(_storagePath)) return;
        try
        {
            var json = File.ReadAllText(_storagePath);
            var decoded = JsonSerializer.Deserialize<List<SavedExpression>>(json, JsonOptions);
            if (decoded is not null)
            {
                lock (_lock)
                {
                    _items.Clear();
                    _items.AddRange(decoded);
                }
            }
        }
        catch { }
    }

    private void SaveUnsafe()
    {
        if (string.IsNullOrWhiteSpace(_storagePath)) return;
        try
        {
            var dir = Path.GetDirectoryName(_storagePath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            var json = JsonSerializer.Serialize(_items, JsonOptions);
            File.WriteAllText(_storagePath, json);
        }
        catch { }
    }

    public bool SaveExpression(string chinese, string englishRaw, SceneKind scene)
    {
        var normZh = LocalLexicon.NormalizeClause(chinese);
        var cleanEn = (englishRaw ?? "").Trim();
        if (string.IsNullOrEmpty(normZh) || string.IsNullOrEmpty(cleanEn) || cleanEn == "Translating…" ||
            PrivacyShield.IsSensitiveText(normZh))
        {
            return false;
        }

        var plainEn = string.Concat(SubtitlePayload.ParseHighlightedText(cleanEn).Select(s => s.Text)).ToLowerInvariant();
        bool added;
        lock (_lock)
        {
            var existingIdx = _items.FindIndex(i =>
                LocalLexicon.NormalizeClause(i.Chinese) == normZh &&
                i.PlainEnglish.ToLowerInvariant() == plainEn);

            if (existingIdx >= 0)
            {
                var existing = _items[existingIdx];
                _items.RemoveAt(existingIdx);
                existing.LastSeenAtMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                _items.Insert(0, existing);
                added = false;
            }
            else
            {
                _items.Insert(0, new SavedExpression
                {
                    Chinese = normZh,
                    English = cleanEn,
                    Scene = scene,
                    SavedAtMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()
                });
                if (_items.Count > 500)
                {
                    _items.RemoveRange(500, _items.Count - 500);
                }
                added = true;
            }
            SaveUnsafe();
        }
        VaultChanged?.Invoke();
        return added;
    }

    public void Remove(string id)
    {
        lock (_lock)
        {
            _items.RemoveAll(i => i.Id == id);
            SaveUnsafe();
        }
        VaultChanged?.Invoke();
    }

    public void ClearAll()
    {
        lock (_lock)
        {
            _items.Clear();
            _activeMatchClause = "";
            _activeMatchId = null;
            SaveUnsafe();
        }
        VaultChanged?.Invoke();
    }

    public VaultMatch? MatchForNaturalRecall(string rawClause)
    {
        var norm = LocalLexicon.NormalizeClause(rawClause);
        if (string.IsNullOrEmpty(norm)) return null;

        lock (_lock)
        {
            if (_items.Count == 0) return null;

            if (norm == _activeMatchClause && _activeMatchId is not null)
            {
                var found = _items.FirstOrDefault(i => i.Id == _activeMatchId);
                if (found is not null)
                {
                    return new VaultMatch(found, LocalLexicon.NormalizeClause(found.Chinese) != norm);
                }
            }

            var exactMatches = _items.Where(i => LocalLexicon.NormalizeClause(i.Chinese) == norm).ToList();
            if (exactMatches.Count > 0)
            {
                var best = exactMatches
                    .OrderBy(i => i.SeenCount)
                    .ThenBy(i => i.LastSeenAtMs)
                    .First();
                _activeMatchClause = norm;
                _activeMatchId = best.Id;
                return new VaultMatch(best, false);
            }

            var inputCjk = ExtractCjk(norm);
            if (inputCjk.Count < 4) return null;

            SavedExpression? bestItem = null;
            double bestScore = 0.0;

            foreach (var item in _items)
            {
                var itemNorm = LocalLexicon.NormalizeClause(item.Chinese);
                var itemCjk = ExtractCjk(itemNorm);
                if (itemCjk.Count < 3) continue;

                if (itemNorm.Length >= 4 && norm.Contains(itemNorm, StringComparison.Ordinal))
                {
                    var coverage = (double)itemCjk.Count / inputCjk.Count;
                    var score = Math.Max(0.75, coverage);
                    if (score > bestScore)
                    {
                        bestScore = score;
                        bestItem = item;
                    }
                    continue;
                }

                var sim = DiceSimilarity(inputCjk, itemCjk);
                if (sim >= 0.72 && sim > bestScore)
                {
                    bestScore = sim;
                    bestItem = item;
                }
            }

            if (bestItem is not null)
            {
                _activeMatchClause = norm;
                _activeMatchId = bestItem.Id;
                return new VaultMatch(bestItem, true);
            }
            return null;
        }
    }

    public void MarkRecalled(string id)
    {
        lock (_lock)
        {
            var found = _items.FirstOrDefault(i => i.Id == id);
            if (found is null) return;
            found.SeenCount += 1;
            found.LastSeenAtMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            SaveUnsafe();
        }
        VaultChanged?.Invoke();
    }

    public void FinishUtterance()
    {
        lock (_lock)
        {
            _activeMatchClause = "";
            _activeMatchId = null;
        }
    }

    public IReadOnlyList<SavedExpression> WeeklyReviewItems(int limit = 7)
    {
        lock (_lock)
        {
            if (_items.Count == 0) return Array.Empty<SavedExpression>();
            const long sevenDaysMs = 7L * 24 * 3600 * 1000;
            var nowMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            var recent = _items.Where(i => (nowMs - i.SavedAtMs) <= sevenDaysMs).ToList();
            var pool = recent.Count > 0 ? recent : _items;
            return pool
                .OrderBy(i => i.SeenCount)
                .ThenByDescending(i => i.SavedAtMs)
                .Take(limit)
                .ToList();
        }
    }

    private static List<char> ExtractCjk(string text)
    {
        var list = new List<char>(text.Length);
        foreach (var ch in text)
        {
            if (ch >= '\u4E00' && ch <= '\u9FFF') list.Add(ch);
        }
        return list;
    }

    private static double DiceSimilarity(List<char> a, List<char> b)
    {
        if (a.Count == 0 || b.Count == 0) return 0;
        var freq = new Dictionary<char, int>();
        foreach (var ch in a)
        {
            freq[ch] = freq.TryGetValue(ch, out var c) ? c + 1 : 1;
        }
        var overlap = 0;
        foreach (var ch in b)
        {
            if (freq.TryGetValue(ch, out var rem) && rem > 0)
            {
                overlap++;
                freq[ch] = rem - 1;
            }
        }
        return (2.0 * overlap) / (a.Count + b.Count);
    }
}
