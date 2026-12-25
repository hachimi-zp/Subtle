using System.ComponentModel;
using System.IO;
using System.Windows;
using Subtle.App.SystemHook;
using Subtle.App.UI;
using Subtle.Core.Engine;
using Subtle.Core.Models;
using Drawing = System.Drawing;
using WinForms = System.Windows.Forms;

namespace Subtle.App;

public partial class App : Application
{
    private Mutex? _singleInstanceMutex;
    private WinForms.NotifyIcon? _trayIcon;
    private WinForms.ToolStripMenuItem? _toggleMenuItem;

    public AppSettings Settings { get; private set; } = null!;
    public LocalLexicon Lexicon { get; private set; } = null!;
    public TranslationPipeline Pipeline { get; private set; } = null!;
    private WindowsInputObserver? _inputObserver;
    private SubtitleOverlayWindow? _overlayWindow;
    private MainWindow? _mainWindow;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        _singleInstanceMutex = new Mutex(true, @"Global\Subtle_App_SingleInstance", out var isNew);
        if (!isNew)
        {
            Shutdown();
            return;
        }

        var sharedDir = ResolveSharedDirectory();
        Settings = AppSettings.Load();
        Lexicon = new LocalLexicon();
        Lexicon.Load(
            sharedDir is not null ? Path.Combine(sharedDir, "dictionary.tsv") : null,
            sharedDir is not null ? Path.Combine(sharedDir, "phrases.json") : null,
            sharedDir is not null ? Path.Combine(sharedDir, "stopwords.json") : null);

        var sceneDetector = new AppSceneDetector(sharedDir is not null ? Path.Combine(sharedDir, "app_scenes.json") : null);
        var llmTranslator = new LLMTranslator(sharedDir is not null ? Path.Combine(sharedDir, "prompts.json") : null);

        Pipeline = new TranslationPipeline(Settings, Lexicon, sceneDetector, new FreeOnlineTranslator(), llmTranslator);
        Settings.PropertyChanged += OnSettingsPropertyChanged;

        _overlayWindow = new SubtitleOverlayWindow(Pipeline, Settings);
        _overlayWindow.Show();

        _inputObserver = new WindowsInputObserver(Pipeline);
        _inputObserver.Start();

        SetupTrayIcon();
        ShowMainWindow();
    }

    public void ShowMainWindow()
    {
        if (_mainWindow is null)
        {
            _mainWindow = new MainWindow(this);
        }
        if (!_mainWindow.IsVisible)
        {
            _mainWindow.Show();
        }
        if (_mainWindow.WindowState == WindowState.Minimized)
        {
            _mainWindow.WindowState = WindowState.Normal;
        }
        _mainWindow.Activate();
    }

    public void OpenSettings(int initialSection = 0)
    {
        ShowMainWindow();
        var dlg = new SettingsWindow(Settings, Pipeline, initialSection)
        {
            Owner = _mainWindow
        };
        dlg.ShowDialog();
    }

    public void OpenOnboarding()
    {
        ShowMainWindow();
        var dlg = new OnboardingWindow(
            onFinish: () => Settings.HasCompletedOnboarding = true,
            onOpenSettings: () => OpenSettings(0))
        {
            Owner = _mainWindow
        };
        dlg.ShowDialog();
    }

    private void SetupTrayIcon()
    {
        var menu = new WinForms.ContextMenuStrip();
        menu.Items.Add("打开主界面", null, (_, _) => Dispatcher.Invoke(ShowMainWindow));
        menu.Items.Add("偏好设置…", null, (_, _) => Dispatcher.Invoke(() => OpenSettings(0)));
        menu.Items.Add("新手引导", null, (_, _) => Dispatcher.Invoke(OpenOnboarding));
        menu.Items.Add(new WinForms.ToolStripSeparator());
        menu.Items.Add("预览底部字幕效果", null, (_, _) => Dispatcher.Invoke(() => Pipeline.ShowPreviewSample()));
        menu.Items.Add("复制当前英文字幕 (Alt+Shift+C)", null, (_, _) => Dispatcher.Invoke(() =>
        {
            var en = Pipeline.CurrentPlainEnglish();
            if (!string.IsNullOrEmpty(en))
            {
                try
                {
                    Clipboard.SetText(en);
                    Pipeline.FlashActionToast("已复制 ✓");
                }
                catch { }
            }
        }));
        menu.Items.Add("一句收藏当前表达 (Alt+Shift+S)", null, (_, _) => Dispatcher.Invoke(() => Pipeline.SaveCurrentExpression()));
        menu.Items.Add("我的表达库与每周回顾", null, (_, _) => Dispatcher.Invoke(() => OpenSettings(3)));
        menu.Items.Add("隐藏当前字幕", null, (_, _) => Dispatcher.Invoke(() => Pipeline.HideImmediately()));
        menu.Items.Add(new WinForms.ToolStripSeparator());

        _toggleMenuItem = new WinForms.ToolStripMenuItem(Settings.IsEnabled ? "暂停字幕显示" : "恢复字幕显示");
        _toggleMenuItem.Click += (_, _) => Dispatcher.Invoke(() =>
        {
            Settings.IsEnabled = !Settings.IsEnabled;
            if (_toggleMenuItem is not null)
            {
                _toggleMenuItem.Text = Settings.IsEnabled ? "暂停字幕显示" : "恢复字幕显示";
            }
        });
        menu.Items.Add(_toggleMenuItem);

        menu.Items.Add(new WinForms.ToolStripSeparator());
        menu.Items.Add("退出 Subtle 潜幕", null, (_, _) => Dispatcher.Invoke(Shutdown));

        Drawing.Icon? appIcon = null;
        try
        {
            var exePath = Environment.ProcessPath;
            if (!string.IsNullOrEmpty(exePath) && File.Exists(exePath))
            {
                appIcon = Drawing.Icon.ExtractAssociatedIcon(exePath);
            }
        }
        catch { }

        _trayIcon = new WinForms.NotifyIcon
        {
            Icon = appIcon ?? Drawing.SystemIcons.Application,
            Text = "Subtle 潜幕 · 双语打字电影字幕",
            Visible = true,
            ContextMenuStrip = menu
        };
        _trayIcon.DoubleClick += (_, _) => Dispatcher.Invoke(ShowMainWindow);
    }

    private void OnSettingsPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName != nameof(AppSettings.IsEnabled)) return;
        if (!Settings.IsEnabled)
        {
            Pipeline.ClearContextHistory();
            Pipeline.HideImmediately();
        }
        else
        {
            Pipeline.RefreshActiveDisplayTimer();
        }
        Dispatcher.BeginInvoke(() =>
        {
            if (_toggleMenuItem is not null)
            {
                _toggleMenuItem.Text = Settings.IsEnabled ? "暂停字幕显示" : "恢复字幕显示";
            }
        });
    }

    protected override void OnExit(ExitEventArgs e)
    {
        if (Settings is not null)
        {
            Settings.PropertyChanged -= OnSettingsPropertyChanged;
        }
        _inputObserver?.Dispose();
        if (_trayIcon is not null)
        {
            _trayIcon.Visible = false;
            _trayIcon.Dispose();
        }
        _singleInstanceMutex?.ReleaseMutex();
        _singleInstanceMutex?.Dispose();
        base.OnExit(e);
    }

    private static string? ResolveSharedDirectory()
    {
        var baseCandidate = Path.Combine(AppContext.BaseDirectory, "shared");
        if (File.Exists(Path.Combine(baseCandidate, "phrases.json")))
        {
            return baseCandidate;
        }

        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        for (var i = 0; i < 6 && dir is not null; i++)
        {
            var probe = Path.Combine(dir.FullName, "shared");
            if (File.Exists(Path.Combine(probe, "phrases.json")))
            {
                return probe;
            }
            dir = dir.Parent;
        }
        return null;
    }
}
