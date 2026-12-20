import SwiftUI

struct PlaylistsView: View {
    @EnvironmentObject var library: Library
    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.playlists) { p in
                    NavigationLink(value: p.id) {
                        HStack(spacing: 12) {
                            ArtworkView(track: library.tracks(in: p).first, size: 50)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.body.weight(.medium))
                                Text(countText(p.trackIDs.count)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { library.deletePlaylist(library.playlists[i].id) }
                }
            }
            .overlay {
                if library.playlists.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "list.bullet.rectangle").font(.system(size: 48)).foregroundStyle(.secondary)
                        Text("Нет плейлистов").font(.headline)
                        Button("Создать плейлист") { newName = ""; showNew = true }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Плейлисты")
            .navigationDestination(for: UUID.self) { id in PlaylistDetailView(playlistID: id) }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { newName = ""; showNew = true } label: { Image(systemName: "plus") }
                }
            }
            .textPrompt("Новый плейлист", isPresented: $showNew, text: $newName, actionTitle: "Создать") { name in
                library.createPlaylist(named: name)
            }
            .miniPlayerInset()
        }
    }
}

func countText(_ n: Int) -> String {
    let m10 = n % 10, m100 = n % 100
    let word: String
    if m10 == 1 && m100 != 11 { word = "трек" }
    else if (2...4).contains(m10) && !(12...14).contains(m100) { word = "трека" }
    else { word = "треков" }
    return "\(n) \(word)"
}

struct PlaylistDetailView: View {
    let playlistID: UUID
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var showPicker = false
    @State private var showRename = false
    @State private var renameText = ""

    var body: some View {
        let playlist = library.playlist(playlistID)
        let items = playlist.map { library.tracks(in: $0) } ?? []
        List {
            if !items.isEmpty {
                HStack(spacing: 12) {
                    Button {
                        if player.shuffle { player.toggleShuffle() }
                        player.play(items, startAt: 0)
                    } label: {
                        Label("Слушать", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        if !player.shuffle { player.toggleShuffle() }
                        player.play(items, startAt: Int.random(in: 0..<items.count))
                    } label: {
                        Label("Перемешать", systemImage: "shuffle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .listRowSeparator(.hidden)
            }
            ForEach(items) { t in
                TrackRow(track: t)
                    .onTapGesture { player.toggle(t, in: items) }
            }
            .onDelete { library.removeFromPlaylist(playlistID, at: $0) }
            .onMove { library.movePlaylistTracks(playlistID, from: $0, to: $1) }
        }
        .listStyle(.plain)
        .overlay {
            if items.isEmpty {
                VStack(spacing: 12) {
                    Text("Плейлист пуст").font(.headline)
                    Button("Добавить треки") { showPicker = true }.buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle(playlist?.name ?? "Плейлист")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if !items.isEmpty { EditButton() }
                Menu {
                    Button { showPicker = true } label: { Label("Добавить треки", systemImage: "plus") }
                    Button {
                        renameText = playlist?.name ?? ""
                        showRename = true
                    } label: { Label("Переименовать", systemImage: "pencil") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showPicker) { TrackPickerSheet(playlistID: playlistID) }
        .textPrompt("Переименовать плейлист", isPresented: $showRename, text: $renameText) { name in
            library.renamePlaylist(playlistID, to: name)
        }
    }
}

struct TrackPickerSheet: View {
    let playlistID: UUID
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID> = []
    @State private var search = ""

    var body: some View {
        let existing = Set(library.playlist(playlistID)?.trackIDs ?? [])
        let items = library.sortedTracks(sort: .date, ascending: false, filter: .all, search: search)
        NavigationStack {
            List(items) { t in
                let inPlaylist = existing.contains(t.id)
                let on = inPlaylist || selected.contains(t.id)
                HStack {
                    TrackRow(track: t)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(on ? Color.accentColor : Color.secondary)
                        .font(.title3)
                }
                .opacity(inPlaylist ? 0.5 : 1)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !inPlaylist else { return }
                    if selected.contains(t.id) { selected.remove(t.id) } else { selected.insert(t.id) }
                }
            }
            .listStyle(.plain)
            .searchable(text: $search, prompt: "Поиск")
            .navigationTitle("Добавить треки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить\(selected.isEmpty ? "" : " (\(selected.count))")") {
                        let order = items.map(\.id).filter { selected.contains($0) }
                        library.add(order, to: playlistID)
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
    }
}
