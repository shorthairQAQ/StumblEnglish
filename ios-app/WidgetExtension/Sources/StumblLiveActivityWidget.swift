import ActivityKit
import SwiftUI
import WidgetKit

@main
struct StumblWidgetBundle: WidgetBundle {
    var body: some Widget {
        StumblLiveActivityWidget()
    }
}

struct StumblLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StumblActivityAttributes.self) { context in
            // Lock Screen / Notification Center Live Banner
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.blue)
                    Text(context.state.speakerName)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(widgetColor(hex: context.state.speakerColorHex), in: Capsule())
                        .foregroundStyle(.white)
                    Text(context.attributes.episodeTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text(context.state.progressText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                subtitleBody(state: context.state, isIsland: false)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .activityBackgroundTint(Color(red: 0.08, green: 0.10, blue: 0.15))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.blue)
                        Text(context.state.speakerName)
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(widgetColor(hex: context.state.speakerColorHex), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .padding(.leading, 8)
                    .padding(.top, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.progressText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 10)
                        .padding(.top, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    subtitleBody(state: context.state, isIsland: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.top, 4)
                        .padding(.bottom, 10)
                }
            } compactLeading: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                    .foregroundStyle(.blue)
                    .padding(.leading, 2)
            } compactTrailing: {
                Text(context.state.speakerName.prefix(3))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.yellow)
                    .padding(.trailing, 2)
            } minimal: {
                Image(systemName: "waveform")
                    .foregroundStyle(.blue)
            }
        }
    }

    @ViewBuilder
    private func subtitleBody(state: StumblActivityAttributes.ContentState, isIsland: Bool) -> some View {
        if state.subtitleMode == "blind" {
            Text("盲听模式中 · 第 \(state.progressText) 句")
                .font(isIsland ? .subheadline.weight(.medium) : .subheadline)
                .foregroundStyle(.white.opacity(0.75))
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text(state.enText)
                    .font(isIsland ? .subheadline.weight(.semibold) : .subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(state.subtitleMode == "english_only" ? 4 : 3)
                    .fixedSize(horizontal: false, vertical: true)

                if state.subtitleMode == "bilingual", !state.zhText.isEmpty {
                    Text(state.zhText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func widgetColor(hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        if cleaned.count == 6 {
            return Color(
                .sRGB,
                red: Double((int >> 16) & 0xFF) / 255.0,
                green: Double((int >> 8) & 0xFF) / 255.0,
                blue: Double(int & 0xFF) / 255.0,
                opacity: 0.9
            )
        }
        return .blue
    }
}
