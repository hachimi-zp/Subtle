using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Subtle.Core.Models;

namespace Subtle.App.UI;

public partial class MainWindow : Window
{
    private readonly App _app;
    private bool _suppressTextChanged;

    public MainWindow(App app)
    {
        InitializeComponent();
        _app = app;

        EnableSwitch.IsChecked = _app.Settings.IsEnabled;
        _app.Settings.PropertyChanged += OnSettingsChanged;
        _app.Pipeline.StateChanged += OnPipelineStateChanged;
        RefreshFooterStatus();

        Loaded += (_, _) =>
        {
            if (!_app.Settings.HasCompletedOnboarding)
            {
                _app.OpenOnboarding();
            }
        };
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        // Hide to Windows system tray instead of exiting so subtitle bar keeps running
        e.Cancel = true;
        Hide();
    }

    private void OnSettingsChanged(object? sender, PropertyChangedEventArgs e)
    {
        Dispatcher.BeginInvoke(() =>
        {
            EnableSwitch.IsChecked = _app.Settings.IsEnabled;
            RefreshFooterStatus();
        });
    }

    private void OnPipelineStateChanged(SubtitlePayload? payload, bool visible)
    {
        Dispatcher.BeginInvoke(() =>
        {
            if (visible && payload is not null)
            {
                LiveStripText.Text = string.Concat(payload.Segments.Select(s => s.Text));
                SaveSubBtn.Visibility = Visibility.Visible;
                HideSubBtn.Visibility = Visibility.Visible;
            }
            else
            {
                LiveStripText.Text = "等待输入中文… 翻译结果会持续显示在屏幕底部";
                SaveSubBtn.Visibility = Visibility.Collapsed;
                HideSubBtn.Visibility = Visibility.Collapsed;
            }
        });
    }

    private void RefreshFooterStatus()
    {
        var s = _app.Settings;
        if (!s.IsEnabled)
        {
            FooterStatusText.Text = "字幕已暂停 · 点右上角开关可恢复";
        }
        else
        {
            var engine = s.IsLlmConfigured
                ? $"精翻已开启 · {s.LlmModel}"
                : (s.LocalOnlyMode
                    ? "本机离线模式（词典 + 口头禅 + 表达库）"
                    : (s.EnableFreeOnlineFallback ? "免费基础翻译（已增强口语）" : "纯本地词典与口头禅"));
            var dur = s.KeepSubtitlePinned ? "常驻" : $"{(int)s.DisplayDurationSeconds}秒";
            FooterStatusText.Text = $"{engine} · {dur}";
        }

        FooterActionBtn.Content = s.LocalOnlyMode
            ? "切换联网 / AI 精翻 →"
            : (s.IsLlmConfigured ? "打开设置 →" : "口语精翻推荐配 DeepSeek API →");

        var weekly = _app.Pipeline.Vault.WeeklyReviewItems();
        if (s.IsWeeklyReviewDue && weekly.Count > 0)
        {
            WeeklyReviewText.Text = $"★ 本周有 {weekly.Count} 句收藏表达值得再看一眼";
            WeeklyReviewBanner.Visibility = Visibility.Visible;
        }
        else
        {
            WeeklyReviewBanner.Visibility = Visibility.Collapsed;
        }
    }

    private string SimulatedProcessName()
    {
        if (SceneWork.IsChecked == true) return "Feishu.exe";
        if (SceneTech.IsChecked == true) return "Code.exe";
        return "WeChat.exe";
    }

    private void PlaygroundBox_TextChanged(object sender, TextChangedEventArgs e)
    {
        var text = PlaygroundBox.Text ?? "";
        PlaygroundPlaceholder.Visibility = string.IsNullOrEmpty(text) ? Visibility.Visible : Visibility.Collapsed;
        if (_suppressTextChanged) return;

        _app.Pipeline.HandleTypingUpdate(text, SimulatedProcessName(), "Subtle Playground", isPasswordField: false, bypassWhitelist: true);
    }

    private void PlaygroundBox_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter && (Keyboard.Modifiers & ModifierKeys.Shift) == 0)
        {
            e.Handled = true;
            TriggerSend();
        }
    }

    private void SendBtn_Click(object sender, RoutedEventArgs e) => TriggerSend();

    private void TriggerSend()
    {
        var sent = (PlaygroundBox.Text ?? "").Trim();
        if (string.IsNullOrEmpty(sent)) return;

        _suppressTextChanged = true;
        PlaygroundBox.Text = "";
        _suppressTextChanged = false;
        PlaygroundPlaceholder.Visibility = Visibility.Visible;

        _app.Pipeline.HandleCommitOrSend(sent, SimulatedProcessName(), "Subtle Playground", bypassWhitelist: true);
    }

    private void SampleChip_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button btn || btn.Tag is not string tag) return;
        var parts = tag.Split('|', 2);
        if (parts.Length != 2) return;

        var proc = parts[0] switch
        {
            "work" => "Feishu.exe",
            "tech" => "Code.exe",
            _ => "WeChat.exe"
        };
        SceneCasual.IsChecked = parts[0] == "casual";
        SceneWork.IsChecked = parts[0] == "work";
        SceneTech.IsChecked = parts[0] == "tech";

        _app.Pipeline.HandleCommitOrSend(parts[1], proc, "Subtle Sample", bypassWhitelist: true);
    }

    private void SaveSubBtn_Click(object sender, RoutedEventArgs e) => _app.Pipeline.SaveCurrentExpression();

    private void WeeklyReviewBtn_Click(object sender, RoutedEventArgs e)
    {
        _app.Settings.LastWeeklyReviewMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        WeeklyReviewBanner.Visibility = Visibility.Collapsed;
        _app.OpenSettings(3);
    }

    private void HideSubBtn_Click(object sender, RoutedEventArgs e) => _app.Pipeline.HideImmediately();

    private void EnableSwitch_Changed(object sender, RoutedEventArgs e)
    {
        _app.Settings.IsEnabled = EnableSwitch.IsChecked == true;
    }

    private void SettingsBtn_Click(object sender, RoutedEventArgs e) => _app.OpenSettings(0);

    private void OnboardingBtn_Click(object sender, RoutedEventArgs e) => _app.OpenOnboarding();

    private void FooterActionBtn_Click(object sender, RoutedEventArgs e)
    {
        _app.OpenSettings((_app.Settings.LocalOnlyMode || !_app.Settings.IsLlmConfigured) ? 2 : 0);
    }
}
