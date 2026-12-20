import SwiftUI

struct PlaylistsView: View {
    @EnvironmentObject var library: Library
    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                ScreenHeader(title: "Плейлисты")
                SmartPlaylistRows()
                ForEach(library.playlists) { p in
                    NavigationLink(value: p.id) {
                        HStack(spacing: 12) {
                            ArtworkView(track: library.tracks(in: p).first, size: 50)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.body.weight(.semibold)).foregroundStyle(Theme.fg)
                                Text(countText(p.trackIDs.count)).font(.caption).foregroundStyle(Theme.fgSoft)
                            }
                        }
                    }
                    .glassRow()
                }
                .onDelete { offsets in
                    let ids = offsets.map { library.playlists[$0].id }
                    for id in ids { library.deletePlaylist(id) }
                }
            }
            .brandedList()
            .overlay {
                if library.playlists.isEmpty && library.tracks.isEmpty {
                    VStack(spacing: 14) {
                        SDMark(size: 90)
                        Text("Нет плейлистов").font(.headline).foregroundStyle(Theme.fg)
                        Button { newName = ""; showNew = true } label: {
                            Text("Создать плейлист").fontWeight(.semibold).foregroundStyle(.white)
                                .padding(.horizontal, 22).padding(.vertical, 12)
                                .background(Capsule().fill(Theme.red))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(28)
                    .glass(cornerRadius: 28)
                }
            }
            .navigationDestination(for: UUID.self) { id in PlaylistDetailView(playlistID: id) }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { newName = ""; showNew = true } label: { Image(systemName: "plus").foregroundStyle(Theme.fg) }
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
            ScreenHeader(title: playlist?.name ?? "Плейлист", subtitle: countText(items.count))
            if !items.isEmpty {
                HStack(spacing: 12) {
                    Button {
                        if player.shuffle { player.toggleShuffle() }
                        player.play(items, startAt: 0)
                    } label: {
                        Label("Слушать", systemImage: "play.fill").fontWeight(.semibold)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Capsule().fill(Theme.red))
                    }
                    .buttonStyle(.plain)
                    Button {
                        if !player.shuffle { player.toggleShuffle() }
                        player.play(items, startAt: Int.random(in: 0..<items.count))
                    } label: {
                        Label("Перемешать", systemImage: "shuffle").fontWeight(.semibold)
                            .foregroundStyle(Theme.fg)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .glassCapsule()
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
            }
            ForEach(items) { t in
                TrackRow(track: t)
                    .glassRow()
                    .onTapGesture { player.toggle(t, in: items) }
            }
            .onDelete { library.removeFromPlaylist(playlistID, at: $0) }
            .onMove { library.movePlaylistTracks(playlistID, from: $0, to: $1) }
        }
        .brandedList()
        .overlay {
            if items.isEmpty {
                VStack(spacing: 14) {
                    SDMark(size: 80)
                    Text("Плейлист пуст").font(.headline).foregroundStyle(Theme.fg)
                    Button { showPicker = true } label: {
                        Text("Добавить треки").fontWeight(.semibold).foregroundStyle(.white)
                            .padding(.horizontal, 22).padding(.vertical, 12)
                            .background(Capsule().fill(Theme.red))
                    }
                    .buttonStyle(.plain)
                }
                .padding(28)
                .glass(cornerRadius: 28)
            }
        }
        .miniPlayerInset()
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
                    Image(systemName: "ellipsis.circle").foregroundStyle(Theme.fg)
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
