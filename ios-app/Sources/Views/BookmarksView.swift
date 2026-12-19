import SwiftUI

struct BookmarksView: View {
    @EnvironmentObject var store: EpisodeStore
    @EnvironmentObject var player: AudioPlayerManager
    @StateObject private var radio = ReviewRadioManager.shared
    @State private var showMastered = false

    private var filtered: [BookmarkItem] {
        store.bookmarks.filter { $0.isMastered == showMastered }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Commute Review Radio Banner
                if !store.bookmarks.filter({ !$0.isMastered }).isEmpty || radio.isRunning {
                    reviewRadioBanner
                        .padding(.horizontal)
                        .padding(.top, 8)
                }

                Picker("筛选", selection: $showMastered) {
                    Text("待复习（\(store.bookmarks.filter { !$0.isMastered }.count)）").tag(false)
                    Text("已掌握（\(store.bookmarks.filter { $0.isMastered }.count)）").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                if filtered.isEmpty {
                    ContentUnavailableView(
                        showMastered ? "还没有已掌握的句子" : "还没有收藏难点句子",
                        systemImage: "star.slash",
                        description: Text("听播客时对耳机说“加关注”或点句子右上角星星即可自动存下原句、中文、原声片段和 AI 问答。")
                    )
                } else {
                    List {
                        ForEach(filtered) { item in
                            BookmarkCard(item: item) {
                                player.playBookmarkClip(item, store: store)
                            } onToggleMastered: {
                                store.toggleMastered(item)
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                store.deleteBookmark(filtered[idx])
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("加关注 · 难点本")
        }
    }

    private var reviewRadioBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(
                    radio.isRunning ? "通勤复习电台（\(radio.queueIndex + 1)/\(max(radio.queueTotal, 1))）" : "通勤复习电台",
                    systemImage: radio.isRunning ? "dot.radiowaves.left.and.right" : "radio"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(radio.isRunning ? .green : .white)

                Spacer()

                if radio.isRunning {
                    Button("停止") { radio.stop() }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.small)
                } else {
                    Button {
                        radio.start(store: store)
                    } label: {
                        Label("开始连播", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .foregroundStyle(.black)
                    .controlSize(.small)
                }
            }

            if radio.isRunning, let cur = radio.currentBookmark {
                Text(radio.stageText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
                Text(cur.en)
                    .font(.subheadline)
                    .lineLimit(2)
                if !cur.zh.isEmpty {
                    Text(cur.zh)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                HStack(spacing: 10) {
                    Button {
                        radio.markCurrentMastered(store: store)
                    } label: {
                        Label("已掌握", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .foregroundStyle(.black)
                    .controlSize(.small)

                    Button {
                        radio.next(store: store)
                    } label: {
                        Label("下一句", systemImage: "forward.fill")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                Text("原声 2 遍 → 中文精翻 1 遍自动连播，放学路上不用掏手机磨耳朵。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(radio.isRunning ? Color.green.opacity(0.5) : Color.white.opacity(0.1), lineWidth: 1)
        )
    }
}

private struct BookmarkCard: View {
    let item: BookmarkItem
    let onPlayClip: () -> Void
    let onToggleMastered: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(item.speakerName) · \(item.episodeTitle)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button(action: onPlayClip) {
                    Label("重听原声", systemImage: "play.circle.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            Text(item.en)
                .font(.body.weight(.medium))

            if !item.zh.isEmpty {
                Text(item.zh)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if !item.savedPhrases.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(item.savedPhrases) { p in
                        Text("• \(p.text)：\(p.meaning)")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            if !item.qaHistory.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(item.qaHistory) { qa in
                        Text("问：\(qa.question)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.cyan)
                        Text("答：\(qa.answer)")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Spacer()
                Button(action: onToggleMastered) {
                    Label(item.isMastered ? "移回待复习" : "标记已掌握", systemImage: item.isMastered ? "arrow.uturn.backward" : "checkmark.circle")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(item.isMastered ? .orange : .green)
            }
        }
        .padding(.vertical, 4)
    }
}
