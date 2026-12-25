package com.subtle.app.engine

import com.subtle.app.model.AppSceneDetector
import com.subtle.app.model.AppSettings
import com.subtle.app.model.DisplayTier
import com.subtle.app.model.SceneKind
import com.subtle.app.model.SubtitlePayload
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class TranslationPipeline(
    val settings: AppSettings,
    val lexicon: LocalLexicon,
    val sceneDetector: AppSceneDetector,
    val freeOnlineTranslator: FreeOnlineTranslator = FreeOnlineTranslator(),
    val llmTranslator: LLMTranslator = LLMTranslator(null),
    val vault: PersonalVault = PersonalVault(null),
    mainDispatcher: CoroutineDispatcher = Dispatchers.Main
) {
    private val scope = CoroutineScope(SupervisorJob() + mainDispatcher)

    var currentSubtitle: SubtitlePayload? = null
        private set
    var isVisible: Boolean = false
        private set
    var activeScene: SceneKind = SceneKind.GENERAL
        private set
    var actionToast: String? = null
        private set
    var lastLlmError: String? = null
        private set

    private val stateListeners = ArrayList<(SubtitlePayload?, Boolean, String?) -> Unit>()

    private var pauseJob: Job? = null
    private var sentenceJob: Job? = null
    private var hideJob: Job? = null
    private var toastJob: Job? = null

    private var lastProcessedClause: String = ""
    private var lastTranslatedSentence: String = ""
    private var lastRecalledVaultId: String? = null
    private var isCommitInFlight: Boolean = false

    private val contextHistory = ArrayList<ContextTurn>(2)
    private var contextAppKey: String = ""
    private var contextLastUpdatedMs: Long = 0L
    private var activeAppKey: String = ""

    fun addStateListener(listener: (SubtitlePayload?, Boolean, String?) -> Unit) {
        stateListeners.add(listener)
    }

    fun removeStateListener(listener: (SubtitlePayload?, Boolean, String?) -> Unit) {
        stateListeners.remove(listener)
    }

    @Synchronized
    fun clearContextHistory() {
        contextHistory.clear()
        contextAppKey = ""
        contextLastUpdatedMs = 0L
    }

    fun handleHomeOrScreenOff() {
        clearContextHistory()
        hideImmediately()
    }

    fun handleTypingUpdate(
        rawClause: String,
        packageName: String?,
        isPasswordField: Boolean,
        bypassWhitelist: Boolean = false
    ) {
        if (!settings.isEnabled) {
            clearContextHistory()
            hideImmediately()
            return
        }
        val allowed = if (bypassWhitelist) {
            !sceneDetector.isIgnored(packageName)
        } else {
            sceneDetector.isAllowed(packageName, settings.useAppWhitelist, settings.parsedWhitelistEntries)
        }
        if (isPasswordField || !allowed) {
            clearContextHistory()
            hideImmediately()
            return
        }

        val clause = rawClause.trim()
        if (clause.isEmpty()) {
            lexicon.finishPhraseUtterance()
            vault.finishUtterance()
            lastProcessedClause = ""
            lastRecalledVaultId = null
            if (isCommitInFlight || currentSubtitle?.isAfterglow == true || settings.keepSubtitlePinned) {
                return
            }
            scheduleIdleHide(settings.displayDurationSeconds)
            return
        }

        if (looksLikePinyinComposing(clause)) {
            return
        }

        if (!PrivacyShield.containsChinese(clause)) {
            if (isCommitInFlight || currentSubtitle?.isAfterglow == true || settings.keepSubtitlePinned) {
                return
            }
            scheduleIdleHide(minOf(2.0f, settings.displayDurationSeconds))
            return
        }

        if (PrivacyShield.isSensitiveText(clause)) {
            clearContextHistory()
            hideImmediately()
            return
        }

        val scene = if (settings.enableSceneAdaptation) {
            sceneDetector.detect(packageName)
        } else {
            SceneKind.GENERAL
        }
        activeScene = scene
        activeAppKey = packageName.orEmpty()

        if (clause == lastProcessedClause) return
        lastProcessedClause = clause

        isCommitInFlight = false
        hideJob?.cancel()
        pauseJob?.cancel()

        // Step 0: Personal Vault natural reappearance (< 1ms)
        val recalled = vault.matchForNaturalRecall(clause)
        if (recalled != null) {
            sentenceJob?.cancel()
            emitIfChanged(
                SubtitlePayload.create(recalled.expression.chinese, recalled.expression.english, DisplayTier.SAVED, scene),
                true
            )
            if (lastRecalledVaultId != recalled.expression.id) {
                lastRecalledVaultId = recalled.expression.id
                vault.markRecalled(recalled.expression.id)
            }
            lastTranslatedSentence = clause
            scheduleIdleHide(settings.displayDurationSeconds)
            return
        }

        // Step 1: Curated colloquial phrase bank (<5ms, silent rotation)
        val phrase = lexicon.matchPhrase(clause)
        if (phrase != null) {
            sentenceJob?.cancel()
            emitIfChanged(SubtitlePayload.create(phrase.chinese, phrase.englishVariant, DisplayTier.PHRASE, scene), true)
            lastTranslatedSentence = clause
            scheduleIdleHide(settings.displayDurationSeconds)
            return
        }

        // Step 2: Trailing word lookup (<5ms, particle-aware, noise-filtered)
        val word = lexicon.matchTrailingWord(clause, settings.enableStopwordFilter)
        if (word != null && lastTranslatedSentence != clause) {
            emitIfChanged(SubtitlePayload.create(word.chinese, word.gloss, DisplayTier.WORD, scene), true)
            scheduleIdleHide(settings.displayDurationSeconds)
        }

        // Step 3: Sentence translation on punctuation or pause debounce
        if (PrivacyShield.chineseCharacterCount(clause) >= 3) {
            val endedByPunct = endsWithSentencePunctuation(clause)
            val usingFreeOnline = !settings.localOnlyMode && !settings.isLlmConfigured && settings.enableFreeOnlineFallback
            val minPause = if (usingFreeOnline) maxOf(settings.pauseTriggerMs, 850L) else settings.pauseTriggerMs
            val delayMs = if (endedByPunct) 120L else maxOf(260L, minPause)
            scheduleSentenceTranslation(clause, scene, delayMs, isAfterglow = false)
        }
    }

    fun handleCommitOrSend(
        committedClause: String,
        packageName: String?,
        bypassWhitelist: Boolean = false
    ) {
        if (!settings.isEnabled) return
        val allowed = if (bypassWhitelist) {
            !sceneDetector.isIgnored(packageName)
        } else {
            sceneDetector.isAllowed(packageName, settings.useAppWhitelist, settings.parsedWhitelistEntries)
        }
        if (!allowed) return

        val clause = committedClause.trim()
        if (clause.isEmpty() || !PrivacyShield.containsChinese(clause)) {
            return
        }
        if (PrivacyShield.isSensitiveText(clause)) {
            clearContextHistory()
            hideImmediately()
            return
        }

        val scene = if (settings.enableSceneAdaptation) {
            sceneDetector.detect(packageName)
        } else {
            SceneKind.GENERAL
        }
        activeScene = scene
        activeAppKey = packageName.orEmpty()

        isCommitInFlight = true
        pauseJob?.cancel()
        hideJob?.cancel()

        val recalled = vault.matchForNaturalRecall(clause)
        if (recalled != null) {
            sentenceJob?.cancel()
            val payload = SubtitlePayload.create(
                recalled.expression.chinese,
                recalled.expression.english,
                DisplayTier.SAVED,
                scene,
                isAfterglow = true
            )
            emitIfChanged(payload, true)
            if (lastRecalledVaultId != recalled.expression.id) {
                vault.markRecalled(recalled.expression.id)
            }
            recordContextTurn(recalled.expression.chinese, recalled.expression.plainEnglish, activeAppKey)
            vault.finishUtterance()
            lexicon.finishPhraseUtterance()
            lastProcessedClause = ""
            lastRecalledVaultId = null
            lastTranslatedSentence = clause
            scheduleIdleHide(settings.displayDurationSeconds)
            return
        }

        val phrase = lexicon.matchPhrase(clause)
        if (phrase != null) {
            sentenceJob?.cancel()
            val payload = SubtitlePayload.create(
                phrase.chinese,
                phrase.englishVariant,
                DisplayTier.PHRASE,
                scene,
                isAfterglow = true
            )
            emitIfChanged(payload, true)
            recordContextTurn(phrase.chinese, payload.segments.joinToString("") { it.text }, activeAppKey)
            lexicon.finishPhraseUtterance()
            vault.finishUtterance()
            lastProcessedClause = ""
            lastRecalledVaultId = null
            lastTranslatedSentence = clause
            scheduleIdleHide(settings.displayDurationSeconds)
            return
        }

        lexicon.finishPhraseUtterance()
        vault.finishUtterance()
        lastProcessedClause = ""
        lastRecalledVaultId = null

        val existing = currentSubtitle
        if (lastTranslatedSentence == clause && existing != null &&
            (existing.tier == DisplayTier.IDIOMATIC_SENTENCE || existing.tier == DisplayTier.ONLINE_SENTENCE)
        ) {
            emitIfChanged(existing.copy(isAfterglow = true, isStreaming = false, scene = scene), true)
            scheduleIdleHide(settings.displayDurationSeconds)
            return
        }

        val cleaned = LocalLexicon.normalizeClause(clause)
        if (PrivacyShield.chineseCharacterCount(cleaned) <= 4) {
            val directWord = lexicon.matchTrailingWord(cleaned, filterStopwords = false)
            if (directWord != null && directWord.chinese == cleaned) {
                sentenceJob?.cancel()
                emitIfChanged(SubtitlePayload.create(directWord.chinese, directWord.gloss, DisplayTier.WORD, scene, isAfterglow = true), true)
                lastTranslatedSentence = clause
                scheduleIdleHide(settings.displayDurationSeconds)
                return
            }
        }

        val willRunAsync = settings.isLlmConfigured || (!settings.localOnlyMode && settings.enableFreeOnlineFallback)
        if (willRunAsync) {
            val previewWord = lexicon.matchTrailingWord(cleaned, filterStopwords = false)
            if (previewWord != null) {
                emitIfChanged(
                    SubtitlePayload.create(
                        sourceChinese = cleaned,
                        englishRaw = previewWord.gloss,
                        tier = DisplayTier.WORD,
                        scene = scene,
                        isAfterglow = true,
                        isStreaming = true
                    ),
                    true
                )
            } else if (!isVisible) {
                emitIfChanged(
                    SubtitlePayload.create(
                        sourceChinese = cleaned,
                        englishRaw = "Translating…",
                        tier = DisplayTier.ONLINE_SENTENCE,
                        scene = scene,
                        isAfterglow = true,
                        isStreaming = true
                    ),
                    true
                )
            }
        }

        runSentenceTranslation(clause, scene, isAfterglow = true)
    }

    fun saveCurrentExpression(): Boolean {
        val payload = currentSubtitle ?: return false
        if (!isVisible) return false
        val plain = currentPlainEnglish() ?: return false
        if (plain.isEmpty()) return false
        val added = vault.saveExpression(payload.sourceChinese, payload.englishRaw, payload.scene)
        flashActionToast(if (added) "已收藏 ★" else "已在表达库 ★")
        return added
    }

    fun hideImmediately() {
        isCommitInFlight = false
        pauseJob?.cancel()
        sentenceJob?.cancel()
        hideJob?.cancel()
        lastProcessedClause = ""
        lastRecalledVaultId = null
        emitIfChanged(currentSubtitle, false)
    }

    fun refreshActiveDisplayTimer() {
        if (!isVisible) return
        scheduleIdleHide(settings.displayDurationSeconds)
    }

    fun showPreviewSample() {
        val sample = "这件事我来兜底"
        val phrase = lexicon.matchPhrase(sample)
        val en = phrase?.englishVariant ?: "I've [[got this covered]]."
        lexicon.finishPhraseUtterance()
        isCommitInFlight = true
        emitIfChanged(SubtitlePayload.create(sample, en, DisplayTier.PHRASE, SceneKind.WORK, isAfterglow = true), true)
        scheduleIdleHide(settings.displayDurationSeconds)
    }

    fun currentPlainEnglish(): String? {
        if (!isVisible) return null
        val payload = currentSubtitle ?: return null
        val plain = payload.segments.joinToString("") { it.text }.trim()
        return if (plain.isEmpty() || plain == "Translating…") null else plain
    }

    fun flashActionToast(message: String) {
        toastJob?.cancel()
        actionToast = message
        notifyListeners()
        toastJob = scope.launch {
            delay(1400L)
            actionToast = null
            notifyListeners()
        }
    }

    @Synchronized
    fun activeContextTurns(appKey: String): List<ContextTurn> {
        if (!settings.enableContextMemory) {
            clearContextHistory()
            return emptyList()
        }
        val now = System.currentTimeMillis()
        if (appKey != contextAppKey || (now - contextLastUpdatedMs) > 180_000L) {
            return emptyList()
        }
        return contextHistory.toList()
    }

    @Synchronized
    fun recordContextTurn(chinese: String, english: String, appKey: String) {
        if (!settings.enableContextMemory) return
        val zh = chinese.trim()
        val en = english.trim()
        if (zh.isEmpty() || en.isEmpty() || PrivacyShield.isSensitiveText(zh)) return

        val now = System.currentTimeMillis()
        if (appKey != contextAppKey || (now - contextLastUpdatedMs) > 180_000L) {
            contextHistory.clear()
            contextAppKey = appKey
        }
        if (contextHistory.lastOrNull()?.chinese == zh) {
            contextHistory[contextHistory.size - 1] = ContextTurn(zh, en)
        } else {
            contextHistory.add(ContextTurn(zh, en))
            while (contextHistory.size > 2) {
                contextHistory.removeAt(0)
            }
        }
        contextLastUpdatedMs = now
    }

    private fun scheduleSentenceTranslation(
        clause: String,
        scene: SceneKind,
        delayMs: Long,
        isAfterglow: Boolean
    ) {
        pauseJob?.cancel()
        pauseJob = scope.launch {
            if (delayMs > 0) delay(delayMs)
            runSentenceTranslation(clause, scene, isAfterglow)
        }
    }

    private fun runSentenceTranslation(clause: String, scene: SceneKind, isAfterglow: Boolean) {
        sentenceJob?.cancel()
        hideJob?.cancel()

        val cleanedSource = LocalLexicon.normalizeClause(clause)
        if (cleanedSource.isEmpty()) return

        sentenceJob = scope.launch {
            // Tier L3: AI LLM idiomatic translation (blocked in localOnlyMode unless local loopback)
            if (settings.isLlmConfigured) {
                val config = LLMConfig(settings.llmBaseUrl, settings.llmModel, settings.llmApiKey)
                val appKey = activeAppKey
                val ctxTurns = activeContextTurns(appKey)
                try {
                    var receivedAny = false
                    var latest = ""
                    llmTranslator.streamTranslate(cleanedSource, scene, config, ctxTurns).collect { partial ->
                        if (partial.isNotEmpty()) {
                            receivedAny = true
                            latest = partial
                            emitIfChanged(
                                SubtitlePayload.create(
                                    cleanedSource,
                                    partial,
                                    DisplayTier.IDIOMATIC_SENTENCE,
                                    scene,
                                    isAfterglow = isAfterglow,
                                    isStreaming = true
                                ),
                                true
                            )
                        }
                    }
                    if (receivedAny) {
                        lastLlmError = null
                        lastTranslatedSentence = clause
                        val finalPayload = SubtitlePayload.create(
                            cleanedSource,
                            latest,
                            DisplayTier.IDIOMATIC_SENTENCE,
                            scene,
                            isAfterglow = isAfterglow,
                            isStreaming = false
                        )
                        emitIfChanged(finalPayload, true)
                        recordContextTurn(cleanedSource, finalPayload.segments.joinToString("") { it.text }, appKey)
                        scheduleIdleHide(settings.displayDurationSeconds)
                        return@launch
                    }
                } catch (ce: CancellationException) {
                    throw ce
                } catch (e: Exception) {
                    lastLlmError = e.message
                }
            }

            // Tier L2.5: Enhanced free online sentence fallback (respects localOnlyMode!)
            if (!settings.localOnlyMode && settings.enableFreeOnlineFallback) {
                try {
                    val translated = ColloquialEnhancer.translateEnhanced(
                        cleanedSource,
                        lexicon
                    ) { piece -> freeOnlineTranslator.translate(piece) }

                    if (!translated.isNullOrEmpty()) {
                        lastTranslatedSentence = clause
                        emitIfChanged(
                            SubtitlePayload.create(
                                cleanedSource,
                                translated,
                                DisplayTier.ONLINE_SENTENCE,
                                scene,
                                isAfterglow = isAfterglow,
                                isStreaming = false
                            ),
                            true
                        )
                        scheduleIdleHide(settings.displayDurationSeconds)
                        return@launch
                    }
                } catch (ce: CancellationException) {
                    throw ce
                } catch (_: Exception) {
                }
            }

            // Pure offline keyword gloss fallback
            val kw = lexicon.extractSentenceKeywordsGloss(cleanedSource)
            if (!kw.isNullOrEmpty()) {
                lastTranslatedSentence = clause
                emitIfChanged(
                    SubtitlePayload.create(cleanedSource, kw, DisplayTier.WORD, scene, isAfterglow = isAfterglow),
                    true
                )
                scheduleIdleHide(settings.displayDurationSeconds)
            } else if (currentSubtitle?.englishRaw == "Translating…") {
                isCommitInFlight = false
                emitIfChanged(currentSubtitle, false)
            }
        }
    }

    private fun scheduleIdleHide(seconds: Float) {
        hideJob?.cancel()
        if (settings.keepSubtitlePinned) return
        val ms = (maxOf(1.5f, seconds) * 1000f).toLong()
        hideJob = scope.launch {
            delay(ms)
            isCommitInFlight = false
            emitIfChanged(currentSubtitle, false)
        }
    }

    private fun emitIfChanged(payload: SubtitlePayload?, visible: Boolean) {
        if (currentSubtitle == payload && isVisible == visible) return
        currentSubtitle = payload
        isVisible = visible
        notifyListeners()
    }

    private fun notifyListeners() {
        val snapPayload = currentSubtitle
        val snapVisible = isVisible
        val snapToast = actionToast
        for (l in stateListeners.toList()) {
            l.invoke(snapPayload, snapVisible, snapToast)
        }
    }

    companion object {
        private fun endsWithSentencePunctuation(text: String): Boolean {
            if (text.isEmpty()) return false
            return "。！？!?；;\n".contains(text.last())
        }

        fun looksLikePinyinComposing(text: String): Boolean {
            if (text.isEmpty() || text.length > 32 || PrivacyShield.containsChinese(text)) return false
            for (ch in text) {
                if (!(ch in 'a'..'z' || ch == '\'' || ch == ' ')) return false
            }
            return true
        }
    }
}
