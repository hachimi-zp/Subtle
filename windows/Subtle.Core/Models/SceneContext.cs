using System.Text.Json;
using System.Text.Json.Serialization;

namespace Subtle.Core.Models;

public enum SceneKind
{
    Casual,
    Work,
    Tech,
    General
}

public static class SceneKindExtensions
{
    public static string ToApiKey(this SceneKind kind) => kind switch
    {
        SceneKind.Casual => "casual",
        SceneKind.Work => "work",
        SceneKind.Tech => "tech",
        _ => "general"
    };

    public static string ToChineseLabel(this SceneKind kind) => kind switch
    {
        SceneKind.Casual => "口语",
        SceneKind.Work => "职场",
        SceneKind.Tech => "技术",
        _ => "日常"
    };

    public static SceneKind Parse(string? raw) => (raw ?? "").Trim().ToLowerInvariant() switch
    {
        "casual" => SceneKind.Casual,
        "work" => SceneKind.Work,
        "tech" => SceneKind.Tech,
        _ => SceneKind.General
    };
}

internal sealed class AppScenesFile
{
    [JsonPropertyName("scenes")]
    public Dictionary<string, SceneEntry>? Scenes { get; set; }

    [JsonPropertyName("ignoredBundleIds")]
    public List<string>? IgnoredBundleIds { get; set; }

    [JsonPropertyName("ignoredProcessNames")]
    public List<string>? IgnoredProcessNames { get; set; }

    internal sealed class SceneEntry
    {
        [JsonPropertyName("label")]
        public string? Label { get; set; }

        [JsonPropertyName("bundleIds")]
        public List<string>? BundleIds { get; set; }

        [JsonPropertyName("appNameKeywords")]
        public List<string>? AppNameKeywords { get; set; }
    }
}

public sealed class AppSceneDetector
{
    private readonly List<(string Keyword, SceneKind Kind)> _keywordRules = new();
    private readonly HashSet<string> _ignoredNames = new(StringComparer.OrdinalIgnoreCase)
    {
        "1password", "bitwarden", "keepass", "keepassxc", "enpass",
        "credentialuibroker", "consent", "lockapp", "systemsettings"
    };

    public AppSceneDetector(string? jsonPath)
    {
        if (string.IsNullOrWhiteSpace(jsonPath) || !File.Exists(jsonPath))
        {
            return;
        }

        try
        {
            var json = File.ReadAllText(jsonPath);
            var parsed = JsonSerializer.Deserialize<AppScenesFile>(json);
            if (parsed?.Scenes is not null)
            {
                foreach (var (rawKey, entry) in parsed.Scenes)
                {
                    var kind = SceneKindExtensions.Parse(rawKey);
                    if (entry.AppNameKeywords is null) continue;
                    foreach (var kw in entry.AppNameKeywords)
                    {
                        if (!string.IsNullOrWhiteSpace(kw))
                        {
                            _keywordRules.Add((kw.Trim().ToLowerInvariant(), kind));
                        }
                    }
                }
            }

            if (parsed?.IgnoredProcessNames is not null)
            {
                foreach (var proc in parsed.IgnoredProcessNames)
                {
                    if (!string.IsNullOrWhiteSpace(proc))
                    {
                        _ignoredNames.Add(proc.Trim());
                    }
                }
            }
        }
        catch
        {
            // Keep safe defaults
        }
    }

    public bool IsIgnored(string? processName)
    {
        if (string.IsNullOrWhiteSpace(processName)) return false;
        var clean = processName.Trim();
        if (clean.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
        {
            clean = clean[..^4];
        }
        return _ignoredNames.Contains(clean);
    }

    public bool IsAllowed(string? processName, string? windowTitle, bool useWhitelist, IReadOnlyList<string> whitelistEntries)
    {
        if (IsIgnored(processName)) return false;
        if (!useWhitelist) return true;

        var proc = (processName ?? "").Trim().ToLowerInvariant();
        if (proc.EndsWith(".exe", StringComparison.Ordinal)) proc = proc[..^4];
        var title = (windowTitle ?? "").Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(proc) && string.IsNullOrEmpty(title)) return false;

        foreach (var raw in whitelistEntries)
        {
            var entry = (raw ?? "").Trim().ToLowerInvariant();
            if (entry.EndsWith(".exe", StringComparison.Ordinal)) entry = entry[..^4];
            if (string.IsNullOrEmpty(entry)) continue;
            if (proc == entry || proc.Contains(entry, StringComparison.Ordinal) || title.Contains(entry, StringComparison.Ordinal))
            {
                return true;
            }
        }
        return false;
    }

    public SceneKind Detect(string? processName, string? windowTitle = null)
    {
        var haystack = $"{processName ?? ""} {windowTitle ?? ""}".ToLowerInvariant();
        if (string.IsNullOrWhiteSpace(haystack)) return SceneKind.General;

        foreach (var (kw, kind) in _keywordRules)
        {
            if (haystack.Contains(kw, StringComparison.Ordinal))
            {
                return kind;
            }
        }
        return SceneKind.General;
    }
}
