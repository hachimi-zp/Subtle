using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Subtle.Core.Models;

public enum DisplayStyle
{
    MovieBar,
    CompactPill
}

public enum SubtitleFontStyle
{
    MicrosoftYaHei,
    SegoeUI,
    Georgia,
    Consolas,
    Calibri,
    Bahnschrift,
    Cambria
}

public static class SubtitleFontStyleExtensions
{
    public static string ToChineseTitle(this SubtitleFontStyle style) => style switch
    {
        SubtitleFontStyle.MicrosoftYaHei => "微软雅黑（默认清晰）",
        SubtitleFontStyle.SegoeUI => "Segoe UI（现代无衬线）",
        SubtitleFontStyle.Georgia => "Georgia（经典美剧衬线）",
        SubtitleFontStyle.Consolas => "Consolas（等宽极客体）",
        SubtitleFontStyle.Calibri => "Calibri（柔和圆润）",
        SubtitleFontStyle.Bahnschrift => "Bahnschrift（电影现代风）",
        SubtitleFontStyle.Cambria => "Cambria（书籍衬线体）",
        _ => "微软雅黑（默认清晰）"
    };

    public static string ToWpfFontFamily(this SubtitleFontStyle style) => style switch
    {
        SubtitleFontStyle.MicrosoftYaHei => "Segoe UI, Microsoft YaHei UI",
        SubtitleFontStyle.SegoeUI => "Segoe UI Variable Display, Segoe UI, Microsoft YaHei UI",
        SubtitleFontStyle.Georgia => "Georgia, Microsoft YaHei UI",
        SubtitleFontStyle.Consolas => "Consolas, Microsoft YaHei UI",
        SubtitleFontStyle.Calibri => "Calibri, Microsoft YaHei UI",
        SubtitleFontStyle.Bahnschrift => "Bahnschrift, Microsoft YaHei UI",
        SubtitleFontStyle.Cambria => "Cambria, Microsoft YaHei UI",
        _ => "Segoe UI, Microsoft YaHei UI"
    };
}

public enum LLMPreset
{
    DeepSeek,
    Zhipu,
    SiliconFlow,
    Qwen,
    Kimi,
    Doubao,
    OpenAI,
    Gemini,
    Ollama,
    Custom
}

public static class LLMPresetExtensions
{
    public static string DisplayName(this LLMPreset preset) => preset switch
    {
        LLMPreset.DeepSeek => "DeepSeek（精翻推荐 · 极低成本）",
        LLMPreset.Zhipu => "智谱 GLM-4-Flash（官方免费可用）",
        LLMPreset.SiliconFlow => "硅基流动 SiliconFlow（有免费额度）",
        LLMPreset.Qwen => "通义千问 Qwen",
        LLMPreset.Kimi => "月之暗面 Kimi",
        LLMPreset.Doubao => "字节豆包 Doubao",
        LLMPreset.OpenAI => "OpenAI",
        LLMPreset.Gemini => "Google Gemini",
        LLMPreset.Ollama => "Ollama（纯本地免费，无需 Key）",
        LLMPreset.Custom => "自定义 OpenAI 兼容接口",
        _ => "DeepSeek"
    };

    public static string DefaultBaseUrl(this LLMPreset preset) => preset switch
    {
        LLMPreset.DeepSeek => "https://api.deepseek.com/v1",
        LLMPreset.Zhipu => "https://open.bigmodel.cn/api/paas/v4",
        LLMPreset.SiliconFlow => "https://api.siliconflow.cn/v1",
        LLMPreset.Qwen => "https://dashscope.aliyuncs.com/compatible-mode/v1",
        LLMPreset.Kimi => "https://api.moonshot.cn/v1",
        LLMPreset.Doubao => "https://ark.cn-beijing.volces.com/api/v3",
        LLMPreset.OpenAI => "https://api.openai.com/v1",
        LLMPreset.Gemini => "https://generativelanguage.googleapis.com/v1beta/openai",
        LLMPreset.Ollama => "http://127.0.0.1:11434/v1",
        _ => ""
    };

    public static string DefaultModel(this LLMPreset preset) => preset switch
    {
        LLMPreset.DeepSeek => "deepseek-chat",
        LLMPreset.Zhipu => "glm-4-flash",
        LLMPreset.SiliconFlow => "Qwen/Qwen2.5-7B-Instruct",
        LLMPreset.Qwen => "qwen-turbo",
        LLMPreset.Kimi => "moonshot-v1-8k",
        LLMPreset.Doubao => "doubao-1-5-lite-32k-250115",
        LLMPreset.OpenAI => "gpt-4o-mini",
        LLMPreset.Gemini => "gemini-2.5-flash",
        LLMPreset.Ollama => "qwen2.5:3b",
        _ => ""
    };

    public static string? ApiKeyPortalUrl(this LLMPreset preset) => preset switch
    {
        LLMPreset.DeepSeek => "https://platform.deepseek.com/api_keys",
        LLMPreset.Zhipu => "https://open.bigmodel.cn/usercenter/apikeys",
        LLMPreset.SiliconFlow => "https://cloud.siliconflow.cn/account/ak",
        LLMPreset.Qwen => "https://bailian.console.aliyun.com/?apiKey=1",
        LLMPreset.Kimi => "https://platform.moonshot.cn/console/api-keys",
        LLMPreset.Doubao => "https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey",
        LLMPreset.OpenAI => "https://platform.openai.com/api-keys",
        LLMPreset.Gemini => "https://aistudio.google.com/apikey",
        _ => null
    };

    public static string ShortGuideHint(this LLMPreset preset) => preset switch
    {
        LLMPreset.DeepSeek => "推荐首选：登录后点「创建 API key」复制，粘贴到下方点测试即可（日常打字每月仅几毛钱）。",
        LLMPreset.Zhipu => "零成本入门：注册智谱开放平台，glm-4-flash 免费可用，复制 API Key 粘贴到下方即可。",
        LLMPreset.SiliconFlow => "注册送免费额度：打开硅基流动控制台创建密钥，复制粘贴到下方点测试。",
        LLMPreset.Ollama => "纯本地离线运行，无需 API Key（确保本机已安装并启动 Ollama 且拉取了对应模型）。",
        LLMPreset.Custom => "填写任意兼容 OpenAI Chat Completions 协议的接口地址、模型名和密钥。",
        _ => "点击右侧直达官网创建 API Key，复制到下方输入框后点击「测试连接并启用」。"
    };

    public static bool RequiresApiKey(this LLMPreset preset) => preset != LLMPreset.Ollama;
}

public sealed class AppSettings : INotifyPropertyChanged
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        Converters = { new JsonStringEnumConverter() }
    };

    private string? _storagePath;

    public const string DefaultWindowsWhitelistText = "WeChat, 微信, Feishu, 飞书, Lark, DingTalk, 钉钉, QQ, Notion, Code";

    private bool _isEnabled = true;
    private bool _hasCompletedOnboarding;
    private DisplayStyle _displayStyle = DisplayStyle.MovieBar;
    private SubtitleFontStyle _fontStyle = SubtitleFontStyle.MicrosoftYaHei;
    private double _bottomOffset = 48;
    private double _fontSize = 18;
    private double _boxOpacity = 0.84;
    private double _opacity = 0.96;
    private double _displayDurationSeconds = 6.0;
    private bool _keepSubtitlePinned = true;
    private double _pauseTriggerMs = 750;
    private bool _enableStopwordFilter = true;
    private bool _enableSceneAdaptation = true;
    private bool _enableContextMemory = true;
    private bool _enableBorrowHotkeys = true;
    private bool _showChineseSource = true;
    private bool _localOnlyMode = true;
    private bool _useAppWhitelist;
    private string _appWhitelistText = DefaultWindowsWhitelistText;
    private bool _enableWeeklyReviewReminder;
    private long _lastWeeklyReviewMs;
    private bool _enableFreeOnlineFallback = true;
    private bool _enableLLML3;
    private LLMPreset _llmPreset = LLMPreset.DeepSeek;
    private string _llmBaseUrl = "https://api.deepseek.com/v1";
    private string _llmModel = "deepseek-chat";
    private string _llmApiKeyProtected = "";
    private string _llmApiKeyPlain = "";

    public event PropertyChangedEventHandler? PropertyChanged;

    public bool IsEnabled { get => _isEnabled; set => SetField(ref _isEnabled, value); }
    public bool HasCompletedOnboarding { get => _hasCompletedOnboarding; set => SetField(ref _hasCompletedOnboarding, value); }
    public DisplayStyle DisplayStyle { get => _displayStyle; set => SetField(ref _displayStyle, value); }
    public SubtitleFontStyle FontStyle { get => _fontStyle; set => SetField(ref _fontStyle, value); }
    public double BottomOffset { get => _bottomOffset; set => SetField(ref _bottomOffset, value); }
    public double FontSize { get => _fontSize; set => SetField(ref _fontSize, value); }
    public double BoxOpacity { get => _boxOpacity; set => SetField(ref _boxOpacity, value); }
    public double Opacity { get => _opacity; set => SetField(ref _opacity, value); }
    public double DisplayDurationSeconds { get => _displayDurationSeconds; set => SetField(ref _displayDurationSeconds, value); }
    public bool KeepSubtitlePinned { get => _keepSubtitlePinned; set => SetField(ref _keepSubtitlePinned, value); }
    public double PauseTriggerMs { get => _pauseTriggerMs; set => SetField(ref _pauseTriggerMs, value); }
    public bool EnableStopwordFilter { get => _enableStopwordFilter; set => SetField(ref _enableStopwordFilter, value); }
    public bool EnableSceneAdaptation { get => _enableSceneAdaptation; set => SetField(ref _enableSceneAdaptation, value); }
    public bool EnableContextMemory { get => _enableContextMemory; set => SetField(ref _enableContextMemory, value); }
    public bool EnableBorrowHotkeys { get => _enableBorrowHotkeys; set => SetField(ref _enableBorrowHotkeys, value); }
    public bool ShowChineseSource { get => _showChineseSource; set => SetField(ref _showChineseSource, value); }
    public bool LocalOnlyMode { get => _localOnlyMode; set => SetField(ref _localOnlyMode, value); }
    public bool UseAppWhitelist { get => _useAppWhitelist; set => SetField(ref _useAppWhitelist, value); }
    public string AppWhitelistText { get => _appWhitelistText; set => SetField(ref _appWhitelistText, value); }
    public bool EnableWeeklyReviewReminder { get => _enableWeeklyReviewReminder; set => SetField(ref _enableWeeklyReviewReminder, value); }
    public long LastWeeklyReviewMs { get => _lastWeeklyReviewMs; set => SetField(ref _lastWeeklyReviewMs, value); }
    public bool EnableFreeOnlineFallback { get => _enableFreeOnlineFallback; set => SetField(ref _enableFreeOnlineFallback, value); }
    public bool EnableLLML3 { get => _enableLLML3; set => SetField(ref _enableLLML3, value); }

    public LLMPreset LlmPreset
    {
        get => _llmPreset;
        set => SetField(ref _llmPreset, value);
    }

    public void ApplyPreset(LLMPreset preset)
    {
        LlmPreset = preset;
        if (preset != LLMPreset.Custom)
        {
            LlmBaseUrl = preset.DefaultBaseUrl();
            LlmModel = preset.DefaultModel();
        }
    }

    public string LlmBaseUrl { get => _llmBaseUrl; set => SetField(ref _llmBaseUrl, value); }
    public string LlmModel { get => _llmModel; set => SetField(ref _llmModel, value); }

    /// <summary>DPAPI-encrypted credential stored in settings.json.</summary>
    public string LlmApiKeyProtected
    {
        get => _llmApiKeyProtected;
        set
        {
            _llmApiKeyProtected = value ?? "";
            _llmApiKeyPlain = CredentialVault.Unprotect(_llmApiKeyProtected);
        }
    }

    [JsonIgnore]
    public string LlmApiKey
    {
        get => _llmApiKeyPlain;
        set
        {
            var next = (value ?? "").Trim();
            if (_llmApiKeyPlain == next) return;
            _llmApiKeyPlain = next;
            _llmApiKeyProtected = CredentialVault.Protect(next);
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(LlmApiKey)));
            Save();
        }
    }

    [JsonIgnore]
    public IReadOnlyList<string> ParsedWhitelistEntries =>
        (_appWhitelistText ?? "")
            .Split([',', '，', ';', '\n', '\r'], StringSplitOptions.RemoveEmptyEntries)
            .Select(s => s.Trim())
            .Where(s => !string.IsNullOrEmpty(s))
            .ToList();

    [JsonIgnore]
    public bool IsLocalLoopbackLlm
    {
        get
        {
            var raw = (LlmBaseUrl ?? "").Trim();
            if (string.IsNullOrEmpty(raw)) return false;
            return Uri.TryCreate(raw, UriKind.Absolute, out var uri) && uri.IsLoopback;
        }
    }

    [JsonIgnore]
    public bool IsWeeklyReviewDue
    {
        get
        {
            if (!EnableWeeklyReviewReminder) return false;
            var nowMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            return (nowMs - LastWeeklyReviewMs) >= (7L * 24 * 3600 * 1000);
        }
    }

    [JsonIgnore]
    public bool IsLlmConfigured
    {
        get
        {
            if (!EnableLLML3) return false;
            if (LocalOnlyMode && !IsLocalLoopbackLlm) return false;
            var urlOk = !string.IsNullOrWhiteSpace(LlmBaseUrl);
            var modelOk = !string.IsNullOrWhiteSpace(LlmModel);
            if (LlmPreset.RequiresApiKey())
            {
                return urlOk && modelOk && !string.IsNullOrWhiteSpace(LlmApiKey);
            }
            return urlOk && modelOk;
        }
    }

    public static string DefaultStoragePath()
    {
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        return Path.Combine(appData, "Subtle", "settings.json");
    }

    public static AppSettings Load(string? path = null)
    {
        var target = path ?? DefaultStoragePath();
        AppSettings? loaded = null;
        string? legacyPlainKey = null;
        bool hadLocalOnlyField = false;

        if (File.Exists(target))
        {
            try
            {
                var json = File.ReadAllText(target);
                using var doc = JsonDocument.Parse(json);
                if (doc.RootElement.TryGetProperty("LocalOnlyMode", out _))
                {
                    hadLocalOnlyField = true;
                }
                if (doc.RootElement.TryGetProperty("LlmApiKey", out var legacyProp) &&
                    legacyProp.ValueKind == JsonValueKind.String)
                {
                    legacyPlainKey = legacyProp.GetString();
                }
                loaded = JsonSerializer.Deserialize<AppSettings>(json, JsonOptions);
            }
            catch
            {
                loaded = null;
            }
        }

        var instance = loaded ?? new AppSettings();
        instance._storagePath = target;

        var needsResave = false;
        if (!hadLocalOnlyField && instance._enableLLML3)
        {
            instance._localOnlyMode = false;
            needsResave = true;
        }
        if (!string.IsNullOrWhiteSpace(legacyPlainKey) && string.IsNullOrWhiteSpace(instance._llmApiKeyPlain))
        {
            // One-time transparent migration from legacy plaintext JSON key into Windows DPAPI
            instance._llmApiKeyPlain = legacyPlainKey.Trim();
            instance._llmApiKeyProtected = CredentialVault.Protect(instance._llmApiKeyPlain);
            needsResave = true;
        }
        if (needsResave)
        {
            instance.Save();
        }
        return instance;
    }

    public void Save()
    {
        if (string.IsNullOrWhiteSpace(_storagePath)) return;
        try
        {
            var dir = Path.GetDirectoryName(_storagePath);
            if (!string.IsNullOrEmpty(dir))
            {
                Directory.CreateDirectory(dir);
            }
            var json = JsonSerializer.Serialize(this, JsonOptions);
            File.WriteAllText(_storagePath, json);
        }
        catch { }
    }

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
        Save();
        return true;
    }
}
