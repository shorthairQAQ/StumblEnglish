import SwiftUI

@main
struct StumblEnglishApp: App {
    @StateObject private var store = EpisodeStore.shared
    @StateObject private var player = AudioPlayerManager.shared
    @StateObject private var assistant = VoiceAssistantManager.shared
    @StateObject private var settings = AppSettings.shared

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(store)
                .environmentObject(player)
                .environmentObject(assistant)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
        }
    }
}

struct MainTabView: View {
    @EnvironmentObject var player: AudioPlayerManager
    @EnvironmentObject var assistant: VoiceAssistantManager
    @State private var showFullPlayer = false

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView {
                LibraryView(onOpenEpisode: { showFullPlayer = true })
                    .tabItem {
                        Label("播客库", systemImage: "headphones")
                    }

                BookmarksView()
                    .tabItem {
                        Label("加关注", systemImage: "star.fill")
                    }

                SettingsView()
                    .tabItem {
                        Label("设置", systemImage: "slider.horizontal.3")
                    }
            }

            if let ep = player.currentEpisode {
                MiniPlayerBar(episode: ep) {
                    showFullPlayer = true
                }
                .padding(.bottom, 52)
                .padding(.horizontal, 12)
            }
        }
        .fullScreenCover(isPresented: $showFullPlayer) {
            PlayerView()
        }
    }
}

private struct MiniPlayerBar: View {
    let episode: EpisodeManifest
    let onTap: () -> Void
    @EnvironmentObject var player: AudioPlayerManager
    @EnvironmentObject var assistant: VoiceAssistantManager

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(episode.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(assistant.state == .monitoring ? "🎙 随口打断监听中" : episode.podcast)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                player.previousSentence()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.title3)
            }
            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .onTapGesture(perform: onTap)
    }
}
