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
}
