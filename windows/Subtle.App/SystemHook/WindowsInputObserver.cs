using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Automation;
using System.Windows.Automation.Text;
using Subtle.Core.Engine;

namespace Subtle.App.SystemHook;

public sealed record FocusedSnapshot(
    string Clause,
    string RawLine,
    bool IsPasswordField,
    string? ProcessName,
    string? WindowTitle
);

public sealed class WindowsInputObserver : IDisposable
{
    private const int WH_KEYBOARD_LL = 13;
    private const int WM_KEYDOWN = 0x0100;
    private const int WM_SYSKEYDOWN = 0x0104;
    private const int VK_RETURN = 0x0D;
    private const int VK_SHIFT = 0x10;
    private const int VK_CONTROL = 0x11;
    private const int VK_MENU = 0x12;

    private delegate IntPtr LowLevelKeyboardProc(int nCode, IntPtr wParam, IntPtr lParam);

    private readonly TranslationPipeline _pipeline;
    private readonly LowLevelKeyboardProc _hookCallback;
    private readonly uint _ownProcessId = (uint)Environment.ProcessId;

    private IntPtr _hookId = IntPtr.Zero;
    private CancellationTokenSource? _coalesceCts;
    private CancellationTokenSource? _enterCts;

    private string _lastNonEmptyClause = "";
    private string _lastRawLine = "";
    private string? _lastProcessName;
    private string? _lastWindowTitle;
    private bool _isDisposed;

    public WindowsInputObserver(TranslationPipeline pipeline)
    {
        _pipeline = pipeline;
        _hookCallback = HookCallback;
    }

    public void Start()
    {
        if (_hookId != IntPtr.Zero) return;
        using var curProcess = Process.GetCurrentProcess();
        using var curModule = curProcess.MainModule;
        var moduleHandle = curModule is not null ? GetModuleHandle(curModule.ModuleName) : IntPtr.Zero;
        _hookId = SetWindowsHookEx(WH_KEYBOARD_LL, _hookCallback, moduleHandle, 0);
    }

    public void Stop()
    {
        if (_hookId != IntPtr.Zero)
        {
            UnhookWindowsHookEx(_hookId);
            _hookId = IntPtr.Zero;
        }
        Cancel(ref _coalesceCts);
        Cancel(ref _enterCts);
    }

    public void Dispose()
    {
        if (_isDisposed) return;
        _isDisposed = true;
        Stop();
    }

    private IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0 && (wParam == (IntPtr)WM_KEYDOWN || wParam == (IntPtr)WM_SYSKEYDOWN))
        {
            var vkCode = Marshal.ReadInt32(lParam);
            var ctrlDown = (GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;
            var altDown = (GetAsyncKeyState(VK_MENU) & 0x8000) != 0;
            var shiftDown = (GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0;

            if (!ctrlDown && !altDown && _pipeline.Settings.IsEnabled)
            {
                if (vkCode == VK_RETURN && !shiftDown)
                {
                    ScheduleEnterCheck();
                }
                else
                {
                    ScheduleCoalescedRead();
                }
            }
        }
        return CallNextHookEx(_hookId, nCode, wParam, lParam);
    }

    private void ScheduleCoalescedRead()
    {
        Cancel(ref _coalesceCts);
        var cts = new CancellationTokenSource();
        _coalesceCts = cts;

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(55, cts.Token);
                if (cts.IsCancellationRequested) return;
                var snap = ReadFocusedInput();
                if (snap is not null) DispatchSnapshot(snap);
            }
            catch (OperationCanceledException) { }
            catch { }
        });
    }

    private void ScheduleEnterCheck()
    {
        var candidateBeforeEnter = _lastNonEmptyClause;
        var procBefore = _lastProcessName;
        var titleBefore = _lastWindowTitle;

        Cancel(ref _enterCts);
        var cts = new CancellationTokenSource();
        _enterCts = cts;

        _ = Task.Run(async () =>
        {
            try
            {
                var preSnap = ReadFocusedInput();
                var candidate = !string.IsNullOrEmpty(preSnap?.Clause) ? preSnap!.Clause : candidateBeforeEnter;
                var proc = preSnap?.ProcessName ?? procBefore;
                var title = preSnap?.WindowTitle ?? titleBefore;

                await Task.Delay(85, cts.Token);
                if (cts.IsCancellationRequested) return;

                var after = ReadFocusedInput();
                var cleared = after is null || string.IsNullOrEmpty(after.Clause);
                var changedLine = after?.RawLine != _lastRawLine;

                if (!string.IsNullOrEmpty(candidate) && (cleared || changedLine))
                {
                    _pipeline.HandleCommitOrSend(candidate, proc, title);
                    _lastNonEmptyClause = "";
                    _lastRawLine = after?.RawLine ?? "";
                }
                else if (after is not null)
                {
                    DispatchSnapshot(after);
                }
            }
            catch (OperationCanceledException) { }
            catch { }
        });
    }

    private void DispatchSnapshot(FocusedSnapshot snap)
    {
        _lastProcessName = snap.ProcessName;
        _lastWindowTitle = snap.WindowTitle;

        if (snap.IsPasswordField)
        {
            _lastNonEmptyClause = "";
            _lastRawLine = "";
            _pipeline.HandleTypingUpdate("", snap.ProcessName, snap.WindowTitle, isPasswordField: true);
            return;
        }

        if (string.IsNullOrEmpty(snap.Clause) && !string.IsNullOrEmpty(_lastNonEmptyClause))
        {
            var committed = _lastNonEmptyClause;
            _lastNonEmptyClause = "";
            _lastRawLine = "";
            _pipeline.HandleCommitOrSend(committed, snap.ProcessName, snap.WindowTitle);
            return;
        }

        if (!string.IsNullOrEmpty(snap.Clause))
        {
            _lastNonEmptyClause = snap.Clause;
            _lastRawLine = snap.RawLine;
        }

        _pipeline.HandleTypingUpdate(snap.Clause, snap.ProcessName, snap.WindowTitle, isPasswordField: false);
    }

    private FocusedSnapshot? ReadFocusedInput()
    {
        var hwnd = GetForegroundWindow();
        if (hwnd == IntPtr.Zero) return null;

        GetWindowThreadProcessId(hwnd, out var pid);
        if (pid == 0 || pid == _ownProcessId)
        {
            // Skip observing Subtle's own window (Playground drives pipeline directly)
            return null;
        }

        string? processName = null;
        try
        {
            using var proc = Process.GetProcessById((int)pid);
            processName = proc.ProcessName;
        }
        catch { }

        var titleSb = new StringBuilder(256);
        _ = GetWindowText(hwnd, titleSb, titleSb.Capacity);
        var windowTitle = titleSb.ToString();

        try
        {
            var focused = AutomationElement.FocusedElement;
            if (focused is null) return null;

            if (focused.Current.IsPassword)
            {
                return new FocusedSnapshot("", "", true, processName, windowTitle);
            }

            string? textWindow = null;

            if (focused.TryGetCurrentPattern(TextPattern.Pattern, out var textPatObj) && textPatObj is TextPattern textPattern)
            {
                try
                {
                    var selections = textPattern.GetSelection();
                    if (selections is { Length: > 0 })
                    {
                        var caretRange = selections[0].Clone();
                        caretRange.MoveEndpointByUnit(TextPatternRangeEndpoint.Start, TextUnit.Character, -260);
                        textWindow = caretRange.GetText(260);
                    }
                    else
                    {
                        var doc = textPattern.DocumentRange.GetText(2000);
                        textWindow = doc.Length <= 260 ? doc : doc[^260..];
                    }
                }
                catch { }
            }

            if (textWindow is null &&
                focused.TryGetCurrentPattern(ValuePattern.Pattern, out var valPatObj) &&
                valPatObj is ValuePattern valuePattern)
            {
                var full = valuePattern.Current.Value ?? "";
                textWindow = full.Length <= 260 ? full : full[^260..];
            }

            if (textWindow is null) return null;

            var (rawLine, clause) = ExtractCurrentClause(textWindow);
            return new FocusedSnapshot(clause, rawLine, false, processName, windowTitle);
        }
        catch
        {
            return null;
        }
    }

    public static (string RawLine, string Clause) ExtractCurrentClause(string windowText)
    {
        if (string.IsNullOrEmpty(windowText)) return ("", "");
        if (windowText.EndsWith('\n') || windowText.EndsWith('\r')) return ("", "");

        var lastNl = windowText.LastIndexOfAny(['\n', '\r']);
        var line = lastNl >= 0 ? windowText[(lastNl + 1)..] : windowText;
        var trimmed = line.Trim();
        if (string.IsNullOrEmpty(trimmed)) return (line, "");

        const string boundaries = "。！？!?;；";
        var start = 0;
        for (var i = trimmed.Length - 2; i >= 0; i--)
        {
            if (boundaries.Contains(trimmed[i]))
            {
                start = i + 1;
                break;
            }
        }

        var clause = trimmed[start..].Trim();
        if (clause.Length > 180)
        {
            clause = clause[^180..];
        }
        return (line, clause);
    }

    private static void Cancel(ref CancellationTokenSource? cts)
    {
        if (cts is null) return;
        try { cts.Cancel(); } catch { }
        try { cts.Dispose(); } catch { }
        cts = null;
    }

    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern IntPtr SetWindowsHookEx(int idHook, LowLevelKeyboardProc lpfn, IntPtr hMod, uint dwThreadId);

    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool UnhookWindowsHookEx(IntPtr hhk);

    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);

    [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern IntPtr GetModuleHandle(string? lpModuleName);

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll")]
    private static extern short GetAsyncKeyState(int vKey);
}
