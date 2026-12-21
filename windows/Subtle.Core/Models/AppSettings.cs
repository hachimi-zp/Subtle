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
    Qwen,
    Zhipu,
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
        LLMPreset.Qwen => "通义千问 Qwen",
        LLMPreset.Zhipu => "智谱 GLM",
        LLMPreset.OpenAI => "OpenAI",
        LLMPreset.Gemini => "Google Gemini",
        LLMPreset.Ollama => "Ollama（纯本地免费）",
        LLMPreset.Custom => "自定义 OpenAI 兼容接口",
        _ => "DeepSeek"
    };

    public static string DefaultBaseUrl(this LLMPreset preset) => preset switch
    {
        LLMPreset.DeepSeek => "https://api.deepseek.com/v1",
        LLMPreset.Qwen => "https://dashscope.aliyuncs.com/compatible-mode/v1",
        LLMPreset.Zhipu => "https://open.bigmodel.cn/api/paas/v4",
        LLMPreset.OpenAI => "https://api.openai.com/v1",
        LLMPreset.Gemini => "https://generativelanguage.googleapis.com/v1beta/openai",
        LLMPreset.Ollama => "http://127.0.0.1:11434/v1",
        _ => ""
    };

    public static string DefaultModel(this LLMPreset preset) => preset switch
    {
        LLMPreset.DeepSeek => "deepseek-chat",
        LLMPreset.Qwen => "qwen-turbo",
        LLMPreset.Zhipu => "glm-4-flash",
        LLMPreset.OpenAI => "gpt-4o-mini",
        LLMPreset.Gemini => "gemini-2.5-flash",
        LLMPreset.Ollama => "qwen2.5:3b",
        _ => ""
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
    private bool _suppressSave;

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
    private bool _showChineseSource = true;
    private bool _enableFreeOnlineFallback = true;
    private bool _enableLLML3;
    private LLMPreset _llmPreset = LLMPreset.DeepSeek;
    private string _llmBaseUrl = "https://api.deepseek.com/v1";
    private string _llmModel = "deepseek-chat";
    private string _llmApiKey = "";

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
    public bool ShowChineseSource { get => _showChineseSource; set => SetField(ref _showChineseSource, value); }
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
    public string LlmApiKey { get => _llmApiKey; set => SetField(ref _llmApiKey, value); }

    [JsonIgnore]
    public bool IsLlmConfigured
    {
        get
        {
            if (!EnableLLML3) return false;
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
        if (File.Exists(target))
        {
            try
            {
                var json = File.ReadAllText(target);
                loaded = JsonSerializer.Deserialize<AppSettings>(json, JsonOptions);
            }
            catch
            {
                loaded = null;
            }
        }

        var instance = loaded ?? new AppSettings();
        instance._storagePath = target;
        return instance;
    }

    public void Save()
    {
        if (_suppressSave || string.IsNullOrWhiteSpace(_storagePath)) return;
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
        catch
        {
            // Ignore transient IO failures
        }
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
