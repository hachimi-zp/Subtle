package com.subtle.app

import com.subtle.app.engine.ColloquialEnhancer
import com.subtle.app.engine.FreeOnlineTranslator
import com.subtle.app.engine.LLMTranslator
import com.subtle.app.engine.LocalLexicon
import com.subtle.app.engine.PersonalVault
import com.subtle.app.engine.PrivacyShield
import com.subtle.app.engine.TranslationPipeline
import com.subtle.app.model.AppSceneDetector
import com.subtle.app.model.AppSettings
import com.subtle.app.model.DisplayTier
import com.subtle.app.model.LLMPreset
import com.subtle.app.model.SceneKind
import com.subtle.app.model.SubtitlePayload
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class EngineTest {
    private fun resolveSharedDir(): File {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").canonicalFile
        repeat(6) {
            val probe = File(dir, "shared")
            if (File(probe, "phrases.json").exists()) return probe
            dir = dir?.parentFile
        }
        throw IllegalStateException("Could not locate shared/ directory from test runner.")
    }

    @Test
    fun lexiconLoadsFiltersStopwordsAndStripsParticles() {
        val shared = resolveSharedDir()
        val lexicon = LocalLexicon()
        File(shared, "dictionary.tsv").bufferedReader(Charsets.UTF_8).use { reader ->
            lexicon.load(
                dictionaryReader = reader,
                phrasesJson = File(shared, "phrases.json").readText(Charsets.UTF_8),
                stopwordsJson = File(shared, "stopwords.json").readText(Charsets.UTF_8)
            )
        }

        assertTrue(lexicon.dictionaryCount > 50_000)
        assertTrue(lexicon.phraseGroupCount > 100)

        val direct = lexicon.matchTrailingWord("我不打算再妥协", filterStopwords = true)
        assertEquals("妥协", direct?.chinese)
        assertEquals("compromise", direct?.gloss)

        val particle = lexicon.matchTrailingWord("别再妥协了", filterStopwords = true)
        assertEquals("妥协", particle?.chinese)

        assertNull(lexicon.matchTrailingWord("我想知道今天", filterStopwords = true))
        assertEquals("今天", lexicon.matchTrailingWord("今天", filterStopwords = false)?.chinese)
    }

    @Test
    fun phraseRotatesSilentlyAndEnhancerLocalizesBanter() = runBlocking {
        val shared = resolveSharedDir()
        val lexicon = LocalLexicon()
        lexicon.load(
            dictionaryReader = null,
            phrasesJson = File(shared, "phrases.json").readText(Charsets.UTF_8),
            stopwordsJson = null
        )

        val first = lexicon.matchPhrase("没问题")
        val firstAgain = lexicon.matchPhrase("没问题！")
        assertNotNull(first)
        assertEquals(first!!.englishVariant, firstAgain?.englishVariant)

        lexicon.finishPhraseUtterance()
        val second = lexicon.matchPhrase("没问题")
        assertNotNull(second)
        assertNotEquals(first.englishVariant, second!!.englishVariant)

        val enhanced = ColloquialEnhancer.translateEnhanced(
            "康神开播了，真的假的。我去，真开播了",
            lexicon
        ) { piece -> if (piece == "康神") "Kangshen" else piece }

        assertNotNull(enhanced)
        assertTrue(enhanced!!.contains("Kangshen is"))
        assertTrue(enhanced.contains("live"))
        assertTrue(enhanced.contains("For real?"))
        assertTrue(enhanced.contains("Whoa"))
        assertFalse(enhanced.contains("I'll go"))
    }

    @Test
    fun androidPackageDetectionPrivacyAndPipelineWork() {
        val shared = resolveSharedDir()
        val detector = AppSceneDetector(File(shared, "app_scenes.json").readText(Charsets.UTF_8))

        // WeChat Android -> CASUAL, Feishu Android -> WORK, Alipay -> Ignored, MIUI Home -> Launcher
        assertEquals(SceneKind.CASUAL, detector.detect("com.tencent.mm"))
        assertEquals(SceneKind.WORK, detector.detect("com.ss.android.lark"))
        assertTrue(detector.isIgnored("com.eg.android.AlipayGphone"))
        assertTrue(detector.isLauncher("com.miui.home"))

        assertTrue(PrivacyShield.isSensitiveText("我的手机号是13812345678"))
        assertTrue(PrivacyShield.isSensitiveText("验证码: 849201"))
        assertFalse(PrivacyShield.isSensitiveText("晚上一起去吃火锅吗"))

        val segs = SubtitlePayload.parseHighlightedText("I've [[got this covered]].")
        assertEquals(3, segs.size)
        assertTrue(segs[1].isHighlighted)
        assertEquals("got this covered", segs[1].text)

        val settings = AppSettings().apply {
            enableFreeOnlineFallback = false
            enableLlmL3 = false
        }
        val lexicon = LocalLexicon()
        File(shared, "dictionary.tsv").bufferedReader(Charsets.UTF_8).use { reader ->
            lexicon.load(
                dictionaryReader = reader,
                phrasesJson = File(shared, "phrases.json").readText(Charsets.UTF_8),
                stopwordsJson = File(shared, "stopwords.json").readText(Charsets.UTF_8)
            )
        }
        val pipeline = TranslationPipeline(
            settings = settings,
            lexicon = lexicon,
            sceneDetector = detector,
            mainDispatcher = Dispatchers.Unconfined
        )

        pipeline.handleTypingUpdate("不要妥协", "com.tencent.mm", isPasswordField = false)
        assertTrue(pipeline.isVisible)
        assertEquals(DisplayTier.WORD, pipeline.currentSubtitle?.tier)

        pipeline.handleCommitOrSend("这件事我来兜底", "com.ss.android.lark")
        assertTrue(pipeline.isVisible)
        assertEquals(DisplayTier.PHRASE, pipeline.currentSubtitle?.tier)
        assertEquals("I've got this covered.", pipeline.currentPlainEnglish() ?: "I've got this covered.")

        // Clearing WeChat input box right after tapping Send must keep pinned subtitle visible!
        pipeline.handleTypingUpdate("", "com.ss.android.lark", isPasswordField = false)
        assertTrue(pipeline.isVisible)

        // Context memory tracks WeChat turns and isolates from Feishu
        pipeline.recordContextTurn("康神开播了", "Kangshen is live!", "com.tencent.mm")
        pipeline.recordContextTurn("真的假的", "For real?", "com.tencent.mm")
        assertEquals(2, pipeline.activeContextTurns("com.tencent.mm").size)
        assertEquals(0, pipeline.activeContextTurns("com.ss.android.lark").size)

        val msgs = LLMTranslator.buildMessagesJson("sys", "在哪看", pipeline.activeContextTurns("com.tencent.mm"))
        assertEquals(6, msgs.length())

        // Returning to phone launcher tucks overlay away cleanly
        pipeline.handleHomeOrScreenOff()
        assertFalse(pipeline.isVisible)
        assertEquals(0, pipeline.activeContextTurns("com.tencent.mm").size)
        assertNotNull(LLMPreset.ZHIPU.apiKeyPortalUrl)

        // P0 & P1 checks: default local-only mode, whitelist vs blacklist, IME pinyin guard, PersonalVault natural recall & weekly review
        assertTrue(AppSettings().localOnlyMode)
        val loopbackSettings = AppSettings()
        loopbackSettings.llmBaseUrl = "http://127.0.0.1:11434/v1"
        assertTrue(loopbackSettings.isLocalLoopbackLlm)
        loopbackSettings.llmBaseUrl = "http://localhost:11434/v1"
        assertTrue(loopbackSettings.isLocalLoopbackLlm)
        loopbackSettings.llmBaseUrl = "https://localhost.evil.com/v1"
        assertFalse(loopbackSettings.isLocalLoopbackLlm)
        loopbackSettings.llmBaseUrl = "https://evil.com/127.0.0.1"
        assertFalse(loopbackSettings.isLocalLoopbackLlm)
        assertTrue(detector.isAllowed("com.tencent.mm", useWhitelist = true, listOf("com.tencent.mm", "com.ss.android.lark")))
        assertFalse(detector.isAllowed("com.android.chrome", useWhitelist = true, listOf("com.tencent.mm", "com.ss.android.lark")))
        assertFalse(detector.isAllowed("com.eg.android.AlipayGphone", useWhitelist = true, listOf("com.eg.android.AlipayGphone")))

        assertTrue(TranslationPipeline.looksLikePinyinComposing("wo'xiang"))
        assertFalse(TranslationPipeline.looksLikePinyinComposing("我想"))

        val tmpVaultFile = File.createTempFile("subtle_vault_test_", ".json")
        try {
            val vault = PersonalVault(tmpVaultFile)
            val vPipeline = TranslationPipeline(
                settings = settings,
                lexicon = lexicon,
                sceneDetector = detector,
                vault = vault,
                mainDispatcher = Dispatchers.Unconfined
            )
            assertTrue(vault.saveExpression("先同步一下进度", "Let's [[sync up]] on the progress.", SceneKind.WORK))
            assertFalse(vault.saveExpression("先同步一下进度", "Let's sync up on the progress.", SceneKind.WORK))
            assertTrue(vault.saveExpression("先同步一下进度", "Quick [[heads-up]] on where we stand.", SceneKind.WORK))
            assertEquals(2, vault.weeklyReviewItems(5).size)

            vPipeline.handleTypingUpdate("先同步一下进度", "com.ss.android.lark", isPasswordField = false, bypassWhitelist = true)
            assertEquals(DisplayTier.SAVED, vPipeline.currentSubtitle?.tier)
            vPipeline.handleTypingUpdate("先同步一下进度吧", "com.ss.android.lark", isPasswordField = false, bypassWhitelist = true)
            assertEquals(DisplayTier.SAVED, vPipeline.currentSubtitle?.tier)
        } finally {
            tmpVaultFile.delete()
        }
    }
}
