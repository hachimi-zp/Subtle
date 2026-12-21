import SwiftUI

public struct OnboardingView: View {
    let onFinish: () -> Void
    let onOpenSettings: () -> Void

    @State private var page: Int = 0

    public init(onFinish: @escaping () -> Void, onOpenSettings: @escaping () -> Void) {
        self.onFinish = onFinish
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top step indicator & skip
            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { idx in
                        Capsule()
                            .fill(idx == page ? Color.accentColor : Color.primary.opacity(0.16))
                            .frame(width: idx == page ? 22 : 7, height: 6)
                            .animation(.easeInOut(duration: 0.2), value: page)
                    }
                }
                Spacer()
                Button("跳过") {
                    onFinish()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 26)
            .padding(.top, 20)
            .padding(.bottom, 10)

            // Step content
            Group {
                switch page {
                case 0:
                    step1Basics
                case 1:
                    step2PermissionsAndBackground
                default:
                    step3SettingsGuide
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 28)

            Divider()

            // Bottom navigation
            HStack {
                if page > 0 {
                    Button("上一步") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            page -= 1
                        }
                    }
                } else {
                    Spacer().frame(width: 60)
                }

                Spacer()

                if page < 2 {
                    Button("下一步") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            page += 1
                        }
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    HStack(spacing: 10) {
                        Button("去改设置") {
                            onFinish()
                            onOpenSettings()
                        }
                        Button("开始使用") {
                            onFinish()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 16)
        }
        .frame(width: 520, height: 430)
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var step1Basics: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Label("第 1 / 3 步 · 基础使用", systemImage: "captions.bubble.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("平时怎么打中文，现在就怎么打")
                    .font(.system(size: 20, weight: .bold))
                Text("不用换输入法，也不用打卡背词。屏幕底部就像双语电影字幕一样，余光扫一眼自然就记住了。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                guideRow(
                    icon: "bolt.fill",
                    color: .blue,
                    title: "打字时看关键词，停顿或回车看整句",
                    detail: "输入中途秒出核心英文词（自动跳过“的/了/今天”等简单词）；停顿片刻或回车发送后，自动展示完整英文并静静停留几秒。"
                )
                guideRow(
                    icon: "arrow.triangle.2.circlepath",
                    color: .green,
                    title: "高频口头禅悄悄换说法",
                    detail: "每天常打的「没问题」「辛苦了」「交给我」，每次都会自动轮换不同的地道英文表达，看多了自然会用。"
                )
                guideRow(
                    icon: "hand.raised.slash.fill",
                    color: .purple,
                    title: "全程鼠标穿透，绝不打断打字",
                    detail: "底部字幕条不会抢焦点、不会挡点击；密码框、手机号、银行卡等敏感信息会自动静默跳过。"
                )
            }
        }
    }

    private var step2PermissionsAndBackground: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Label("第 2 / 3 步 · 全局生效", systemImage: "checkmark.shield.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.green)
                Text("一步授权，微信 / 飞书 / 浏览器全都能用")
                    .font(.system(size: 20, weight: .bold))
                Text("刚打开就能先在主界面的「即时体验区」试打几句；要在其他软件里全局生效，只需开一次系统权限。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                guideRow(
                    icon: "1.circle.fill",
                    color: .orange,
                    title: "开启「辅助功能」权限",
                    detail: "点击主界面里的「去开启权限」，在系统设置中打开 Subtle 开关，1 秒后自动生效变绿，无需重启。"
                )
                guideRow(
                    icon: "2.circle.fill",
                    color: .blue,
                    title: "关掉窗口也会在后台默默陪伴",
                    detail: "点左上角红叉关闭主窗口时程序不会退出，底部字幕照常工作；想再打开，随时点底部程序坞或顶部菜单栏的 Subtle 图标。"
                )
                guideRow(
                    icon: "pause.circle.fill",
                    color: .secondary,
                    title: "临时不想显示？一键暂停",
                    detail: "点击屏幕最顶部菜单栏的字幕图标，可以随时「暂停字幕显示」或「隐藏当前字幕」。"
                )
            }
        }
    }

    private var step3SettingsGuide: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Label("第 3 / 3 步 · 个性化设置", systemImage: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.blue)
                Text("怎么改外观、字体、透明度和翻译引擎")
                    .font(.system(size: 20, weight: .bold))
                Text("所有调节项都收在「设置」里，主页面保持清爽不杂乱。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                guideRow(
                    icon: "gearshape.fill",
                    color: .blue,
                    title: "在哪里打开设置？",
                    detail: "点主界面右上角「设置」按钮，或点顶部菜单栏图标 →「偏好设置…」（快捷键 ⌘,）。"
                )
                guideRow(
                    icon: "paintbrush.fill",
                    color: .orange,
                    title: "自定义框体透明度、字体与停留时长",
                    detail: "在设置 →「外观与字体」可调下方框体透明度（拉到 0% 可变纯透明无框字幕）、换 7 种字体、调字号和高度；在「显示时长」可调 2～30 秒或常驻。"
                )
                guideRow(
                    icon: "wand.and.stars",
                    color: .purple,
                    title: "想要地道精翻？推荐配 DeepSeek API",
                    detail: "默认免费模式适合日常基础翻译；如果想把网络热词、弹幕梗、情绪语气翻出真正母语味，强烈建议在设置 →「翻译引擎」粘贴 DeepSeek API Key（极低成本，粘贴即可开启精翻）。"
                )
            }
        }
    }

    private func guideRow(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(color)
                .frame(width: 24, alignment: .center)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
