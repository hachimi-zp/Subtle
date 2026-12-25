using Subtle.Core.Models;

namespace Subtle.Core.Engine;

public sealed class TranslationPipeline
{
    public AppSettings Settings { get; }
    public LocalLexicon Lexicon { get; }
    public AppSceneDetector SceneDetector { get; }
    public FreeOnlineTranslator FreeOnlineTranslator { get; }
    public LLMTranslator LlmTranslator { get; }
    public PersonalVault Vault { get; }

    public SubtitlePayload? CurrentSubtitle
    {
        get { lock (_stateLock) return _currentSubtitle; }
    }

    public bool IsVisible
    {
        get { lock (_stateLock) return _isVisible; }
    }

    public SceneKind ActiveScene
    {
        get { lock (_stateLock) return _activeScene; }
    }

    public string? LastLlmError
    {
        get { lock (_stateLock) return _lastLlmError; }
    }

    public string? ActionToast
    {
        get { lock (_stateLock) return _actionToast; }
    }

    public event Action<SubtitlePayload?, bool>? StateChanged;
    public event Action<string?>? ToastChanged;

    private readonly object _stateLock = new();
    private SubtitlePayload? _currentSubtitle;
    private bool _isVisible;
    private SceneKind _activeScene = SceneKind.General;
    private string? _lastLlmError;
    private string? _actionToast;

    private CancellationTokenSource? _pauseCts;
    private CancellationTokenSource? _sentenceCts;
    private CancellationTokenSource? _hideCts;
    private CancellationTokenSource? _toastCts;
    private long _sentenceGeneration;

    private string _lastProcessedClause = "";
    private string _lastTranslatedSentence = "";
    private string? _lastRecalledVaultId;
    private bool _isCommitInFlight;
    private string _activeAppKey = "";

    private readonly List<ContextTurn> _contextHistory = new();
    private readonly object _contextLock = new();
    private string _contextAppKey = "";
    private DateTimeOffset _contextLastUpdated = DateTimeOffset.MinValue;

    public TranslationPipeline(
        AppSettings settings,
        LocalLexicon lexicon,
        AppSceneDetector sceneDetector,
        FreeOnlineTranslator? freeOnlineTranslator = null,
        LLMTranslator? llmTranslator = null,
        PersonalVault? vault = null)
    {
        Settings = settings;
        Lexicon = lexicon;
        SceneDetector = sceneDetector;
        FreeOnlineTranslator = freeOnlineTranslator ?? new FreeOnlineTranslator();
        LlmTranslator = llmTranslator ?? new LLMTranslator(null);
        Vault = vault ?? new PersonalVault();
    }

    public void ClearContextHistory()
    {
        lock (_contextLock)
        {
            _contextHistory.Clear();
            _contextAppKey = "";
            _contextLastUpdated = DateTimeOffset.MinValue;
        }
    }

    public void HandleTypingUpdate(
        string rawClause,
        string? processName,
        string? windowTitle,
        bool isPasswordField,
        bool bypassWhitelist = false)
    {
        if (!Settings.IsEnabled)
        {
            ClearContextHistory();
            HideImmediately();
            return;
        }

        var allowed = bypassWhitelist
            ? !SceneDetector.IsIgnored(processName)
            : SceneDetector.IsAllowed(processName, windowTitle, Settings.UseAppWhitelist, Settings.ParsedWhitelistEntries);

        if (isPasswordField || !allowed)
        {
            ClearContextHistory();
            HideImmediately();
            return;
        }

        var clause = (rawClause ?? "").Trim();
        if (string.IsNullOrEmpty(clause))
        {
            Lexicon.FinishPhraseUtterance();
            Vault.FinishUtterance();
            lock (_stateLock)
            {
                _lastProcessedClause = "";
                _lastRecalledVaultId = null;
                if (_isCommitInFlight || _currentSubtitle?.IsAfterglow == true || Settings.KeepSubtitlePinned)
                {
                    return;
                }
                ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
            }
            return;
        }

        if (LooksLikePinyinComposing(clause))
        {
            return;
        }

        if (!PrivacyShield.ContainsChinese(clause))
        {
            lock (_stateLock)
            {
                if (_isCommitInFlight || _currentSubtitle?.IsAfterglow == true || Settings.KeepSubtitlePinned)
                {
                    return;
                }
                ScheduleIdleHideLocked(Math.Min(2.0, Settings.DisplayDurationSeconds));
            }
            return;
        }

        if (PrivacyShield.IsSensitiveText(clause))
        {
            ClearContextHistory();
            HideImmediately();
            return;
        }

        var scene = Settings.EnableSceneAdaptation
            ? SceneDetector.Detect(processName, windowTitle)
            : SceneKind.General;

        lock (_stateLock)
        {
            _activeScene = scene;
            _activeAppKey = processName ?? windowTitle ?? "";

            if (clause == _lastProcessedClause) return;
            _lastProcessedClause = clause;

            _isCommitInFlight = false;
            CancelTimerLocked(ref _hideCts);
            CancelTimerLocked(ref _pauseCts);
        }

        // Step 0: Personal Vault natural reappearance (< 1ms)
        var recalled = Vault.MatchForNaturalRecall(clause);
        if (recalled is not null)
        {
            string? idToMarkRecalled = null;
            (SubtitlePayload? Payload, bool Visible)? change;
            lock (_stateLock)
            {
                CancelSentenceLocked();
                change = SetStateLocked(SubtitlePayload.Create(recalled.Expression.Chinese, recalled.Expression.English, DisplayTier.Saved, scene), true);
                if (_lastRecalledVaultId != recalled.Expression.Id)
                {
                    _lastRecalledVaultId = recalled.Expression.Id;
                    idToMarkRecalled = recalled.Expression.Id;
                }
                _lastTranslatedSentence = clause;
                ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
            }
            RaiseStateChanged(change);
            if (idToMarkRecalled is not null)
            {
                Vault.MarkRecalled(idToMarkRecalled);
            }
            return;
        }

        // L1 Curated colloquial phrase bank
        var phrase = Lexicon.MatchPhrase(clause);
        if (phrase is not null)
        {
            (SubtitlePayload? Payload, bool Visible)? change;
            lock (_stateLock)
            {
                CancelSentenceLocked();
                change = SetStateLocked(SubtitlePayload.Create(phrase.Chinese, phrase.EnglishVariant, DisplayTier.Phrase, scene), true);
                _lastTranslatedSentence = clause;
                ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
            }
            RaiseStateChanged(change);
            return;
        }

        // L1 Trailing word lookup
        var word = Lexicon.MatchTrailingWord(clause, Settings.EnableStopwordFilter);
        if (word is not null)
        {
            (SubtitlePayload? Payload, bool Visible)? change = null;
            lock (_stateLock)
            {
                if (_lastTranslatedSentence != clause)
                {
                    change = SetStateLocked(SubtitlePayload.Create(word.Chinese, word.Gloss, DisplayTier.Word, scene), true);
                    ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
                }
            }
            RaiseStateChanged(change);
        }

        // Sentence translation on punctuation or pause debounce
        if (PrivacyShield.ChineseCharacterCount(clause) >= 3)
        {
            var endedByPunct = EndsWithSentencePunctuation(clause);
            var usingFreeOnline = !Settings.LocalOnlyMode && !Settings.IsLlmConfigured && Settings.EnableFreeOnlineFallback;
            var minPause = usingFreeOnline ? Math.Max(Settings.PauseTriggerMs, 850) : Settings.PauseTriggerMs;
            var delayMs = endedByPunct ? 120 : (int)Math.Max(260, minPause);
            lock (_stateLock)
            {
                ScheduleSentenceTranslationLocked(clause, scene, delayMs, isAfterglow: false);
            }
        }
    }

    public void HandleCommitOrSend(
        string committedClause,
        string? processName,
        string? windowTitle,
        bool bypassWhitelist = false)
    {
        if (!Settings.IsEnabled) return;
        var allowed = bypassWhitelist
            ? !SceneDetector.IsIgnored(processName)
            : SceneDetector.IsAllowed(processName, windowTitle, Settings.UseAppWhitelist, Settings.ParsedWhitelistEntries);
        if (!allowed) return;

        var clause = (committedClause ?? "").Trim();
        if (string.IsNullOrEmpty(clause) || !PrivacyShield.ContainsChinese(clause))
        {
            return;
        }
        if (PrivacyShield.IsSensitiveText(clause))
        {
            ClearContextHistory();
            HideImmediately();
            return;
        }

        var scene = Settings.EnableSceneAdaptation
            ? SceneDetector.Detect(processName, windowTitle)
            : SceneKind.General;
        var appKey = processName ?? windowTitle ?? "";

        lock (_stateLock)
        {
            _activeScene = scene;
            _activeAppKey = appKey;
            _isCommitInFlight = true;
            CancelTimerLocked(ref _pauseCts);
            CancelTimerLocked(ref _hideCts);
        }

        var recalled = Vault.MatchForNaturalRecall(clause);
        if (recalled is not null)
        {
            string? idToMarkRecalled = null;
            (SubtitlePayload? Payload, bool Visible)? change;
            lock (_stateLock)
            {
                CancelSentenceLocked();
                var payload = SubtitlePayload.Create(recalled.Expression.Chinese, recalled.Expression.English, DisplayTier.Saved, scene, isAfterglow: true);
                change = SetStateLocked(payload, true);
                if (_lastRecalledVaultId != recalled.Expression.Id)
                {
                    idToMarkRecalled = recalled.Expression.Id;
                }
                _lastProcessedClause = "";
                _lastRecalledVaultId = null;
                _lastTranslatedSentence = clause;
                ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
            }
            RaiseStateChanged(change);
            if (idToMarkRecalled is not null)
            {
                Vault.MarkRecalled(idToMarkRecalled);
            }
            RecordContextTurn(recalled.Expression.Chinese, recalled.Expression.PlainEnglish, appKey);
            Vault.FinishUtterance();
            Lexicon.FinishPhraseUtterance();
            return;
        }

        var phrase = Lexicon.MatchPhrase(clause);
        if (phrase is not null)
        {
            var payload = SubtitlePayload.Create(phrase.Chinese, phrase.EnglishVariant, DisplayTier.Phrase, scene, isAfterglow: true);
            (SubtitlePayload? Payload, bool Visible)? change;
            lock (_stateLock)
            {
                CancelSentenceLocked();
                change = SetStateLocked(payload, true);
                _lastProcessedClause = "";
                _lastRecalledVaultId = null;
                _lastTranslatedSentence = clause;
                ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
            }
            RaiseStateChanged(change);
            RecordContextTurn(phrase.Chinese, string.Concat(payload.Segments.Select(s => s.Text)), appKey);
            Lexicon.FinishPhraseUtterance();
            Vault.FinishUtterance();
            return;
        }

        Lexicon.FinishPhraseUtterance();
        Vault.FinishUtterance();

        (SubtitlePayload? Payload, bool Visible)? immediateChange = null;
        var shouldReturnEarly = false;
        lock (_stateLock)
        {
            _lastProcessedClause = "";
            _lastRecalledVaultId = null;

            if (_lastTranslatedSentence == clause && _currentSubtitle is { } existing &&
                existing.Tier is DisplayTier.IdiomaticSentence or DisplayTier.OnlineSentence)
            {
                immediateChange = SetStateLocked(existing with { IsAfterglow = true, IsStreaming = false, Scene = scene }, true);
                ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
                shouldReturnEarly = true;
            }
        }
        if (shouldReturnEarly)
        {
            RaiseStateChanged(immediateChange);
            return;
        }

        var cleaned = LocalLexicon.NormalizeClause(clause);
        if (PrivacyShield.ChineseCharacterCount(cleaned) <= 4)
        {
            var directWord = Lexicon.MatchTrailingWord(cleaned, filterStopwords: false);
            if (directWord is not null && directWord.Chinese == cleaned)
            {
                (SubtitlePayload? Payload, bool Visible)? change;
                lock (_stateLock)
                {
                    CancelSentenceLocked();
                    change = SetStateLocked(SubtitlePayload.Create(directWord.Chinese, directWord.Gloss, DisplayTier.Word, scene, isAfterglow: true), true);
                    _lastTranslatedSentence = clause;
                    ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
                }
                RaiseStateChanged(change);
                return;
            }
        }

        var willRunAsync = Settings.IsLlmConfigured || (!Settings.LocalOnlyMode && Settings.EnableFreeOnlineFallback);
        if (willRunAsync)
        {
            var previewWord = Lexicon.MatchTrailingWord(cleaned, filterStopwords: false);
            (SubtitlePayload? Payload, bool Visible)? previewChange = null;
            lock (_stateLock)
            {
                if (previewWord is not null)
                {
                    previewChange = SetStateLocked(SubtitlePayload.Create(cleaned, previewWord.Gloss, DisplayTier.Word, scene, isAfterglow: true, isStreaming: true), true);
                }
                else if (!_isVisible)
                {
                    previewChange = SetStateLocked(SubtitlePayload.Create(cleaned, "Translating…", DisplayTier.OnlineSentence, scene, isAfterglow: true, isStreaming: true), true);
                }
            }
            RaiseStateChanged(previewChange);
        }

        _ = RunSentenceTranslationAsync(clause, scene, isAfterglow: true);
    }

    public bool SaveCurrentExpression()
    {
        SubtitlePayload? sub;
        lock (_stateLock)
        {
            if (!_isVisible || _currentSubtitle is null) return false;
            sub = _currentSubtitle;
        }
        var plain = ExtractPlainEnglish(sub);
        if (string.IsNullOrEmpty(plain)) return false;
        var added = Vault.SaveExpression(sub.SourceChinese, sub.EnglishRaw, sub.Scene);
        FlashActionToast(added ? "已收藏 ★" : "已在表达库 ★");
        return added;
    }

    public void HideImmediately()
    {
        (SubtitlePayload? Payload, bool Visible)? change;
        lock (_stateLock)
        {
            _isCommitInFlight = false;
            CancelTimerLocked(ref _pauseCts);
            CancelSentenceLocked();
            CancelTimerLocked(ref _hideCts);
            _lastProcessedClause = "";
            _lastRecalledVaultId = null;
            change = SetStateLocked(_currentSubtitle, false);
        }
        RaiseStateChanged(change);
    }

    public void RefreshActiveDisplayTimer()
    {
        lock (_stateLock)
        {
            if (!_isVisible) return;
            ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
        }
    }

    public void ShowPreviewSample()
    {
        const string sample = "这件事我来兜底";
        var phrase = Lexicon.MatchPhrase(sample);
        var en = phrase?.EnglishVariant ?? "I've [[got this covered]].";
        Lexicon.FinishPhraseUtterance();
        (SubtitlePayload? Payload, bool Visible)? change;
        lock (_stateLock)
        {
            CancelSentenceLocked();
            _isCommitInFlight = true;
            change = SetStateLocked(SubtitlePayload.Create(sample, en, DisplayTier.Phrase, SceneKind.Work, isAfterglow: true), true);
            ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
        }
        RaiseStateChanged(change);
    }

    public string? CurrentPlainEnglish()
    {
        SubtitlePayload? sub;
        lock (_stateLock)
        {
            if (!_isVisible || _currentSubtitle is null) return null;
            sub = _currentSubtitle;
        }
        return ExtractPlainEnglish(sub);
    }

    private static string? ExtractPlainEnglish(SubtitlePayload sub)
    {
        var plain = string.Concat(sub.Segments.Select(s => s.Text)).Trim();
        if (string.IsNullOrEmpty(plain) || plain == "Translating…") return null;
        return plain;
    }

    public void FlashActionToast(string message)
    {
        CancellationTokenSource cts;
        CancellationToken token;
        lock (_stateLock)
        {
            CancelTimerLocked(ref _toastCts);
            _actionToast = message;
            cts = new CancellationTokenSource();
            token = cts.Token;
            _toastCts = cts;
        }
        ToastChanged?.Invoke(message);

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(1400, token);
                var cleared = false;
                lock (_stateLock)
                {
                    if (token.IsCancellationRequested || !ReferenceEquals(_toastCts, cts)) return;
                    _actionToast = null;
                    cleared = true;
                }
                if (cleared)
                {
                    ToastChanged?.Invoke(null);
                }
            }
            catch (OperationCanceledException) { }
        });
    }

    public IReadOnlyList<ContextTurn> ActiveContextTurns(string appKey)
    {
        if (!Settings.EnableContextMemory)
        {
            ClearContextHistory();
            return Array.Empty<ContextTurn>();
        }
        lock (_contextLock)
        {
            if (appKey != _contextAppKey || (DateTimeOffset.UtcNow - _contextLastUpdated).TotalSeconds > 180)
            {
                return Array.Empty<ContextTurn>();
            }
            return _contextHistory.ToList();
        }
    }

    public void RecordContextTurn(string chinese, string english, string appKey)
    {
        if (!Settings.EnableContextMemory) return;
        var zh = (chinese ?? "").Trim();
        var en = (english ?? "").Trim();
        if (string.IsNullOrEmpty(zh) || string.IsNullOrEmpty(en) || PrivacyShield.IsSensitiveText(zh))
        {
            return;
        }
        lock (_contextLock)
        {
            var now = DateTimeOffset.UtcNow;
            if (appKey != _contextAppKey || (now - _contextLastUpdated).TotalSeconds > 180)
            {
                _contextHistory.Clear();
                _contextAppKey = appKey;
            }
            if (_contextHistory.Count > 0 && _contextHistory[^1].Chinese == zh)
            {
                _contextHistory[^1] = new ContextTurn(zh, en);
            }
            else
            {
                _contextHistory.Add(new ContextTurn(zh, en));
                while (_contextHistory.Count > 2)
                {
                    _contextHistory.RemoveAt(0);
                }
            }
            _contextLastUpdated = now;
        }
    }

    private void ScheduleSentenceTranslationLocked(string clause, SceneKind scene, int delayMs, bool isAfterglow)
    {
        CancelTimerLocked(ref _pauseCts);
        var cts = new CancellationTokenSource();
        var token = cts.Token;
        _pauseCts = cts;

        _ = Task.Run(async () =>
        {
            try
            {
                if (delayMs > 0) await Task.Delay(delayMs, token);
                if (token.IsCancellationRequested) return;
                await RunSentenceTranslationAsync(clause, scene, isAfterglow);
            }
            catch (OperationCanceledException) { }
        });
    }

    private async Task RunSentenceTranslationAsync(string clause, SceneKind scene, bool isAfterglow)
    {
        var cleanedSource = LocalLexicon.NormalizeClause(clause);
        if (string.IsNullOrEmpty(cleanedSource)) return;

        CancellationToken ct;
        long gen;
        string appKey;
        lock (_stateLock)
        {
            CancelSentenceLocked();
            CancelTimerLocked(ref _hideCts);
            gen = _sentenceGeneration;
            var cts = new CancellationTokenSource();
            ct = cts.Token;
            _sentenceCts = cts;
            appKey = _activeAppKey;
        }

        // Tier L3: AI LLM idiomatic translation (blocked in LocalOnlyMode unless local loopback Ollama)
        if (Settings.IsLlmConfigured)
        {
            var config = new LLMConfig(Settings.LlmBaseUrl, Settings.LlmModel, Settings.LlmApiKey);
            var ctxTurns = ActiveContextTurns(appKey);
            try
            {
                var receivedAny = false;
                var latest = "";
                await foreach (var partial in LlmTranslator.StreamTranslateAsync(cleanedSource, scene, config, ctxTurns, ct))
                {
                    if (ct.IsCancellationRequested) return;
                    if (!string.IsNullOrEmpty(partial))
                    {
                        receivedAny = true;
                        latest = partial;
                        (SubtitlePayload? Payload, bool Visible)? change;
                        lock (_stateLock)
                        {
                            if (ct.IsCancellationRequested || gen != _sentenceGeneration) return;
                            change = SetStateLocked(SubtitlePayload.Create(cleanedSource, partial, DisplayTier.IdiomaticSentence, scene, isAfterglow, isStreaming: true), true);
                        }
                        RaiseStateChanged(change);
                    }
                }
                if (receivedAny && !ct.IsCancellationRequested)
                {
                    var finalPayload = SubtitlePayload.Create(cleanedSource, latest, DisplayTier.IdiomaticSentence, scene, isAfterglow, isStreaming: false);
                    (SubtitlePayload? Payload, bool Visible)? change;
                    lock (_stateLock)
                    {
                        if (ct.IsCancellationRequested || gen != _sentenceGeneration) return;
                        _lastLlmError = null;
                        _lastTranslatedSentence = clause;
                        change = SetStateLocked(finalPayload, true);
                        ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
                    }
                    RaiseStateChanged(change);
                    RecordContextTurn(cleanedSource, string.Concat(finalPayload.Segments.Select(s => s.Text)), appKey);
                    return;
                }
            }
            catch (OperationCanceledException)
            {
                return;
            }
            catch (Exception ex)
            {
                lock (_stateLock)
                {
                    if (gen == _sentenceGeneration)
                    {
                        _lastLlmError = ex.Message;
                    }
                }
            }
        }

        // Tier L2.5: Enhanced free online sentence fallback (respects LocalOnlyMode!)
        if (!Settings.LocalOnlyMode && Settings.EnableFreeOnlineFallback)
        {
            try
            {
                var translated = await ColloquialEnhancer.TranslateEnhancedAsync(
                    cleanedSource,
                    Lexicon,
                    piece => FreeOnlineTranslator.TranslateAsync(piece, ct));

                if (!string.IsNullOrEmpty(translated) && !ct.IsCancellationRequested)
                {
                    (SubtitlePayload? Payload, bool Visible)? change;
                    lock (_stateLock)
                    {
                        if (ct.IsCancellationRequested || gen != _sentenceGeneration) return;
                        _lastTranslatedSentence = clause;
                        change = SetStateLocked(SubtitlePayload.Create(cleanedSource, translated, DisplayTier.OnlineSentence, scene, isAfterglow, isStreaming: false), true);
                        ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
                    }
                    RaiseStateChanged(change);
                    return;
                }
            }
            catch (OperationCanceledException)
            {
                return;
            }
            catch { }
        }

        // Pure offline keyword gloss fallback
        if (!ct.IsCancellationRequested)
        {
            var kw = Lexicon.ExtractSentenceKeywordsGloss(cleanedSource);
            (SubtitlePayload? Payload, bool Visible)? change = null;
            lock (_stateLock)
            {
                if (ct.IsCancellationRequested || gen != _sentenceGeneration) return;
                if (!string.IsNullOrEmpty(kw))
                {
                    _lastTranslatedSentence = clause;
                    change = SetStateLocked(SubtitlePayload.Create(cleanedSource, kw, DisplayTier.Word, scene, isAfterglow, isStreaming: false), true);
                    ScheduleIdleHideLocked(Settings.DisplayDurationSeconds);
                }
                else if (_currentSubtitle?.EnglishRaw == "Translating…")
                {
                    _isCommitInFlight = false;
                    change = SetStateLocked(_currentSubtitle, false);
                }
            }
            RaiseStateChanged(change);
        }
    }

    private void ScheduleIdleHideLocked(double seconds)
    {
        CancelTimerLocked(ref _hideCts);
        if (Settings.KeepSubtitlePinned) return;

        var cts = new CancellationTokenSource();
        var token = cts.Token;
        _hideCts = cts;
        var ms = (int)(Math.Max(1.5, seconds) * 1000);

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(ms, token);
                (SubtitlePayload? Payload, bool Visible)? change;
                lock (_stateLock)
                {
                    if (token.IsCancellationRequested || !ReferenceEquals(_hideCts, cts)) return;
                    _isCommitInFlight = false;
                    change = SetStateLocked(_currentSubtitle, false);
                }
                RaiseStateChanged(change);
            }
            catch (OperationCanceledException) { }
        });
    }

    private void CancelSentenceLocked()
    {
        _sentenceGeneration++;
        CancelTimerLocked(ref _sentenceCts);
    }

    private (SubtitlePayload? Payload, bool Visible)? SetStateLocked(SubtitlePayload? payload, bool visible)
    {
        if (Equals(_currentSubtitle, payload) && _isVisible == visible)
        {
            return null;
        }
        _currentSubtitle = payload;
        _isVisible = visible;
        return (payload, visible);
    }

    private void RaiseStateChanged((SubtitlePayload? Payload, bool Visible)? change)
    {
        if (change is { } c)
        {
            StateChanged?.Invoke(c.Payload, c.Visible);
        }
    }

    private static void CancelTimerLocked(ref CancellationTokenSource? cts)
    {
        if (cts is null) return;
        var prev = cts;
        cts = null;
        try { prev.Cancel(); } catch { }
        try { prev.Dispose(); } catch { }
    }

    private static bool EndsWithSentencePunctuation(string text)
    {
        if (string.IsNullOrEmpty(text)) return false;
        return "。！？!?；;\n".Contains(text[^1]);
    }

    public static bool LooksLikePinyinComposing(string text)
    {
        if (string.IsNullOrEmpty(text) || text.Length > 32 || PrivacyShield.ContainsChinese(text)) return false;
        foreach (var ch in text)
        {
            if (!((ch >= 'a' && ch <= 'z') || ch == '\'' || ch == ' ')) return false;
        }
        return true;
    }
}
