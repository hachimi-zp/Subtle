package com.subtle.app.service

import android.content.Context
import android.content.SharedPreferences
import com.subtle.app.engine.FreeOnlineTranslator
import com.subtle.app.engine.LLMTranslator
import com.subtle.app.engine.LocalLexicon
import com.subtle.app.engine.PersonalVault
import com.subtle.app.engine.TranslationPipeline
import com.subtle.app.model.AppSceneDetector
import com.subtle.app.model.AppSettings
import com.subtle.app.model.DisplayStyle
import com.subtle.app.model.LLMPreset
import com.subtle.app.model.SubtitleFontStyle
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.File

class AppContainer private constructor(val appContext: Context) {
    private val prefs: SharedPreferences =
        appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    val settings: AppSettings = loadSettingsFromPrefs()
    val lexicon: LocalLexicon = LocalLexicon()
    val vault: PersonalVault = PersonalVault(File(appContext.filesDir, "personal_vault.json"))
    val sceneDetector: AppSceneDetector
    val llmTranslator: LLMTranslator
    val pipeline: TranslationPipeline
    val overlayController: OverlayController

    init {
        val phrasesJson = readAssetText("shared/phrases.json")
        val stopwordsJson = readAssetText("shared/stopwords.json")
        val scenesJson = readAssetText("shared/app_scenes.json")
        val promptsJson = readAssetText("shared/prompts.json")

        // Instant (<5ms) phrase & stopword availability on startup
        lexicon.load(
            dictionaryReader = null,
            phrasesJson = phrasesJson,
            stopwordsJson = stopwordsJson
        )

        sceneDetector = AppSceneDetector(scenesJson)
        llmTranslator = LLMTranslator(promptsJson)

        pipeline = TranslationPipeline(
            settings = settings,
            lexicon = lexicon,
            sceneDetector = sceneDetector,
            freeOnlineTranslator = FreeOnlineTranslator(),
            llmTranslator = llmTranslator,
            vault = vault,
            mainDispatcher = Dispatchers.Main
        )

        overlayController = OverlayController(
            appContext = appContext,
            settings = settings,
            pipeline = pipeline
        )

        settings.addListener {
            saveSettingsToPrefs()
            if (!settings.isEnabled) {
                pipeline.clearContextHistory()
                pipeline.hideImmediately()
            } else {
                pipeline.refreshActiveDisplayTimer()
            }
        }

        // Load full 80,000+ entry dictionary asynchronously on IO thread so startup never blocks
        ioScope.launch {
            try {
                appContext.assets.open("shared/dictionary.tsv").bufferedReader(Charsets.UTF_8).use { reader ->
                    lexicon.load(
                        dictionaryReader = reader,
                        phrasesJson = phrasesJson,
                        stopwordsJson = stopwordsJson
                    )
                }
            } catch (_: Exception) {
            }
        }
    }

    private fun readAssetText(assetPath: String): String? {
        return try {
            appContext.assets.open(assetPath).bufferedReader(Charsets.UTF_8).use { it.readText() }
        } catch (_: Exception) {
            null
        }
    }

    private fun loadSettingsFromPrefs(): AppSettings {
        val s = AppSettings()
        s.isEnabled = prefs.getBoolean("isEnabled", true)
        s.hasCompletedOnboarding = prefs.getBoolean("hasCompletedOnboarding", false)
        s.displayStyle = runCatching {
            DisplayStyle.valueOf(prefs.getString("displayStyle", DisplayStyle.MOVIE_BAR.name)!!)
        }.getOrDefault(DisplayStyle.MOVIE_BAR)
        s.fontStyle = runCatching {
            SubtitleFontStyle.valueOf(prefs.getString("fontStyle", SubtitleFontStyle.SANS_DEFAULT.name)!!)
        }.getOrDefault(SubtitleFontStyle.SANS_DEFAULT)
        s.topOffsetDp = prefs.getInt("topOffsetDp", 58)
        s.fontSizeSp = prefs.getFloat("fontSizeSp", 16f)
        s.boxOpacity = prefs.getFloat("boxOpacity", 0.86f)
        s.opacity = prefs.getFloat("opacity", 0.96f)
        s.displayDurationSeconds = prefs.getFloat("displayDurationSeconds", 6.0f)
        s.keepSubtitlePinned = prefs.getBoolean("keepSubtitlePinned", true)
        s.pauseTriggerMs = prefs.getLong("pauseTriggerMs", 750L)
        s.touchToCopyEnabled = prefs.getBoolean("touchToCopyEnabled", false)
        s.enableStopwordFilter = prefs.getBoolean("enableStopwordFilter", true)
        s.enableSceneAdaptation = prefs.getBoolean("enableSceneAdaptation", true)
        s.enableContextMemory = prefs.getBoolean("enableContextMemory", true)
        s.showChineseSource = prefs.getBoolean("showChineseSource", true)
        s.enableFreeOnlineFallback = prefs.getBoolean("enableFreeOnlineFallback", true)
        s.enableLlmL3 = prefs.getBoolean("enableLlmL3", false)
        s.localOnlyMode = if (prefs.contains("localOnlyMode")) {
            prefs.getBoolean("localOnlyMode", true)
        } else {
            !s.enableLlmL3
        }
        s.useAppWhitelist = prefs.getBoolean("useAppWhitelist", false)
        s.appWhitelistText = prefs.getString("appWhitelistText", AppSettings.DEFAULT_ANDROID_WHITELIST)
            ?: AppSettings.DEFAULT_ANDROID_WHITELIST
        s.enableWeeklyReviewReminder = prefs.getBoolean("enableWeeklyReviewReminder", false)
        s.lastWeeklyReviewMs = prefs.getLong("lastWeeklyReviewMs", 0L)
        s.llmPreset = runCatching {
            LLMPreset.valueOf(prefs.getString("llmPreset", LLMPreset.DEEPSEEK.name)!!)
        }.getOrDefault(LLMPreset.DEEPSEEK)
        s.llmBaseUrl = prefs.getString("llmBaseUrl", LLMPreset.DEEPSEEK.defaultBaseUrl)
            ?: LLMPreset.DEEPSEEK.defaultBaseUrl
        s.llmModel = prefs.getString("llmModel", LLMPreset.DEEPSEEK.defaultModel)
            ?: LLMPreset.DEEPSEEK.defaultModel
        s.llmApiKey = SecureCredentialStore.loadApiKey(prefs)
        return s
    }

    private fun saveSettingsToPrefs() {
        SecureCredentialStore.saveApiKey(prefs, settings.llmApiKey)
        prefs.edit()
            .putBoolean("isEnabled", settings.isEnabled)
            .putBoolean("hasCompletedOnboarding", settings.hasCompletedOnboarding)
            .putString("displayStyle", settings.displayStyle.name)
            .putString("fontStyle", settings.fontStyle.name)
            .putInt("topOffsetDp", settings.topOffsetDp)
            .putFloat("fontSizeSp", settings.fontSizeSp)
            .putFloat("boxOpacity", settings.boxOpacity)
            .putFloat("opacity", settings.opacity)
            .putFloat("displayDurationSeconds", settings.displayDurationSeconds)
            .putBoolean("keepSubtitlePinned", settings.keepSubtitlePinned)
            .putLong("pauseTriggerMs", settings.pauseTriggerMs)
            .putBoolean("touchToCopyEnabled", settings.touchToCopyEnabled)
            .putBoolean("enableStopwordFilter", settings.enableStopwordFilter)
            .putBoolean("enableSceneAdaptation", settings.enableSceneAdaptation)
            .putBoolean("enableContextMemory", settings.enableContextMemory)
            .putBoolean("showChineseSource", settings.showChineseSource)
            .putBoolean("localOnlyMode", settings.localOnlyMode)
            .putBoolean("useAppWhitelist", settings.useAppWhitelist)
            .putString("appWhitelistText", settings.appWhitelistText)
            .putBoolean("enableWeeklyReviewReminder", settings.enableWeeklyReviewReminder)
            .putLong("lastWeeklyReviewMs", settings.lastWeeklyReviewMs)
            .putBoolean("enableFreeOnlineFallback", settings.enableFreeOnlineFallback)
            .putBoolean("enableLlmL3", settings.enableLlmL3)
            .putString("llmPreset", settings.llmPreset.name)
            .putString("llmBaseUrl", settings.llmBaseUrl)
            .putString("llmModel", settings.llmModel)
            .apply()
    }

    companion object {
        private const val PREFS_NAME = "subtle_prefs"

        @Volatile
        private var instance: AppContainer? = null

        fun get(context: Context): AppContainer {
            val existing = instance
            if (existing != null) return existing
            return synchronized(this) {
                instance ?: AppContainer(context.applicationContext).also { instance = it }
            }
        }
    }
}
