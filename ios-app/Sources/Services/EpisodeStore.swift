import Foundation

@MainActor
final class EpisodeStore: ObservableObject {
    static let shared = EpisodeStore()

    @Published private(set) var episodes: [EpisodeManifest] = []
    @Published private(set) var bookmarks: [BookmarkItem] = []

    private let fm = FileManager.default

    var episodesRootURL: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Episodes", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var bookmarksFileURL: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("bookmarks.json")
    }

    init() {
        reloadEpisodes()
        loadBookmarks()
    }

    func episodeDirectory(for episodeId: String) -> URL {
        episodesRootURL.appendingPathComponent(episodeId, isDirectory: true)
    }

    func audioURL(for episode: EpisodeManifest) -> URL {
        episodeDirectory(for: episode.id).appendingPathComponent(episode.audioFile)
    }

    func hasLocalEpisode(id: String) -> Bool {
        let manifest = episodeDirectory(for: id).appendingPathComponent("episode.json")
        return fm.fileExists(atPath: manifest.path)
    }

    func reloadEpisodes() {
        var loaded: [EpisodeManifest] = []
        guard let dirs = try? fm.contentsOfDirectory(
            at: episodesRootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            episodes = []
            return
        }

        let decoder = JSONDecoder()
        for dir in dirs {
            let manifestURL = dir.appendingPathComponent("episode.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(EpisodeManifest.self, from: data) else {
                continue
            }
            let audioPath = dir.appendingPathComponent(manifest.audioFile)
            if fm.fileExists(atPath: audioPath.path) {
                loaded.append(manifest)
            }
        }

        loaded.sort { ($0.publishedAt ?? "") > ($1.publishedAt ?? "") }
        episodes = loaded
    }

    func saveEpisode(manifestData: Data, audioTempURL: URL, episodeId: String, audioFilename: String) throws {
        let dir = episodeDirectory(for: episodeId)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let manifestDst = dir.appendingPathComponent("episode.json")
        try manifestData.write(to: manifestDst, options: .atomic)

        let audioDst = dir.appendingPathComponent(audioFilename)
        if fm.fileExists(atPath: audioDst.path) {
            try fm.removeItem(at: audioDst)
        }
        try fm.moveItem(at: audioTempURL, to: audioDst)

        reloadEpisodes()
    }

    func deleteEpisode(_ episode: EpisodeManifest) {
        let dir = episodeDirectory(for: episode.id)
        try? fm.removeItem(at: dir)
        reloadEpisodes()
    }

    // MARK: - Bookmarks ("加关注")

    private func loadBookmarks() {
        guard let data = try? Data(contentsOf: bookmarksFileURL),
              let decoded = try? JSONDecoder().decode([BookmarkItem].self, from: data) else {
            bookmarks = []
            return
        }
        bookmarks = decoded.sorted { $0.createdAt > $1.createdAt }
    }

    private func persistBookmarks() {
        if let data = try? JSONEncoder().encode(bookmarks) {
            try? data.write(to: bookmarksFileURL, options: .atomic)
        }
    }

    @discardableResult
    func addOrUpdateBookmark(
        episode: EpisodeManifest,
        segment: TranscriptSegment,
        qaPair: QAPair? = nil,
        extraPhrase: PhraseNote? = nil
    ) -> BookmarkItem {
        if let idx = bookmarks.firstIndex(where: { $0.episodeId == episode.id && $0.segmentId == segment.id }) {
            if let qa = qaPair {
                bookmarks[idx].qaHistory.append(qa)
            }
            if let phrase = extraPhrase, !bookmarks[idx].savedPhrases.contains(where: { $0.text.caseInsensitiveCompare(phrase.text) == .orderedSame }) {
                bookmarks[idx].savedPhrases.append(phrase)
            }
            bookmarks[idx].isMastered = false
            persistBookmarks()
            return bookmarks[idx]
        }

        let sp = episode.speakerInfo(for: segment.speaker)
        var phrases = segment.phrases ?? []
        if let extra = extraPhrase, !phrases.contains(where: { $0.text.caseInsensitiveCompare(extra.text) == .orderedSame }) {
            phrases.append(extra)
        }
        let item = BookmarkItem(
            episodeId: episode.id,
            episodeTitle: episode.title,
            segmentId: segment.id,
            start: segment.start,
            end: segment.end,
            en: segment.en,
            zh: segment.zh ?? "",
            speakerName: sp.name,
            qaHistory: qaPair.map { [$0] } ?? [],
            savedPhrases: phrases
        )
        bookmarks.insert(item, at: 0)
        persistBookmarks()
        return item
    }

    func isBookmarked(episodeId: String, segmentId: Int) -> Bool {
        bookmarks.contains { $0.episodeId == episodeId && $0.segmentId == segmentId }
    }

    func toggleMastered(_ bookmark: BookmarkItem) {
        if let idx = bookmarks.firstIndex(where: { $0.id == bookmark.id }) {
            bookmarks[idx].isMastered.toggle()
            persistBookmarks()
        }
    }

    func deleteBookmark(_ bookmark: BookmarkItem) {
        bookmarks.removeAll { $0.id == bookmark.id }
        persistBookmarks()
    }
}
