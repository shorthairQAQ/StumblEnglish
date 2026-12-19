import Foundation

@MainActor
final class WiFiSyncService: ObservableObject {
    @Published var isSyncing = false
    @Published var statusMessage = ""
    @Published var errorMessage: String?
    @Published var remoteEpisodes: [RemoteEpisodeSummary] = []

    func normalizedBaseURL(from raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.hasPrefix("http://") && !trimmed.hasPrefix("https://") {
            trimmed = "http://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    func fetchRemoteList(baseURL raw: String) async {
        let base = normalizedBaseURL(from: raw)
        guard let url = URL(string: "\(base)/api/episodes") else {
            errorMessage = "地址格式无效：\(raw)"
            return
        }

        isSyncing = true
        errorMessage = nil
        statusMessage = "正在连接电脑..."
        defer { isSyncing = false }

        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                errorMessage = "连接电脑失败，请确认电脑已运行 stumbl serve 且在同一 Wi-Fi 下。"
                return
            }
            let decoded = try JSONDecoder().decode(RemoteEpisodesResponse.self, from: data)
            remoteEpisodes = decoded.episodes
            statusMessage = "已连接电脑，发现 \(decoded.episodes.count) 期已就绪节目"
        } catch {
            errorMessage = "连接失败：\(error.localizedDescription)"
        }
    }

    func syncAllNew(baseURL raw: String, store: EpisodeStore) async {
        await fetchRemoteList(baseURL: raw)
        guard errorMessage == nil else { return }

        let missing = remoteEpisodes.filter { !store.hasLocalEpisode(id: $0.id) }
        if missing.isEmpty {
            statusMessage = "所有节目均已同步到本地！"
            return
        }

        isSyncing = true
        defer { isSyncing = false }

        for (index, item) in missing.enumerated() {
            statusMessage = "正在同步 (\(index + 1)/\(missing.count))：\(item.title)"
            do {
                try await downloadEpisode(item, baseURL: raw, store: store)
            } catch {
                errorMessage = "下载《\(item.title)》失败：\(error.localizedDescription)"
                return
            }
        }
        statusMessage = "同步完成！新增 \(missing.count) 期节目"
    }

    func downloadEpisode(_ item: RemoteEpisodeSummary, baseURL raw: String, store: EpisodeStore) async throws {
        let base = normalizedBaseURL(from: raw)
        guard let manifestURL = URL(string: "\(base)/api/episodes/\(item.id)/manifest"),
              let audioURL = URL(string: "\(base)/api/episodes/\(item.id)/audio") else {
            throw URLError(.badURL)
        }

        let (manifestData, manifestResp) = try await URLSession.shared.data(from: manifestURL)
        guard let mHttp = manifestResp as? HTTPURLResponse, (200...299).contains(mHttp.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let (tempAudioURL, audioResp) = try await URLSession.shared.download(from: audioURL)
        guard let aHttp = audioResp as? HTTPURLResponse, (200...299).contains(aHttp.statusCode) else {
            throw URLError(.badServerResponse)
        }

        try store.saveEpisode(
            manifestData: manifestData,
            audioTempURL: tempAudioURL,
            episodeId: item.id,
            audioFilename: item.audioFile
        )
    }
}
