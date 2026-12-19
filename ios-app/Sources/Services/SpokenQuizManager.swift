import AVFoundation
import Foundation
import Speech

@MainActor
final class SpokenQuizManager: NSObject, ObservableObject {
    @Published var currentIndex = 0
    @Published var isRecording = false
    @Published var isEvaluating = false
    @Published var spokenAnswer = ""
    @Published var feedback: LLMService.QuizFeedback?
    @Published var errorMessage: String?

    private let enRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func speakEnglish(_ text: String) {
        synthesizer.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "en-US")
        u.rate = 0.48
        synthesizer.speak(u)
    }

    func speakFeedback(_ fb: LLMService.QuizFeedback) {
        synthesizer.stopSpeaking(at: .immediate)
        let zh = AVSpeechUtterance(string: fb.feedbackZh + "。现在听一下地道升级版，你可以跟着读一遍。")
        zh.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        zh.rate = 0.52
        zh.postUtteranceDelay = 0.4

        let en = AVSpeechUtterance(string: fb.upgradedEn)
        en.voice = AVSpeechSynthesisVoice(language: "en-US")
        en.rate = 0.46

        synthesizer.speak(zh)
        synthesizer.speak(en)
    }

    func toggleRecording(for question: QuizQuestion) {
        if isRecording {
            stopRecordingAndEvaluate(question: question)
        } else {
            startEnglishRecording()
        }
    }

    func startEnglishRecording() {
        Task {
            guard await VoiceAssistantManager.shared.requestPermissions() else {
                errorMessage = "请先允许麦克风与语音识别权限。"
                return
            }
            VoiceAssistantManager.shared.stopAllListening()
            AudioPlayerManager.shared.pause()
            AudioPlayerManager.shared.configureAudioSession(forVoiceListening: true)
            synthesizer.stopSpeaking(at: .immediate)

            guard let recognizer = enRecognizer, recognizer.isAvailable else {
                errorMessage = "英文语音识别暂不可用。"
                return
            }

            stopAudioEngine()
            spokenAnswer = ""
            feedback = nil
            errorMessage = nil

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            request = req

            let input = audioEngine.inputNode
            let fmt = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { buffer, _ in
                req.append(buffer)
            }

            audioEngine.prepare()
            do {
                try audioEngine.start()
                isRecording = true
            } catch {
                errorMessage = "启动录音失败：\(error.localizedDescription)"
                return
            }

            task = recognizer.recognitionTask(with: req) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let text = result?.bestTranscription.formattedString {
                        self.spokenAnswer = text
                    }
                    if error != nil {
                        self.stopAudioEngine()
                        self.isRecording = false
                    }
                }
            }
        }
    }

    func stopRecordingAndEvaluate(question: QuizQuestion) {
        stopAudioEngine()
        isRecording = false

        let answer = spokenAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else {
            errorMessage = "刚才没听到英文回答，再按一次麦克风试试吧。"
            return
        }

        isEvaluating = true
        Task {
            defer { isEvaluating = false }
            do {
                let fb = try await LLMService.shared.evaluateSpokenAnswer(question: question, userAnswerEn: answer)
                feedback = fb
                speakFeedback(fb)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func cleanup() {
        stopAudioEngine()
        synthesizer.stopSpeaking(at: .immediate)
        isRecording = false
    }

    private func stopAudioEngine() {
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
    }
}
