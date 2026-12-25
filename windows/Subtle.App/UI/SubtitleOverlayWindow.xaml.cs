using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Documents;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using Subtle.Core.Engine;
using Subtle.Core.Models;
using WinForms = System.Windows.Forms;

namespace Subtle.App.UI;

public partial class SubtitleOverlayWindow : Window
{
    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_TRANSPARENT = 0x00000020;
    private const int WS_EX_TOOLWINDOW = 0x00000080;
    private const int WS_EX_NOACTIVATE = 0x08000000;
    private const int WM_MOUSEACTIVATE = 0x0021;
    private const int MA_NOACTIVATE = 3;

    private const int WM_HOTKEY = 0x0312;
    private const uint MOD_ALT = 0x0001;
    private const uint MOD_SHIFT = 0x0004;
    private const uint MOD_NOREPEAT = 0x4000;
    private const uint VK_C = 0x43;
    private const uint VK_S = 0x53;
    private const uint VK_V = 0x56;
    private const int HOTKEY_COPY_ID = 9101;
    private const int HOTKEY_PASTE_ID = 9102;
    private const int HOTKEY_SAVE_ID = 9103;

    private const byte KEY_CONTROL = 0x11;
    private const byte KEY_SHIFT = 0x10;
    private const byte KEY_MENU = 0x12;
    private const byte KEY_V = 0x56;
    private const uint KEYEVENTF_KEYUP = 0x0002;

    private readonly TranslationPipeline _pipeline;
    private readonly AppSettings _settings;
    private IntPtr _hwnd;
    private bool _lastVisible;

    public SubtitleOverlayWindow(TranslationPipeline pipeline, AppSettings settings)
    {
        InitializeComponent();
        _pipeline = pipeline;
        _settings = settings;

        _pipeline.StateChanged += OnPipelineStateChanged;
        _pipeline.ToastChanged += OnToastChanged;
        _settings.PropertyChanged += OnSettingsChanged;

        RepositionOnActiveMonitor();
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        _hwnd = new WindowInteropHelper(this).Handle;
        var exStyle = GetWindowLong(_hwnd, GWL_EXSTYLE);
        SetWindowLong(_hwnd, GWL_EXSTYLE, exStyle | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);

        var source = HwndSource.FromHwnd(_hwnd);
        source?.AddHook(WndProc);

        // Register silent borrow & save hotkeys: Alt+Shift+C (copy), Alt+Shift+V (paste), Alt+Shift+S (save)
        RegisterHotKey(_hwnd, HOTKEY_COPY_ID, MOD_ALT | MOD_SHIFT | MOD_NOREPEAT, VK_C);
        RegisterHotKey(_hwnd, HOTKEY_PASTE_ID, MOD_ALT | MOD_SHIFT | MOD_NOREPEAT, VK_V);
        RegisterHotKey(_hwnd, HOTKEY_SAVE_ID, MOD_ALT | MOD_SHIFT | MOD_NOREPEAT, VK_S);
    }

    protected override void OnClosed(EventArgs e)
    {
        if (_hwnd != IntPtr.Zero)
        {
            UnregisterHotKey(_hwnd, HOTKEY_COPY_ID);
            UnregisterHotKey(_hwnd, HOTKEY_PASTE_ID);
            UnregisterHotKey(_hwnd, HOTKEY_SAVE_ID);
        }
        base.OnClosed(e);
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WM_MOUSEACTIVATE)
        {
            handled = true;
            return (IntPtr)MA_NOACTIVATE;
        }
        if (msg == WM_HOTKEY)
        {
            var id = wParam.ToInt32();
            if (id == HOTKEY_COPY_ID || id == HOTKEY_PASTE_ID)
            {
                handled = true;
                HandleBorrowHotkey(paste: id == HOTKEY_PASTE_ID);
            }
            else if (id == HOTKEY_SAVE_ID)
            {
                handled = true;
                if (_settings.EnableBorrowHotkeys)
                {
                    _pipeline.SaveCurrentExpression();
                }
            }
        }
        return IntPtr.Zero;
    }

    private void HandleBorrowHotkey(bool paste)
    {
        if (!_settings.EnableBorrowHotkeys) return;
        var plain = _pipeline.CurrentPlainEnglish();
        if (string.IsNullOrEmpty(plain)) return;

        try
        {
            Clipboard.SetText(plain);
        }
        catch
        {
            return;
        }

        if (!paste)
        {
            _pipeline.FlashActionToast("已复制 ✓");
        }
        else
        {
            _pipeline.FlashActionToast("已粘贴上屏 ✓");
            _ = Task.Run(async () =>
            {
                await Task.Delay(75);
                SendCtrlV();
            });
        }
    }

    private static void SendCtrlV()
    {
        // Release Alt/Shift first so Ctrl+V isn't altered by lingering modifiers
        keybd_event(KEY_MENU, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
        keybd_event(KEY_SHIFT, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
        keybd_event(KEY_CONTROL, 0, 0, UIntPtr.Zero);
        keybd_event(KEY_V, 0, 0, UIntPtr.Zero);
        keybd_event(KEY_V, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
        keybd_event(KEY_CONTROL, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
    }

    private void OnToastChanged(string? _)
    {
        Dispatcher.BeginInvoke(() => RenderSubtitle(_pipeline.CurrentSubtitle, _pipeline.IsVisible));
    }

    private void OnSettingsChanged(object? sender, PropertyChangedEventArgs e)
    {
        Dispatcher.BeginInvoke(() =>
        {
            RepositionOnActiveMonitor();
            RenderSubtitle(_pipeline.CurrentSubtitle, _pipeline.IsVisible);
        });
    }

    private void OnPipelineStateChanged(SubtitlePayload? payload, bool visible)
    {
        Dispatcher.BeginInvoke(() =>
        {
            if (visible && !_lastVisible)
            {
                RepositionOnActiveMonitor();
            }
            _lastVisible = visible;
            RenderSubtitle(payload, visible);
        });
    }

    public void RepositionOnActiveMonitor()
    {
        try
        {
            var cursor = WinForms.Cursor.Position;
            var screen = WinForms.Screen.FromPoint(cursor);
            var work = screen.WorkingArea;
            var dpi = VisualTreeHelper.GetDpi(this);
            var scaleX = dpi.DpiScaleX > 0 ? dpi.DpiScaleX : 1.0;
            var scaleY = dpi.DpiScaleY > 0 ? dpi.DpiScaleY : 1.0;

            var workLeft = work.Left / scaleX;
            var workWidth = work.Width / scaleX;
            var workBottom = work.Bottom / scaleY;

            Left = workLeft + (workWidth - Width) / 2.0;
            Top = workBottom - Height - _settings.BottomOffset;
        }
        catch
        {
            var area = SystemParameters.WorkArea;
            Left = area.Left + (area.Width - Width) / 2.0;
            Top = area.Bottom - Height - _settings.BottomOffset;
        }
    }

    private void RenderSubtitle(SubtitlePayload? payload, bool visible)
    {
        if (!visible || payload is null || !_settings.IsEnabled)
        {
            AnimateVisibility(false);
            return;
        }

        var fontFamily = new FontFamily(_settings.FontStyle.ToWpfFontFamily());
        var fontSize = _settings.FontSize;
        var bgAlpha = Math.Clamp(_settings.BoxOpacity, 0.0, 1.0);
        var noBox = bgAlpha < 0.45;
        var isCompact = _settings.DisplayStyle == DisplayStyle.CompactPill;

        var bgByte = (byte)Math.Round(bgAlpha * 255.0);
        CardBorder.Background = new SolidColorBrush(Color.FromArgb(bgByte, 20, 23, 28));

        var borderScale = Math.Min(1.0, bgAlpha * 1.4);
        if (bgAlpha > 0.03)
        {
            var borderColor = payload.IsAfterglow
                ? Color.FromArgb((byte)Math.Round(0.34 * borderScale * 255), 255, 214, 115)
                : Color.FromArgb((byte)Math.Round(0.15 * borderScale * 255), 255, 255, 255);
            CardBorder.BorderBrush = new SolidColorBrush(borderColor);
            CardBorder.BorderThickness = new Thickness(1);
        }
        else
        {
            CardBorder.BorderBrush = Brushes.Transparent;
            CardBorder.BorderThickness = new Thickness(0);
        }

        CardBorder.CornerRadius = new CornerRadius(isCompact ? 20 : 16);
        CardBorder.Padding = isCompact ? new Thickness(18, 10, 18, 10) : new Thickness(22, 12, 22, 12);
        CardShadow.Opacity = 0.34 * bgAlpha;

        TextShadow.BlurRadius = noBox ? 5.5 : 2.0;
        TextShadow.Opacity = noBox ? 0.95 : 0.28;
        TextShadow.ShadowDepth = noBox ? 1.5 : 1.0;

        var toast = _pipeline.ActionToast;
        SourceRow.Visibility = (_settings.ShowChineseSource || !string.IsNullOrEmpty(toast)) ? Visibility.Visible : Visibility.Collapsed;
        SourceRow.HorizontalAlignment = isCompact ? HorizontalAlignment.Left : HorizontalAlignment.Center;
        ChineseText.Visibility = _settings.ShowChineseSource ? Visibility.Visible : Visibility.Collapsed;
        ChineseText.Text = payload.SourceChinese;
        ChineseText.FontFamily = fontFamily;
        ChineseText.FontSize = Math.Max(11, fontSize * 0.68);
        ChineseText.TextAlignment = isCompact ? TextAlignment.Left : TextAlignment.Center;
        ChineseText.Foreground = new SolidColorBrush(Color.FromArgb((byte)(noBox ? 230 : 168), 255, 255, 255));

        if (!string.IsNullOrEmpty(toast))
        {
            TierBadgeText.Text = toast;
            TierBadgeText.Foreground = new SolidColorBrush(Color.FromRgb(255, 219, 122));
            TierBadge.Visibility = Visibility.Visible;
        }
        else
        {
            var showScene = _settings.EnableSceneAdaptation && payload.Tier != DisplayTier.Word && payload.Scene != SceneKind.General;
            TierBadgeText.Text = showScene
                ? $"{payload.Scene.ToChineseLabel()} {payload.Tier.BadgeText()}"
                : payload.Tier.BadgeText();
            TierBadgeText.Foreground = payload.IsAfterglow
                ? new SolidColorBrush(Color.FromArgb(235, 255, 219, 122))
                : new SolidColorBrush(Color.FromArgb(165, 255, 255, 255));
            TierBadge.Visibility = isCompact ? Visibility.Collapsed : Visibility.Visible;
        }

        EnglishText.Inlines.Clear();
        EnglishText.FontFamily = fontFamily;
        EnglishText.FontSize = isCompact ? Math.Max(14, fontSize * 0.92) : fontSize;
        EnglishText.LineHeight = (isCompact ? Math.Max(14, fontSize * 0.92) : fontSize) * 1.42;
        EnglishText.TextAlignment = isCompact ? TextAlignment.Left : TextAlignment.Center;

        var baseBrush = new SolidColorBrush(Color.FromArgb(248, 255, 255, 255));
        var highlightBrush = new SolidColorBrush(Color.FromRgb(255, 219, 122));

        foreach (var seg in payload.Segments)
        {
            var run = new Run(seg.Text)
            {
                Foreground = seg.IsHighlighted ? highlightBrush : baseBrush,
                FontWeight = seg.IsHighlighted ? FontWeights.SemiBold : FontWeights.Medium
            };
            EnglishText.Inlines.Add(run);
        }

        if (payload.IsStreaming)
        {
            EnglishText.Inlines.Add(new Run(" ▍") { Foreground = highlightBrush });
        }

        AnimateVisibility(true);
    }

    private void AnimateVisibility(bool show)
    {
        if (show)
        {
            CardBorder.Visibility = Visibility.Visible;
            var anim = new DoubleAnimation(_settings.Opacity, TimeSpan.FromMilliseconds(180));
            CardBorder.BeginAnimation(OpacityProperty, anim);
        }
        else if (CardBorder.Visibility == Visibility.Visible)
        {
            var anim = new DoubleAnimation(0.0, TimeSpan.FromMilliseconds(220));
            anim.Completed += (_, _) =>
            {
                if (!_pipeline.IsVisible || !_settings.IsEnabled)
                {
                    CardBorder.Visibility = Visibility.Collapsed;
                }
            };
            CardBorder.BeginAnimation(OpacityProperty, anim);
        }
    }

    [DllImport("user32.dll")]
    private static extern int GetWindowLong(IntPtr hwnd, int index);

    [DllImport("user32.dll")]
    private static extern int SetWindowLong(IntPtr hwnd, int index, int newStyle);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    [DllImport("user32.dll")]
    private static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
}
