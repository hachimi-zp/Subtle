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
    public let vault: PersonalVault

    private var pauseTimerTask: Task<Void, Never>?
    private var sentenceTask: Task<Void, Never>?
    private var hideTimerTask: Task<Void, Never>?
    private var toastTimerTask: Task<Void, Never>?

    private var lastProcessedClause: String = ""
    private var lastTranslatedSentence: String = ""
    private var lastRecalledVaultId: String?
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
        llmTranslator: LLMTranslator,
        vault: PersonalVault? = nil
    ) {
        self.settings = settings
        self.lexicon = lexicon
        self.sceneDetector = sceneDetector
        self.appleTranslator = appleTranslator
        self.freeOnlineTranslator = freeOnlineTranslator
        self.llmTranslator = llmTranslator
        self.vault = vault ?? PersonalVault()
    }

    public func clearContextHistory() {
        contextHistory.removeAll()
        contextAppKey = ""
        contextLastUpdated = .distantPast
    }

    public func handleTypingUpdate(
        rawClause: String,
        appBundleId: String?,
        appName: String?,
        isSecureField: Bool,
        bypassWhitelist: Bool = false
    ) {
        guard settings.isEnabled else {
            clearContextHistory()
            hideImmediately()
            return
        }
        let allowed = bypassWhitelist
            ? !sceneDetector.isIgnored(bundleId: appBundleId)
            : sceneDetector.isAllowed(
                bundleId: appBundleId,
                appName: appName,
                useWhitelist: settings.useAppWhitelist,
                whitelistEntries: settings.parsedWhitelistEntries
            )
        if isSecureField || !allowed {
            clearContextHistory()
            hideImmediately()
            return
        }

        let clause = rawClause.trimmingCharacters(in: .whitespacesAndNewlines)
        if clause.isEmpty {
            // Never kill an active Afterglow, in-flight Send translation, or pinned subtitle!
            lexicon.finishPhraseUtterance()
            vault.finishUtterance()
            lastProcessedClause = ""
            lastRecalledVaultId = nil
            if isCommitInFlight || currentSubtitle?.isAfterglow == true || settings.keepSubtitlePinned {
                return
            }
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        // IME composing anti-flicker: raw ASCII pinyin (e.g. "woxiang") must not dismiss or flicker current subtitle
        if Self.looksLikePinyinComposing(clause) {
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
            clearContextHistory()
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

        isCommitInFlight = false
        hideTimerTask?.cancel()
        pauseTimerTask?.cancel()

        // Step 0: Personal Vault Natural Reappearance (< 1ms, prioritizes user's saved expressions)
        if let recalled = vault.matchForNaturalRecall(clause) {
            sentenceTask?.cancel()
            emitIfChanged(
                SubtitlePayload(
                    sourceChinese: recalled.expression.chinese,
                    englishRaw: recalled.expression.english,
                    tier: .saved,
                    scene: scene,
                    isAfterglow: false,
                    isStreaming: false
                ),
                visible: true
            )
            if lastRecalledVaultId != recalled.expression.id {
                lastRecalledVaultId = recalled.expression.id
                vault.markRecalled(id: recalled.expression.id)
            }
            lastTranslatedSentence = clause
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        // Step 1: L1 Curated Colloquial Phrase Bank (< 5ms, silent variant rotation)
        if let phrase = lexicon.matchPhrase(clause) {
            sentenceTask?.cancel()
            emitIfChanged(
                SubtitlePayload(
                    sourceChinese: phrase.chinese,
                    englishRaw: phrase.englishVariant,
                    tier: .phrase,
                    scene: scene,
                    isAfterglow: false,
                    isStreaming: false
                ),
                visible: true
            )
            lastTranslatedSentence = clause
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        // Step 2: L1 Trailing Word Lookup (< 5ms, particle-aware, noise-filtered)
        if let word = lexicon.matchTrailingWord(in: clause, filterStopwords: settings.enableStopwordFilter) {
            if lastTranslatedSentence != clause {
                emitIfChanged(
                    SubtitlePayload(
                        sourceChinese: word.chinese,
                        englishRaw: word.gloss,
                        tier: .word,
                        scene: scene,
                        isAfterglow: false,
                        isStreaming: false
                    ),
                    visible: true
                )
                scheduleIdleHide(after: settings.displayDurationSeconds)
            }
        }

        // Step 3: Trigger sentence translation on sentence-ending punctuation or after pause debounce
        let zhCount = PrivacyShield.chineseCharacterCount(clause)
        if zhCount >= 3 {
            let endedByPunctuation = Self.endsWithSentencePunctuation(clause)
            let isUsingFreeOnline = !settings.localOnlyMode && !settings.isLLMConfigured && appleTranslator.status != .installed && settings.enableFreeOnlineFallback
            let minPause: Double = isUsingFreeOnline ? max(settings.pauseTriggerMs, 850) : settings.pauseTriggerMs
            let delayMs = endedByPunctuation ? 120 : UInt64(max(260, minPause))
            scheduleSentenceTranslation(clause: clause, scene: scene, delayMs: delayMs, isAfterglow: false)
        }
    }

    /// Called when the user presses Enter / clicks Send / commits a line.
    public func handleCommitOrSend(
        committedClause: String,
        appBundleId: String?,
        appName: String?,
        bypassWhitelist: Bool = false
    ) {
        guard settings.isEnabled else { return }
        let allowed = bypassWhitelist
            ? !sceneDetector.isIgnored(bundleId: appBundleId)
            : sceneDetector.isAllowed(
                bundleId: appBundleId,
                appName: appName,
                useWhitelist: settings.useAppWhitelist,
                whitelistEntries: settings.parsedWhitelistEntries
            )
        if !allowed { return }

        let clause = committedClause.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clause.isEmpty,
              PrivacyShield.containsChinese(clause) else {
            return
        }
        if PrivacyShield.isSensitiveText(clause) {
            clearContextHistory()
            hideImmediately()
            return
        }

        let scene: SceneKind = settings.enableSceneAdaptation
            ? sceneDetector.detect(bundleId: appBundleId, appName: appName)
            : .general
        activeScene = scene
        activeAppName = appName ?? ""

        isCommitInFlight = true
        pauseTimerTask?.cancel()
        hideTimerTask?.cancel()

        // 0. Personal Vault Natural Reappearance
        if let recalled = vault.matchForNaturalRecall(clause) {
            sentenceTask?.cancel()
            let payload = SubtitlePayload(
                sourceChinese: recalled.expression.chinese,
                englishRaw: recalled.expression.english,
                tier: .saved,
                scene: scene,
                isAfterglow: true,
                isStreaming: false
            )
            emitIfChanged(payload, visible: true)
            if lastRecalledVaultId != recalled.expression.id {
                vault.markRecalled(id: recalled.expression.id)
            }
            recordContextTurn(chinese: recalled.expression.chinese, english: recalled.expression.plainEnglish, appKey: appBundleId ?? appName ?? "")
            vault.finishUtterance()
            lexicon.finishPhraseUtterance()
            lastProcessedClause = ""
            lastRecalledVaultId = nil
            lastTranslatedSentence = clause
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        // 1. L1 curated phrase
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
            emitIfChanged(payload, visible: true)
            recordContextTurn(chinese: phrase.chinese, english: payload.segments.map(\.text).joined(), appKey: appBundleId ?? appName ?? "")
            lexicon.finishPhraseUtterance()
            vault.finishUtterance()
            lastProcessedClause = ""
            lastRecalledVaultId = nil
            lastTranslatedSentence = clause
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        lexicon.finishPhraseUtterance()
        vault.finishUtterance()
        lastProcessedClause = ""
        lastRecalledVaultId = nil

        // 2. Reuse already-finished sentence translation for this exact clause (anti-flicker)
        if lastTranslatedSentence == clause, let existing = currentSubtitle,
           (existing.tier == .idiomaticSentence || existing.tier == .offlineSentence || existing.tier == .onlineSentence) {
            emitIfChanged(
                SubtitlePayload(
                    sourceChinese: existing.sourceChinese,
                    englishRaw: existing.englishRaw,
                    tier: existing.tier,
                    scene: scene,
                    isAfterglow: true,
                    isStreaming: false
                ),
                visible: true
            )
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        // 3. Single short word that exists directly in L1 dictionary -> show immediately
        let cleaned = LocalLexicon.normalizeClause(clause)
        if PrivacyShield.chineseCharacterCount(cleaned) <= 4,
           let directWord = lexicon.matchTrailingWord(in: cleaned, filterStopwords: false),
           directWord.chinese == cleaned {
            sentenceTask?.cancel()
            emitIfChanged(
                SubtitlePayload(
                    sourceChinese: directWord.chinese,
                    englishRaw: directWord.gloss,
                    tier: .word,
                    scene: scene,
                    isAfterglow: true,
                    isStreaming: false
                ),
                visible: true
            )
            lastTranslatedSentence = clause
            scheduleIdleHide(after: settings.displayDurationSeconds)
            return
        }

        // 4. Only show subtle streaming placeholder when an async engine will actually run (prevents flicker!)
        let willRunAsync = settings.isLLMConfigured ||
            (settings.enableAppleOfflineL2 && appleTranslator.status == .installed) ||
            (!settings.localOnlyMode && settings.enableFreeOnlineFallback)
        if willRunAsync {
            if let previewWord = lexicon.matchTrailingWord(in: cleaned, filterStopwords: false) {
                emitIfChanged(
                    SubtitlePayload(
                        sourceChinese: cleaned,
                        englishRaw: previewWord.gloss,
                        tier: .word,
                        scene: scene,
                        isAfterglow: true,
                        isStreaming: true
                    ),
                    visible: true
                )
            } else if !isVisible {
                emitIfChanged(
                    SubtitlePayload(
                        sourceChinese: cleaned,
                        englishRaw: "Translating…",
                        tier: .onlineSentence,
                        scene: scene,
                        isAfterglow: true,
                        isStreaming: true
                    ),
                    visible: true
                )
            }
        }

        runSentenceTranslation(clause: clause, scene: scene, isAfterglow: true)
    }

    @discardableResult
    public func saveCurrentExpression() -> Bool {
        guard isVisible, let payload = currentSubtitle else { return false }
        let plain = payload.segments.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty, plain != "Translating…" else { return false }
        let added = vault.saveExpression(
            chinese: payload.sourceChinese,
            englishRaw: payload.englishRaw,
            scene: payload.scene
        )
        flashActionToast(added ? "已收藏 ★" : "已在表达库 ★")
        return added
    }

    public func hideImmediately() {
        isCommitInFlight = false
        pauseTimerTask?.cancel()
        sentenceTask?.cancel()
        hideTimerTask?.cancel()
        isVisible = false
        lastProcessedClause = ""
        lastRecalledVaultId = nil
    }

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
        emitIfChanged(
            SubtitlePayload(
                sourceChinese: sample,
                englishRaw: en,
                tier: .phrase,
                scene: .work,
                isAfterglow: true,
                isStreaming: false
            ),
            visible: true
        )
        scheduleIdleHide(after: settings.displayDurationSeconds)
    }

    public func setPreviewPayload(_ payload: SubtitlePayload) {
        hideTimerTask?.cancel()
        emitIfChanged(payload, visible: true)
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
        guard settings.enableContextMemory else {
            if !contextHistory.isEmpty { clearContextHistory() }
            return []
        }
        if appKey != contextAppKey || Date().timeIntervalSince(contextLastUpdated) > 180 {
            return []
        }
        return contextHistory
    }

    public func recordContextTurn(chinese: String, english: String, appKey: String) {
        guard settings.enableContextMemory else { return }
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
        hideTimerTask?.cancel()
        let cleanedSource = LocalLexicon.normalizeClause(clause)
        guard !cleanedSource.isEmpty else { return }

        sentenceTask = Task { [weak self] in
            guard let self else { return }

            // Tier L3: Streaming LLM idiomatic translation (blocked in localOnlyMode unless Ollama loopback)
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
                            self.emitIfChanged(
                                SubtitlePayload(
                                    sourceChinese: cleanedSource,
                                    englishRaw: partial,
                                    tier: .idiomaticSentence,
                                    scene: scene,
                                    isAfterglow: isAfterglow,
                                    isStreaming: true
                                ),
                                visible: true
                            )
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
                        self.emitIfChanged(finalPayload, visible: true)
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

            // Tier L2: Apple on-device free offline translation (always allowed in localOnlyMode!)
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
                    self.emitIfChanged(
                        SubtitlePayload(
                            sourceChinese: cleanedSource,
                            englishRaw: translated,
                            tier: .offlineSentence,
                            scene: scene,
                            isAfterglow: isAfterglow,
                            isStreaming: false
                        ),
                        visible: true
                    )
                    self.scheduleIdleHide(after: self.settings.displayDurationSeconds)
                    return
                }
            }

            // Tier L2.5: Zero-config free online sentence translation fallback (respects localOnlyMode!)
            if !self.settings.localOnlyMode && self.settings.enableFreeOnlineFallback {
                if let translated = await ColloquialEnhancer.translateEnhanced(
                    cleanedSource,
                    lexicon: self.lexicon,
                    mtTranslate: { [weak self] piece in
                        guard let self else { return nil }
                        return await self.freeOnlineTranslator.translate(piece)
                    }
                ), !translated.isEmpty, !Task.isCancelled {
                    self.lastTranslatedSentence = clause
                    self.emitIfChanged(
                        SubtitlePayload(
                            sourceChinese: cleanedSource,
                            englishRaw: translated,
                            tier: .onlineSentence,
                            scene: scene,
                            isAfterglow: isAfterglow,
                            isStreaming: false
                        ),
                        visible: true
                    )
                    self.scheduleIdleHide(after: self.settings.displayDurationSeconds)
                    return
                }
            }

            // Ultimate Pure-Offline Fallback: extract keyword glosses from local 80k dictionary
            if !Task.isCancelled {
                if let keywordGloss = self.lexicon.extractSentenceKeywordsGloss(in: cleanedSource) {
                    self.lastTranslatedSentence = clause
                    self.emitIfChanged(
                        SubtitlePayload(
                            sourceChinese: cleanedSource,
                            englishRaw: keywordGloss,
                            tier: .word,
                            scene: scene,
                            isAfterglow: isAfterglow,
                            isStreaming: false
                        ),
                        visible: true
                    )
                    self.scheduleIdleHide(after: self.settings.displayDurationSeconds)
                } else if self.currentSubtitle?.englishRaw == "Translating…" {
                    self.isVisible = false
                    self.isCommitInFlight = false
                }
            }
        }
    }

    private func emitIfChanged(_ payload: SubtitlePayload, visible: Bool) {
        if currentSubtitle != payload {
            currentSubtitle = payload
        }
        if isVisible != visible {
            isVisible = visible
        }
    }

    private func scheduleIdleHide(after seconds: Double) {
        hideTimerTask?.cancel()
        if settings.keepSubtitlePinned {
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

    /// Detects un-committed Latin pinyin composing input (e.g., "wo'xiang" / "kangshen") so IME composition never flickers the subtitle.
    public static func looksLikePinyinComposing(_ text: String) -> Bool {
        guard !text.isEmpty, !PrivacyShield.containsChinese(text), text.count <= 32 else { return false }
        return text.unicodeScalars.allSatisfy { sc in
            (sc.value >= 97 && sc.value <= 122) || sc == "'" || sc == " "
        }
    }
}
