import SwiftUI
import Translation

@MainActor
public final class WindowRouter: ObservableObject {
    @Published public var showSettingsSheet: Bool = false
    @Published public var showOnboardingSheet: Bool = false
    @Published public var preferredSettingsSection: Int = 0

    public init() {}

    public func openSettings(section: Int = 0) {
        preferredSettingsSection = section
        showOnboardingSheet = false
        showSettingsSheet = true
    }
}

public struct MainWindowView: View {
    @ObservedObject var settings: AppSettings
    let pipeline: TranslationPipeline
    @ObservedObject var accessibility: AccessibilityHelper
    @ObservedObject var appleTranslator: AppleTranslator
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    @ObservedObject var router: WindowRouter

    public init(
        settings: AppSettings,
        pipeline: TranslationPipeline,
        accessibility: AccessibilityHelper,
        appleTranslator: AppleTranslator,
        launchAtLogin: LaunchAtLoginManager,
        router: WindowRouter
    ) {
        self.settings = settings
        self.pipeline = pipeline
        self.accessibility = accessibility
        self.appleTranslator = appleTranslator
        self.launchAtLogin = launchAtLogin
        self.router = router
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    permissionCard
                    if settings.isWeeklyReviewDue && !pipeline.vault.items.isEmpty {
                        weeklyReviewQuietBanner
                    }
                    PlaygroundCardView(pipeline: pipeline)
                    LiveSubtitleMiniStrip(pipeline: pipeline)
                    quietStatusFooter
                }
                .padding(20)
            }
        }
        .frame(width: 620, height: 500)
        .background(Color(NSColor.windowBackgroundColor))
        .translationTask(appleTranslator.downloadConfiguration) { session in
            appleTranslator.attachSession(session)
        }
        .sheet(isPresented: $router.showSettingsSheet) {
            SettingsView(
                settings: settings,
                pipeline: pipeline,
                appleTranslator: appleTranslator,
                launchAtLogin: launchAtLogin,
                initialSection: router.preferredSettingsSection,
                onClose: { router.showSettingsSheet = false }
            )
        }
        .sheet(isPresented: $router.showOnboardingSheet) {
            OnboardingView(
                onFinish: {
                    settings.hasCompletedOnboarding = true
                    router.showOnboardingSheet = false
                },
                onOpenSettings: {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        router.showSettingsSheet = true
                    }
                }
            )
        }
        .task {
            await appleTranslator.refreshStatus()
            accessibility.refresh()
            if !settings.hasCompletedOnboarding {
                router.showOnboardingSheet = true
            }
        }
    }

    // MARK: - Top Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.14, green: 0.17, blue: 0.24), Color(red: 0.08, green: 0.10, blue: 0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 40, height: 40)
                Image(systemName: "captions.bubble.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.85, blue: 0.45))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Subtle 潜幕")
                    .font(.system(size: 16, weight: .semibold))
                Text("打中文时，屏幕底部自动浮现地道英文电影字幕")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                router.showOnboardingSheet = true
            } label: {
                Label("新手引导", systemImage: "book.pages")
                    .font(.system(size: 12))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                router.openSettings(section: 0)
            } label: {
                Label("设置", systemImage: "gearshape")
                    .font(.system(size: 12))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut(",", modifiers: .command)

            Toggle("", isOn: $settings.isEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .help(settings.isEnabled ? "字幕陪伴中（点击可暂停）" : "已暂停（点击可恢复）")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
    }

    // MARK: - Permission Card

    private var permissionCard: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: accessibility.isTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.system(size: accessibility.isTrusted ? 20 : 24))
                .foregroundStyle(accessibility.isTrusted ? .green : .orange)

            VStack(alignment: .leading, spacing: 3) {
                Text(accessibility.isTrusted ? "全局辅助功能已就绪" : "开启「辅助功能」后即可在任意软件生效")
                    .font(.system(size: 13.5, weight: .semibold))
                Text(
                    accessibility.isTrusted
                        ? "现在去微信、飞书、备忘录或浏览器正常打中文，屏幕底部就会自动浮现英文。"
                        : "点击右侧按钮在系统设置中勾选 Subtle。若更新版本后开关已开仍未变绿：选中旧记录点「−」删除，再点「+」重新添加。"
                )
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            if !accessibility.isTrusted {
                Button("去开启权限") {
                    accessibility.requestPermissionAndOpenSettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(accessibility.isTrusted ? Color.green.opacity(0.08) : Color.orange.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(accessibility.isTrusted ? Color.green.opacity(0.24) : Color.orange.opacity(0.30))
                )
        )
    }

    private var weeklyReviewQuietBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "star.fill")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
            Text("本周有 \(pipeline.vault.weeklyReviewItems().count) 句收藏表达值得再看一眼")
                .font(.system(size: 12.5, weight: .medium))
            Spacer()
            Button("去看看 →") {
                settings.lastWeeklyReviewMs = Int64(Date().timeIntervalSince1970 * 1000)
                router.openSettings(section: 3)
            }
            .buttonStyle(.link)
            .font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.22))
                )
        )
    }

    // MARK: - Quiet Bottom Status Strip

    private var quietStatusFooter: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(settings.isEnabled ? Color.green : Color.gray)
                .frame(width: 7, height: 7)

            Text(statusSummaryText)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if appleTranslator.status == .downloadable {
                Button("下载苹果离线包") {
                    appleTranslator.requestLanguagePackDownload()
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
            }

            if settings.localOnlyMode {
                Button("切换联网 / AI 精翻 →") {
                    router.openSettings(section: 2)
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5, weight: .medium))
            } else if !settings.isLLMConfigured {
                Button("口语精翻推荐配 DeepSeek API →") {
                    router.openSettings(section: 2)
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5, weight: .medium))
            } else {
                Button("打开设置 →") {
                    router.openSettings(section: 0)
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
            }
        }
        .padding(.horizontal, 4)
    }

    private var statusSummaryText: String {
        if !settings.isEnabled {
            return "字幕已暂停 · 点右上角开关可恢复"
        }
        let engineLabel: String
        if settings.isLLMConfigured {
            engineLabel = "精翻已开启 · \(settings.llmModel)"
        } else if settings.localOnlyMode {
            engineLabel = appleTranslator.status == .installed && settings.enableAppleOfflineL2
                ? "本机离线模式（词典 + 苹果离线）"
                : "本机离线模式（词典 + 口头禅 + 表达库）"
        } else if appleTranslator.status == .installed && settings.enableAppleOfflineL2 {
            engineLabel = "免费基础翻译（本地词典 + 苹果离线）"
        } else if settings.enableFreeOnlineFallback {
            engineLabel = "免费基础翻译（已增强口语）"
        } else {
            engineLabel = "纯本地词典与口头禅"
        }
        let durationLabel = settings.keepSubtitlePinned ? "常驻" : "\(Int(settings.displayDurationSeconds))秒"
        return "\(engineLabel) · \(durationLabel)"
    }
}

/// Completely decoupled from `TranslationPipeline` ObservableObject updates so live subtitle changes
/// NEVER trigger a re-render of the Playground text editor during Chinese Pinyin IME composition.
private struct PlaygroundCardView: View {
    let pipeline: TranslationPipeline

    @State private var playgroundText: String = ""
    @State private var playgroundScene: SceneKind = .casual

    private let sampleChips: [(text: String, hint: String, scene: SceneKind)] = [
        ("没问题", "连点看轮换", .casual),
        ("这件事我来兜底", "单点高亮", .work),
        ("明天大概率鸽了", "地道口语", .casual),
        ("妥协", "词级秒出", .general),
        ("我今天下午本来打算去公园散步顺便买一杯咖啡的，但是突然下起了大雨，所以我决定待在家里看电影顺便把这周的复盘写完。", "长句换行", .casual)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("即时体验区", systemImage: "keyboard")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Picker("模拟场景", selection: $playgroundScene) {
                    Text("微信口语").tag(SceneKind.casual)
                    Text("飞书职场").tag(SceneKind.work)
                    Text("代码技术").tag(SceneKind.tech)
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
            }

            HStack(alignment: .bottom, spacing: 8) {
                PlaygroundTextEditor(
                    text: $playgroundText,
                    placeholder: "随便输入一段中文（支持长段），按回车或点模拟发送看屏幕底部字幕…",
                    onCommittedTextChange: { newValue in
                        pipeline.handleTypingUpdate(
                            rawClause: newValue,
                            appBundleId: simulatedBundleId(for: playgroundScene),
                            appName: playgroundScene.chineseLabel,
                            isSecureField: false,
                            bypassWhitelist: true
                        )
                    },
                    onSubmit: { sent in
                        pipeline.handleCommitOrSend(
                            committedClause: sent,
                            appBundleId: simulatedBundleId(for: playgroundScene),
                            appName: playgroundScene.chineseLabel,
                            bypassWhitelist: true
                        )
                    }
                )
                .frame(height: 68)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(NSColor.textBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.16))
                        )
                )

                Button("模拟发送") {
                    let sent = playgroundText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !sent.isEmpty else { return }
                    playgroundText = ""
                    pipeline.handleCommitOrSend(
                        committedClause: sent,
                        appBundleId: simulatedBundleId(for: playgroundScene),
                        appName: playgroundScene.chineseLabel,
                        bypassWhitelist: true
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(playgroundText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("点下面示例直接看效果（含长句多行换行测试）：")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                FlowChipsView(items: sampleChips) { item in
                    playgroundScene = item.scene
                    playgroundText = ""
                    pipeline.handleCommitOrSend(
                        committedClause: item.text,
                        appBundleId: simulatedBundleId(for: item.scene),
                        appName: item.scene.chineseLabel,
                        bypassWhitelist: true
                    )
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08))
                )
        )
    }

    private func simulatedBundleId(for scene: SceneKind) -> String {
        switch scene {
        case .casual: return "com.tencent.xinWeChat"
        case .work: return "com.bytedance.feishu"
        case .tech: return "com.microsoft.VSCode"
        case .general: return "com.apple.Notes"
        }
    }
}

/// Fixed-height live status strip isolated from PlaygroundCardView so updates never shift the input box.
private struct LiveSubtitleMiniStrip: View {
    @ObservedObject var pipeline: TranslationPipeline

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "captions.bubble.fill")
                .font(.system(size: 11))
                .foregroundStyle(pipeline.isVisible ? .orange : .secondary.opacity(0.5))

            if let active = pipeline.currentSubtitle, pipeline.isVisible {
                Text(active.segments.map(\.text).joined())
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                Button("★ 收藏") {
                    _ = pipeline.saveCurrentExpression()
                }
                .buttonStyle(.link)
                .font(.system(size: 11, weight: .medium))
                Button("隐藏底部字幕") {
                    pipeline.hideImmediately()
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
            } else {
                Text("等待输入中文… 翻译结果会持续显示在屏幕底部")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }
}

private struct FlowChipsView: View {
    let items: [(text: String, hint: String, scene: SceneKind)]
    let onTap: ((text: String, hint: String, scene: SceneKind)) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(items, id: \.text) { item in
                Button {
                    onTap(item)
                } label: {
                    HStack(spacing: 6) {
                        Text(item.text)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(item.hint)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
}
