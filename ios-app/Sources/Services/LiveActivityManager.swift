import ActivityKit
import Foundation

@MainActor
final class LiveActivityManager: ObservableObject {
    static let shared = LiveActivityManager()

    @Published private(set) var isActive = false
    private var currentActivity: Activity<StumblActivityAttributes>?

    private init() {}

    func startOrUpdate(episode: EpisodeManifest, segmentIndex: Int, isPlaying: Bool) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = makeState(episode: episode, segmentIndex: segmentIndex, isPlaying: isPlaying)

        if let activity = currentActivity {
            Task {
                await activity.update(ActivityContent(state: state, staleDate: nil))
            }
            isActive = true
            return
        }

        let attrs = StumblActivityAttributes(
            episodeTitle: episode.title,
            podcastName: episode.podcast
        )
        do {
            currentActivity = try Activity.request(
                attributes: attrs,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
            isActive = true
        } catch {
            print("[LiveActivityManager] Failed to start Live Activity: \(error)")
        }
    }

    func updateIfActive(episode: EpisodeManifest?, segmentIndex: Int, isPlaying: Bool) {
        guard let episode, let activity = currentActivity else { return }
        let state = makeState(episode: episode, segmentIndex: segmentIndex, isPlaying: isPlaying)
        Task {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    func stop() {
        guard let activity = currentActivity else { return }
        let finalState = activity.content.state
        Task {
            await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
        }
        currentActivity = nil
        isActive = false
    }

    private func makeState(episode: EpisodeManifest, segmentIndex: Int, isPlaying: Bool) -> StumblActivityAttributes.ContentState {
        let clamped = max(0, min(segmentIndex, max(0, episode.segments.count - 1)))
        let seg = episode.segments.isEmpty ? nil : episode.segments[clamped]
        let sp = episode.speakerInfo(for: seg?.speaker)
        return StumblActivityAttributes.ContentState(
            speakerName: sp.name,
            speakerColorHex: sp.color ?? "#4F8EF7",
            enText: seg?.en ?? episode.title,
            zhText: seg?.zh ?? "",
            subtitleMode: AppSettings.shared.subtitleMode.rawValue,
            isPlaying: isPlaying,
            progressText: "\(clamped + 1)/\(max(episode.segments.count, 1))"
        )
    }
}
