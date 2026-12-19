import ActivityKit
import Foundation

struct StumblActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var speakerName: String
        var speakerColorHex: String
        var enText: String
        var zhText: String
        var isPlaying: Bool
        var progressText: String
    }

    var episodeTitle: String
    var podcastName: String
}
