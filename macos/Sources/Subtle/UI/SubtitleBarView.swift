import SwiftUI

public struct SubtitleBarView: View {
    @ObservedObject var pipeline: TranslationPipeline
    @ObservedObject var settings: AppSettings

    public init(pipeline: TranslationPipeline, settings: AppSettings) {
        self.pipeline = pipeline
        self.settings = settings
    }

    private var needsStrongTextShadow: Bool {
        settings.boxOpacity < 0.45
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear

            if let payload = pipeline.currentSubtitle, pipeline.isVisible, settings.isEnabled {
                Group {
                    switch settings.displayStyle {
                    case .movieBar:
                        movieSubtitleCard(payload: payload)
                    case .compactPill:
                        compactPillCard(payload: payload)
                    }
                }
                .opacity(settings.opacity)
                .transition(
                    .asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 6)),
                        removal: .opacity.combined(with: .offset(y: 4))
                    )
                )
                .animation(.easeOut(duration: 0.2), value: payload)
                .padding(.bottom, 10)
            }
        }
        .frame(width: 820, height: 380, alignment: .bottom)
        .animation(.easeInOut(duration: 0.24), value: pipeline.isVisible)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func movieSubtitleCard(payload: SubtitlePayload) -> some View {
        let bgAlpha = max(0.0, min(1.0, settings.boxOpacity))
        let borderScale = min(1.0, bgAlpha * 1.4)

        VStack(spacing: 6) {
            if settings.showChineseSource {
                HStack(alignment: .center, spacing: 6) {
                    Text(payload.sourceChinese)
                        .font(settings.fontStyle.chineseFont(size: max(11, settings.fontSize * 0.68)))
                        .foregroundStyle(Color.white.opacity(needsStrongTextShadow ? 0.88 : 0.64))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 620)

                    tierPill(payload: payload, bgAlpha: bgAlpha)
                        .fixedSize()
                }
                .shadow(color: Color.black.opacity(needsStrongTextShadow ? 0.85 : 0.0), radius: 3, x: 0, y: 1)
            }

            Text(buildAttributedEnglish(payload: payload, size: settings.fontSize))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 680)
                .shadow(color: Color.black.opacity(needsStrongTextShadow ? 0.95 : 0.25), radius: needsStrongTextShadow ? 1.5 : 1, x: 0, y: 1)
                .shadow(color: Color.black.opacity(needsStrongTextShadow ? 0.72 : 0.0), radius: 6, x: 0, y: 2)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, settings.showChineseSource ? 12 : 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.08, green: 0.09, blue: 0.11).opacity(bgAlpha))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            payload.isAfterglow
                                ? Color(red: 1.0, green: 0.84, blue: 0.45).opacity(0.32 * borderScale)
                                : Color.white.opacity(0.14 * borderScale),
                            lineWidth: bgAlpha > 0.03 ? 0.9 : 0
                        )
                )
                .shadow(color: Color.black.opacity(0.34 * bgAlpha), radius: 18, x: 0, y: 8)
        )
        .frame(maxWidth: 740)
    }

    @ViewBuilder
    private func compactPillCard(payload: SubtitlePayload) -> some View {
        let bgAlpha = max(0.0, min(1.0, settings.boxOpacity))
        let borderScale = min(1.0, bgAlpha * 1.4)
        let isLong = payload.englishRaw.count > 34 || payload.sourceChinese.count > 12

        Group {
            if isLong {
                VStack(alignment: .leading, spacing: 5) {
                    if settings.showChineseSource {
                        Text(payload.sourceChinese)
                            .font(settings.fontStyle.chineseFont(size: max(11, settings.fontSize * 0.72)))
                            .foregroundStyle(Color.white.opacity(needsStrongTextShadow ? 0.88 : 0.64))
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 680, alignment: .leading)
                    }
                    Text(buildAttributedEnglish(payload: payload, size: max(14, settings.fontSize * 0.92)))
                        .multilineTextAlignment(.leading)
                        .lineSpacing(3)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 680, alignment: .leading)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if settings.showChineseSource {
                        Text(payload.sourceChinese)
                            .font(settings.fontStyle.chineseFont(size: max(12, settings.fontSize * 0.78)))
                            .foregroundStyle(Color.white.opacity(needsStrongTextShadow ? 0.88 : 0.64))
                            .lineLimit(1)

                        Text("·")
                            .foregroundStyle(Color.white.opacity(0.38))
                    }

                    Text(buildAttributedEnglish(payload: payload, size: max(14, settings.fontSize * 0.92)))
                        .multilineTextAlignment(.leading)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 520, alignment: .leading)
                }
            }
        }
        .shadow(color: Color.black.opacity(needsStrongTextShadow ? 0.95 : 0.2), radius: needsStrongTextShadow ? 1.5 : 1, x: 0, y: 1)
        .shadow(color: Color.black.opacity(needsStrongTextShadow ? 0.72 : 0.0), radius: 6, x: 0, y: 2)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: isLong ? 16 : 22, style: .continuous)
                .fill(Color(red: 0.08, green: 0.09, blue: 0.11).opacity(bgAlpha))
                .overlay(
                    RoundedRectangle(cornerRadius: isLong ? 16 : 22, style: .continuous)
                        .strokeBorder(
                            payload.isAfterglow
                                ? Color(red: 1.0, green: 0.84, blue: 0.45).opacity(0.34 * borderScale)
                                : Color.white.opacity(0.14 * borderScale),
                            lineWidth: bgAlpha > 0.03 ? 0.9 : 0
                        )
                )
                .shadow(color: Color.black.opacity(0.30 * bgAlpha), radius: 14, x: 0, y: 6)
        )
        .frame(maxWidth: 740)
    }

    private func buildAttributedEnglish(payload: SubtitlePayload, size: CGFloat) -> AttributedString {
        let baseColor = Color.white.opacity(0.97)
        let highlightColor = Color(red: 1.0, green: 0.86, blue: 0.48)
        let baseFont = settings.fontStyle.englishFont(size: size, weight: .medium)
        let boldFont = settings.fontStyle.englishFont(size: size, weight: .semibold)

        var result = AttributedString()
        for seg in payload.segments {
            var part = AttributedString(seg.text)
            part.font = seg.isHighlighted ? boldFont : baseFont
            part.foregroundColor = seg.isHighlighted ? highlightColor : baseColor
            result.append(part)
        }
        if payload.isStreaming {
            var cursor = AttributedString(" ▍")
            cursor.font = baseFont
            cursor.foregroundColor = highlightColor.opacity(0.75)
            result.append(cursor)
        }
        return result
    }

    @ViewBuilder
    private func tierPill(payload: SubtitlePayload, bgAlpha: Double) -> some View {
        HStack(spacing: 4) {
            if let toast = pipeline.actionToast {
                Text(toast)
            } else {
                if settings.enableSceneAdaptation && payload.tier != .word && payload.scene != .general {
                    Text(payload.scene.chineseLabel)
                }
                Text(payload.tier.badgeText)
            }
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(
            (pipeline.actionToast != nil || payload.isAfterglow)
                ? Color(red: 1.0, green: 0.86, blue: 0.48).opacity(0.95)
                : Color.white.opacity(0.60)
        )
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(
            Capsule()
                .fill(Color.black.opacity(bgAlpha < 0.2 ? 0.35 : 0.0))
                .overlay(
                    Capsule()
                        .fill(Color.white.opacity(bgAlpha < 0.2 ? 0.14 : 0.10))
                )
        )
    }
}
