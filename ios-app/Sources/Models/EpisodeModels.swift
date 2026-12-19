import Foundation
import SwiftUI

struct EpisodeManifest: Codable, Identifiable, Hashable {
    let id: String
    let podcast: String
    let title: String
    let publishedAt: String?
    let duration: Double
    let audioFile: String
    let coverUrl: String?
    let introSkipSeconds: Double?
    let status: String
    let speakers: [SpeakerInfo]?
    let segments: [TranscriptSegment]
    let quiz: [QuizQuestion]?

    var effectiveIntroSkip: Double {
        introSkipSeconds ?? 0
    }

    var totalPhrases: Int {
        segments.reduce(0) { $0 + ($1.phrases?.count ?? 0) }
    }

    func speakerInfo(for id: String?) -> SpeakerInfo {
        let target = id ?? "A"
        if let found = speakers?.first(where: { $0.id == target }) {
            return found
        }
        return SpeakerInfo(id: target, name: target == "A" ? "Host A" : "Host B", color: target == "A" ? "#4F8EF7" : "#F59E0B")
    }
}

struct SpeakerInfo: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let color: String?

    var swiftUIColor: Color {
        Color(hex: color ?? "#4F8EF7")
    }
}

struct TranscriptSegment: Codable, Identifiable, Hashable {
    let id: Int
    let start: Double
    let end: Double
    let speaker: String?
    let en: String
    let zh: String?
    let words: [WordTimestamp]?
    let phrases: [PhraseNote]?
}

struct WordTimestamp: Codable, Hashable {
    let w: String
    let s: Double
    let e: Double
}

struct PhraseNote: Codable, Identifiable, Hashable {
    var id: String { text.lowercased() }
    let text: String
    let meaning: String
    let explanation: String?
    let example: String?
}

struct QuizQuestion: Codable, Identifiable, Hashable {
    var id: String { questionEn }
    let questionEn: String
    let questionZh: String
    let targetPhrases: [String]?
    let sampleAnswer: String?
}

struct RemoteEpisodeSummary: Codable, Identifiable {
    let id: String
    let podcast: String
    let title: String
    let publishedAt: String?
    let duration: Double
    let status: String
    let segmentCount: Int
    let phraseCount: Int
    let audioFile: String
    let audioSizeBytes: Int64
    let coverUrl: String?
    let introSkipSeconds: Double?
}

struct RemoteEpisodesResponse: Codable {
    let episodes: [RemoteEpisodeSummary]
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (79, 142, 247)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}
