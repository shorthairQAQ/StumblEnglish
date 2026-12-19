import SwiftUI

struct BookmarksView: View {
    @EnvironmentObject var store: EpisodeStore
    @EnvironmentObject var player: AudioPlayerManager
    @State private var showMastered = false

    private var filtered: [BookmarkItem] {
        store.bookmarks.filter { $0.isMastered == showMastered }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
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
