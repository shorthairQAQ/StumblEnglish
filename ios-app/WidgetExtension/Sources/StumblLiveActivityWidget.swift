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
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.25), in: Capsule())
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

                Text(context.state.enText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                if !context.state.zhText.isEmpty {
                    Text(context.state.zhText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(2)
                }
            }
            .padding(14)
            .activityBackgroundTint(Color(red: 0.08, green: 0.10, blue: 0.15))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 4) {
                        Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                            .foregroundStyle(.blue)
                        Text(context.state.speakerName)
                            .font(.caption2.weight(.bold))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.progressText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.enText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        if !context.state.zhText.isEmpty {
                            Text(context.state.zhText)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                    .foregroundStyle(.blue)
            } compactTrailing: {
                Text(context.state.speakerName.prefix(3))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.yellow)
            } minimal: {
                Image(systemName: "waveform")
                    .foregroundStyle(.blue)
            }
        }
    }
}
