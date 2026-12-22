using System.Net.Http.Headers;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Subtle.Core.Models;

namespace Subtle.Core.Engine;

public sealed record ContextTurn(string Chinese, string English);

public sealed record LLMConfig(string BaseUrl, string Model, string ApiKey);

internal sealed class PromptsFile
{
    [JsonPropertyName("systemBase")]
    public string? SystemBase { get; set; }

    [JsonPropertyName("sceneDirectives")]
    public Dictionary<string, string>? SceneDirectives { get; set; }
}

public sealed class LLMTranslator
{
    private readonly HttpClient _http;
    private readonly string _systemBase;
    private readonly Dictionary<SceneKind, string> _sceneDirectives;
    private readonly Dictionary<string, string> _cache = new();
    private readonly object _cacheLock = new();

    public LLMTranslator(string? promptsPath, HttpClient? httpClient = null)
    {
        _http = httpClient ?? new HttpClient { Timeout = TimeSpan.FromSeconds(20) };

        _systemBase =
            "You are a native English subtitle localizer for a Chinese speaker passively absorbing authentic, living English while typing. Translate ONLY the latest Chinese user message into ONE single, crisp, genuinely idiomatic English line that a native speaker would actually write in that exact context. Rules: 1) Output ONLY the English line for the latest message—no explanations, no quotes, no alternatives. 2) If prior conversation turns are provided, use them strictly for pronoun, subject, and tone continuity—never re-translate earlier turns. 3) Localize Chinese slang, internet banter, interjections, and livestream phrasing naturally instead of literally. 4) Wrap at most ONE standout idiomatic phrase or word (1-5 words) in double square brackets like [[get back to you]].";

        _sceneDirectives = new Dictionary<SceneKind, string>
        {
            [SceneKind.Casual] = "Context: Casual chat or texting friends. Use vivid, relaxed spoken everyday English.",
            [SceneKind.Work] = "Context: Workplace chat, email, or doc. Use natural, crisp modern workplace English.",
            [SceneKind.Tech] = "Context: Software engineering or coding. Use authentic developer English.",
            [SceneKind.General] = "Context: Everyday natural communication. Keep it crisp and idiomatic."
        };

        if (!string.IsNullOrWhiteSpace(promptsPath) && File.Exists(promptsPath))
        {
            try
            {
                var parsed = JsonSerializer.Deserialize<PromptsFile>(File.ReadAllText(promptsPath));
                if (!string.IsNullOrWhiteSpace(parsed?.SystemBase))
                {
                    _systemBase = parsed.SystemBase;
                }
                if (parsed?.SceneDirectives is not null)
                {
                    foreach (var (k, v) in parsed.SceneDirectives)
                    {
                        _sceneDirectives[SceneKindExtensions.Parse(k)] = v;
                    }
                }
            }
            catch { }
        }
    }

    public static List<Dictionary<string, string>> BuildMessages(
        string systemPrompt,
        string text,
        IReadOnlyList<ContextTurn>? contextTurns)
    {
        var messages = new List<Dictionary<string, string>>
        {
            new() { ["role"] = "system", ["content"] = systemPrompt }
        };
        if (contextTurns is { Count: > 0 })
        {
            var start = Math.Max(0, contextTurns.Count - 2);
            for (var i = start; i < contextTurns.Count; i++)
            {
                messages.Add(new() { ["role"] = "user", ["content"] = contextTurns[i].Chinese });
                messages.Add(new() { ["role"] = "assistant", ["content"] = contextTurns[i].English });
            }
        }
        messages.Add(new() { ["role"] = "user", ["content"] = text });
        return messages;
    }

    private static string MakeCacheKey(string text, SceneKind scene, IReadOnlyList<ContextTurn>? contextTurns)
    {
        var ctxSig = contextTurns is { Count: > 0 }
            ? string.Join("|", contextTurns.TakeLast(2).Select(t => t.Chinese))
            : "";
        return $"{scene.ToApiKey()}::{ctxSig}::{text}";
    }

    private string BuildEndpointUrl(string baseUrl)
    {
        var trimmed = (baseUrl ?? "").Trim().TrimEnd('/');
        if (!trimmed.EndsWith("/chat/completions", StringComparison.OrdinalIgnoreCase))
        {
            trimmed += "/chat/completions";
        }
        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri) ||
            (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps))
        {
            throw new InvalidOperationException("接口地址格式不正确");
        }
        return uri.ToString();
    }

    private string BuildSystemPrompt(SceneKind scene)
    {
        var directive = _sceneDirectives.TryGetValue(scene, out var d) ? d : _sceneDirectives[SceneKind.General];
        return $"{_systemBase}\n{directive}";
    }

    public async IAsyncEnumerable<string> StreamTranslateAsync(
        string text,
        SceneKind scene,
        LLMConfig config,
        IReadOnlyList<ContextTurn>? contextTurns = null,
        [EnumeratorCancellation] CancellationToken ct = default)
    {
        var cacheKey = MakeCacheKey(text, scene, contextTurns);
        string? cached = null;
        lock (_cacheLock)
        {
            _cache.TryGetValue(cacheKey, out cached);
        }
        if (!string.IsNullOrEmpty(cached))
        {
            yield return cached;
            yield break;
        }

        var endpoint = BuildEndpointUrl(config.BaseUrl);
        var messages = BuildMessages(BuildSystemPrompt(scene), text, contextTurns);
        var payload = new
        {
            model = config.Model.Trim(),
            temperature = 0.35,
            max_tokens = 220,
            stream = true,
            messages
        };

        using var req = new HttpRequestMessage(HttpMethod.Post, endpoint)
        {
            Content = new StringContent(JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json")
        };
        if (!string.IsNullOrWhiteSpace(config.ApiKey))
        {
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", config.ApiKey.Trim());
        }

        using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct);
        if (!resp.IsSuccessStatusCode)
        {
            var errBody = await resp.Content.ReadAsStringAsync(ct);
            if (errBody.Length > 200) errBody = errBody[..200];
            throw new InvalidOperationException($"接口返回错误 ({(int)resp.StatusCode})：{errBody}");
        }

        await using var stream = await resp.Content.ReadAsStreamAsync(ct);
        using var reader = new StreamReader(stream, Encoding.UTF8);
        var acc = new StringBuilder();

        while (!ct.IsCancellationRequested)
        {
            var rawLine = await reader.ReadLineAsync(ct);
            if (rawLine is null) break;
            var line = rawLine.Trim();
            if (!line.StartsWith("data:", StringComparison.Ordinal)) continue;
            var dataStr = line[5..].Trim();
            if (dataStr == "[DONE]") break;

            string? piece = null;
            try
            {
                using var doc = JsonDocument.Parse(dataStr);
                if (doc.RootElement.TryGetProperty("choices", out var choices) &&
                    choices.ValueKind == JsonValueKind.Array && choices.GetArrayLength() > 0 &&
                    choices[0].TryGetProperty("delta", out var delta) &&
                    delta.TryGetProperty("content", out var contentEl) &&
                    contentEl.ValueKind == JsonValueKind.String)
                {
                    piece = contentEl.GetString();
                }
            }
            catch { }

            if (!string.IsNullOrEmpty(piece))
            {
                acc.Append(piece);
                var firstLine = acc.ToString().Split('\n')[0].Trim();
                if (!string.IsNullOrEmpty(firstLine))
                {
                    yield return firstLine;
                }
            }
        }

        var finalText = acc.ToString().Split('\n')[0].Trim();
        if (!string.IsNullOrEmpty(finalText))
        {
            lock (_cacheLock)
            {
                if (_cache.Count > 250) _cache.Clear();
                _cache[cacheKey] = finalText;
            }
        }
    }

    public async Task<string> TestConnectionAsync(LLMConfig config, CancellationToken ct = default)
    {
        var latest = "";
        await foreach (var partial in StreamTranslateAsync("康神开播了，真的假的？我去，真开播了！", SceneKind.Casual, config, null, ct))
        {
            latest = partial;
        }
        if (string.IsNullOrWhiteSpace(latest))
        {
            throw new InvalidOperationException("模型没有返回有效译文");
        }
        return latest;
    }
}
