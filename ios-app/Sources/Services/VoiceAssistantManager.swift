import AudioToolbox
import AVFoundation
import Foundation
import Speech

enum AssistantState: Equatable {
    case idle
    case monitoring
    case listeningCommand
    case thinking
    case speaking

    var statusText: String {
        switch self {
        case .idle: return "待机（捏 2 下耳机或点麦克风提问）"
        case .monitoring: return "正在监听（随口说话即可打断）"
        case .listeningCommand: return "正在听你说话..."
        case .thinking: return "AI 思考中..."
        case .speaking: return "AI 正在回答..."
        }
    }
}

/// Isolated mic level meter observed ONLY by SettingsView so monitoring never triggers App/PlayerView re-renders.
@MainActor
final class MicMeterModel: ObservableObject {
    @Published var level: Float = 0
}

@MainActor
final class VoiceAssistantManager: NSObject, ObservableObject {
    static let shared = VoiceAssistantManager()

    let micMeter = MicMeterModel()

    @Published private(set) var state: AssistantState = .idle
    @Published private(set) var liveTranscript: String = ""
    @Published private(set) var lastAnswer: String = ""
    @Published private(set) var permissionError: String?

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()

    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var silenceTimer: Timer?
    private var sessionRestartTimer: Timer?
    private var wasPlayingBeforeInterrupt = false
    private var capturedTarget: TranscriptSegment?
    private var capturedContext: [TranscriptSegment] = []

    /// Accessed on audio render thread — avoids waking MainActor 44x/sec while scrolling
    private nonisolated(unsafe) var bgLoudFrameCount = 0
    private nonisolated(unsafe) var bgLastMeterUpdate: TimeInterval = 0
    private nonisolated(unsafe) var bgThreshold: Float = 0.025
    private nonisolated(unsafe) var bgMonitoringActive = false

    func updateCachedThreshold(_ value: Double) {
        bgThreshold = Float(value)
    }

    private override init() {
        super.init()
        synthesizer.delegate = self

        AudioPlayerManager.shared.onRemoteWakeAssistant = { [weak self] in
            self?.triggerManualListening()
        }
    }

    func requestPermissions() async -> Bool {
        let speechOK = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
        let micOK = await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { granted in
                cont.resume(returning: granted)
            }
        }
        if !speechOK || !micOK {
            permissionError = "请在系统设置中允许 StumblEnglish 使用麦克风与语音识别权限。"
            return false
        }
        permissionError = nil
        return true
    }

    /// Start or stop background always-on monitoring depending on AppSettings.voiceMode
    func syncModeWithSettings() {
        let mode = AppSettings.shared.voiceMode
        if mode == .alwaysOn {
            Task {
                if await requestPermissions() {
                    startAlwaysOnMonitoring()
                }
            }
        } else {
            stopAllListening()
            AudioPlayerManager.shared.configureAudioSession(forVoiceListening: false)
            state = .idle
        }
    }

    /// Triggered by FreeBuds Pro 3 double-pinch or on-screen mic button
    func triggerManualListening() {
        if state == .speaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        if state == .listeningCommand {
            finalizeCommand()
            return
        }

        Task {
            guard await requestPermissions() else { return }
            captureContextAndPause()
            AudioPlayerManager.shared.configureAudioSession(forVoiceListening: true)
            AudioServicesPlaySystemSound(1113) // Subtle begin-recording tone
            startCommandRecognition()
        }
    }

    func stopAllListening() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        sessionRestartTimer?.invalidate()
        sessionRestartTimer = nil

        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil

        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        bgMonitoringActive = false
        bgLoudFrameCount = 0
        micMeter.level = 0
    }

    // MARK: - Mode A: Always-On Monitoring

    func startAlwaysOnMonitoring() {
        guard AppSettings.shared.voiceMode == .alwaysOn else { return }
        stopAllListening()

        AudioPlayerManager.shared.configureAudioSession(forVoiceListening: true)
        state = .monitoring
        liveTranscript = ""
        bgLoudFrameCount = 0
        bgThreshold = Float(AppSettings.shared.micRMSThreshold)
        bgMonitoringActive = true

        let requireWake = AppSettings.shared.requireWakeWord
        if requireWake {
            startWakeWordRecognitionLoop()
        } else {
            startVoiceActivityMonitor()
        }
    }

    /// Direct-interrupt monitor: computes RMS completely on background audio thread (zero MainActor wakeups while scrolling!)
    private func startVoiceActivityMonitor() {
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self, self.bgMonitoringActive else { return }
            let rms = Self.computeRMS(buffer: buffer)
            let now = Date.timeIntervalSinceReferenceDate
            if now - self.bgLastMeterUpdate >= 0.2 {
                self.bgLastMeterUpdate = now
                Task { @MainActor [weak self] in
                    self?.micMeter.level = rms
                }
            }
            if rms >= self.bgThreshold {
                self.bgLoudFrameCount += 1
                if self.bgLoudFrameCount >= 2 {
                    self.bgLoudFrameCount = 0
                    self.bgMonitoringActive = false
                    Task { @MainActor [weak self] in
                        guard let self, self.state == .monitoring else { return }
                        self.captureContextAndPause()
                        AudioServicesPlaySystemSound(1113)
                        self.startCommandRecognition()
                    }
                }
            } else {
                self.bgLoudFrameCount = max(0, self.bgLoudFrameCount - 1)
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            print("[VoiceAssistant] Engine start failed: \(error)")
            state = .idle
        }
    }

    /// Wake-word monitor: runs continuous on-device speech recognition waiting for custom wake name or short commands
    private func startWakeWordRecognitionLoop() {
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            state = .idle
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            let rms = Self.computeRMS(buffer: buffer)
            let now = Date.timeIntervalSinceReferenceDate
            if now - self.bgLastMeterUpdate >= 0.2 {
                self.bgLastMeterUpdate = now
                Task { @MainActor [weak self] in
                    self?.micMeter.level = rms
                }
            }
            if rms >= self.bgThreshold * 0.6 {
                request.append(buffer)
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            print("[VoiceAssistant] Wake loop engine start failed: \(error)")
            state = .idle
            return
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, self.state == .monitoring else { return }
                if let text = result?.bestTranscription.formattedString, !text.isEmpty {
                    let wake = AppSettings.shared.wakeWord.trimmingCharacters(in: .whitespacesAndNewlines)
                    let lower = text.lowercased()
                    let hitWake = !wake.isEmpty && lower.contains(wake.lowercased())
                    let hitInstant = Self.matchesInstantCommand(text)

                    if hitWake || hitInstant {
                        self.captureContextAndPause()
                        if hitInstant && !hitWake {
                            self.liveTranscript = text
                            self.stopAllListening()
                            await self.handleRecognizedUtterance(text)
                        } else {
                            // Strip wake word prefix if user already spoke their question in one breath
                            let afterWake = Self.extractAfterWakeWord(text, wakeWord: wake)
                            self.liveTranscript = afterWake
                            AudioServicesPlaySystemSound(1113)
                            self.startCommandRecognition(seedText: afterWake)
                        }
                    }
                }
                if error != nil && self.state == .monitoring {
                    self.startAlwaysOnMonitoring()
                }
            }
        }

        // Apple limits a single recognition task to ~60s; refresh seamlessly every 45s
        sessionRestartTimer?.invalidate()
        sessionRestartTimer = Timer.scheduledTimer(withTimeInterval: 45, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                if self?.state == .monitoring {
                    self?.startAlwaysOnMonitoring()
                }
            }
        }
    }

    // MARK: - Active Command / Question Listening

    private func startCommandRecognition(seedText: String = "") {
        stopAllListening()
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            resumeAfterInteraction()
            return
        }

        state = .listeningCommand
        liveTranscript = seedText

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            guard let self else { return }
            let rms = Self.computeRMS(buffer: buffer)
            let now = Date.timeIntervalSinceReferenceDate
            if now - self.bgLastMeterUpdate >= 0.2 {
                self.bgLastMeterUpdate = now
                Task { @MainActor [weak self] in
                    self?.micMeter.level = rms
                }
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            print("[VoiceAssistant] Command recognition failed: \(error)")
            resumeAfterInteraction()
            return
        }

        resetSilenceTimer(seconds: 4.0)

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, self.state == .listeningCommand else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    if !text.isEmpty {
                        self.liveTranscript = text
                        self.resetSilenceTimer(seconds: 1.4)
                    }
                    if result.isFinal {
                        self.finalizeCommand()
                    }
                } else if error != nil {
                    self.finalizeCommand()
                }
            }
        }
    }

    private func resetSilenceTimer(seconds: TimeInterval) {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.finalizeCommand()
            }
        }
    }

    private func finalizeCommand() {
        guard state == .listeningCommand else { return }
        let utterance = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        stopAllListening()

        if utterance.isEmpty {
            resumeAfterInteraction()
            return
        }

        Task {
            await handleRecognizedUtterance(utterance)
        }
    }

    // MARK: - Command Routing & AI Answering

    private func captureContextAndPause() {
        let player = AudioPlayerManager.shared
        wasPlayingBeforeInterrupt = player.isPlaying
        let lookback = AppSettings.shared.lookbackSeconds
        let ctx = player.contextForAssistant(lookbackSeconds: lookback)
        capturedTarget = ctx.target
        capturedContext = ctx.context
        if player.isPlaying {
            player.pause()
        }
    }

    private func handleRecognizedUtterance(_ rawText: String) async {
        let wake = AppSettings.shared.wakeWord.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = Self.extractAfterWakeWord(rawText, wakeWord: wake).trimmingCharacters(in: .whitespacesAndNewlines)
        let query = text.isEmpty ? rawText : text

        let player = AudioPlayerManager.shared
        let store = EpisodeStore.shared

        // 1. Instant offline command: Rewind previous sentence
        if query.contains("上一句") || query.contains("回退") || query.contains("重听") || query.contains("退一句") {
            lastAnswer = "已为你回退到上一句。"
            player.previousSentence()
            finishWithoutSpeech(resumePlayback: false) // previousSentence already plays
            return
        }

        // 2. Instant offline command: Next sentence
        if query.contains("下一句") || query.contains("跳过这句") {
            lastAnswer = "已跳到下一句。"
            player.nextSentence()
            finishWithoutSpeech(resumePlayback: false)
            return
        }

        // 3. Instant offline command: Bookmark ("加关注" / "收藏")
        if query.contains("加关注") || query.contains("收藏") || query.contains("标记") {
            if let ep = player.currentEpisode, let target = capturedTarget {
                store.addOrUpdateBookmark(episode: ep, segment: target)
                speak("已收藏这句。")
            } else {
                speak("当前没有可收藏的句子。")
            }
            return
        }

        // 4. Instant offline command: Read Chinese translation
        if (query.contains("中文") || query.contains("翻译")) && query.count <= 8 {
            if let zh = capturedTarget?.zh, !zh.isEmpty {
                speak(zh)
            } else {
                speak("这句暂时没有中文翻译。")
            }
            return
        }

        // 5. Free-form AI Q&A via DeepSeek / Gemini
        guard let ep = player.currentEpisode, let target = capturedTarget else {
            speak("请先播放一期播客再向我提问。")
            return
        }

        state = .thinking
        do {
            let answer = try await LLMService.shared.askTutor(
                question: query,
                episodeTitle: ep.title,
                targetSegment: target,
                contextSegments: capturedContext
            )
            // Automatically record Q&A into bookmark if this sentence is already bookmarked
            if store.isBookmarked(episodeId: ep.id, segmentId: target.id) {
                store.addOrUpdateBookmark(
                    episode: ep,
                    segment: target,
                    qaPair: QAPair(question: query, answer: answer)
                )
            }
            speak(answer)
        } catch {
            speak(error.localizedDescription)
        }
    }

    private func speak(_ text: String) {
        lastAnswer = text
        state = .speaking

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = 0.52
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(utterance)
    }

    private func finishWithoutSpeech(resumePlayback: Bool) {
        let mode = AppSettings.shared.voiceMode
        if mode == .earbudPinch {
            AudioPlayerManager.shared.configureAudioSession(forVoiceListening: false)
            state = .idle
        }
        if resumePlayback && wasPlayingBeforeInterrupt {
            AudioPlayerManager.shared.play()
        }
        if mode == .alwaysOn {
            startAlwaysOnMonitoring()
        }
    }

    private func resumeAfterInteraction() {
        finishWithoutSpeech(resumePlayback: true)
    }

    // MARK: - Helpers

    private static func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<frameLength {
            let s = data[i]
            sum += s * s
        }
        return sqrt(sum / Float(frameLength))
    }

    private static func matchesInstantCommand(_ text: String) -> Bool {
        let keywords = ["上一句", "回退", "重听", "加关注", "收藏", "中文是什么", "翻译一下"]
        return keywords.contains { text.contains($0) }
    }

    private static func extractAfterWakeWord(_ text: String, wakeWord: String) -> String {
        guard !wakeWord.isEmpty, let range = text.range(of: wakeWord, options: .caseInsensitive) else {
            return text
        }
        return String(text[range.upperBound...]).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
    }
}

extension VoiceAssistantManager: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.resumeAfterInteraction()
        }
    }
}
