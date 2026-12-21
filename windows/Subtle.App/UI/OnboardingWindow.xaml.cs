using System.Windows;
using System.Windows.Media;

namespace Subtle.App.UI;

public partial class OnboardingWindow : Window
{
    private readonly Action _onFinish;
    private readonly Action _onOpenSettings;
    private int _page;

    public OnboardingWindow(Action onFinish, Action onOpenSettings)
    {
        InitializeComponent();
        _onFinish = onFinish;
        _onOpenSettings = onOpenSettings;
        RenderPage();
    }

    private void RenderPage()
    {
        Page0.Visibility = _page == 0 ? Visibility.Visible : Visibility.Collapsed;
        Page1.Visibility = _page == 1 ? Visibility.Visible : Visibility.Collapsed;
        Page2.Visibility = _page == 2 ? Visibility.Visible : Visibility.Collapsed;

        StyleDot(Dot0, _page == 0);
        StyleDot(Dot1, _page == 1);
        StyleDot(Dot2, _page == 2);

        PrevBtn.Visibility = _page > 0 ? Visibility.Visible : Visibility.Hidden;
        GoSettingsBtn.Visibility = _page == 2 ? Visibility.Visible : Visibility.Collapsed;
        NextBtn.Content = _page == 2 ? "开始使用" : "下一步";
    }

    private static void StyleDot(System.Windows.Controls.Border dot, bool active)
    {
        dot.Width = active ? 22 : 7;
        dot.Background = new SolidColorBrush(active ? Color.FromRgb(37, 99, 235) : Color.FromRgb(209, 213, 219));
    }

    private void PrevBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_page > 0)
        {
            _page--;
            RenderPage();
        }
    }

    private void NextBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_page < 2)
        {
            _page++;
            RenderPage();
        }
        else
        {
            _onFinish();
            Close();
        }
    }

    private void GoSettingsBtn_Click(object sender, RoutedEventArgs e)
    {
        _onFinish();
        Close();
        _onOpenSettings();
    }

    private void SkipBtn_Click(object sender, RoutedEventArgs e)
    {
        _onFinish();
        Close();
    }
}
