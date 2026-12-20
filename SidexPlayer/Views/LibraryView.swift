import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player

    @AppStorage("librarySort") private var sortRaw = SortOption.date.rawValue
    @AppStorage("librarySortAscending") private var ascending = false
    @State private var filter: KindFilter = .all
    @State private var search = ""
    @State private var showImporter = false

    @State private var renameID: UUID?
    @State private var renameText = ""
    @State private var showRename = false
    @State private var playlistTrack: Track?
    @State private var deleteTrack: Track?

    private var sort: SortOption { SortOption(rawValue: sortRaw) ?? .date }
    private var items: [Track] {
        library.sortedTracks(sort: sort, ascending: ascending, filter: filter, search: search)
    }

    static let audioTypes: [UTType] = {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
        for ext in ["flac", "m4a", "aac", "caf", "alac"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        return types
    }()

    var body: some View {
        NavigationStack {
            List {
                Picker("Тип", selection: $filter) {
                    ForEach(KindFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

                if !items.isEmpty {
                    Button {
                        player.play(items, startAt: 0)
                    } label: {
                        Label("Слушать всё (\(items.count))", systemImage: "play.circle.fill")
                    }
                }

                ForEach(items) { t in
                    TrackRow(track: t)
                        .onTapGesture { player.toggle(t, in: items) }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { deleteTrack = t } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                            Button { startRename(t) } label: {
                                Label("Имя", systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                        .swipeActions(edge: .leading) {
                            Button { playlistTrack = t } label: {
                                Label("В плейлист", systemImage: "text.badge.plus")
                            }
                            .tint(.purple)
                        }
                        .contextMenu {
                            Button { player.toggle(t, in: items) } label: { Label("Слушать", systemImage: "play") }
                            Button { playlistTrack = t } label: { Label("Добавить в плейлист", systemImage: "text.badge.plus") }
                            Button { startRename(t) } label: { Label("Переименовать", systemImage: "pencil") }
                            Button(role: .destructive) { deleteTrack = t } label: { Label("Удалить", systemImage: "trash") }
                        }
                }
            }
            .listStyle(.plain)
            .overlay {
                if library.tracks.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "music.note.list").font(.system(size: 48)).foregroundStyle(.secondary)
                        Text("Пока пусто").font(.headline)
                        Text("Нажми «+», чтобы добавить музыку из Файлов, или запиши голосовое.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("Добавить музыку") { showImporter = true }.buttonStyle(.borderedProminent)
                    }
                    .padding(32)
                } else if library.isImporting {
                    ProgressView("Импорт…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .searchable(text: $search, prompt: "Поиск")
            .navigationTitle("Медиатека")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        Picker("Сортировка", selection: $sortRaw) {
                            ForEach(SortOption.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        Toggle("По возрастанию", isOn: $ascending)
                    } label: {
                        Image(systemName: "arrow.up.arrow.down.circle")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showImporter = true } label: { Image(systemName: "plus") }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.audioTypes, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    Task { await library.importFiles(urls) }
                }
            }
            .textPrompt("Переименовать", isPresented: $showRename, text: $renameText) { name in
                guard let id = renameID else { return }
                library.rename(id, to: name)
                if let t = library.track(id) { player.trackRenamed(t) }
            }
            .sheet(item: $playlistTrack) { t in AddToPlaylistSheet(trackIDs: [t.id]) }
            .confirmationDialog("Удалить трек?", isPresented: deleteBinding, titleVisibility: .visible, presenting: deleteTrack) { t in
                Button("Удалить «\(t.title)»", role: .destructive) {
                    player.trackDeleted(t.id)
                    library.delete(t.id)
                }
            } message: { _ in
                Text("Файл удалится из приложения и из всех плейлистов.")
            }
            .miniPlayerInset()
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleteTrack != nil }, set: { if !$0 { deleteTrack = nil } })
    }

    private func startRename(_ t: Track) {
        renameID = t.id
        renameText = t.title
        showRename = true
    }
}
