using System.Net;
using System.Text.Json;

namespace Subtle.Core.Engine;

public sealed class FreeOnlineTranslator
{
    private readonly HttpClient _http;
    private readonly Dictionary<string, string> _cache = new();
    private readonly object _lock = new();
    private DateTimeOffset _googleGtxCooldownUntil = DateTimeOffset.MinValue;
    private DateTimeOffset _googleClients5CooldownUntil = DateTimeOffset.MinValue;

    public FreeOnlineTranslator(HttpClient? httpClient = null)
    {
        _http = httpClient ?? new HttpClient { Timeout = TimeSpan.FromSeconds(8) };
        if (_http.DefaultRequestHeaders.UserAgent.Count == 0)
        {
            _http.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64)");
        }
    }

    public async Task<string?> TranslateAsync(string text, CancellationToken ct = default)
    {
        var trimmed = (text ?? "").Trim();
        if (string.IsNullOrEmpty(trimmed)) return null;

        lock (_lock)
        {
            if (_cache.TryGetValue(trimmed, out var cached)) return cached;
        }

        if (!IsCoolingDown(ref _googleGtxCooldownUntil))
        {
            var g = await TranslateViaGoogleGtxPostAsync(trimmed, ct);
            if (IsValidTranslation(g))
            {
                SaveCache(trimmed, g!);
                return g;
            }
        }

        if (!IsCoolingDown(ref _googleClients5CooldownUntil))
        {
            var c5 = await TranslateViaGoogleClients5Async(trimmed, ct);
            if (IsValidTranslation(c5))
            {
                SaveCache(trimmed, c5!);
                return c5;
            }
        }

        var mm = await TranslateViaChunkedMyMemoryAsync(trimmed, ct);
        if (IsValidTranslation(mm))
        {
            SaveCache(trimmed, mm!);
            return mm;
        }

        return null;
    }

    private async Task<string?> TranslateViaGoogleGtxPostAsync(string text, CancellationToken ct)
    {
        try
        {
            using var content = new FormUrlEncodedContent([new KeyValuePair<string, string>("q", text)]);
            using var resp = await _http.PostAsync(
                "https://translate.googleapis.com/translate_a/single?client=gtx&sl=zh-CN&tl=en&dt=t",
                content,
                ct);

            if (resp.StatusCode is HttpStatusCode.TooManyRequests or HttpStatusCode.Forbidden)
            {
                SetCooldown(ref _googleGtxCooldownUntil, 60);
                return null;
            }
            if (!resp.IsSuccessStatusCode) return null;

            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct));
            if (doc.RootElement.ValueKind != JsonValueKind.Array || doc.RootElement.GetArrayLength() == 0)
                return null;

            var sentences = doc.RootElement[0];
            if (sentences.ValueKind != JsonValueKind.Array) return null;

            var parts = new List<string>();
            foreach (var item in sentences.EnumerateArray())
            {
                if (item.ValueKind == JsonValueKind.Array && item.GetArrayLength() > 0 &&
                    item[0].ValueKind == JsonValueKind.String)
                {
                    var s = item[0].GetString();
                    if (!string.IsNullOrEmpty(s)) parts.Add(s);
                }
            }
            var joined = string.Concat(parts).Trim();
            return string.IsNullOrEmpty(joined) ? null : joined;
        }
        catch
        {
            return null;
        }
    }

    private async Task<string?> TranslateViaGoogleClients5Async(string text, CancellationToken ct)
    {
        try
        {
            using var content = new FormUrlEncodedContent([new KeyValuePair<string, string>("q", text)]);
            using var resp = await _http.PostAsync(
                "https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=zh-CN&tl=en",
                content,
                ct);

            if (resp.StatusCode is HttpStatusCode.TooManyRequests or HttpStatusCode.Forbidden)
            {
                SetCooldown(ref _googleClients5CooldownUntil, 60);
                return null;
            }
            if (!resp.IsSuccessStatusCode) return null;

            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct));
            if (doc.RootElement.ValueKind == JsonValueKind.Array && doc.RootElement.GetArrayLength() > 0)
            {
                var first = doc.RootElement[0];
                if (first.ValueKind == JsonValueKind.String)
                {
                    return first.GetString()?.Trim();
                }
                if (first.ValueKind == JsonValueKind.Array && first.GetArrayLength() > 0 &&
                    first[0].ValueKind == JsonValueKind.String)
                {
                    return first[0].GetString()?.Trim();
                }
            }
            return null;
        }
        catch
        {
            return null;
        }
    }

    private async Task<string?> TranslateViaChunkedMyMemoryAsync(string text, CancellationToken ct)
    {
        var chunks = SplitIntoChunks(text, 110);
        var outputs = new List<string>(chunks.Count);
        foreach (var chunk in chunks)
        {
            var part = await TranslateSingleMyMemoryAsync(chunk, ct);
            if (part is null) return null;
            outputs.Add(part);
        }
        var joined = string.Join(" ", outputs).Trim();
        return string.IsNullOrEmpty(joined) ? null : joined;
    }

    private async Task<string?> TranslateSingleMyMemoryAsync(string text, CancellationToken ct)
    {
        try
        {
            var url = $"https://api.mymemory.translated.net/get?q={Uri.EscapeDataString(text)}&langpair=zh-CN%7Cen";
            using var resp = await _http.GetAsync(url, ct);
            if (!resp.IsSuccessStatusCode) return null;

            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync(ct));
            if (doc.RootElement.TryGetProperty("responseData", out var rd) &&
                rd.TryGetProperty("translatedText", out var tt) &&
                tt.ValueKind == JsonValueKind.String)
            {
                var cleaned = tt.GetString()?.Trim();
                return IsValidTranslation(cleaned) ? cleaned : null;
            }
            return null;
        }
        catch
        {
            return null;
        }
    }

    public static List<string> SplitIntoChunks(string text, int maxChars)
    {
        if (text.Length <= maxChars) return [text];
        const string delimiters = "。！？；，.!?;,\n";
        var chunks = new List<string>();
        var current = new System.Text.StringBuilder();

        foreach (var ch in text)
        {
            current.Append(ch);
            if (current.Length >= maxChars)
            {
                var str = current.ToString();
                var splitIdx = -1;
                for (var i = str.Length - 1; i > maxChars / 3; i--)
                {
                    if (delimiters.Contains(str[i]))
                    {
                        splitIdx = i;
                        break;
                    }
                }
                if (splitIdx >= 0)
                {
                    chunks.Add(str[..(splitIdx + 1)].Trim());
                    current.Clear();
                    current.Append(str[(splitIdx + 1)..].TrimStart());
                }
                else
                {
                    chunks.Add(str.Trim());
                    current.Clear();
                }
            }
        }
        var rem = current.ToString().Trim();
        if (!string.IsNullOrEmpty(rem)) chunks.Add(rem);
        return chunks;
    }

    private static bool IsValidTranslation(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return false;
        var upper = text.ToUpperInvariant();
        return !upper.Contains("QUERY LENGTH LIMIT", StringComparison.Ordinal) &&
               !upper.Contains("MYMEMORY WARNING", StringComparison.Ordinal);
    }

    private bool IsCoolingDown(ref DateTimeOffset until)
    {
        lock (_lock) return DateTimeOffset.UtcNow < until;
    }

    private void SetCooldown(ref DateTimeOffset until, int seconds)
    {
        lock (_lock) until = DateTimeOffset.UtcNow.AddSeconds(seconds);
    }

    private void SaveCache(string key, string value)
    {
        lock (_lock)
        {
            if (_cache.Count > 300) _cache.Clear();
            _cache[key] = value;
        }
    }
}
