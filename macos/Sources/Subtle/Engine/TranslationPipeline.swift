import Foundation
import Combine

@MainActor
public final class TranslationPipeline: ObservableObject {
    @Published public private(set) var currentSubtitle: SubtitlePayload?
    @Published public private(set) var isVisible: Bool = false
    @Published public private(set) var activeScene: SceneKind = .general
    @Published public private(set) var activeAppName: String = ""
    @Published public private(set) var lastLLMError: String?
    @Published public private(set) var actionToast: String?

    public let settings: AppSettings
    public let lexicon: LocalLexicon
    public let sceneDetector: AppSceneDetector
    public let appleTranslator: AppleTranslator
    public let freeOnlineTranslator: FreeOnlineTranslator
    public let llmTranslator: LLMTranslator

    private var pauseTimerTask: Task<Void, Never>?
    private var sentenceTask: Task<Void, Never>?
    private var hideTimerTask: Task<Void, Never>?
    private var toastTimerTask: Task<Void, Never>?

    private var lastProcessedClause: String = ""
    private var lastTranslatedSentence: String = ""
    private var isCommitInFlight: Bool = false

    // Rolling light-context memory (last 2 turns within same app and within 3 minutes)
    private var contextHistory: [ContextTurn] = []
    private var contextAppKey: String = ""
    private var contextLastUpdated: Date = .distantPast

    public init(
        settings: AppSettings,
        lexicon: LocalLexicon,
        sceneDetector: AppSceneDetector,
        appleTranslator: AppleTranslator,
        freeOnlineTranslator: FreeOnlineTranslator = FreeOnlineTranslator(),
        llmTranslator: LLMTranslator
    ) {
        self.settings = settings
        self.lexicon = lexicon
        self.sceneDetector = sceneDetector
        self.appleTranslator = appleTranslator
        self.freeOnlineTranslator = freeOnlineTranslator
        self.llmTranslator = llmTranslator
    }

    public func handleTypingUpdate(
        rawClause: String,
        appBundleId: String?,
        appName: String?,
        isSecureField: Bool
    ) {
        guard settings.isEnabled else {
            hideImmediately()
            return
        }
        if isSecureField || sceneDetector.isIgnored(bundleId: appBundleId) {
            hideImmediately()
            return
        }

        let clause = rawClause.trimmingCharacters(in: .whitespacesAndNewlines)
        if clause.isEmpty {
            // Never kill an active Afterglow, in-flight Send translation, or pinned subtitle!
            lexicon.finishPhraseUtterance()
            lastProcessedClause = ""
            if isCommitInFlight || currentSubtitle?.isAfterglow == true || settings.keepSubtitlePinned {
                return
            }
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        guard PrivacyShield.containsChinese(clause) else {
            if isCommitInFlight || currentSubtitle?.isAfterglow == true || settings.keepSubtitlePinned {
                return
            }
            scheduleIdleHide(after: min(2.0, settings.displayDurationSeconds))
            return
        }

        if PrivacyShield.isSensitiveText(clause) {
            hideImmediately()
            return
        }

        let scene: SceneKind = settings.enableSceneAdaptation
            ? sceneDetector.detect(bundleId: appBundleId, appName: appName)
            : .general
        activeScene = scene
        activeAppName = appName ?? ""

        if clause == lastProcessedClause {
            return
        }
        lastProcessedClause = clause

        // User started typing a brand-new utterance — leave previous Afterglow cleanly
        isCommitInFlight = false
        hideTimerTask?.cancel()
        pauseTimerTask?.cancel()

        // Step 1: L1 Curated Colloquial Phrase Bank (< 5ms, silent variant rotation)
        if let phrase = lexicon.matchPhrase(clause) {
            sentenceTask?.cancel()
            currentSubtitle = SubtitlePayload(
                sourceChinese: phrase.chinese,
                englishRaw: phrase.englishVariant,
                tier: .phrase,
                scene: scene,
                isAfterglow: false,
                isStreaming: false
            )
            isVisible = true
            lastTranslatedSentence = clause
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        // Step 2: L1 Trailing Word Lookup (< 5ms, particle-aware, noise-filtered)
        if let word = lexicon.matchTrailingWord(in: clause, filterStopwords: settings.enableStopwordFilter) {
            if lastTranslatedSentence != clause {
                currentSubtitle = SubtitlePayload(
                    sourceChinese: word.chinese,
                    englishRaw: word.gloss,
                    tier: .word,
                    scene: scene,
                    isAfterglow: false,
                    isStreaming: false
                )
                isVisible = true
                scheduleIdleHide(after: settings.displayDurationSeconds)
            }
        }

        // Step 3: Trigger sentence translation on sentence-ending punctuation or after pause debounce
        let zhCount = PrivacyShield.chineseCharacterCount(clause)
        if zhCount >= 3 {
            let endedByPunctuation = Self.endsWithSentencePunctuation(clause)
            let isUsingFreeOnline = !settings.isLLMConfigured && appleTranslator.status != .installed && settings.enableFreeOnlineFallback
            let minPause: Double = isUsingFreeOnline ? max(settings.pauseTriggerMs, 900) : settings.pauseTriggerMs
            let delayMs = endedByPunctuation ? 140 : UInt64(max(300, minPause))
            scheduleSentenceTranslation(clause: clause, scene: scene, delayMs: delayMs, isAfterglow: false)
        }
    }

    /// Called when the user presses Enter / clicks Send / commits a line.
    /// Holds the resulting English sentence for the user's configured display duration (or pinned forever).
    public func handleCommitOrSend(
        committedClause: String,
        appBundleId: String?,
        appName: String?
    ) {
        guard settings.isEnabled else { return }
        if sceneDetector.isIgnored(bundleId: appBundleId) { return }

        let clause = committedClause.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clause.isEmpty,
              PrivacyShield.containsChinese(clause),
              !PrivacyShield.isSensitiveText(clause) else {
            return
        }

        let scene: SceneKind = settings.enableSceneAdaptation
            ? sceneDetector.detect(bundleId: appBundleId, appName: appName)
            : .general
        activeScene = scene
        activeAppName = appName ?? ""

        // Mark commit active BEFORE clearing timers so any empty-box onChange cannot dismiss the subtitle
        isCommitInFlight = true
        pauseTimerTask?.cancel()
        hideTimerTask?.cancel()

        // If L1 curated phrase matched, hold it and record in light context memory
        if let phrase = lexicon.matchPhrase(clause) {
            sentenceTask?.cancel()
            let payload = SubtitlePayload(
                sourceChinese: phrase.chinese,
                englishRaw: phrase.englishVariant,
                tier: .phrase,
                scene: scene,
                isAfterglow: true,
                isStreaming: false
            )
            currentSubtitle = payload
            isVisible = true
            recordContextTurn(chinese: phrase.chinese, english: payload.segments.map(\.text).joined(), appKey: appBundleId ?? appName ?? "")
            lexicon.finishPhraseUtterance()
            lastProcessedClause = ""
            lastTranslatedSentence = clause
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        lexicon.finishPhraseUtterance()
        lastProcessedClause = ""

        // 2. Reuse already-finished sentence translation for this exact clause
        if lastTranslatedSentence == clause, let existing = currentSubtitle,
           (existing.tier == .idiomaticSentence || existing.tier == .offlineSentence || existing.tier == .onlineSentence) {
            currentSubtitle = SubtitlePayload(
                sourceChinese: existing.sourceChinese,
                englishRaw: existing.englishRaw,
                tier: existing.tier,
                scene: scene,
                isAfterglow: true,
                isStreaming: false
            )
            isVisible = true
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        // 3. Single short word that exists directly in L1 dictionary -> show immediately without network wait
        let cleaned = LocalLexicon.normalizeClause(clause)
        if PrivacyShield.chineseCharacterCount(cleaned) <= 4,
           let directWord = lexicon.matchTrailingWord(in: cleaned, filterStopwords: false),
           directWord.chinese == cleaned {
            sentenceTask?.cancel()
            currentSubtitle = SubtitlePayload(
                sourceChinese: directWord.chinese,
                englishRaw: directWord.gloss,
                tier: .word,
                scene: scene,
                isAfterglow: true,
                isStreaming: false
            )
            isVisible = true
            lastTranslatedSentence = clause
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        // 4. Immediately show a crisp word preview while the full-sentence translation resolves (~150ms)
        if let previewWord = lexicon.matchTrailingWord(in: cleaned, filterStopwords: false) {
            currentSubtitle = SubtitlePayload(
                sourceChinese: cleaned,
                englishRaw: previewWord.gloss,
                tier: .word,
                scene: scene,
                isAfterglow: true,
                isStreaming: true
            )
            isVisible = true
        } else {
            currentSubtitle = SubtitlePayload(
                sourceChinese: cleaned,
                englishRaw: "Translating…",
                tier: .onlineSentence,
                scene: scene,
                isAfterglow: true,
                isStreaming: true
            )
            isVisible = true
        }

        runSentenceTranslation(clause: clause, scene: scene, isAfterglow: true)
    }

    public func hideImmediately() {
        isCommitInFlight = false
        pauseTimerTask?.cancel()
        sentenceTask?.cancel()
        hideTimerTask?.cancel()
        isVisible = false
        lastProcessedClause = ""
    }

    /// Refreshes the countdown timer whenever the user adjusts display duration or pinned mode.
    public func refreshActiveDisplayTimer() {
        guard isVisible else { return }
        scheduleIdleHide(after: settings.displayDurationSeconds)
    }

    public func showPreviewSample() {
        let sample = "这件事我来兜底"
        let phrase = lexicon.matchPhrase(sample)
        let en = phrase?.englishVariant ?? "I've [[got this covered]]."
        lexicon.finishPhraseUtterance()
        isCommitInFlight = true
        currentSubtitle = SubtitlePayload(
            sourceChinese: sample,
            englishRaw: en,
            tier: .phrase,
            scene: .work,
            isAfterglow: true,
            isStreaming: false
        )
        isVisible = true
        scheduleIdleHide(after: settings.displayDurationSeconds)
    }

    public func setPreviewPayload(_ payload: SubtitlePayload) {
        hideTimerTask?.cancel()
        currentSubtitle = payload
        isVisible = true
    }

    public func currentPlainEnglish() -> String? {
        guard isVisible, let payload = currentSubtitle else { return nil }
        let plain = payload.segments.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        if plain.isEmpty || plain == "Translating…" { return nil }
        return plain
    }

    public func flashActionToast(_ message: String) {
        toastTimerTask?.cancel()
        actionToast = message
        toastTimerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard let self, !Task.isCancelled else { return }
            self.actionToast = nil
        }
    }

    public func activeContextTurns(for appKey: String) -> [ContextTurn] {
        guard settings.enableContextMemory else { return [] }
        if appKey != contextAppKey || Date().timeIntervalSince(contextLastUpdated) > 180 {
            return []
        }
        return contextHistory
    }

    public func recordContextTurn(chinese: String, english: String, appKey: String) {
        let zh = chinese.trimmingCharacters(in: .whitespacesAndNewlines)
        let en = english.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !zh.isEmpty, !en.isEmpty, !PrivacyShield.isSensitiveText(zh) else { return }

        let now = Date()
        if appKey != contextAppKey || now.timeIntervalSince(contextLastUpdated) > 180 {
            contextHistory.removeAll()
            contextAppKey = appKey
        }
        if contextHistory.last?.chinese == zh {
            contextHistory[contextHistory.count - 1] = ContextTurn(chinese: zh, english: en)
        } else {
            contextHistory.append(ContextTurn(chinese: zh, english: en))
            if contextHistory.count > 2 {
                contextHistory.removeFirst(contextHistory.count - 2)
            }
        }
        contextLastUpdated = now
    }

    private func scheduleSentenceTranslation(
        clause: String,
        scene: SceneKind,
        delayMs: UInt64,
        isAfterglow: Bool
    ) {
        pauseTimerTask?.cancel()
        pauseTimerTask = Task { [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            }
            guard let self, !Task.isCancelled else { return }
            self.runSentenceTranslation(clause: clause, scene: scene, isAfterglow: isAfterglow)
        }
    }

    private func runSentenceTranslation(clause: String, scene: SceneKind, isAfterglow: Bool) {
        sentenceTask?.cancel()
        // Never let an older fade timer dismiss the box while a fresh translation is actively in flight!
        hideTimerTask?.cancel()
        let cleanedSource = LocalLexicon.normalizeClause(clause)
        guard !cleanedSource.isEmpty else { return }

        sentenceTask = Task { [weak self] in
            guard let self else { return }

            // Tier L3: Streaming LLM idiomatic translation (if user enabled & configured)
            if self.settings.isLLMConfigured {
                let config = LLMConfig(
                    baseURL: self.settings.llmBaseURL,
                    model: self.settings.llmModel,
                    apiKey: self.settings.llmAPIKey
                )
                let appKey = self.activeAppName
                let ctxTurns = self.activeContextTurns(for: appKey)
                do {
                    var receivedAny = false
                    var latest = ""
                    for try await partial in self.llmTranslator.streamTranslate(
                        text: cleanedSource,
                        scene: scene,
                        config: config,
                        contextTurns: ctxTurns
                    ) {
                        if Task.isCancelled { return }
                        if !partial.isEmpty {
                            receivedAny = true
                            latest = partial
                            self.currentSubtitle = SubtitlePayload(
                                sourceChinese: cleanedSource,
                                englishRaw: partial,
                                tier: .idiomaticSentence,
                                scene: scene,
                                isAfterglow: isAfterglow,
                                isStreaming: true
                            )
                            self.isVisible = true
                        }
                    }
                    if receivedAny && !Task.isCancelled {
                        self.lastLLMError = nil
                        self.lastTranslatedSentence = clause
                        let finalPayload = SubtitlePayload(
                            sourceChinese: cleanedSource,
                            englishRaw: latest,
                            tier: .idiomaticSentence,
                            scene: scene,
                            isAfterglow: isAfterglow,
                            isStreaming: false
                        )
                        self.currentSubtitle = finalPayload
                        self.isVisible = true
                        self.recordContextTurn(
                            chinese: cleanedSource,
                            english: finalPayload.segments.map(\.text).joined(),
                            appKey: appKey
                        )
                        self.scheduleIdleHide(after: self.settings.displayDurationSeconds)
                        return
                    }
                } catch {
                    if !Task.isCancelled {
                        self.lastLLMError = error.localizedDescription
                    }
                }
            }

            // Tier L2: Apple on-device free offline translation (enhanced with colloquial slang handling)
            if self.settings.enableAppleOfflineL2 && self.appleTranslator.status == .installed {
                if let translated = await ColloquialEnhancer.translateEnhanced(
                    cleanedSource,
                    lexicon: self.lexicon,
                    mtTranslate: { [weak self] piece in
                        guard let self else { return nil }
                        return try? await self.appleTranslator.translate(piece)
                    }
                ), !translated.isEmpty, !Task.isCancelled {
                    self.lastTranslatedSentence = clause
                    self.currentSubtitle = SubtitlePayload(
                        sourceChinese: cleanedSource,
                        englishRaw: translated,
                        tier: .offlineSentence,
                        scene: scene,
                        isAfterglow: isAfterglow,
                        isStreaming: false
                    )
                    self.isVisible = true
                    self.scheduleIdleHide(after: self.settings.displayDurationSeconds)
                    return
                }
            }

            // Tier L2.5: Zero-config free online sentence translation fallback (enhanced with colloquial slang handling)
            if self.settings.enableFreeOnlineFallback {
                if let translated = await ColloquialEnhancer.translateEnhanced(
                    cleanedSource,
                    lexicon: self.lexicon,
                    mtTranslate: { [weak self] piece in
                        guard let self else { return nil }
                        return await self.freeOnlineTranslator.translate(piece)
                    }
                ), !translated.isEmpty, !Task.isCancelled {
                    self.lastTranslatedSentence = clause
                    self.currentSubtitle = SubtitlePayload(
                        sourceChinese: cleanedSource,
                        englishRaw: translated,
                        tier: .onlineSentence,
                        scene: scene,
                        isAfterglow: isAfterglow,
                        isStreaming: false
                    )
                    self.isVisible = true
                    self.scheduleIdleHide(after: self.settings.displayDurationSeconds)
                    return
                }
            }

            // Ultimate Pure-Offline Fallback: extract keyword glosses from local 80k dictionary
            if !Task.isCancelled {
                if let keywordGloss = self.lexicon.extractSentenceKeywordsGloss(in: cleanedSource) {
                    self.lastTranslatedSentence = clause
                    self.currentSubtitle = SubtitlePayload(
                        sourceChinese: cleanedSource,
                        englishRaw: keywordGloss,
                        tier: .word,
                        scene: scene,
                        isAfterglow: isAfterglow,
                        isStreaming: false
                    )
                    self.isVisible = true
                    self.scheduleIdleHide(after: self.settings.displayDurationSeconds)
                } else if self.currentSubtitle?.englishRaw == "Translating…" {
                    self.isVisible = false
                    self.isCommitInFlight = false
                }
            }
        }
    }

    private func scheduleIdleHide(after seconds: Double) {
        hideTimerTask?.cancel()
        if settings.keepSubtitlePinned {
            // Stay pinned until the next input or manual pause
            return
        }
        let clamped = max(1.5, seconds)
        hideTimerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(clamped * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.isVisible = false
            self.isCommitInFlight = false
        }
    }

    private static func endsWithSentencePunctuation(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return "。！？!?；;\n".contains(last)
    }
}
