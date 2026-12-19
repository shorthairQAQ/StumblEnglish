import AVFoundation
import Combine
import Foundation
import MediaPlayer

/// Isolated high-frequency playback clock so scrubber updates never trigger full PlayerView re-renders.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var currentTime: Double = 0
}

@MainActor
final class AudioPlayerManager: ObservableObject {
    static let shared = AudioPlayerManager()

    let clock = PlaybackClock()

    @Published private(set) var currentEpisode: EpisodeManifest?
    @Published private(set) var isPlaying = false
    var currentTime: Double {
        get { clock.currentTime }
        set { clock.currentTime = newValue }
    }
    @Published private(set) var duration: Double = 0
    @Published private(set) var currentSegmentIndex: Int = 0
    @Published var playbackRate: Float = 1.0 {
        didSet {
            if isPlaying {
                player?.rate = playbackRate
            }
            updateNowPlayingInfo()
        }
    }
    @Published var isSingleSentenceLoop = false
    @Published var isShadowingMode = false
    @Published private(set) var shadowingCountdown: Double = 0
    @Published private(set) var didFinishEpisode = false
    @Published var sleepTimerRemainingSeconds: Int? = nil

    /// Hook invoked when user double-pinches FreeBuds Pro 3 (Next Track remote command)
    var onRemoteWakeAssistant: (() -> Void)?

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var boundaryObserver: Any?
    private var clipEndTime: Double?
    private var clipCompletion: (() -> Void)?
    private var shadowingTimer: Timer?
    private var lastShadowedSegmentId: Int?
    private var sleepTimer: Timer?
    private var endObserver: Any?

    private init() {
        setupRemoteCommandCenter()
    }

    func configureAudioSession(forVoiceListening: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            if forVoiceListening {
                try session.setCategory(
                    .playAndRecord,
                    mode: .default,
                    options: [.allowBluetooth, .defaultToSpeaker, .duckOthers]
                )
            } else {
                try session.setCategory(
                    .playback,
                    mode: .spokenAudio,
                    options: [.allowBluetoothA2DP, .allowAirPlay]
                )
            }
            try session.setActive(true)
        } catch {
            print("[AudioPlayerManager] AVAudioSession error: \(error)")
        }
    }

    func load(episode: EpisodeManifest, store: EpisodeStore, autoPlay: Bool = true) {
        let audioURL = store.audioURL(for: episode)
        guard FileManager.default.fileExists(atPath: audioURL.path) else { return }

        stopObserving()
        cancelShadowingPause()
        clipEndTime = nil
        clipCompletion = nil
        didFinishEpisode = false
        lastShadowedSegmentId = nil
        currentEpisode = episode
        duration = episode.duration

        let settings = AppSettings.shared
        configureAudioSession(forVoiceListening: settings.voiceMode == .alwaysOn)

        let item = AVPlayerItem(url: audioURL)
        let newPlayer = AVPlayer(playerItem: item)
        player = newPlayer

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            Task { @MainActor in
                self?.handleTick(cmTime.seconds)
            }
        }

        // Exact sentence-boundary observer so Dynamic Island & PiP update reliably even in background
        let boundaryTimes = episode.segments.map {
            NSValue(time: CMTime(seconds: max(0.01, $0.start), preferredTimescale: 600))
        }
        if !boundaryTimes.isEmpty {
            boundaryObserver = newPlayer.addBoundaryTimeObserver(forTimes: boundaryTimes, queue: .main) { [weak self] in
                Task { @MainActor in
                    guard let self, let p = self.player else { return }
                    let sec = p.currentTime().seconds
                    guard sec.isFinite else { return }
                    let idx = self.segmentIndex(at: sec + 0.05)
                    if idx != self.currentSegmentIndex {
                        self.currentSegmentIndex = idx
                        self.updateNowPlayingInfo()
                        LiveActivityManager.shared.updateIfActive(episode: self.currentEpisode, segmentIndex: idx, isPlaying: self.isPlaying)
                        FloatingSubtitlePiPManager.shared.renderCurrentSubtitle()
                    }
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isPlaying = false
                self?.didFinishEpisode = true
                self?.updateNowPlayingInfo()
            }
        }

        let startSec = settings.autoSkipIntro ? episode.effectiveIntroSkip : 0
        seek(to: startSec)
        if autoPlay {
            play()
        }
        updateNowPlayingInfo()
    }

    func play() {
        guard let player else { return }
        cancelShadowingPause()
        clipEndTime = nil
        player.play()
        player.rate = playbackRate
        isPlaying = true
        updateNowPlayingInfo()
        if let ep = currentEpisode {
            LiveActivityManager.shared.startOrUpdate(episode: ep, segmentIndex: currentSegmentIndex, isPlaying: true)
        }
    }

    func pause() {
        cancelShadowingPause()
        player?.pause()
        isPlaying = false
        updateNowPlayingInfo()
        LiveActivityManager.shared.updateIfActive(episode: currentEpisode, segmentIndex: currentSegmentIndex, isPlaying: false)
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    func seek(to seconds: Double) {
        guard let player else { return }
        let clamped = max(0, min(seconds, max(duration, seconds)))
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
        updateCurrentSegmentIndex(for: clamped)
        updateNowPlayingInfo()
    }

    func skipIntro() {
        guard let ep = currentEpisode else { return }
        seek(to: ep.effectiveIntroSkip)
        if !isPlaying { play() }
    }

    func jumpToSegment(index: Int, autoPlay: Bool = true) {
        guard let ep = currentEpisode, index >= 0, index < ep.segments.count else { return }
        currentSegmentIndex = index
        seek(to: ep.segments[index].start)
        if autoPlay { play() }
    }

    func previousSentence() {
        guard let ep = currentEpisode, !ep.segments.isEmpty else { return }
        let current = ep.segments[min(currentSegmentIndex, ep.segments.count - 1)]
        // If we are > 2.2s into the current sentence, replay current sentence; otherwise go to previous
        if currentTime - current.start > 2.2 {
            jumpToSegment(index: currentSegmentIndex, autoPlay: true)
        } else {
            jumpToSegment(index: max(0, currentSegmentIndex - 1), autoPlay: true)
        }
    }

    func nextSentence() {
        guard let ep = currentEpisode, !ep.segments.isEmpty else { return }
        jumpToSegment(index: min(ep.segments.count - 1, currentSegmentIndex + 1), autoPlay: true)
    }

    func playBookmarkClip(_ bookmark: BookmarkItem, store: EpisodeStore, onComplete: (() -> Void)? = nil) {
        guard let ep = store.episodes.first(where: { $0.id == bookmark.episodeId }) else {
            onComplete?()
            return
        }
        if currentEpisode?.id != ep.id {
            load(episode: ep, store: store, autoPlay: false)
        }
        cancelShadowingPause()
        clipCompletion = onComplete
        clipEndTime = bookmark.end + 0.15
        seek(to: max(0, bookmark.start - 0.05))
        player?.play()
        player?.rate = playbackRate
        isPlaying = true
    }

    func cancelShadowingPause() {
        shadowingTimer?.invalidate()
        shadowingTimer = nil
        shadowingCountdown = 0
    }

    // MARK: - Context lookup with 2–3s lookback for fast podcast speech

    func segment(at time: Double) -> TranscriptSegment? {
        guard let ep = currentEpisode, !ep.segments.isEmpty else { return nil }
        let idx = segmentIndex(at: time)
        return ep.segments[idx]
    }

    func segmentIndex(at time: Double) -> Int {
        guard let ep = currentEpisode, !ep.segments.isEmpty else { return 0 }
        for (i, seg) in ep.segments.enumerated() {
            if time >= seg.start && time <= seg.end + 0.2 {
                return i
            }
            if seg.start > time {
                return max(0, i - 1)
            }
        }
        return ep.segments.count - 1
    }

    /// Returns the target segment (compensated by lookbackSeconds) plus up to 2 preceding segments for AI context
    func contextForAssistant(lookbackSeconds: Double) -> (target: TranscriptSegment?, context: [TranscriptSegment]) {
        guard let ep = currentEpisode, !ep.segments.isEmpty else { return (nil, []) }
        let targetTime = max(0, currentTime - lookbackSeconds)
        let idx = segmentIndex(at: targetTime)
        let startIdx = max(0, idx - 2)
        let endIdx = min(ep.segments.count - 1, idx + 1)
        return (ep.segments[idx], Array(ep.segments[startIdx...endIdx]))
    }

    // MARK: - Sleep timer

    func setSleepTimer(minutes: Int?) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        guard let minutes, minutes > 0 else {
            sleepTimerRemainingSeconds = nil
            return
        }
        sleepTimerRemainingSeconds = minutes * 60
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let rem = self.sleepTimerRemainingSeconds else { return }
                if rem <= 1 {
                    self.sleepTimerRemainingSeconds = nil
                    self.sleepTimer?.invalidate()
                    self.sleepTimer = nil
                    self.pause()
                } else {
                    self.sleepTimerRemainingSeconds = rem - 1
                }
            }
        }
    }

    // MARK: - Private

    private func handleTick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        currentTime = seconds

        if let clipEnd = clipEndTime, seconds >= clipEnd {
            clipEndTime = nil
            let done = clipCompletion
            clipCompletion = nil
            pause()
            done?()
            return
        }

        if isSingleSentenceLoop, let ep = currentEpisode, currentSegmentIndex < ep.segments.count {
            let cur = ep.segments[currentSegmentIndex]
            if seconds >= cur.end {
                seek(to: cur.start)
                return
            }
        }

        // Shadowing mode: pause briefly at the end of each sentence so user can repeat aloud
        if isShadowingMode, isPlaying, shadowingTimer == nil, let ep = currentEpisode, currentSegmentIndex < ep.segments.count {
            let cur = ep.segments[currentSegmentIndex]
            if seconds >= cur.end - 0.05, lastShadowedSegmentId != cur.id {
                lastShadowedSegmentId = cur.id
                let pauseSec = max(2.0, min(8.0, (cur.end - cur.start) * 1.15))
                startShadowingPause(duration: pauseSec)
                return
            }
        }

        let newIdx = segmentIndex(at: seconds)
        if newIdx != currentSegmentIndex {
            currentSegmentIndex = newIdx
            updateNowPlayingInfo()
            LiveActivityManager.shared.updateIfActive(episode: currentEpisode, segmentIndex: newIdx, isPlaying: isPlaying)
            FloatingSubtitlePiPManager.shared.renderCurrentSubtitle()
        }
    }

    private func startShadowingPause(duration: Double) {
        player?.pause()
        isPlaying = false
        shadowingCountdown = duration
        shadowingTimer?.invalidate()
        shadowingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                if self.shadowingCountdown <= 0.1 {
                    timer.invalidate()
                    self.shadowingTimer = nil
                    self.shadowingCountdown = 0
                    if self.isShadowingMode {
                        self.play()
                    }
                } else {
                    self.shadowingCountdown -= 0.1
                }
            }
        }
    }

    private func updateCurrentSegmentIndex(for seconds: Double) {
        currentSegmentIndex = segmentIndex(at: seconds)
        LiveActivityManager.shared.updateIfActive(episode: currentEpisode, segmentIndex: currentSegmentIndex, isPlaying: isPlaying)
        FloatingSubtitlePiPManager.shared.renderCurrentSubtitle()
    }

    private func stopObserving() {
        if let obs = timeObserver {
            player?.removeTimeObserver(obs)
            timeObserver = nil
        }
        if let bObs = boundaryObserver {
            player?.removeTimeObserver(bObs)
            boundaryObserver = nil
        }
        if let endObs = endObserver {
            NotificationCenter.default.removeObserver(endObs)
            endObserver = nil
        }
    }

    private func setupRemoteCommandCenter() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }

        // FreeBuds Pro 3 double-pinch (Next Track) -> Wake AI Voice Assistant
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if let hook = self?.onRemoteWakeAssistant {
                    hook()
                } else {
                    self?.nextSentence()
                }
            }
            return .success
        }

        // FreeBuds Pro 3 triple-pinch (Previous Track) -> Rewind to previous sentence immediately
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousSentence() }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard let ep = currentEpisode else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: ep.title,
            MPMediaItemPropertyAlbumTitle: ep.podcast,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackRate : 0.0
        ]
        if currentSegmentIndex < ep.segments.count {
            info[MPMediaItemPropertyArtist] = ep.segments[currentSegmentIndex].en
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
