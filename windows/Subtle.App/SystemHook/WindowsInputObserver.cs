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
    private const int WM_GETTEXT = 0x000D;
    private const int WM_GETTEXTLENGTH = 0x000E;
    private const int GWL_STYLE = -16;
    private const int ES_PASSWORD = 0x0020;

    private const int VK_BACK = 0x08;
    private const int VK_RETURN = 0x0D;
    private const int VK_SHIFT = 0x10;
    private const int VK_CONTROL = 0x11;
    private const int VK_MENU = 0x12;
    private const int VK_DELETE = 0x2E;

    private delegate IntPtr LowLevelKeyboardProc(int nCode, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int Left, Top, Right, Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct GUITHREADINFO
    {
        public int cbSize;
        public int flags;
        public IntPtr hwndActive;
        public IntPtr hwndFocus;
        public IntPtr hwndCapture;
        public IntPtr hwndMenuOwner;
        public IntPtr hwndMoveSize;
        public IntPtr hwndCaret;
        public RECT rcCaret;
    }

    private readonly TranslationPipeline _pipeline;
    private readonly LowLevelKeyboardProc _hookCallback;
    private readonly uint _ownProcessId = (uint)Environment.ProcessId;
    private readonly SemaphoreSlim _readGate = new(1, 1);
    private readonly object _stateLock = new();

    private IntPtr _hookId = IntPtr.Zero;
    private CancellationTokenSource? _coalesceCts;
    private CancellationTokenSource? _enterCts;

    private string _lastNonEmptyClause = "";
    private string _lastRawLine = "";
    private string? _lastProcessName;
    private string? _lastWindowTitle;
    private DateTimeOffset _lastDeleteKeyTime = DateTimeOffset.MinValue;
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
        lock (_stateLock)
        {
            CancelLocked(ref _coalesceCts);
            CancelLocked(ref _enterCts);
        }
    }

    public void Dispose()
    {
        if (_isDisposed) return;
        _isDisposed = true;
        Stop();
        _readGate.Dispose();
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
                if (vkCode == VK_BACK || vkCode == VK_DELETE)
                {
                    lock (_stateLock)
                    {
                        _lastDeleteKeyTime = DateTimeOffset.UtcNow;
                    }
                }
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
        CancellationToken token;
        lock (_stateLock)
        {
            CancelLocked(ref _coalesceCts);
            var cts = new CancellationTokenSource();
            token = cts.Token;
            _coalesceCts = cts;
        }

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(38, token);
                if (token.IsCancellationRequested) return;
                var snap = await ReadFocusedInputSerializedAsync(token);
                if (snap is not null && !token.IsCancellationRequested)
                {
                    DispatchSnapshot(snap);
                }
            }
            catch (OperationCanceledException) { }
            catch { }
        });
    }

    private void ScheduleEnterCheck()
    {
        string candidateBeforeEnter;
        string? procBefore;
        string? titleBefore;
        string rawLineBefore;
        CancellationToken token;

        lock (_stateLock)
        {
            candidateBeforeEnter = _lastNonEmptyClause;
            procBefore = _lastProcessName;
            titleBefore = _lastWindowTitle;
            rawLineBefore = _lastRawLine;
            CancelLocked(ref _enterCts);
            var cts = new CancellationTokenSource();
            token = cts.Token;
            _enterCts = cts;
        }

        _ = Task.Run(async () =>
        {
            try
            {
                var preSnap = await ReadFocusedInputSerializedAsync(token);
                var candidate = !string.IsNullOrEmpty(preSnap?.Clause) ? preSnap!.Clause : candidateBeforeEnter;
                var proc = preSnap?.ProcessName ?? procBefore;
                var title = preSnap?.WindowTitle ?? titleBefore;
                var baselineRawLine = preSnap?.RawLine ?? rawLineBefore;

                await Task.Delay(65, token);
                if (token.IsCancellationRequested) return;

                var after = await ReadFocusedInputSerializedAsync(token);
                var sameWindow = after is null || IsSameWindow(proc, title, after.ProcessName, after.WindowTitle);
                var cleared = after is null || string.IsNullOrEmpty(after.Clause);
                var changedLine = after is not null && after.RawLine != baselineRawLine;

                if (!string.IsNullOrEmpty(candidate) && sameWindow && (cleared || changedLine))
                {
                    lock (_stateLock)
                    {
                        _lastNonEmptyClause = "";
                        _lastRawLine = after?.RawLine ?? "";
                        _lastProcessName = after?.ProcessName ?? proc;
                        _lastWindowTitle = after?.WindowTitle ?? title;
                    }
                    _pipeline.HandleCommitOrSend(candidate, proc, title);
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

    private async Task<FocusedSnapshot?> ReadFocusedInputSerializedAsync(CancellationToken ct)
    {
        if (!await _readGate.WaitAsync(150, ct))
        {
            return null;
        }
        try
        {
            return ReadFocusedInput();
        }
        finally
        {
            _readGate.Release();
        }
    }

    private void DispatchSnapshot(FocusedSnapshot snap)
    {
        string? commitCandidate = null;
        var treatAsPassword = false;

        lock (_stateLock)
        {
            var sameWindow = IsSameWindow(_lastProcessName, _lastWindowTitle, snap.ProcessName, snap.WindowTitle);
            _lastProcessName = snap.ProcessName;
            _lastWindowTitle = snap.WindowTitle;

            if (snap.IsPasswordField)
            {
                _lastNonEmptyClause = "";
                _lastRawLine = "";
                treatAsPassword = true;
            }
            else if (string.IsNullOrEmpty(snap.Clause) && !string.IsNullOrEmpty(_lastNonEmptyClause))
            {
                var committed = _lastNonEmptyClause;
                var wasRecentDelete = (DateTimeOffset.UtcNow - _lastDeleteKeyTime).TotalMilliseconds < 450;
                // Only treat an emptied box as "Send" when still in the same window/app
                var isLikelySend = sameWindow && !wasRecentDelete && PrivacyShield.ChineseCharacterCount(committed) >= 2;
                _lastNonEmptyClause = "";
                _lastRawLine = "";
                if (isLikelySend)
                {
                    commitCandidate = committed;
                }
            }
            else if (!string.IsNullOrEmpty(snap.Clause))
            {
                _lastNonEmptyClause = snap.Clause;
                _lastRawLine = snap.RawLine;
            }
        }

        if (treatAsPassword)
        {
            _pipeline.HandleTypingUpdate("", snap.ProcessName, snap.WindowTitle, isPasswordField: true);
            return;
        }

        if (commitCandidate is not null)
        {
            _pipeline.HandleCommitOrSend(commitCandidate, snap.ProcessName, snap.WindowTitle);
            return;
        }

        _pipeline.HandleTypingUpdate(snap.Clause, snap.ProcessName, snap.WindowTitle, isPasswordField: false);
    }

    private static bool IsSameWindow(string? prevProc, string? prevTitle, string? currProc, string? currTitle)
    {
        if (string.IsNullOrEmpty(prevProc) || string.IsNullOrEmpty(currProc))
        {
            return false;
        }
        return string.Equals(prevProc, currProc, StringComparison.OrdinalIgnoreCase) &&
               string.Equals(prevTitle ?? "", currTitle ?? "", StringComparison.Ordinal);
    }

    private FocusedSnapshot? ReadFocusedInput()
    {
        var hwnd = GetForegroundWindow();
        if (hwnd == IntPtr.Zero) return null;

        var threadId = GetWindowThreadProcessId(hwnd, out var pid);
        if (pid == 0 || pid == _ownProcessId)
        {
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

        // Strategy 1 & 2: UI Automation (Chrome, Edge, VS Code, Electron, Word, Notepad, modern WeChat/Feishu)
        string? textWindow = null;
        try
        {
            var focused = AutomationElement.FocusedElement;
            if (focused is not null)
            {
                if (focused.Current.IsPassword)
                {
                    return new FocusedSnapshot("", "", true, processName, windowTitle);
                }

                if (focused.TryGetCurrentPattern(TextPattern.Pattern, out var textPatObj) &&
                    textPatObj is TextPattern textPattern)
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

                if (string.IsNullOrEmpty(textWindow) &&
                    focused.TryGetCurrentPattern(ValuePattern.Pattern, out var valPatObj) &&
                    valPatObj is ValuePattern valuePattern)
                {
                    var full = valuePattern.Current.Value ?? "";
                    textWindow = full.Length <= 260 ? full : full[^260..];
                }
            }
        }
        catch { }

        // Strategy 3: Native Win32 focused child HWND fallback (classic Win32 Edit/RichEdit, older chat clients)
        if (string.IsNullOrEmpty(textWindow) && threadId != 0)
        {
            var (win32Text, isWin32Password) = ReadFocusedWin32Control(threadId);
            if (isWin32Password)
            {
                return new FocusedSnapshot("", "", true, processName, windowTitle);
            }
            if (!string.IsNullOrEmpty(win32Text))
            {
                textWindow = win32Text.Length <= 260 ? win32Text : win32Text[^260..];
            }
        }

        if (textWindow is null) return null;

        var (rawLine, clause) = ExtractCurrentClause(textWindow);
        return new FocusedSnapshot(clause, rawLine, false, processName, windowTitle);
    }

    private static (string? Text, bool IsPassword) ReadFocusedWin32Control(uint threadId)
    {
        try
        {
            var gti = new GUITHREADINFO { cbSize = Marshal.SizeOf<GUITHREADINFO>() };
            if (!GetGUIThreadInfo(threadId, ref gti) || gti.hwndFocus == IntPtr.Zero)
            {
                return (null, false);
            }

            var style = GetWindowLong(gti.hwndFocus, GWL_STYLE);
            if ((style & ES_PASSWORD) != 0)
            {
                return (null, true);
            }

            if (SendMessageTimeout(gti.hwndFocus, WM_GETTEXTLENGTH, IntPtr.Zero, IntPtr.Zero, 0x0002, 120, out var lenPtr) == IntPtr.Zero)
            {
                return (null, false);
            }

            var len = (int)lenPtr;
            if (len <= 0 || len > 16384)
            {
                return ("", false);
            }

            var sb = new StringBuilder(len + 2);
            if (SendMessageTimeout(gti.hwndFocus, WM_GETTEXT, (IntPtr)(len + 1), sb, 0x0002, 120, out _) == IntPtr.Zero)
            {
                return (null, false);
            }

            return (sb.ToString(), false);
        }
        catch
        {
            return (null, false);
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

    private static void CancelLocked(ref CancellationTokenSource? cts)
    {
        if (cts is null) return;
        var prev = cts;
        cts = null;
        try { prev.Cancel(); } catch { }
        try { prev.Dispose(); } catch { }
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

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetGUIThreadInfo(uint idThread, ref GUITHREADINFO lpgui);

    [DllImport("user32.dll")]
    private static extern int GetWindowLong(IntPtr hwnd, int index);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr SendMessageTimeout(
        IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam,
        uint fuFlags, uint uTimeout, out IntPtr lpdwResult);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr SendMessageTimeout(
        IntPtr hWnd, int msg, IntPtr wParam, StringBuilder lParam,
        uint fuFlags, uint uTimeout, out IntPtr lpdwResult);
}
