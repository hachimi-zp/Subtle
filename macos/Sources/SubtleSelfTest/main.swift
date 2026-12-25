import Foundation
import AppKit
import SwiftUI
import SubtleCore

private var passed = 0
private var failed = 0

private func check(_ condition: Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if condition {
        passed += 1
    } else {
        failed += 1
        print("❌ FAIL (\(file):\(line)): \(message)")
    }
}

private func resolveSharedDir() -> URL {
    let thisFile = URL(fileURLWithPath: #filePath)
    return thisFile
        .deletingLastPathComponent() // SubtleSelfTest
        .deletingLastPathComponent() // Sources
        .deletingLastPathComponent() // macos
        .deletingLastPathComponent() // Subtle
        .appendingPathComponent("shared")
}

@MainActor
private func runAllTests() async {
    let sharedDir = resolveSharedDir()
    print("Running Subtle Core Self-Tests against \(sharedDir.path)...")

    // 1. Dictionary & Stopwords
    let lexicon = LocalLexicon()
    lexicon.load(
        dictionaryURL: sharedDir.appendingPathComponent("dictionary.tsv"),
        phrasesURL: sharedDir.appendingPathComponent("phrases.json"),
        stopwordsURL: sharedDir.appendingPathComponent("stopwords.json")
    )
    check(lexicon.dictionaryCount > 50_000, "Dictionary should load > 50,000 entries (got \(lexicon.dictionaryCount))")
    check(lexicon.phraseGroupCount > 100, "Phrase bank should load > 100 groups (got \(lexicon.phraseGroupCount))")

    let match = lexicon.matchTrailingWord(in: "我不打算再妥协", filterStopwords: true)
    check(match?.chinese == "妥协" && match?.gloss == "compromise", "Trailing word should match 妥协 -> compromise")

    let matchParticle = lexicon.matchTrailingWord(in: "别再妥协了", filterStopwords: true)
    check(matchParticle?.chinese == "妥协" && matchParticle?.gloss == "compromise", "Particle-stripped trailing word should match 妥协")

    let kwGloss = lexicon.extractSentenceKeywordsGloss(in: "今天下午三点我们开个短会过一下新的方案")
    check(kwGloss != nil && kwGloss!.contains("方案"), "Offline keyword fallback should extract 方案")

    let filtered = lexicon.matchTrailingWord(in: "我想知道今天", filterStopwords: true)
    check(filtered == nil, "Elementary stopword 今天 should be filtered out")

    let unfiltered = lexicon.matchTrailingWord(in: "今天", filterStopwords: false)
    check(unfiltered?.chinese == "今天", "With filter off, 今天 should match")

    // 2. Colloquial Phrase Silent Rotation
    let first = lexicon.matchPhrase("没问题")
    let firstAgain = lexicon.matchPhrase("没问题！")
    check(first != nil && first?.englishVariant == firstAgain?.englishVariant, "Same utterance should not jitter")
    lexicon.finishPhraseUtterance()

    let second = lexicon.matchPhrase("没问题")
    check(second != nil && second?.englishVariant != first?.englishVariant, "Next utterance should silently rotate")
    lexicon.finishPhraseUtterance()

    let third = lexicon.matchPhrase("没问题")
    check(third != nil && third?.englishVariant != second?.englishVariant, "Third utterance should rotate again")
    lexicon.finishPhraseUtterance()

    // 3. Single-Chunk Highlight Parsing
    let normal = SubtitlePayload.parseHighlightedText("I'll [[get back to you]] later.")
    check(normal.count == 3 && normal[1].text == "get back to you" && normal[1].isHighlighted, "Standard [[highlight]] parsing")

    let streaming = SubtitlePayload.parseHighlightedText("I've [[got this cov")
    check(streaming.count == 2 && streaming[1].text == "got this cov" && streaming[1].isHighlighted, "Streaming partial bracket parsing")

    let md = SubtitlePayload.parseHighlightedText("Let's **touch base** tomorrow.")
    check(md.count == 3 && md[1].text == "touch base" && md[1].isHighlighted, "Markdown **bold** fallback parsing")

    // 4. Privacy Shield
    check(PrivacyShield.isSensitiveText("我的手机号是13812345678"), "Mobile number should be blocked")
    check(PrivacyShield.isSensitiveText("密钥 sk-abc1234567890xyz"), "API key should be blocked")
    check(PrivacyShield.isSensitiveText("验证码: 849201"), "OTP code should be blocked")
    check(!PrivacyShield.isSensitiveText("今天下午三点开个短会过一下方案"), "Normal Chinese sentence should pass")
    check(PrivacyShield.containsChinese("中文测试") && !PrivacyShield.containsChinese("Hello 123"), "Chinese detection")

    // 5. Scene Detection & Ignored Apps
    let detector = AppSceneDetector(dataURL: sharedDir.appendingPathComponent("app_scenes.json"))
    check(detector.detect(bundleId: "com.tencent.xinWeChat", appName: "微信") == .casual, "WeChat -> casual")
    check(detector.detect(bundleId: "com.bytedance.feishu", appName: "飞书") == .work, "Feishu -> work")
    check(detector.detect(bundleId: "com.microsoft.VSCode", appName: "Code") == .tech, "VSCode -> tech")
    check(detector.isIgnored(bundleId: "com.1password.1password"), "1Password should be ignored")
    check(!detector.isIgnored(bundleId: "com.apple.Notes"), "Notes should not be ignored")

    // 6. Clause Extraction
    let ext1 = InputObserver.extractCurrentClause(from: "第一行已经写完了。\n这是第二句。这件事我来兜底")
    check(ext1.clause == "这件事我来兜底", "Multiline + multi-sentence clause extraction")
    let ext2 = InputObserver.extractCurrentClause(from: "前面一句。这件事我来兜底。")
    check(ext2.clause == "这件事我来兜底。", "Preserves final period to trigger sentence translation")
    let ext3 = InputObserver.extractCurrentClause(from: "刚发完一句\n")
    check(ext3.clause.isEmpty, "Empty clause right after newline")

    // 7. Chunking helper & ColloquialEnhancer on real banter ("康神开播了，真的假的。我去，真开播了")
    let longText = "我今天下午本来打算去公园散步顺便买一杯咖啡的，但是突然下起了大雨，所以我决定待在家里看电影，顺便把这周的工作复盘全部写完，并且再整理一下下周的产品开发计划和需求排期，争取明天上午就能和大家对齐。"
    let chunks = FreeOnlineTranslator.splitIntoChunks(longText, maxChars: 60)
    check(chunks.count >= 2 && chunks.allSatisfy { $0.count <= 65 }, "Long Chinese text splits into safe chunks")

    let enhancedBanter = await ColloquialEnhancer.translateEnhanced(
        "康神开播了，真的假的。我去，真开播了",
        lexicon: lexicon,
        mtTranslate: { piece in
            if piece == "康神" { return "Kangshen" }
            return piece
        }
    )
    print("Enhanced banter sample:", enhancedBanter ?? "nil")
    check(enhancedBanter != nil && enhancedBanter!.contains("Kangshen is") && enhancedBanter!.contains("live"), "Should localize 开播了 as live")
    check(enhancedBanter!.contains("For real?") && enhancedBanter!.contains("Whoa"), "Should localize 真的假的 & 我去 idiomatically")
    check(!enhancedBanter!.contains("I'll go") && !enhancedBanter!.contains("real or fake"), "Must not produce stiff Chinglish")

    // 8. End-to-End Pipeline Flow + Settings Persistence
    let suiteName = "com.subtle.selftest.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let settings = AppSettings(defaults: defaults)
    check(settings.keepSubtitlePinned == true, "Default keepSubtitlePinned should be true")
    settings.enableAppleOfflineL2 = false
    settings.enableFreeOnlineFallback = false
    settings.enableLLML3 = false
    settings.displayDurationSeconds = 6.0
    settings.boxOpacity = 0.35
    settings.fontStyle = .serif
    settings.hasCompletedOnboarding = true

    // Verify settings persistence across reloads
    let reloadedSettings = AppSettings(defaults: defaults)
    check(abs(reloadedSettings.boxOpacity - 0.35) < 0.001, "boxOpacity should persist")
    check(reloadedSettings.fontStyle == .serif, "fontStyle should persist")
    check(reloadedSettings.hasCompletedOnboarding == true, "hasCompletedOnboarding should persist")

    let pipeline = TranslationPipeline(
        settings: settings,
        lexicon: lexicon,
        sceneDetector: detector,
        appleTranslator: AppleTranslator(),
        llmTranslator: LLMTranslator(promptsURL: sharedDir.appendingPathComponent("prompts.json"))
    )

    pipeline.handleTypingUpdate(rawClause: "不要妥协", appBundleId: "com.tencent.xinWeChat", appName: "微信", isSecureField: false)
    check(pipeline.isVisible && pipeline.currentSubtitle?.tier == .word && pipeline.currentSubtitle?.sourceChinese == "妥协", "L1 word tier triggered")

    pipeline.handleTypingUpdate(rawClause: "这件事我来兜底", appBundleId: "com.bytedance.feishu", appName: "飞书", isSecureField: false)
    check(pipeline.currentSubtitle?.tier == .phrase && pipeline.currentSubtitle?.scene == .work, "L1 phrase tier + scene detected")
    check(pipeline.currentSubtitle?.segments.contains(where: { $0.isHighlighted }) == true, "Phrase has highlighted chunk")

    pipeline.handleCommitOrSend(committedClause: "这件事我来兜底", appBundleId: "com.bytedance.feishu", appName: "飞书")
    check(pipeline.isVisible && pipeline.currentSubtitle?.isAfterglow == true, "Enter triggers Afterglow")

    // Regression test: clearing the input box immediately after Send must NOT dismiss the subtitle!
    pipeline.handleTypingUpdate(rawClause: "", appBundleId: "com.bytedance.feishu", appName: "飞书", isSecureField: false)
    try? await Task.sleep(nanoseconds: 600_000_000) // wait 0.6s > old 0.45s bug window
    check(pipeline.isVisible && pipeline.currentSubtitle?.isAfterglow == true, "Clearing box after Send must keep Afterglow visible")

    // Arbitrary sentence commit with offline fallback still shows subtitle
    pipeline.handleCommitOrSend(committedClause: "今天下午三点我们开个短会过一下新的方案", appBundleId: "com.bytedance.feishu", appName: "飞书")
    try? await Task.sleep(nanoseconds: 150_000_000)
    check(pipeline.isVisible && pipeline.currentSubtitle != nil, "Arbitrary sentence commit displays subtitle even offline")

    pipeline.handleTypingUpdate(rawClause: "密码", appBundleId: "com.apple.Safari", appName: "Safari", isSecureField: true)
    check(!pipeline.isVisible, "Secure field hides subtitle immediately")

    // 9. P1 Light Context Memory & Plain English Borrow Helper
    pipeline.recordContextTurn(chinese: "康神开播了", english: "Kangshen is live!", appKey: "微信")
    pipeline.recordContextTurn(chinese: "真的假的", english: "For real?", appKey: "微信")
    let ctxSameApp = pipeline.activeContextTurns(for: "微信")
    check(ctxSameApp.count == 2 && ctxSameApp[0].chinese == "康神开播了", "Context memory retains last 2 turns in same app")
    check(pipeline.activeContextTurns(for: "飞书").isEmpty, "Context memory isolates across different apps")

    let msgs = LLMTranslator.buildMessages(systemPrompt: "sys", text: "在哪看", contextTurns: ctxSameApp)
    check(msgs.count == 6 && msgs.last?["content"] == "在哪看", "LLM messages include 2 prior turns + latest message")

    pipeline.setPreviewPayload(SubtitlePayload(sourceChinese: "兜底", englishRaw: "I've [[got this covered]].", tier: .phrase, scene: .work))
    check(pipeline.currentPlainEnglish() == "I've got this covered.", "Borrow helper strips [[highlight]] markers cleanly")
    check(LLMPreset.zhipu.apiKeyPortalURL != nil && LLMPreset.siliconflow.apiKeyPortalURL != nil, "New presets expose API key URLs")

    // 10. P0 & P1 Upgrade Tests: Local-only default, Context Purge, App Whitelist, IME Anti-Flicker, Personal Vault & Weekly Review
    check(reloadedSettings.localOnlyMode == true, "Brand-new settings default to localOnlyMode = true")
    reloadedSettings.llmPreset = .ollama
    reloadedSettings.llmBaseURL = "http://127.0.0.1:11434/v1"
    check(reloadedSettings.isLocalLoopbackLLM == true, "Loopback 127.0.0.1 URL is recognized as local")
    reloadedSettings.llmBaseURL = "https://localhost.evil.com/v1"
    check(reloadedSettings.isLocalLoopbackLLM == false, "Spoofed localhost subdomain must not bypass localOnlyMode")
    reloadedSettings.llmBaseURL = "https://evil.com/127.0.0.1"
    check(reloadedSettings.isLocalLoopbackLLM == false, "Loopback IP in URL path must not bypass localOnlyMode")
    check(detector.isAllowed(bundleId: "com.tencent.xinWeChat", appName: "微信", useWhitelist: true, whitelistEntries: ["WeChat", "Feishu"]) == true, "Whitelist allows WeChat")
    check(detector.isAllowed(bundleId: "com.apple.Safari", appName: "Safari", useWhitelist: true, whitelistEntries: ["WeChat", "Feishu"]) == false, "Whitelist blocks Safari")
    check(detector.isAllowed(bundleId: "com.1password.1password", appName: "1Password", useWhitelist: true, whitelistEntries: ["1Password"]) == false, "Privacy blacklist always overrides whitelist")

    pipeline.clearContextHistory()
    check(pipeline.activeContextTurns(for: "微信").isEmpty, "clearContextHistory thoroughly purges memory")

    check(TranslationPipeline.looksLikePinyinComposing("wo'xiang"), "Raw pinyin should be recognized as IME composing")
    check(!TranslationPipeline.looksLikePinyinComposing("我想"), "Chinese text is not raw pinyin")

    let tmpVaultURL = FileManager.default.temporaryDirectory.appendingPathComponent("subtle_vault_\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: tmpVaultURL) }
    let vault = PersonalVault(storageURL: tmpVaultURL)
    let vaultPipeline = TranslationPipeline(
        settings: settings,
        lexicon: lexicon,
        sceneDetector: detector,
        appleTranslator: AppleTranslator(),
        llmTranslator: LLMTranslator(promptsURL: sharedDir.appendingPathComponent("prompts.json")),
        vault: vault
    )
    vaultPipeline.setPreviewPayload(SubtitlePayload(sourceChinese: "先同步一下进度", englishRaw: "Let's [[sync up]] on the progress.", tier: .idiomaticSentence, scene: .work))
    check(vaultPipeline.saveCurrentExpression() == true, "One-key save stores expression in PersonalVault")
    check(vaultPipeline.saveCurrentExpression() == false, "Duplicate save does not duplicate entry")
    // Save a second English variant for the same Chinese -> smart rotation across saved variants
    check(vault.saveExpression(chinese: "先同步一下进度", englishRaw: "Quick [[heads-up]] on where we stand.", scene: .work) == true, "Second variant saved cleanly")
    let weeklyItems = vault.weeklyReviewItems(limit: 5)
    check(weeklyItems.count == 2, "Weekly review returns saved expressions")

    // Natural recall on exact and fuzzy similar Chinese
    vaultPipeline.handleTypingUpdate(rawClause: "先同步一下进度", appBundleId: "com.bytedance.feishu", appName: "飞书", isSecureField: false, bypassWhitelist: true)
    check(vaultPipeline.currentSubtitle?.tier == .saved, "Exact saved expression naturally reappears with .saved tier")
    let firstRecalledEn = vaultPipeline.currentSubtitle?.englishRaw
    vault.finishUtterance()
    vaultPipeline.handleTypingUpdate(rawClause: "先同步一下进度", appBundleId: "com.bytedance.feishu", appName: "飞书", isSecureField: false, bypassWhitelist: true)
    // Next utterance rotates to the least-seen saved variant!
    vaultPipeline.handleTypingUpdate(rawClause: "先同步一下进度啊", appBundleId: "com.bytedance.feishu", appName: "飞书", isSecureField: false, bypassWhitelist: true)
    check(vaultPipeline.currentSubtitle?.tier == .saved, "Similar Chinese triggers natural fuzzy recall")
    check(vaultPipeline.currentSubtitle?.englishRaw != nil && firstRecalledEn != nil, "Vault natural recall produced valid English")

    // 11. Optional Live Network End-to-End Integration Test (SUBTYPE_LIVE_NET=1)
    if ProcessInfo.processInfo.environment["SUBTYPE_LIVE_NET"] == "1" {
        print("Running LIVE network end-to-end integration tests...")
        let liveOnline = FreeOnlineTranslator()
        let liveBanter = await ColloquialEnhancer.translateEnhanced(
            "康神开播了，真的假的。我去，真开播了",
            lexicon: lexicon,
            mtTranslate: { piece in await liveOnline.translate(piece) }
        )
        print("  [LIVE] Banter ->", liveBanter ?? "nil")
        check(liveBanter != nil && liveBanter!.lowercased().contains("live") && !liveBanter!.contains("I'll go"), "Live banter translation should be idiomatic")

        let liveLong = await ColloquialEnhancer.translateEnhanced(
            "我今天下午本来打算去公园散步顺便买一杯咖啡的，但是突然下起了大雨，所以我决定待在家里看电影顺便把这周的工作复盘写完。",
            lexicon: lexicon,
            mtTranslate: { piece in await liveOnline.translate(piece) }
        )
        print("  [LIVE] Long paragraph ->", liveLong ?? "nil")
        check(liveLong != nil && liveLong!.count > 80, "Live long paragraph translation should return complete multi-line English")

        // Verify global hotkey manager registers & unregisters cleanly without crashing
        let hotkeys = GlobalHotkeyManager(pipeline: pipeline)
        hotkeys.register()
        hotkeys.unregister()
        check(true, "GlobalHotkeyManager register/unregister succeeded cleanly")
    }

    // 9. Visual layout verification for long wrapped English subtitles (movieBar & compactPill)
    if let snapshotDir = ProcessInfo.processInfo.environment["SUBTYPE_SNAPSHOT_DIR"] {
        _ = NSApplication.shared
        settings.boxOpacity = 0.84
        settings.fontStyle = .rounded
        settings.fontSize = 18
        let longPayload = SubtitlePayload(
            sourceChinese: "我今天下午本来打算去公园散步顺便买一杯咖啡的，但是突然下起了大雨，所以我决定待在家里看电影顺便把这周的工作复盘写完。",
            englishRaw: "I originally planned to go for a walk in the park and grab a cup of coffee this afternoon, but it suddenly [[started pouring]], so I decided to stay home, watch a movie, and finish writing up this week's retrospective.",
            tier: .onlineSentence,
            scene: .casual,
            isAfterglow: true,
            isStreaming: false
        )
        pipeline.setPreviewPayload(longPayload)

        for style in [DisplayStyle.movieBar, DisplayStyle.compactPill] {
            settings.displayStyle = style
            let view = SubtitleBarView(pipeline: pipeline, settings: settings)
                .background(Color(red: 0.22, green: 0.26, blue: 0.34))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0
            if let nsImg = renderer.nsImage,
               let tiff = nsImg.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                let outURL = URL(fileURLWithPath: snapshotDir).appendingPathComponent("wrap_\(style.rawValue).png")
                try? png.write(to: outURL)
                print("Rendered visual verification: \(outURL.path) (\(Int(nsImg.size.width))x\(Int(nsImg.size.height)))")
            }
        }
    }

    print("✅ Passed \(passed) checks, \(failed) failed.")
    if failed > 0 {
        exit(1)
    }
}

let sem = DispatchSemaphore(value: 0)
Task { @MainActor in
    await runAllTests()
    sem.signal()
}
// Pump main runloop briefly until MainActor task finishes
while sem.wait(timeout: .now() + 0.01) == .timedOut {
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
}
