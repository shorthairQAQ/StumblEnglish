import SwiftUI

struct SpokenQuizView: View {
    let episode: EpisodeManifest
    @Environment(\.dismiss) private var dismiss
    @StateObject private var quiz = SpokenQuizManager()
    @State private var showSample = false

    private var questions: [QuizQuestion] {
        episode.quiz ?? []
    }

    var body: some View {
        NavigationStack {
            Group {
                if questions.isEmpty {
                    ContentUnavailableView(
                        "本集暂无口语小测题",
                        systemImage: "mic.slash",
                        description: Text("请先在电脑端精翻该集时生成听后口语小测题。")
                    )
                } else {
                    let q = questions[min(quiz.currentIndex, questions.count - 1)]
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                Text("第 \(quiz.currentIndex + 1) / \(questions.count) 题")
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color.blue.opacity(0.2), in: Capsule())
                                    .foregroundStyle(.blue)
                                Spacer()
                                Button {
                                    quiz.speakEnglish(q.questionEn)
                                } label: {
                                    Label("朗读题目", systemImage: "speaker.wave.2.fill")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                Text(q.questionEn)
                                    .font(.title3.weight(.semibold))
                                Text(q.questionZh)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))

                            if let targets = q.targetPhrases, !targets.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("试着用上这些地道表达：")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(targets, id: \.self) { t in
                                                Text(t)
                                                    .font(.caption.weight(.semibold))
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 5)
                                                    .background(Color.yellow.opacity(0.18), in: Capsule())
                                                    .foregroundStyle(.yellow)
                                            }
                                        }
                                    }
                                }
                            }

                            // Big English Mic Button
                            VStack(spacing: 10) {
                                Button {
                                    quiz.toggleRecording(for: q)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: quiz.isRecording ? "stop.circle.fill" : "mic.fill")
                                            .font(.title2)
                                        Text(quiz.isRecording ? "说完了，提交给 AI 点评" : "按一下，用英文开口回答")
                                            .font(.headline)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(quiz.isRecording ? .red : .blue)
                                .disabled(quiz.isEvaluating)

                                if !quiz.spokenAnswer.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("你的英文回答：")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Text(quiz.spokenAnswer)
                                            .font(.body)
                                            .foregroundStyle(.cyan)
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                                }

                                if quiz.isEvaluating {
                                    ProgressView("AI 教练正在点评你的口语...")
                                        .padding(.top, 6)
                                }

                                if let err = quiz.errorMessage {
                                    Text(err)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                            }

                            if let fb = quiz.feedback {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text("AI 点评 · \(fb.score)/10 分")
                                            .font(.headline)
                                            .foregroundStyle(.green)
                                        Spacer()
                                        Button {
                                            quiz.speakEnglish(fb.upgradedEn)
                                        } label: {
                                            Label("跟读升级版", systemImage: "speaker.wave.2.fill")
                                                .font(.caption.weight(.semibold))
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.green)
                                        .foregroundStyle(.black)
                                        .controlSize(.small)
                                    }

                                    Text(fb.feedbackZh)
                                        .font(.subheadline)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("母语升级版（点击右上角朗读并跟读一遍）：")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.yellow)
                                        Text(fb.upgradedEn)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.white)
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.yellow.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                                }
                                .padding()
                                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                            }

                            if let sample = q.sampleAnswer, !sample.isEmpty {
                                DisclosureGroup("查看参考范例回答", isExpanded: $showSample) {
                                    Text(sample)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .padding(.top, 6)
                                }
                                .font(.caption)
                            }

                            HStack {
                                Button("上一题") {
                                    quiz.cleanup()
                                    quiz.currentIndex = max(0, quiz.currentIndex - 1)
                                    quiz.spokenAnswer = ""
                                    quiz.feedback = nil
                                    showSample = false
                                }
                                .buttonStyle(.bordered)
                                .disabled(quiz.currentIndex == 0)

                                Spacer()

                                Button(quiz.currentIndex + 1 < questions.count ? "下一题" : "完成小测") {
                                    quiz.cleanup()
                                    if quiz.currentIndex + 1 < questions.count {
                                        quiz.currentIndex += 1
                                        quiz.spokenAnswer = ""
                                        quiz.feedback = nil
                                        showSample = false
                                    } else {
                                        dismiss()
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(.top, 8)
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("听后英文口语小测")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        quiz.cleanup()
                        dismiss()
                    }
                }
            }
            .onDisappear {
                quiz.cleanup()
            }
        }
    }
}
