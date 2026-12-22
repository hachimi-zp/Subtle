using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Subtle.App.SystemHook;
using Subtle.Core.Engine;
using Subtle.Core.Models;

namespace Subtle.App.UI;

public partial class SettingsWindow : Window
{
    private readonly AppSettings _settings;
    private readonly TranslationPipeline _pipeline;
    private bool _loading = true;

    private readonly SubtitleFontStyle[] _fontStyles = Enum.GetValues<SubtitleFontStyle>();
    private readonly LLMPreset[] _presets = Enum.GetValues<LLMPreset>();

    public SettingsWindow(AppSettings settings, TranslationPipeline pipeline, int initialSection = 0)
    {
        InitializeComponent();
        _settings = settings;
        _pipeline = pipeline;

        FontCombo.ItemsSource = _fontStyles.Select(f => f.ToChineseTitle()).ToList();
        PresetCombo.ItemsSource = _presets.Select(p => p.DisplayName()).ToList();

        LoadValues();
        SwitchSection(initialSection);
        _loading = false;
        UpdateMiniPreview();
    }

    private void LoadValues()
    {
        StyleMovieBar.IsChecked = _settings.DisplayStyle == DisplayStyle.MovieBar;
        StyleCompactPill.IsChecked = _settings.DisplayStyle == DisplayStyle.CompactPill;
        FontCombo.SelectedIndex = Array.IndexOf(_fontStyles, _settings.FontStyle);
        ShowChineseCheck.IsChecked = _settings.ShowChineseSource;

        BoxOpacitySlider.Value = _settings.BoxOpacity;
        OpacitySlider.Value = _settings.Opacity;
        FontSizeSlider.Value = _settings.FontSize;
        BottomOffsetSlider.Value = _settings.BottomOffset;

        KeepPinnedCheck.IsChecked = _settings.KeepSubtitlePinned;
        DurationSlider.Value = _settings.DisplayDurationSeconds;
        PauseSlider.Value = _settings.PauseTriggerMs;
        LaunchAtLoginCheck.IsChecked = LaunchAtLoginHelper.IsEnabled();
        BorrowHotkeysCheck.IsChecked = _settings.EnableBorrowHotkeys;

        EnableLlmCheck.IsChecked = _settings.EnableLLML3;
        ContextMemoryCheck.IsChecked = _settings.EnableContextMemory;
        PresetCombo.SelectedIndex = Array.IndexOf(_presets, _settings.LlmPreset);
        ApiKeyBox.Password = _settings.LlmApiKey;
        ModelBox.Text = _settings.LlmModel;
        BaseUrlBox.Text = _settings.LlmBaseUrl;
        UpdatePresetGuide();

        FreeOnlineCheck.IsChecked = _settings.EnableFreeOnlineFallback;
        StopwordCheck.IsChecked = _settings.EnableStopwordFilter;
        SceneAdaptCheck.IsChecked = _settings.EnableSceneAdaptation;

        UpdateLabels();
    }

    private void SwitchSection(int idx)
    {
        AppearanceSection.Visibility = idx == 0 ? Visibility.Visible : Visibility.Collapsed;
        TimingSection.Visibility = idx == 1 ? Visibility.Visible : Visibility.Collapsed;
        EngineSection.Visibility = idx == 2 ? Visibility.Visible : Visibility.Collapsed;

        StyleNavButton(NavAppearanceBtn, idx == 0);
        StyleNavButton(NavTimingBtn, idx == 1);
        StyleNavButton(NavEngineBtn, idx == 2);
    }

    private static void StyleNavButton(Button btn, bool active)
    {
        btn.Background = active ? Brushes.White : Brushes.Transparent;
        btn.Foreground = new SolidColorBrush(active ? Color.FromRgb(17, 24, 39) : Color.FromRgb(107, 114, 128));
        btn.FontWeight = active ? FontWeights.SemiBold : FontWeights.Medium;
    }

    private void UpdateLabels()
    {
        BoxOpacityLabel.Text = $"{(int)Math.Round(_settings.BoxOpacity * 100)}%";
        OpacityLabel.Text = $"{(int)Math.Round(_settings.Opacity * 100)}%";
        FontSizeLabel.Text = $"{(int)_settings.FontSize} pt";
        BottomOffsetLabel.Text = $"{(int)_settings.BottomOffset} px";
        DurationLabel.Text = _settings.KeepSubtitlePinned ? "常驻" : $"{(int)_settings.DisplayDurationSeconds} 秒";
        PauseLabel.Text = $"{(int)_settings.PauseTriggerMs} 毫秒";
        DurationSlider.Opacity = _settings.KeepSubtitlePinned ? 0.45 : 1.0;
    }

    private void UpdateMiniPreview()
    {
        var bgAlpha = Math.Clamp(_settings.BoxOpacity, 0.0, 1.0);
        var bgByte = (byte)Math.Round(bgAlpha * 255.0);
        MiniPreviewCard.Background = new SolidColorBrush(Color.FromArgb(bgByte, 20, 23, 28));
        MiniPreviewCard.BorderBrush = bgAlpha > 0.03
            ? new SolidColorBrush(Color.FromArgb((byte)Math.Round(0.18 * Math.Min(1.0, bgAlpha * 1.4) * 255), 255, 255, 255))
            : Brushes.Transparent;
        MiniPreviewCard.CornerRadius = new CornerRadius(_settings.DisplayStyle == DisplayStyle.CompactPill ? 20 : 14);
        MiniPreviewCard.Opacity = _settings.Opacity;

        var ff = new FontFamily(_settings.FontStyle.ToWpfFontFamily());
        MiniPreviewZh.Visibility = _settings.ShowChineseSource ? Visibility.Visible : Visibility.Collapsed;
        MiniPreviewZh.FontFamily = ff;
        MiniPreviewZh.FontSize = Math.Max(11, _settings.FontSize * 0.68);
        MiniPreviewEn.FontFamily = ff;
        MiniPreviewEn.FontSize = _settings.FontSize;
    }

    private void NavAppearance_Click(object sender, RoutedEventArgs e) => SwitchSection(0);
    private void NavTiming_Click(object sender, RoutedEventArgs e) => SwitchSection(1);
    private void NavEngine_Click(object sender, RoutedEventArgs e) => SwitchSection(2);

    private void AppearanceControl_Changed(object sender, RoutedEventArgs e) => ApplyAppearanceChanges();

    private void FontCombo_SelectionChanged(object sender, SelectionChangedEventArgs e) => ApplyAppearanceChanges();

    private void AppearanceSlider_ValueChanged(object sender, RoutedPropertyChangedEventArgs<double> e) => ApplyAppearanceChanges();

    private void ApplyAppearanceChanges()
    {
        if (_loading) return;
        _settings.DisplayStyle = StyleCompactPill.IsChecked == true ? DisplayStyle.CompactPill : DisplayStyle.MovieBar;
        if (FontCombo.SelectedIndex >= 0 && FontCombo.SelectedIndex < _fontStyles.Length)
        {
            _settings.FontStyle = _fontStyles[FontCombo.SelectedIndex];
        }
        _settings.ShowChineseSource = ShowChineseCheck.IsChecked == true;
        _settings.BoxOpacity = BoxOpacitySlider.Value;
        _settings.Opacity = OpacitySlider.Value;
        _settings.FontSize = FontSizeSlider.Value;
        _settings.BottomOffset = BottomOffsetSlider.Value;

        UpdateLabels();
        UpdateMiniPreview();
    }

    private void TimingControl_Changed(object sender, RoutedEventArgs e) => ApplyTimingChanges();

    private void PauseSlider_ValueChanged(object sender, RoutedPropertyChangedEventArgs<double> e) => ApplyTimingChanges();

    private void ApplyTimingChanges()
    {
        if (_loading) return;
        _settings.KeepSubtitlePinned = KeepPinnedCheck.IsChecked == true;
        _settings.PauseTriggerMs = PauseSlider.Value;
        _settings.EnableBorrowHotkeys = BorrowHotkeysCheck.IsChecked == true;
        _pipeline.RefreshActiveDisplayTimer();
        UpdateLabels();
    }

    private void LaunchAtLoginCheck_Changed(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        LaunchAtLoginHelper.SetEnabled(LaunchAtLoginCheck.IsChecked == true);
    }

    private void DurationSlider_ValueChanged(object sender, RoutedPropertyChangedEventArgs<double> e)
    {
        if (_loading) return;
        _settings.KeepSubtitlePinned = false;
        KeepPinnedCheck.IsChecked = false;
        _settings.DisplayDurationSeconds = DurationSlider.Value;
        _pipeline.RefreshActiveDisplayTimer();
        UpdateLabels();
    }

    private void DurationPreset_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button btn || btn.Tag is not string tag) return;
        _loading = true;
        if (tag == "pin")
        {
            _settings.KeepSubtitlePinned = !_settings.KeepSubtitlePinned;
            KeepPinnedCheck.IsChecked = _settings.KeepSubtitlePinned;
        }
        else if (double.TryParse(tag, out var secs))
        {
            _settings.KeepSubtitlePinned = false;
            KeepPinnedCheck.IsChecked = false;
            _settings.DisplayDurationSeconds = secs;
            DurationSlider.Value = secs;
        }
        _loading = false;
        _pipeline.RefreshActiveDisplayTimer();
        UpdateLabels();
    }

    private void PresetCombo_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || PresetCombo.SelectedIndex < 0 || PresetCombo.SelectedIndex >= _presets.Length) return;
        var preset = _presets[PresetCombo.SelectedIndex];
        _settings.ApplyPreset(preset);
        _loading = true;
        ModelBox.Text = _settings.LlmModel;
        BaseUrlBox.Text = _settings.LlmBaseUrl;
        UpdatePresetGuide();
        _loading = false;
    }

    private void UpdatePresetGuide()
    {
        PresetGuideText.Text = _settings.LlmPreset.ShortGuideHint();
        OpenPortalBtn.Visibility = _settings.LlmPreset.ApiKeyPortalUrl() is not null
            ? Visibility.Visible
            : Visibility.Collapsed;
    }

    private void ApiKeyBox_PasswordChanged(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        _settings.LlmApiKey = ApiKeyBox.Password;
    }

    private void EngineControl_Changed(object sender, RoutedEventArgs e) => ApplyEngineChanges();

    private void EngineText_Changed(object sender, TextChangedEventArgs e) => ApplyEngineChanges();

    private void ApplyEngineChanges()
    {
        if (_loading) return;
        _settings.EnableLLML3 = EnableLlmCheck.IsChecked == true;
        _settings.EnableContextMemory = ContextMemoryCheck.IsChecked == true;
        _settings.LlmModel = ModelBox.Text ?? "";
        _settings.LlmBaseUrl = BaseUrlBox.Text ?? "";
        _settings.EnableFreeOnlineFallback = FreeOnlineCheck.IsChecked == true;
        _settings.EnableStopwordFilter = StopwordCheck.IsChecked == true;
        _settings.EnableSceneAdaptation = SceneAdaptCheck.IsChecked == true;
    }

    private async void TestLlmBtn_Click(object sender, RoutedEventArgs e)
    {
        TestLlmBtn.IsEnabled = false;
        LlmTestStatus.Foreground = Brushes.Gray;
        LlmTestStatus.Text = "测试连接中…";

        var cfg = new LLMConfig(_settings.LlmBaseUrl, _settings.LlmModel, _settings.LlmApiKey);
        try
        {
            var output = await _pipeline.LlmTranslator.TestConnectionAsync(cfg);
            _loading = true;
            _settings.EnableLLML3 = true;
            EnableLlmCheck.IsChecked = true;
            _loading = false;
            LlmTestStatus.Foreground = new SolidColorBrush(Color.FromRgb(5, 150, 105));
            LlmTestStatus.Text = $"成功：{output}";
        }
        catch (Exception ex)
        {
            LlmTestStatus.Foreground = new SolidColorBrush(Color.FromRgb(220, 38, 38));
            LlmTestStatus.Text = $"失败：{ex.Message}";
        }
        finally
        {
            TestLlmBtn.IsEnabled = true;
        }
    }

    private void OpenDeepSeekBtn_Click(object sender, RoutedEventArgs e)
    {
        var url = _settings.LlmPreset.ApiKeyPortalUrl() ?? "https://platform.deepseek.com/api_keys";
        try
        {
            Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
        }
        catch { }
    }

    private void PreviewBtn_Click(object sender, RoutedEventArgs e) => _pipeline.ShowPreviewSample();
    private void CloseBtn_Click(object sender, RoutedEventArgs e) => Close();
}
