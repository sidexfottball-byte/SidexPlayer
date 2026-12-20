import MusicKit
import SwiftUI

@MainActor
enum SidexApplePlayback {
    private static var selected = false

    static func begin() {
        selected = true
    }

    static func yieldToLocalPlayback() {
        guard selected else { return }
        ApplicationMusicPlayer.shared.pause()
    }
}

@MainActor
struct AppleMusicView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var local: Player
    @ObservedObject private var playback = ApplicationMusicPlayer.shared.state
    @State private var query = ""
    @State private var submitted = ""
    @State private var searchID = UUID()
    @State private var songs: [Song] = []
    @State private var albums: [Album] = []
    @State private var loading = false
    @State private var starting = false
    @State private var alert: String?

    private var music: ApplicationMusicPlayer { .shared }

    var body: some View {
        NavigationStack {
            List {
                if let entry = music.queue.currentEntry {
                    Section("Сейчас в Apple Music") {
                        Button {
                            if playback.playbackStatus == .playing {
                                music.pause()
                            } else {
                                changePlayback()
                            }
                        } label: {
                            Label(entry.title, systemImage: playback.playbackStatus == .playing ? "pause.fill" : "play.fill")
                        }
                        .disabled(starting)
                    }
                }
                if loading || starting {
                    ProgressView(starting ? "Открываем трек…" : "Ищем в Apple Music…")
                } else if submitted.isEmpty {
                    Text("Введи исполнителя, трек или альбом и нажми «Найти».")
                        .foregroundStyle(Theme.fgSoft)
                } else if songs.isEmpty && albums.isEmpty {
                    Text("Нет результатов для «\(submitted)».").foregroundStyle(Theme.fgSoft)
                }
                if !songs.isEmpty {
                    Section("Треки") {
                        ForEach(songs) { song in
                            Button { changePlayback(queue: .init(for: [song])) } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(song.title)
                                        Text(song.artistName).font(.caption).foregroundStyle(Theme.fgSoft)
                                    }
                                } icon: { Image(systemName: "play.circle") }
                            }
                            .disabled(starting || song.playParameters == nil)
                        }
                    }
                }
                if !albums.isEmpty {
                    Section("Альбомы") {
                        ForEach(albums) { album in
                            Button { changePlayback(queue: .init(for: [album])) } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(album.title)
                                        Text(album.artistName).font(.caption).foregroundStyle(Theme.fgSoft)
                                    }
                                } icon: { Image(systemName: "opticaldisc") }
                            }
                            .disabled(starting || album.playParameters == nil)
                        }
                    }
                }
            }
            .brandedList()
            .navigationTitle("Apple Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }.disabled(starting)
                }
            }
            .searchable(text: $query, prompt: "Например, Tame Impala")
            .onSubmit(of: .search) {
                submitted = query.trimmingCharacters(in: .whitespacesAndNewlines)
                searchID = UUID()
            }
            .task(id: searchID) {
                await search(submitted, id: searchID)
            }
            .alert("Apple Music", isPresented: Binding(
                get: { alert != nil },
                set: { if !$0 { alert = nil } }
            )) {
                Button("OK", role: .cancel) { alert = nil }
            } message: { Text(alert ?? "") }
        }
        .interactiveDismissDisabled(starting)
    }

    private func search(_ term: String, id: UUID) async {
        guard id == searchID else { return }
        songs = []
        albums = []
        guard !term.isEmpty else { loading = false; return }
        loading = true
        defer { if id == searchID { loading = false } }
        let status = MusicAuthorization.currentStatus == .notDetermined
            ? await MusicAuthorization.request()
            : MusicAuthorization.currentStatus
        guard !Task.isCancelled, id == searchID else { return }
        guard status == .authorized else {
            alert = "Разреши SidexPlayer доступ к Apple Music в настройках iPhone."
            return
        }
        do {
            var request = MusicCatalogSearchRequest(term: term, types: [Song.self, Album.self])
            request.limit = 25
            let result = try await request.response()
            guard !Task.isCancelled, id == searchID else { return }
            songs = Array(result.songs)
            albums = Array(result.albums)
        } catch {
            guard !Task.isCancelled, id == searchID else { return }
            alert = "Не удалось открыть каталог Apple Music. Проверь интернет и доступ Apple Music для приложения."
        }
    }

    private func changePlayback(queue: ApplicationMusicPlayer.Queue? = nil) {
        guard !starting else { return }
        starting = true
        Task { @MainActor in
            defer { starting = false }
            do {
                let subscription = try await MusicSubscription.current
                guard subscription.canPlayCatalogContent else {
                    alert = "Для полных треков из каталога нужна активная подписка Apple Music."
                    return
                }
                if local.isPlaying { local.pause() }
                if let queue { music.queue = queue }
                SidexApplePlayback.begin()
                try await music.play()
            } catch {
                alert = "Не удалось запустить трек. Проверь подписку Apple Music и попробуй снова."
            }
        }
    }
}
