import SwiftUI
import AppKit
import Translation

private enum SettingsSection: Int, CaseIterable, Identifiable {
    case appearance = 0
    case timing = 1
    case engine = 2
    case vault = 3

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .appearance: return "外观与字体"
        case .timing: return "时长与通用"
        case .engine: return "翻译引擎"
        case .vault: return "表达库"
        }
    }

    var icon: String {
        switch self {
        case .appearance: return "paintbrush.pointed.fill"
        case .timing: return "clock.fill"
        case .engine: return "cpu.fill"
        case .vault: return "star.fill"
        }
    }
}

public struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var pipeline: TranslationPipeline
    @ObservedObject var appleTranslator: AppleTranslator
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    @ObservedObject var vault: PersonalVault
    let onClose: () -> Void

    @State private var selectedSection: SettingsSection = .appearance
    @State private var llmTestState: String = ""
    @State private var isTestingLLM: Bool = false
    @State private var contextClearedHint: String = ""

    private let durationPresets: [Double] = [3, 6, 10, 20]

    public init(
        settings: AppSettings,
        pipeline: TranslationPipeline,
        appleTranslator: AppleTranslator,
        launchAtLogin: LaunchAtLoginManager,
        initialSection: Int = 0,
        onClose: @escaping () -> Void
    ) {
        self.settings = settings
        self.pipeline = pipeline
        self.appleTranslator = appleTranslator
        self.launchAtLogin = launchAtLogin
        self.vault = pipeline.vault
        self._selectedSection = State(initialValue: SettingsSection(rawValue: initialSection) ?? .appearance)
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Label("偏好设置", systemImage: "gearshape.fill")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("在屏幕底部预览效果") {
                    pipeline.showPreviewSample()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 12)

            // Clean, full-label custom segmented navigation bar (replaces cramped macOS TabView dots)
            sectionBar
                .padding(.horizontal, 20)
                .padding(.bottom, 12)

            Divider()

            // Active section content
            Group {
                switch selectedSection {
                case .appearance:
                    appearanceAndFontTab
                case .timing:
                    timingTab
                case .engine:
                    engineTab
                case .vault:
                    vaultTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // Footer
            HStack {
                Text("所有修改实时生效并自动保存")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("完成") {
                    onClose()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 600, height: 610)
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var sectionBar: some View {
        HStack(spacing: 6) {
            ForEach(SettingsSection.allCases) { section in
                let isSelected = (selectedSection == section)
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selectedSection = section
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: section.icon)
                            .font(.system(size: 12, weight: .medium))
                        Text(section.title)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? Color(NSColor.controlBackgroundColor) : Color.clear)
                            .shadow(color: isSelected ? Color.black.opacity(0.08) : .clear, radius: 2, x: 0, y: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
    }

    // MARK: - Section 1: Appearance, Box Opacity & Font

    private var appearanceAndFontTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                liveStylePreviewCard

                settingsCard(title: "样式与字体", icon: "paintbrush.pointed") {
                    Picker("展示形态", selection: $settings.displayStyle) {
                        ForEach(DisplayStyle.allCases) { style in
                            Text(style.chineseTitle).tag(style)
                        }
                    }
                    .pickerStyle(.radioGroup)

                    Picker("字幕字体", selection: $settings.fontStyle) {
                        ForEach(SubtitleFontStyle.allCases) { style in
                            Text(style.chineseTitle).tag(style)
                        }
                    }

                    Toggle("在英文旁以极淡小字显示对应中文", isOn: $settings.showChineseSource)
                }

                settingsCard(title: "框体透明度与尺寸", icon: "slider.horizontal.3") {
                    sliderRow(
                        title: "下方框体透明度",
                        subtitle: settings.boxOpacity < 0.05 ? "纯透明无框字幕" : nil,
                        valueText: "\(Int(round(settings.boxOpacity * 100)))%",
                        value: $settings.boxOpacity,
                        range: 0.0...1.0,
                        step: 0.05
                    )

                    sliderRow(
                        title: "字幕整体透明度",
                        valueText: "\(Int(round(settings.opacity * 100)))%",
                        value: $settings.opacity,
                        range: 0.45...1.0,
                        step: 0.05
                    )

                    sliderRow(
                        title: "字幕字号",
                        valueText: "\(Int(settings.fontSize)) pt",
                        value: $settings.fontSize,
                        range: 13...26,
                        step: 1
                    )

                    sliderRow(
                        title: "距屏幕底部高度",
                        valueText: "\(Int(settings.bottomOffset)) px",
                        value: $settings.bottomOffset,
                        range: 16...240,
                        step: 4
                    )
                }
            }
            .padding(20)
        }
    }

    private var liveStylePreviewCard: some View {
        let bgAlpha = settings.boxOpacity
        let noBox = bgAlpha < 0.45

        return ZStack {
            LinearGradient(
                colors: [Color(red: 0.20, green: 0.25, blue: 0.36), Color(red: 0.13, green: 0.16, blue: 0.24)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(spacing: 4) {
                if settings.showChineseSource {
                    Text("这件事我来兜底")
                        .font(settings.fontStyle.chineseFont(size: max(11, settings.fontSize * 0.68)))
                        .foregroundStyle(Color.white.opacity(noBox ? 0.88 : 0.64))
                }
                (
                    Text("I've ")
                        .font(settings.fontStyle.englishFont(size: settings.fontSize, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.96))
                    + Text("got this covered")
                        .font(settings.fontStyle.englishFont(size: settings.fontSize, weight: .semibold))
                        .foregroundColor(Color(red: 1.0, green: 0.86, blue: 0.48))
                    + Text(".")
                        .font(settings.fontStyle.englishFont(size: settings.fontSize, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.96))
                )
                .shadow(color: Color.black.opacity(noBox ? 0.9 : 0.2), radius: noBox ? 4 : 1, x: 0, y: 1.5)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: settings.displayStyle == .compactPill ? 22 : 14, style: .continuous)
                    .fill(Color(red: 0.08, green: 0.09, blue: 0.11).opacity(bgAlpha))
                    .overlay(
                        RoundedRectangle(cornerRadius: settings.displayStyle == .compactPill ? 22 : 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(bgAlpha > 0.03 ? 0.16 * min(1, bgAlpha * 1.4) : 0), lineWidth: 0.9)
                    )
            )
            .opacity(settings.opacity)
            .padding(.vertical, 18)
        }
        .frame(height: 102)
    }

    // MARK: - Section 2: Display Duration & Cadence

    private var timingTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                settingsCard(title: "字幕停留时间", icon: "clock") {
                    Toggle("常驻显示（不自动淡出，直到下次打字或手动隐藏）", isOn: Binding(
                        get: { settings.keepSubtitlePinned },
                        set: { newVal in
                            settings.keepSubtitlePinned = newVal
                            pipeline.refreshActiveDisplayTimer()
                        }
                    ))

                    HStack(spacing: 8) {
                        Text("快捷档位：")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        ForEach(durationPresets, id: \.self) { sec in
                            let selected = !settings.keepSubtitlePinned && abs(settings.displayDurationSeconds - sec) < 0.5
                            Button("\(Int(sec))秒") {
                                settings.keepSubtitlePinned = false
                                settings.displayDurationSeconds = sec
                                pipeline.refreshActiveDisplayTimer()
                            }
                            .buttonStyle(.bordered)
                            .tint(selected ? .accentColor : .secondary)
                            .controlSize(.small)
                        }
                        Button("常驻") {
                            settings.keepSubtitlePinned.toggle()
                            pipeline.refreshActiveDisplayTimer()
                        }
                        .buttonStyle(.bordered)
                        .tint(settings.keepSubtitlePinned ? .accentColor : .secondary)
                        .controlSize(.small)
                    }

                    sliderRow(
                        title: "字幕显示时长",
                        valueText: settings.keepSubtitlePinned ? "常驻" : "\(Int(settings.displayDurationSeconds)) 秒",
                        value: Binding(
                            get: { settings.displayDurationSeconds },
                            set: { newVal in
                                settings.keepSubtitlePinned = false
                                settings.displayDurationSeconds = newVal
                                pipeline.refreshActiveDisplayTimer()
                            }
                        ),
                        range: 2...30,
                        step: 1
                    )
                    .opacity(settings.keepSubtitlePinned ? 0.45 : 1.0)
                }

                settingsCard(title: "触发灵敏度", icon: "timer") {
                    sliderRow(
                        title: "停顿触发整句速度",
                        valueText: "\(Int(settings.pauseTriggerMs)) 毫秒",
                        value: $settings.pauseTriggerMs,
                        range: 350...1200,
                        step: 50
                    )
                    Text("打字停顿达到该时间，或敲下句末标点 / 回车发送时，自动升级为完整英文句。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                settingsCard(title: "开机自启与顺手借用快捷键", icon: "command") {
                    Toggle("开机自动启动 Subtle（推荐 · 每天静默陪伴无需手动打开）", isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) }
                    ))
                    if !launchAtLogin.statusNote.isEmpty {
                        Text(launchAtLogin.statusNote)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    Toggle("开启「顺手借用 & 一句收藏」静默快捷键（平时完全隐形，需要时秒用）", isOn: $settings.enableBorrowHotkeys)
                    Text("• ⌥⇧C：一键复制当前底部英文字幕\n• ⌥⇧V：直接把当前英文字幕粘贴上屏到输入框\n• ⌥⇧S：一句收藏到个人表达库（下次输入类似内容自动优先复现）")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                settingsCard(title: "生效应用范围（隐私白名单）", icon: "checkmark.shield") {
                    Toggle("仅在白名单应用中生效（关闭则对所有非敏感应用生效）", isOn: $settings.useAppWhitelist)
                    if settings.useAppWhitelist {
                        TextField("逗号分隔应用名或 Bundle ID，例如 WeChat, Feishu, Notes", text: $settings.appWhitelistText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                        Text("默认已预设微信、飞书、钉钉、QQ、备忘录等；密码框与密码管理器始终强制跳过。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(20)
        }
    }

    // MARK: - Section 3: Translation Engines

    private var engineTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Clear recommendation banner: Free basic MT vs DeepSeek idiomatic translation
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 16))
                        .foregroundStyle(.orange)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("关于翻译质量：免费模式 vs DeepSeek 精翻")
                            .font(.system(size: 13, weight: .semibold))
                        Text("免费模式适合日常基础翻译（已内置口语热词优化）；但遇到复杂弹幕、网络梗或情绪表达时，仍可能偏直译。如需真正的母语级地道精翻 + 金色关键词高亮，强烈推荐配置 DeepSeek API（极低成本，日常打字每月仅需几毛钱）。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.orange.opacity(0.09))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.orange.opacity(0.25))
                        )
                )

                // Privacy-first Local-Only Mode card
                settingsCard(title: "隐私与联网策略（默认本机模式）", icon: "lock.shield.fill") {
                    Toggle("纯本机离线模式（默认开启 · 打字内容绝不上传联网）", isOn: Binding(
                        get: { settings.localOnlyMode },
                        set: { newVal in
                            settings.localOnlyMode = newVal
                            if newVal {
                                pipeline.clearContextHistory()
                            }
                        }
                    ))
                    Text(
                        settings.localOnlyMode
                            ? "当前仅使用本机 8 万词典、130+ 口头禅库、个人表达库、macOS 苹果离线翻译与本地 Ollama；不会向任何云端发送你的打字内容。"
                            : "已允许联网翻译：可根据下方开关使用免费在线整句或 DeepSeek / 智谱等 AI 精翻。"
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                settingsCard(title: "L3 AI 地道精翻（推荐 DeepSeek / 智谱免费模型）", icon: "wand.and.stars") {
                    Toggle("开启 AI 大模型地道精翻（口语 / 弹幕 / 职场 / 情绪语气全适配）", isOn: Binding(
                        get: { settings.enableLLML3 },
                        set: { newVal in
                            settings.enableLLML3 = newVal
                            if newVal && !settings.isLocalLoopbackLLM {
                                settings.localOnlyMode = false
                            }
                        }
                    ))
                    HStack {
                        Toggle("轻上下文连贯翻译（自动参考最近 2 句，解决省略主语）", isOn: Binding(
                            get: { settings.enableContextMemory },
                            set: { newVal in
                                settings.enableContextMemory = newVal
                                if !newVal {
                                    pipeline.clearContextHistory()
                                }
                            }
                        ))
                        Spacer()
                        Button("立即清空上下文") {
                            pipeline.clearContextHistory()
                            contextClearedHint = "已彻底清空 ✓"
                        }
                        .controlSize(.small)
                    }
                    if !contextClearedHint.isEmpty {
                        Text(contextClearedHint)
                            .font(.system(size: 11))
                            .foregroundStyle(.green)
                    }

                    Picker("服务商预设", selection: $settings.llmPreset) {
                        ForEach(LLMPreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }

                    HStack(alignment: .top, spacing: 8) {
                        Text(settings.llmPreset.shortGuideHint)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        if let portal = settings.llmPreset.apiKeyPortalURL {
                            Button("去官网获取 Key ↗") {
                                if let url = URL(string: portal) {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 11.5, weight: .medium))
                            .fixedSize()
                        }
                    }

                    if settings.llmPreset.requiresAPIKey {
                        HStack {
                            Text("API Key")
                                .frame(width: 72, alignment: .leading)
                            SecureField("粘贴你的 API Key（通过 macOS 钥匙串加密存储）", text: $settings.llmAPIKey)
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    HStack {
                        Text("模型名称")
                            .frame(width: 72, alignment: .leading)
                        TextField("例如 deepseek-chat / qwen-turbo", text: $settings.llmModel)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack {
                        Text("接口地址")
                            .frame(width: 72, alignment: .leading)
                        TextField("https://api.deepseek.com/v1", text: $settings.llmBaseURL)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(spacing: 12) {
                        Button(isTestingLLM ? "测试中…" : "测试连接并启用") {
                            runLLMConnectionTest()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isTestingLLM || settings.llmBaseURL.isEmpty || settings.llmModel.isEmpty)

                        if !llmTestState.isEmpty {
                            Text(llmTestState)
                                .font(.system(size: 12))
                                .foregroundStyle(llmTestState.hasPrefix("成功") ? .green : .red)
                                .lineLimit(2)
                        }
                    }
                }

                settingsCard(title: "L2 免费基础整句层（未配 AI 时自动使用）", icon: "lock.shield") {
                    Toggle("优先使用 macOS 系统原生免费离线整句翻译（本机离线可用）", isOn: $settings.enableAppleOfflineL2)
                    Toggle("免配置免费在线整句兜底（开启后将自动关闭纯本机离线模式）", isOn: Binding(
                        get: { !settings.localOnlyMode && settings.enableFreeOnlineFallback },
                        set: { newVal in
                            settings.enableFreeOnlineFallback = newVal
                            if newVal {
                                settings.localOnlyMode = false
                            }
                        }
                    ))

                    HStack {
                        Text("苹果离线语言包：\(appleTranslator.status.chineseDescription)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if appleTranslator.status == .downloadable {
                            Button("一键下载中英离线包") {
                                appleTranslator.requestLanguagePackDownload()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        } else {
                            Button("重新检测") {
                                Task { await appleTranslator.refreshStatus() }
                            }
                            .controlSize(.small)
                        }
                    }
                }

                settingsCard(title: "L1 本地词典与智能过滤（免费 · 离线）", icon: "bolt.fill") {
                    Toggle("隐形降噪（自动跳过「我们/这个/今天/好的」等超简单词）", isOn: $settings.enableStopwordFilter)
                    Toggle("无感场景自适应（自动区分微信口语 / 飞书职场 / 代码技术）", isOn: $settings.enableSceneAdaptation)
                    Text("已自动开启隐私护盾：密码框、1Password、钥匙串，以及手机号/银行卡/API Key 会自动静默跳过。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
    }

    // MARK: - Section 4: Personal Vault & Calm Weekly Review

    private var vaultTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                settingsCard(title: "每周表达回顾（自愿开启 · 零打扰）", icon: "sparkles") {
                    Toggle("每周温和提醒回顾少量值得记住的句子（默认关闭）", isOn: $settings.enableWeeklyReviewReminder)
                    let weekly = vault.weeklyReviewItems(limit: 7)
                    if weekly.isEmpty {
                        Text("平时遇到喜欢的英文字幕，按 ⌥⇧S（或在首页点 ★ 收藏）即可一键收入本机表达库。下次输入相同或相似中文时，潜幕会自动优先复现它。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(weekly) { item in
                                HStack(alignment: .center, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.chinese)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                        Text(item.plainEnglish)
                                            .font(.system(size: 13, weight: .medium))
                                    }
                                    Spacer()
                                    Text("复现 \(item.seenCount) 次")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                    Button("复制") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(item.plainEnglish, forType: .string)
                                    }
                                    .controlSize(.mini)
                                }
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.primary.opacity(0.04))
                                )
                            }
                        }
                        HStack {
                            Spacer()
                            Button("标记本周已回顾 ✓") {
                                settings.lastWeeklyReviewMs = Int64(Date().timeIntervalSince1970 * 1000)
                            }
                            .controlSize(.small)
                        }
                    }
                }

                settingsCard(title: "我的个人表达库（共 \(vault.items.count) 条 · 仅保存在本机）", icon: "star.fill") {
                    if vault.items.isEmpty {
                        Text("还没有收藏表达。遇到地道的英文句子时，随时按 ⌥⇧S 一句收藏。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(vault.items) { item in
                                HStack(alignment: .center, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.chinese)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                        Text(item.plainEnglish)
                                            .font(.system(size: 12.5, weight: .medium))
                                    }
                                    Spacer()
                                    Button("复制") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(item.plainEnglish, forType: .string)
                                    }
                                    .controlSize(.mini)
                                    Button("删除") {
                                        vault.remove(id: item.id)
                                    }
                                    .controlSize(.mini)
                                    .foregroundStyle(.red)
                                }
                                Divider()
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private func settingsCard<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(NSColor.controlBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08))
                    )
            )
        }
    }

    private func sliderRow(
        title: String,
        subtitle: String? = nil,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                if let subtitle {
                    Text("· \(subtitle)")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
                Spacer()
                Text(valueText)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
        }
    }

    private func runLLMConnectionTest() {
        isTestingLLM = true
        llmTestState = ""
        let config = LLMConfig(
            baseURL: settings.llmBaseURL,
            model: settings.llmModel,
            apiKey: settings.llmAPIKey
        )
        Task {
            do {
                let output = try await pipeline.llmTranslator.testConnection(config: config)
                if !settings.isLocalLoopbackLLM {
                    settings.localOnlyMode = false
                }
                settings.enableLLML3 = true
                llmTestState = "成功：\(output)"
            } catch {
                llmTestState = "失败：\(error.localizedDescription)"
            }
            isTestingLLM = false
        }
    }
}
