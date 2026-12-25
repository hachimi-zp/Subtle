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

    public SubtitlePayload? CurrentSubtitle { get; private set; }
    public bool IsVisible { get; private set; }
    public SceneKind ActiveScene { get; private set; } = SceneKind.General;
    public string? LastLlmError { get; private set; }
    public string? ActionToast { get; private set; }

    public event Action<SubtitlePayload?, bool>? StateChanged;
    public event Action<string?>? ToastChanged;

    private CancellationTokenSource? _pauseCts;
    private CancellationTokenSource? _sentenceCts;
    private CancellationTokenSource? _hideCts;
    private CancellationTokenSource? _toastCts;

    private string _lastProcessedClause = "";
    private string _lastTranslatedSentence = "";
    private string? _lastRecalledVaultId;
    private bool _isCommitInFlight;

    private readonly List<ContextTurn> _contextHistory = new();
    private readonly object _contextLock = new();
    private string _contextAppKey = "";
    private DateTimeOffset _contextLastUpdated = DateTimeOffset.MinValue;
    private string _activeAppKey = "";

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
            _lastProcessedClause = "";
            _lastRecalledVaultId = null;
            if (_isCommitInFlight || CurrentSubtitle?.IsAfterglow == true || Settings.KeepSubtitlePinned)
            {
                return;
            }
            ScheduleIdleHide(Settings.DisplayDurationSeconds);
            return;
        }

        if (LooksLikePinyinComposing(clause))
        {
            return;
        }

        if (!PrivacyShield.ContainsChinese(clause))
        {
            if (_isCommitInFlight || CurrentSubtitle?.IsAfterglow == true || Settings.KeepSubtitlePinned)
            {
                return;
            }
            ScheduleIdleHide(Math.Min(2.0, Settings.DisplayDurationSeconds));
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
        ActiveScene = scene;
        _activeAppKey = processName ?? windowTitle ?? "";

        if (clause == _lastProcessedClause) return;
        _lastProcessedClause = clause;

        _isCommitInFlight = false;
        CancelTimer(ref _hideCts);
        CancelTimer(ref _pauseCts);

        // Step 0: Personal Vault natural reappearance (< 1ms)
        var recalled = Vault.MatchForNaturalRecall(clause);
        if (recalled is not null)
        {
            CancelTimer(ref _sentenceCts);
            EmitIfChanged(SubtitlePayload.Create(recalled.Expression.Chinese, recalled.Expression.English, DisplayTier.Saved, scene), true);
            if (_lastRecalledVaultId != recalled.Expression.Id)
            {
                _lastRecalledVaultId = recalled.Expression.Id;
                Vault.MarkRecalled(recalled.Expression.Id);
            }
            _lastTranslatedSentence = clause;
            ScheduleIdleHide(Settings.DisplayDurationSeconds);
            return;
        }

        // L1 Curated colloquial phrase bank
        var phrase = Lexicon.MatchPhrase(clause);
        if (phrase is not null)
        {
            CancelTimer(ref _sentenceCts);
            EmitIfChanged(SubtitlePayload.Create(phrase.Chinese, phrase.EnglishVariant, DisplayTier.Phrase, scene), true);
            _lastTranslatedSentence = clause;
            ScheduleIdleHide(Settings.DisplayDurationSeconds);
            return;
        }

        // L1 Trailing word lookup
        var word = Lexicon.MatchTrailingWord(clause, Settings.EnableStopwordFilter);
        if (word is not null && _lastTranslatedSentence != clause)
        {
            EmitIfChanged(SubtitlePayload.Create(word.Chinese, word.Gloss, DisplayTier.Word, scene), true);
            ScheduleIdleHide(Settings.DisplayDurationSeconds);
        }

        // Sentence translation on punctuation or pause debounce
        if (PrivacyShield.ChineseCharacterCount(clause) >= 3)
        {
            var endedByPunct = EndsWithSentencePunctuation(clause);
            var usingFreeOnline = !Settings.LocalOnlyMode && !Settings.IsLlmConfigured && Settings.EnableFreeOnlineFallback;
            var minPause = usingFreeOnline ? Math.Max(Settings.PauseTriggerMs, 850) : Settings.PauseTriggerMs;
            var delayMs = endedByPunct ? 120 : (int)Math.Max(260, minPause);
            ScheduleSentenceTranslation(clause, scene, delayMs, isAfterglow: false);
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
        ActiveScene = scene;
        _activeAppKey = processName ?? windowTitle ?? "";

        _isCommitInFlight = true;
        CancelTimer(ref _pauseCts);
        CancelTimer(ref _hideCts);

        var recalled = Vault.MatchForNaturalRecall(clause);
        if (recalled is not null)
        {
            CancelTimer(ref _sentenceCts);
            var payload = SubtitlePayload.Create(recalled.Expression.Chinese, recalled.Expression.English, DisplayTier.Saved, scene, isAfterglow: true);
            EmitIfChanged(payload, true);
            if (_lastRecalledVaultId != recalled.Expression.Id)
            {
                Vault.MarkRecalled(recalled.Expression.Id);
            }
            RecordContextTurn(recalled.Expression.Chinese, recalled.Expression.PlainEnglish, processName ?? windowTitle ?? "");
            Vault.FinishUtterance();
            Lexicon.FinishPhraseUtterance();
            _lastProcessedClause = "";
            _lastRecalledVaultId = null;
            _lastTranslatedSentence = clause;
            ScheduleIdleHide(Settings.DisplayDurationSeconds);
            return;
        }

        var phrase = Lexicon.MatchPhrase(clause);
        if (phrase is not null)
        {
            CancelTimer(ref _sentenceCts);
            var payload = SubtitlePayload.Create(phrase.Chinese, phrase.EnglishVariant, DisplayTier.Phrase, scene, isAfterglow: true);
            EmitIfChanged(payload, true);
            RecordContextTurn(phrase.Chinese, string.Concat(payload.Segments.Select(s => s.Text)), processName ?? windowTitle ?? "");
            Lexicon.FinishPhraseUtterance();
            Vault.FinishUtterance();
            _lastProcessedClause = "";
            _lastRecalledVaultId = null;
            _lastTranslatedSentence = clause;
            ScheduleIdleHide(Settings.DisplayDurationSeconds);
            return;
        }

        Lexicon.FinishPhraseUtterance();
        Vault.FinishUtterance();
        _lastProcessedClause = "";
        _lastRecalledVaultId = null;

        if (_lastTranslatedSentence == clause && CurrentSubtitle is { } existing &&
            existing.Tier is DisplayTier.IdiomaticSentence or DisplayTier.OnlineSentence)
        {
            EmitIfChanged(existing with { IsAfterglow = true, IsStreaming = false, Scene = scene }, true);
            ScheduleIdleHide(Settings.DisplayDurationSeconds);
            return;
        }

        var cleaned = LocalLexicon.NormalizeClause(clause);
        if (PrivacyShield.ChineseCharacterCount(cleaned) <= 4)
        {
            var directWord = Lexicon.MatchTrailingWord(cleaned, filterStopwords: false);
            if (directWord is not null && directWord.Chinese == cleaned)
            {
                CancelTimer(ref _sentenceCts);
                EmitIfChanged(SubtitlePayload.Create(directWord.Chinese, directWord.Gloss, DisplayTier.Word, scene, isAfterglow: true), true);
                _lastTranslatedSentence = clause;
                ScheduleIdleHide(Settings.DisplayDurationSeconds);
                return;
            }
        }

        var willRunAsync = Settings.IsLlmConfigured || (!Settings.LocalOnlyMode && Settings.EnableFreeOnlineFallback);
        if (willRunAsync)
        {
            var previewWord = Lexicon.MatchTrailingWord(cleaned, filterStopwords: false);
            if (previewWord is not null)
            {
                EmitIfChanged(SubtitlePayload.Create(cleaned, previewWord.Gloss, DisplayTier.Word, scene, isAfterglow: true, isStreaming: true), true);
            }
            else if (!IsVisible)
            {
                EmitIfChanged(SubtitlePayload.Create(cleaned, "Translating…", DisplayTier.OnlineSentence, scene, isAfterglow: true, isStreaming: true), true);
            }
        }

        _ = RunSentenceTranslationAsync(clause, scene, isAfterglow: true);
    }

    public bool SaveCurrentExpression()
    {
        if (!IsVisible || CurrentSubtitle is null) return false;
        var plain = CurrentPlainEnglish();
        if (string.IsNullOrEmpty(plain)) return false;
        var added = Vault.SaveExpression(CurrentSubtitle.SourceChinese, CurrentSubtitle.EnglishRaw, CurrentSubtitle.Scene);
        FlashActionToast(added ? "已收藏 ★" : "已在表达库 ★");
        return added;
    }

    public void HideImmediately()
    {
        _isCommitInFlight = false;
        CancelTimer(ref _pauseCts);
        CancelTimer(ref _sentenceCts);
        CancelTimer(ref _hideCts);
        _lastProcessedClause = "";
        _lastRecalledVaultId = null;
        EmitIfChanged(CurrentSubtitle, false);
    }

    public void RefreshActiveDisplayTimer()
    {
        if (!IsVisible) return;
        ScheduleIdleHide(Settings.DisplayDurationSeconds);
    }

    public void ShowPreviewSample()
    {
        const string sample = "这件事我来兜底";
        var phrase = Lexicon.MatchPhrase(sample);
        var en = phrase?.EnglishVariant ?? "I've [[got this covered]].";
        Lexicon.FinishPhraseUtterance();
        _isCommitInFlight = true;
        EmitIfChanged(SubtitlePayload.Create(sample, en, DisplayTier.Phrase, SceneKind.Work, isAfterglow: true), true);
        ScheduleIdleHide(Settings.DisplayDurationSeconds);
    }

    public string? CurrentPlainEnglish()
    {
        if (!IsVisible || CurrentSubtitle is null) return null;
        var plain = string.Concat(CurrentSubtitle.Segments.Select(s => s.Text)).Trim();
        if (string.IsNullOrEmpty(plain) || plain == "Translating…") return null;
        return plain;
    }

    public void FlashActionToast(string message)
    {
        CancelTimer(ref _toastCts);
        ActionToast = message;
        ToastChanged?.Invoke(ActionToast);

        var cts = new CancellationTokenSource();
        _toastCts = cts;
        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(1400, cts.Token);
                if (cts.IsCancellationRequested) return;
                ActionToast = null;
                ToastChanged?.Invoke(null);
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

    private void ScheduleSentenceTranslation(string clause, SceneKind scene, int delayMs, bool isAfterglow)
    {
        CancelTimer(ref _pauseCts);
        var cts = new CancellationTokenSource();
        _pauseCts = cts;

        _ = Task.Run(async () =>
        {
            try
            {
                if (delayMs > 0) await Task.Delay(delayMs, cts.Token);
                if (cts.IsCancellationRequested) return;
                await RunSentenceTranslationAsync(clause, scene, isAfterglow);
            }
            catch (OperationCanceledException) { }
        });
    }

    private async Task RunSentenceTranslationAsync(string clause, SceneKind scene, bool isAfterglow)
    {
        CancelTimer(ref _sentenceCts);
        CancelTimer(ref _hideCts);

        var cleanedSource = LocalLexicon.NormalizeClause(clause);
        if (string.IsNullOrEmpty(cleanedSource)) return;

        var cts = new CancellationTokenSource();
        _sentenceCts = cts;
        var ct = cts.Token;

        // Tier L3: AI LLM idiomatic translation (blocked in LocalOnlyMode unless local loopback Ollama)
        if (Settings.IsLlmConfigured)
        {
            var config = new LLMConfig(Settings.LlmBaseUrl, Settings.LlmModel, Settings.LlmApiKey);
            var appKey = _activeAppKey;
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
                        EmitIfChanged(SubtitlePayload.Create(cleanedSource, partial, DisplayTier.IdiomaticSentence, scene, isAfterglow, isStreaming: true), true);
                    }
                }
                if (receivedAny && !ct.IsCancellationRequested)
                {
                    LastLlmError = null;
                    _lastTranslatedSentence = clause;
                    var finalPayload = SubtitlePayload.Create(cleanedSource, latest, DisplayTier.IdiomaticSentence, scene, isAfterglow, isStreaming: false);
                    EmitIfChanged(finalPayload, true);
                    RecordContextTurn(cleanedSource, string.Concat(finalPayload.Segments.Select(s => s.Text)), appKey);
                    ScheduleIdleHide(Settings.DisplayDurationSeconds);
                    return;
                }
            }
            catch (OperationCanceledException)
            {
                return;
            }
            catch (Exception ex)
            {
                LastLlmError = ex.Message;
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
                    _lastTranslatedSentence = clause;
                    EmitIfChanged(SubtitlePayload.Create(cleanedSource, translated, DisplayTier.OnlineSentence, scene, isAfterglow, isStreaming: false), true);
                    ScheduleIdleHide(Settings.DisplayDurationSeconds);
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
            if (!string.IsNullOrEmpty(kw))
            {
                _lastTranslatedSentence = clause;
                EmitIfChanged(SubtitlePayload.Create(cleanedSource, kw, DisplayTier.Word, scene, isAfterglow, isStreaming: false), true);
                ScheduleIdleHide(Settings.DisplayDurationSeconds);
            }
            else if (CurrentSubtitle?.EnglishRaw == "Translating…")
            {
                _isCommitInFlight = false;
                EmitIfChanged(CurrentSubtitle, false);
            }
        }
    }

    private void ScheduleIdleHide(double seconds)
    {
        CancelTimer(ref _hideCts);
        if (Settings.KeepSubtitlePinned) return;

        var cts = new CancellationTokenSource();
        _hideCts = cts;
        var ms = (int)(Math.Max(1.5, seconds) * 1000);

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(ms, cts.Token);
                if (cts.IsCancellationRequested) return;
                _isCommitInFlight = false;
                EmitIfChanged(CurrentSubtitle, false);
            }
            catch (OperationCanceledException) { }
        });
    }

    private void EmitIfChanged(SubtitlePayload? payload, bool visible)
    {
        if (Equals(CurrentSubtitle, payload) && IsVisible == visible)
        {
            return;
        }
        CurrentSubtitle = payload;
        IsVisible = visible;
        StateChanged?.Invoke(payload, visible);
    }

    private static void CancelTimer(ref CancellationTokenSource? cts)
    {
        if (cts is null) return;
        try { cts.Cancel(); } catch { }
        try { cts.Dispose(); } catch { }
        cts = null;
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
