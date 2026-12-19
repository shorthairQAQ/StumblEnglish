import SwiftUI

struct PlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: EpisodeStore
    @EnvironmentObject var player: AudioPlayerManager
    @EnvironmentObject var settings: AppSettings
    @StateObject private var pipManager = FloatingSubtitlePiPManager.shared

    @State private var selectedPhrase: (phrase: PhraseNote, segment: TranscriptSegment)?
    @State private var wordLookupSegment: TranscriptSegment?
    @State private var showSpokenQuiz = false
    @State private var autoScroll = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let ep = player.currentEpisode {
                    topControls(episode: ep)
                    VoiceAssistantBannerView(
                        didFinishEpisode: player.didFinishEpisode,
                        quizCount: ep.quiz?.count ?? 0,
                        onOpenQuiz: { showSpokenQuiz = true }
                    )
                    transcriptList(episode: ep)
                    BottomPlaybackBar(player: player, clock: player.clock)
                } else {
                    ContentUnavailableView("未加载播客", systemImage: "headphones")
                }
            }
            .background(
                ZStack {
                    Color(red: 0.06, green: 0.07, blue: 0.09).ignoresSafeArea()
                    PiPHostView()
                        .frame(width: 210, height: 60)
                        .opacity(0.01)
                        .allowsHitTesting(false)
                }
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.headline)
                    }
                }
                ToolbarItem(placement: .principal) {
                    Text(player.currentEpisode?.title ?? "播放中")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("15 分钟后停止") { player.setSleepTimer(minutes: 15) }
                        Button("30 分钟后停止") { player.setSleepTimer(minutes: 30) }
                        Button("关闭定时") { player.setSleepTimer(minutes: nil) }
                    } label: {
                        Image(systemName: player.sleepTimerRemainingSeconds == nil ? "moon" : "moon.fill")
                    }
                }
            }
            .sheet(item: Binding(
                get: { selectedPhrase?.phrase },
                set: { if $0 == nil { selectedPhrase = nil } }
            )) { phrase in
                if let ep = player.currentEpisode, let seg = selectedPhrase?.segment {
                    PhraseDetailSheet(phrase: phrase, episode: ep, segment: seg)
                        .presentationDetents([.medium])
                }
            }
            .sheet(item: $wordLookupSegment) { seg in
                if let ep = player.currentEpisode {
                    WordLookupSheet(episode: ep, segment: seg)
                        .presentationDetents([.medium, .large])
                }
            }
            .sheet(isPresented: $showSpokenQuiz) {
                if let ep = player.currentEpisode {
                    SpokenQuizView(episode: ep)
                }
            }
        }
    }

    // MARK: - Top controls

    private func topControls(episode: EpisodeManifest) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Picker("字幕", selection: Binding(
                    get: { settings.subtitleMode },
                    set: {
                        settings.subtitleMode = $0
                        LiveActivityManager.shared.updateIfActive(
                            episode: player.currentEpisode,
                            segmentIndex: player.currentSegmentIndex,
                            isPlaying: player.isPlaying
                        )
                        pipManager.renderCurrentSubtitle()
                    }
                )) {
                    ForEach(SubtitleDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 156)

                if pipManager.isSupported {
                    Button {
                        pipManager.togglePiP()
                    } label: {
                        Label(pipManager.isPiPActive ? "悬浮中" : "悬浮窗", systemImage: "pip.enter")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(pipManager.isPiPActive ? .purple : .blue)
                }

                if episode.effectiveIntroSkip > 5 {
                    Button {
                        player.skipIntro()
                    } label: {
                        Label("跳片头", systemImage: "forward.end")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    player.isShadowingMode.toggle()
                    if !player.isShadowingMode { player.cancelShadowingPause() }
                } label: {
                    Label(
                        player.shadowingCountdown > 0 ? String(format: "跟读 %.0fs", ceil(player.shadowingCountdown)) : "跟读",
                        systemImage: "waveform.and.mic"
                    )
                    .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(player.isShadowingMode ? .green : .gray)

                if let quiz = episode.quiz, !quiz.isEmpty {
                    Button {
                        showSpokenQuiz = true
                    } label: {
                        Label("口语小测", systemImage: "mic.badge.plus")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(.orange)
                }
            }
            .padding(.horizontal, 14)
        }
        .padding(.vertical, 8)
    }

    // MARK: - Transcript Stream

    private func transcriptList(episode: EpisodeManifest) -> some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(episode.segments.enumerated()), id: \.element.id) { idx, seg in
                            let isCurrent = idx == player.currentSegmentIndex
                            let sp = episode.speakerInfo(for: seg.speaker)
                            let bookmarked = store.isBookmarked(episodeId: episode.id, segmentId: seg.id)

                            SegmentCard(
                                segment: seg,
                                speaker: sp,
                                isCurrent: isCurrent,
                                isBookmarked: bookmarked,
                                subtitleMode: settings.subtitleMode,
                                onTapSentence: {
                                    player.jumpToSegment(index: idx, autoPlay: true)
                                },
                                onToggleBookmark: {
                                    store.addOrUpdateBookmark(episode: episode, segment: seg)
                                },
                                onTapPhrase: { phrase in
                                    selectedPhrase = (phrase, seg)
                                },
                                onLookupWords: {
                                    wordLookupSegment = seg
                                }
                            )
                            .equatable()
                        .id(idx)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .padding(.bottom, 64)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { _ in
                            if autoScroll {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    autoScroll = false
                                }
                            }
                        }
                )
                .onChange(of: player.currentSegmentIndex) { _, newIdx in
                    if autoScroll {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    }
                }

                // Floating circular locate & follow button when user scrolled away
                if !autoScroll {
                    Button {
                        withAnimation(.easeInOut(duration: 0.28)) {
                            autoScroll = true
                            proxy.scrollTo(player.currentSegmentIndex, anchor: .center)
                        }
                    } label: {
                        Image(systemName: "scope")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Color.blue, in: Circle())
                            .shadow(color: .black.opacity(0.45), radius: 8, x: 0, y: 4)
                            .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                    }
                    .padding(.trailing, 18)
                    .padding(.bottom, 18)
                    .transition(.scale.combined(with: .opacity))
                }
            }
        }
    }

    private func formatTime(_ sec: Double) -> String {
        let s = max(0, Int(sec))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Isolated Voice Assistant HUD (never invalidates transcript ScrollView)

private struct VoiceAssistantBannerView: View {
    let didFinishEpisode: Bool
    let quizCount: Int
    let onOpenQuiz: () -> Void

    @EnvironmentObject var assistant: VoiceAssistantManager
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    settings.voiceMode = (settings.voiceMode == .alwaysOn) ? .earbudPinch : .alwaysOn
                    assistant.syncModeWithSettings()
                } label: {
                    Label(
                        settings.voiceMode.shortLabel,
                        systemImage: settings.voiceMode == .alwaysOn ? "waveform.circle.fill" : "airpodspro"
                    )
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(settings.voiceMode == .alwaysOn ? .green : .indigo)
                .controlSize(.small)

                Text(assistant.state.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                Button {
                    assistant.triggerManualListening()
                } label: {
                    Image(systemName: assistant.state == .listeningCommand ? "stop.circle.fill" : "mic.circle.fill")
                        .font(.title2)
                        .foregroundStyle(assistant.state == .listeningCommand ? .red : .blue)
                }
            }

            if !assistant.liveTranscript.isEmpty && (assistant.state == .listeningCommand || assistant.state == .thinking) {
                Text("你：\(assistant.liveTranscript)")
                    .font(.caption)
                    .foregroundStyle(.cyan)
                    .lineLimit(2)
            }
            if !assistant.lastAnswer.isEmpty {
                Text("AI：\(assistant.lastAnswer)")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(3)
            }
            if didFinishEpisode && quizCount > 0 {
                Button(action: onOpenQuiz) {
                    HStack {
                        Image(systemName: "sparkles")
                        Text("本集听完啦！点这里开始 2 分钟英文口语小测（\(quizCount) 题）")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }

            if let permErr = assistant.permissionError {
                Text(permErr)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.05))
    }
}

// MARK: - Isolated Bottom Scrubber Bar (only this tiny bar ticks with PlaybackClock)

private struct BottomPlaybackBar: View {
    @ObservedObject var player: AudioPlayerManager
    @ObservedObject var clock: PlaybackClock
    private let speeds: [Float] = [0.75, 1.0, 1.25, 1.5]

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(formatTime(clock.currentTime))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { clock.currentTime },
                        set: { player.seek(to: $0) }
                    ),
                    in: 0...max(player.duration, 1)
                )
                Text(formatTime(player.duration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 22) {
                Button {
                    let curIdx = speeds.firstIndex(of: player.playbackRate) ?? 1
                    player.playbackRate = speeds[(curIdx + 1) % speeds.count]
                } label: {
                    Text(String(format: "%.2gx", player.playbackRate))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .frame(width: 44)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    player.previousSentence()
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.title2)
                }

                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 46))
                }

                Button {
                    player.nextSentence()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.title2)
                }

                Button {
                    player.isSingleSentenceLoop.toggle()
                } label: {
                    Image(systemName: "repeat.1")
                        .font(.title3)
                        .foregroundStyle(player.isSingleSentenceLoop ? .blue : .secondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func formatTime(_ sec: Double) -> String {
        let s = max(0, Int(sec))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Segment Card

private struct SegmentCard: View, Equatable {
    let segment: TranscriptSegment
    let speaker: SpeakerInfo
    let isCurrent: Bool
    let isBookmarked: Bool
    let subtitleMode: SubtitleDisplayMode
    let onTapSentence: () -> Void
    let onToggleBookmark: () -> Void
    let onTapPhrase: (PhraseNote) -> Void
    let onLookupWords: () -> Void

    static func == (lhs: SegmentCard, rhs: SegmentCard) -> Bool {
        lhs.segment.id == rhs.segment.id
            && lhs.isCurrent == rhs.isCurrent
            && lhs.isBookmarked == rhs.isBookmarked
            && lhs.subtitleMode == rhs.subtitleMode
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(speaker.name)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(speaker.swiftUIColor.opacity(0.85), in: Capsule())
                    .foregroundStyle(.white)

                Text(formatTime(segment.start))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                Spacer()

                Button(action: onLookupWords) {
                    Image(systemName: "character.book.closed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Button(action: onToggleBookmark) {
                    Image(systemName: isBookmarked ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundStyle(isBookmarked ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
            }

            Text(highlightedEnglishText)
                .font(.body)
                .foregroundStyle(.white)
                .blur(radius: (subtitleMode == .blind && !isCurrent) ? 6 : 0)

            if subtitleMode == .bilingual, let zh = segment.zh, !zh.isEmpty {
                Text(zh)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.68))
            }

            if let phrases = segment.phrases, !phrases.isEmpty, subtitleMode != .blind {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(phrases) { phrase in
                            Button {
                                onTapPhrase(phrase)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(phrase.text)
                                        .font(.caption.weight(.semibold))
                                    Text("· \(phrase.meaning)")
                                        .font(.caption2)
                                        .foregroundStyle(.white.opacity(0.8))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.yellow.opacity(0.16), in: Capsule())
                                .overlay(Capsule().stroke(Color.yellow.opacity(0.45), lineWidth: 0.8))
                                .foregroundStyle(.yellow)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isCurrent ? Color.blue.opacity(0.18) : Color.white.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isCurrent ? Color.blue.opacity(0.55) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onTapSentence)
    }

    private var highlightedEnglishText: AttributedString {
        var attr = AttributedString(segment.en)
        guard subtitleMode != .blind, let phrases = segment.phrases, !phrases.isEmpty else {
            return attr
        }
        let lowerFull = segment.en.lowercased()
        for phrase in phrases {
            let target = phrase.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty else { continue }
            var searchStart = lowerFull.startIndex
            while let range = lowerFull.range(of: target.lowercased(), range: searchStart..<lowerFull.endIndex) {
                if let attrRange = Range(range, in: attr) {
                    attr[attrRange].foregroundColor = .yellow
                    attr[attrRange].font = .body.weight(.semibold)
                    attr[attrRange].underlineStyle = .single
                }
                searchStart = range.upperBound
            }
        }
        return attr
    }

    private func formatTime(_ sec: Double) -> String {
        let s = max(0, Int(sec))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Phrase Detail Sheet

private struct PhraseDetailSheet: View {
    let phrase: PhraseNote
    let episode: EpisodeManifest
    let segment: TranscriptSegment
    @EnvironmentObject var store: EpisodeStore
    @State private var saved = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(phrase.text)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.yellow)

                    Text(phrase.meaning)
                        .font(.headline)

                    if let exp = phrase.explanation, !exp.isEmpty {
                        Text(exp)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }

                    if let ex = phrase.example, !ex.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("地道例句")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.blue)
                            Text(ex)
                                .font(.subheadline)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    }

                    Button {
                        store.addOrUpdateBookmark(episode: episode, segment: segment, extraPhrase: phrase)
                        saved = true
                    } label: {
                        Label(saved ? "已加入“加关注”收藏夹" : "收藏到“加关注”", systemImage: saved ? "checkmark.circle.fill" : "star.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(saved ? .green : .yellow)
                    .foregroundStyle(.black)
                }
                .padding()
            }
            .navigationTitle("地道表达解析")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Word Lookup Sheet (tap any single word in sentence)

private struct WordLookupSheet: View {
    let episode: EpisodeManifest
    let segment: TranscriptSegment
    @EnvironmentObject var store: EpisodeStore
    @State private var selectedWord: String = ""
    @State private var definition: String = ""
    @State private var isLoading = false

    private var words: [String] {
        segment.en
            .components(separatedBy: CharacterSet.whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: CharacterSet.punctuationCharacters) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("点击任意单词查询语境释义：")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                FlowWordsGrid(words: words, selected: selectedWord) { word in
                    selectedWord = word
                    Task {
                        isLoading = true
                        defer { isLoading = false }
                        do {
                            definition = try await LLMService.shared.lookupWord(word: word, inSentence: segment.en)
                        } catch {
                            definition = error.localizedDescription
                        }
                    }
                }

                Divider()

                if isLoading {
                    ProgressView("AI 查词中...")
                } else if !definition.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(selectedWord)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.cyan)
                        Text(definition)
                            .font(.body)
                        Button {
                            let note = PhraseNote(text: selectedWord, meaning: definition, explanation: nil, example: nil)
                            store.addOrUpdateBookmark(episode: episode, segment: segment, extraPhrase: note)
                        } label: {
                            Label("收藏该词与原句", systemImage: "star.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                Spacer()
            }
            .padding()
            .navigationTitle("逐词点查")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct FlowWordsGrid: View {
    let words: [String]
    let selected: String
    let onTap: (String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 72), spacing: 8)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                Button {
                    onTap(word)
                } label: {
                    Text(word)
                        .font(.subheadline)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(
                            selected == word ? Color.blue : Color.white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
