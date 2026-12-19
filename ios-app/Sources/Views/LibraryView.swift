import SwiftUI

struct LibraryView: View {
    let onOpenEpisode: () -> Void

    @EnvironmentObject var store: EpisodeStore
    @EnvironmentObject var player: AudioPlayerManager
    @EnvironmentObject var assistant: VoiceAssistantManager
    @EnvironmentObject var settings: AppSettings
    @StateObject private var syncService = WiFiSyncService()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("局域网 Wi-Fi 同步")
                                .font(.headline)
                            Text(syncService.statusMessage.isEmpty ? "电脑地址：\(settings.syncServerURL)" : syncService.statusMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            Task {
                                await syncService.syncAllNew(baseURL: settings.syncServerURL, store: store)
                            }
                        } label: {
                            if syncService.isSyncing {
                                ProgressView()
                            } else {
                                Label("同步", systemImage: "arrow.triangle.2.circlepath")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(syncService.isSyncing)
                    }

                    if let err = syncService.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section("离线播客（\(store.episodes.count)）") {
                    if store.episodes.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "waveform.badge.plus")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            Text("还没有离线播客")
                                .font(.headline)
                            Text("请先在电脑运行 stumbl serve，确保手机与电脑在同一 Wi-Fi 下，点击上方“同步”。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    } else {
                        ForEach(store.episodes) { ep in
                            Button {
                                player.load(episode: ep, store: store, autoPlay: true)
                                assistant.syncModeWithSettings()
                                onOpenEpisode()
                            } label: {
                                EpisodeRow(episode: ep, isCurrent: player.currentEpisode?.id == ep.id)
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                store.deleteEpisode(store.episodes[idx])
                            }
                        }
                    }
                }
            }
            .navigationTitle("StumblEnglish")
            .refreshable {
                await syncService.syncAllNew(baseURL: settings.syncServerURL, store: store)
            }
        }
    }
}

private struct EpisodeRow: View {
    let episode: EpisodeManifest
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isCurrent ? Color.blue.opacity(0.25) : Color.white.opacity(0.08))
                    .frame(width: 48, height: 48)
                Image(systemName: isCurrent ? "waveform" : "headphones")
                    .font(.title3)
                    .foregroundStyle(isCurrent ? .blue : .white)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(episode.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Text(episode.podcast)
                    Text("·")
                    Text(formatDuration(episode.duration))
                    Text("·")
                    Text("\(episode.totalPhrases) 短语")
                        .foregroundStyle(.yellow)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private func formatDuration(_ sec: Double) -> String {
        let m = Int(sec) / 60
        let s = Int(sec) % 60
        return String(format: "%d:%02d", m, s)
    }
}
