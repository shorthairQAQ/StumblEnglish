import AVFoundation
import Foundation

@MainActor
final class ReviewRadioManager: NSObject, ObservableObject {
    static let shared = ReviewRadioManager()

    @Published private(set) var isRunning = false
    @Published private(set) var currentBookmark: BookmarkItem?
    @Published private(set) var stageText: String = ""
    @Published private(set) var queueIndex: Int = 0
    @Published private(set) var queueTotal: Int = 0

    private let synthesizer = AVSpeechSynthesizer()
    private var queue: [BookmarkItem] = []
    private var currentClipRepeat = 0
    private var delayTask: Task<Void, Never>?

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    func start(store: EpisodeStore) {
        let items = store.bookmarks.filter { !$0.isMastered }
        guard !items.isEmpty else {
            stageText = "没有待复习的收藏句子"
            return
        }
        VoiceAssistantManager.shared.stopAllListening()
        AudioPlayerManager.shared.configureAudioSession(forVoiceListening: false)

        queue = items
        queueIndex = 0
        queueTotal = items.count
        isRunning = true
        playCurrentItem(store: store)
    }

    func stop() {
        isRunning = false
        delayTask?.cancel()
        delayTask = nil
        synthesizer.stopSpeaking(at: .immediate)
        AudioPlayerManager.shared.pause()
        currentBookmark = nil
        stageText = ""
    }

    func next(store: EpisodeStore) {
        guard isRunning, !queue.isEmpty else { return }
        delayTask?.cancel()
        synthesizer.stopSpeaking(at: .immediate)
        AudioPlayerManager.shared.pause()
        queueIndex = (queueIndex + 1) % queue.count
        playCurrentItem(store: store)
    }

    func markCurrentMastered(store: EpisodeStore) {
        guard isRunning, let cur = currentBookmark else { return }
        delayTask?.cancel()
        synthesizer.stopSpeaking(at: .immediate)
        AudioPlayerManager.shared.pause()

        store.toggleMastered(cur)
        queue.removeAll { $0.id == cur.id }
        queueTotal = queue.count
        if queue.isEmpty {
            stop()
            stageText = "全部收藏句子已掌握！"
            return
        }
        queueIndex = queueIndex % queue.count
        playCurrentItem(store: store)
    }

    private func playCurrentItem(store: EpisodeStore) {
        guard isRunning, queueIndex < queue.count else {
            stop()
            return
        }
        let item = queue[queueIndex]
        currentBookmark = item
        currentClipRepeat = 1
        stageText = "原声第 1/2 遍"

        AudioPlayerManager.shared.playBookmarkClip(item, store: store) { [weak self] in
            self?.onClipFinished(item: item, store: store)
        }
    }

    private func onClipFinished(item: BookmarkItem, store: EpisodeStore) {
        guard isRunning, currentBookmark?.id == item.id else { return }

        if currentClipRepeat < 2 {
            currentClipRepeat += 1
            stageText = "原声第 2/2 遍"
            delayTask = Task {
                try? await Task.sleep(nanoseconds: 650_000_000)
                guard !Task.isCancelled, self.isRunning else { return }
                AudioPlayerManager.shared.playBookmarkClip(item, store: store) { [weak self] in
                    self?.onClipFinished(item: item, store: store)
                }
            }
        } else {
            // Speak Chinese translation once
            let zhText = item.zh.isEmpty ? "暂无中文翻译" : item.zh
            stageText = "朗读中文精翻"
            let utterance = AVSpeechUtterance(string: zhText)
            utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
            utterance.rate = 0.52
            synthesizer.stopSpeaking(at: .immediate)
            synthesizer.speak(utterance)
        }
    }
}

extension ReviewRadioManager: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.isRunning else { return }
            self.stageText = "准备下一句..."
            self.delayTask = Task {
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled, self.isRunning else { return }
                self.next(store: EpisodeStore.shared)
            }
        }
    }
}
