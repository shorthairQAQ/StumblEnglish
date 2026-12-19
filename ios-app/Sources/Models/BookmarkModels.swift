import Foundation

struct QAPair: Codable, Identifiable, Hashable {
    let id: UUID
    let question: String
    let answer: String
    let createdAt: Date

    init(id: UUID = UUID(), question: String, answer: String, createdAt: Date = Date()) {
        self.id = id
        self.question = question
        self.answer = answer
        self.createdAt = createdAt
    }
}

struct BookmarkItem: Codable, Identifiable, Hashable {
    let id: UUID
    let episodeId: String
    let episodeTitle: String
    let segmentId: Int
    let start: Double
    let end: Double
    let en: String
    let zh: String
    let speakerName: String
    var qaHistory: [QAPair]
    var savedPhrases: [PhraseNote]
    let createdAt: Date
    var isMastered: Bool

    init(
        id: UUID = UUID(),
        episodeId: String,
        episodeTitle: String,
        segmentId: Int,
        start: Double,
        end: Double,
        en: String,
        zh: String,
        speakerName: String,
        qaHistory: [QAPair] = [],
        savedPhrases: [PhraseNote] = [],
        createdAt: Date = Date(),
        isMastered: Bool = false
    ) {
        self.id = id
        self.episodeId = episodeId
        self.episodeTitle = episodeTitle
        self.segmentId = segmentId
        self.start = start
        self.end = end
        self.en = en
        self.zh = zh
        self.speakerName = speakerName
        self.qaHistory = qaHistory
        self.savedPhrases = savedPhrases
        self.createdAt = createdAt
        self.isMastered = isMastered
    }
}
