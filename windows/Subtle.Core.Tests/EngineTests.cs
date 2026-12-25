using Subtle.Core.Engine;
using Subtle.Core.Models;
using Xunit;

namespace Subtle.Core.Tests;

public sealed class EngineTests
{
    private static string ResolveSharedDir()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null)
        {
            var probe = Path.Combine(dir.FullName, "shared");
            if (File.Exists(Path.Combine(probe, "phrases.json")))
            {
                return probe;
            }
            dir = dir.Parent;
        }
        throw new DirectoryNotFoundException("Could not locate shared/ directory from test runner.");
    }

    [Fact]
    public void LexiconLoadsFiltersStopwordsAndStripsParticles()
    {
        var shared = ResolveSharedDir();
        var lexicon = new LocalLexicon();
        lexicon.Load(
            Path.Combine(shared, "dictionary.tsv"),
            Path.Combine(shared, "phrases.json"),
            Path.Combine(shared, "stopwords.json"));

        Assert.True(lexicon.DictionaryCount > 50_000);
        Assert.True(lexicon.PhraseGroupCount > 100);

        var direct = lexicon.MatchTrailingWord("我不打算再妥协", filterStopwords: true);
        Assert.Equal("妥协", direct?.Chinese);
        Assert.Equal("compromise", direct?.Gloss);

        var particle = lexicon.MatchTrailingWord("别再妥协了", filterStopwords: true);
        Assert.Equal("妥协", particle?.Chinese);

        Assert.Null(lexicon.MatchTrailingWord("我想知道今天", filterStopwords: true));
        Assert.Equal("今天", lexicon.MatchTrailingWord("今天", filterStopwords: false)?.Chinese);
    }

    [Fact]
    public void PhraseRotatesSilentlyAcrossUtterances()
    {
        var shared = ResolveSharedDir();
        var lexicon = new LocalLexicon();
        lexicon.Load(null, Path.Combine(shared, "phrases.json"), null);

        var first = lexicon.MatchPhrase("没问题");
        var firstAgain = lexicon.MatchPhrase("没问题！");
        Assert.NotNull(first);
        Assert.Equal(first!.EnglishVariant, firstAgain?.EnglishVariant);

        lexicon.FinishPhraseUtterance();
        var second = lexicon.MatchPhrase("没问题");
        Assert.NotNull(second);
        Assert.NotEqual(first.EnglishVariant, second!.EnglishVariant);
    }

    [Fact]
    public async Task ColloquialEnhancerHandlesLivestreamBanter()
    {
        var shared = ResolveSharedDir();
        var lexicon = new LocalLexicon();
        lexicon.Load(null, Path.Combine(shared, "phrases.json"), null);

        var res = await ColloquialEnhancer.TranslateEnhancedAsync(
            "康神开播了，真的假的。我去，真开播了",
            lexicon,
            piece => Task.FromResult<string?>(piece == "康神" ? "Kangshen" : piece));

        Assert.NotNull(res);
        Assert.Contains("Kangshen is", res!);
        Assert.Contains("live", res!);
        Assert.Contains("For real?", res!);
        Assert.Contains("Whoa", res!);
        Assert.DoesNotContain("I'll go", res!);
        Assert.DoesNotContain("real or fake", res!);
    }

    [Fact]
    public void HighlightParsingAndPrivacyShieldWork()
    {
        var segs = SubtitlePayload.ParseHighlightedText("I'll [[get back to you]] later.");
        Assert.Equal(3, segs.Count);
        Assert.True(segs[1].IsHighlighted);
        Assert.Equal("get back to you", segs[1].Text);

        var md = SubtitlePayload.ParseHighlightedText("Let's **touch base** soon.");
        Assert.Equal("touch base", md[1].Text);
        Assert.True(md[1].IsHighlighted);

        Assert.True(PrivacyShield.IsSensitiveText("我的手机号是13812345678"));
        Assert.True(PrivacyShield.IsSensitiveText("sk-abcdef1234567890"));
        Assert.True(PrivacyShield.IsSensitiveText("验证码: 928102"));
        Assert.False(PrivacyShield.IsSensitiveText("今天下午三点开个短会过一下方案"));
    }

    [Fact]
    public void SceneDetectionAndChunkingWorkForWindows()
    {
        var shared = ResolveSharedDir();
        var detector = new AppSceneDetector(Path.Combine(shared, "app_scenes.json"));

        Assert.Equal(SceneKind.Casual, detector.Detect("WeChat.exe"));
        Assert.Equal(SceneKind.Work, detector.Detect("Feishu.exe"));
        Assert.Equal(SceneKind.Tech, detector.Detect("Code.exe"));
        Assert.True(detector.IsIgnored("1Password.exe"));
        Assert.True(detector.IsIgnored("KeePassXC.exe"));

        var longText = "我今天下午本来打算去公园散步顺便买一杯咖啡的，但是突然下起了大雨，所以我决定待在家里看电影，顺便把这周的工作复盘全部写完，并且再整理一下下周的产品开发计划。";
        var chunks = FreeOnlineTranslator.SplitIntoChunks(longText, 50);
        Assert.True(chunks.Count >= 2);
    }

    [Fact]
    public void SettingsPersistAndDefaultPinnedTrue()
    {
        var tmpFile = Path.Combine(Path.GetTempPath(), $"subtle-test-{Guid.NewGuid()}.json");
        try
        {
            var s = AppSettings.Load(tmpFile);
            Assert.True(s.KeepSubtitlePinned);
            s.BoxOpacity = 0.2;
            s.FontStyle = SubtitleFontStyle.Georgia;
            s.HasCompletedOnboarding = true;

            var s2 = AppSettings.Load(tmpFile);
            Assert.Equal(0.2, s2.BoxOpacity, 2);
            Assert.Equal(SubtitleFontStyle.Georgia, s2.FontStyle);
            Assert.True(s2.HasCompletedOnboarding);
            Assert.True(s2.EnableContextMemory);
            Assert.True(s2.EnableBorrowHotkeys);
        }
        finally
        {
            if (File.Exists(tmpFile)) File.Delete(tmpFile);
        }
    }

    [Fact]
    public void ContextMemoryBorrowHelperAndPresetsWork()
    {
        var shared = ResolveSharedDir();
        var settings = new AppSettings { EnableFreeOnlineFallback = false, EnableLLML3 = false };
        var lexicon = new LocalLexicon();
        lexicon.Load(null, Path.Combine(shared, "phrases.json"), null);
        var pipeline = new TranslationPipeline(settings, lexicon, new AppSceneDetector(null));

        pipeline.RecordContextTurn("康神开播了", "Kangshen is live!", "WeChat.exe");
        pipeline.RecordContextTurn("真的假的", "For real?", "WeChat.exe");
        var sameApp = pipeline.ActiveContextTurns("WeChat.exe");
        Assert.Equal(2, sameApp.Count);
        Assert.Empty(pipeline.ActiveContextTurns("Feishu.exe"));

        var msgs = LLMTranslator.BuildMessages("sys", "在哪看", sameApp);
        Assert.Equal(6, msgs.Count);
        Assert.Equal("在哪看", msgs[^1]["content"]);

        pipeline.ShowPreviewSample();
        var plain = pipeline.CurrentPlainEnglish();
        Assert.NotNull(plain);
        Assert.DoesNotContain("[[", plain!);

        Assert.NotNull(LLMPreset.Zhipu.ApiKeyPortalUrl());
        Assert.NotNull(LLMPreset.SiliconFlow.ApiKeyPortalUrl());
        Assert.NotNull(LLMPreset.Kimi.ApiKeyPortalUrl());
        Assert.NotNull(LLMPreset.Doubao.ApiKeyPortalUrl());
    }

    [Fact]
    public void P0AndP1PrivacyWhitelistVaultAndRecallWork()
    {
        var tmpSettings = Path.Combine(Path.GetTempPath(), $"subtle-p0-{Guid.NewGuid()}.json");
        var tmpVault = Path.Combine(Path.GetTempPath(), $"subtle-vault-{Guid.NewGuid()}.json");
        try
        {
            var settings = AppSettings.Load(tmpSettings);
            Assert.True(settings.LocalOnlyMode);
            settings.LlmApiKey = "sk-test-secret-123456";
            var rawJson = File.ReadAllText(tmpSettings);
            if (OperatingSystem.IsWindows())
            {
                Assert.DoesNotContain("sk-test-secret-123456", rawJson);
                Assert.Contains("dpapi:", rawJson);
            }
            var reloaded = AppSettings.Load(tmpSettings);
            Assert.Equal("sk-test-secret-123456", reloaded.LlmApiKey);

            var detector = new AppSceneDetector(null);
            Assert.True(detector.IsAllowed("WeChat.exe", "微信", useWhitelist: true, ["WeChat", "Feishu"]));
            Assert.False(detector.IsAllowed("notepad.exe", "记事本", useWhitelist: true, ["WeChat", "Feishu"]));
            Assert.False(detector.IsAllowed("1Password.exe", "1Password", useWhitelist: true, ["1Password"]));

            Assert.True(TranslationPipeline.LooksLikePinyinComposing("wo'xiang"));
            Assert.False(TranslationPipeline.LooksLikePinyinComposing("我想"));

            var vault = new PersonalVault(tmpVault);
            var lexicon = new LocalLexicon();
            var pipeline = new TranslationPipeline(settings, lexicon, detector, vault: vault);

            pipeline.RecordContextTurn("康神开播了", "Kangshen is live!", "WeChat.exe");
            Assert.Single(pipeline.ActiveContextTurns("WeChat.exe"));
            pipeline.ClearContextHistory();
            Assert.Empty(pipeline.ActiveContextTurns("WeChat.exe"));

            Assert.True(vault.SaveExpression("先同步一下进度", "Let's [[sync up]] on the progress.", SceneKind.Work));
            Assert.False(vault.SaveExpression("先同步一下进度", "Let's sync up on the progress.", SceneKind.Work));
            Assert.True(vault.SaveExpression("先同步一下进度", "Quick [[heads-up]] on where we stand.", SceneKind.Work));
            Assert.Equal(2, vault.WeeklyReviewItems(5).Count);

            pipeline.HandleTypingUpdate("先同步一下进度", "Feishu.exe", "飞书", isPasswordField: false, bypassWhitelist: true);
            Assert.Equal(DisplayTier.Saved, pipeline.CurrentSubtitle?.Tier);
            pipeline.HandleTypingUpdate("先同步一下进度吧", "Feishu.exe", "飞书", isPasswordField: false, bypassWhitelist: true);
            Assert.Equal(DisplayTier.Saved, pipeline.CurrentSubtitle?.Tier);

            // Strict loopback check: block spoofed hostnames even when Ollama preset is selected
            settings.LlmPreset = LLMPreset.Ollama;
            settings.LlmBaseUrl = "http://127.0.0.1:11434/v1";
            Assert.True(settings.IsLocalLoopbackLlm);
            settings.LlmBaseUrl = "http://localhost:11434/v1";
            Assert.True(settings.IsLocalLoopbackLlm);
            settings.LlmBaseUrl = "https://localhost.evil.com/v1";
            Assert.False(settings.IsLocalLoopbackLlm);
            settings.LlmBaseUrl = "https://evil.com/127.0.0.1";
            Assert.False(settings.IsLocalLoopbackLlm);
        }
        finally
        {
            if (File.Exists(tmpSettings)) File.Delete(tmpSettings);
            if (File.Exists(tmpVault)) File.Delete(tmpVault);
        }
    }

    [Fact]
    public async Task PipelineHandlesConcurrentTypingAndCommitsSafely()
    {
        var shared = ResolveSharedDir();
        var settings = new AppSettings
        {
            LocalOnlyMode = true,
            EnableFreeOnlineFallback = false,
            EnableLLML3 = false,
            KeepSubtitlePinned = false,
            DisplayDurationSeconds = 2.0
        };
        var lexicon = new LocalLexicon();
        lexicon.Load(null, Path.Combine(shared, "phrases.json"), Path.Combine(shared, "stopwords.json"));
        var pipeline = new TranslationPipeline(settings, lexicon, new AppSceneDetector(null));

        var tasks = Enumerable.Range(0, 8).Select(worker => Task.Run(() =>
        {
            for (var i = 0; i < 40; i++)
            {
                pipeline.HandleTypingUpdate("没问题", "WeChat.exe", "微信", isPasswordField: false, bypassWhitelist: true);
                pipeline.HandleCommitOrSend("这件事我来兜底", "Feishu.exe", "飞书", bypassWhitelist: true);
                _ = pipeline.CurrentPlainEnglish();
                if (i % 5 == 0)
                {
                    pipeline.HideImmediately();
                }
            }
        }));

        await Task.WhenAll(tasks);
        pipeline.HideImmediately();
        Assert.False(pipeline.IsVisible);
    }
}
