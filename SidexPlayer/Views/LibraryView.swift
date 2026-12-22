import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject private var recorder: Recorder
    @State private var studioTrack: Track?

    @AppStorage("librarySort") private var sortRaw = SortOption.date.rawValue
    @AppStorage("librarySortAscending") private var ascending = false
    @State private var filter: KindFilter = .all
    @State private var search = ""
    @State private var showImporter = false
    @State private var importFolder = false
    @State private var showSettings = false
    @State private var shareItem: ShareItem?
    @State private var showRecorder = UserDefaults.standard.bool(forKey: "demo")
        && UserDefaults.standard.integer(forKey: "tab") == 4
    @State private var namingNewRecording = false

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
        for ext in ["flac", "m4a", "aac", "caf", "alac", "ogg", "oga", "opus"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        return types
    }()

    var body: some View {
        NavigationStack {
            List {
                ScreenHeader(title: "Медиатека", subtitle: library.tracks.isEmpty ? nil : countText(library.tracks.count))

                LibraryRecorderRow(expanded: $showRecorder) { track in
                    // Keep the naming prompt on the Library, not on the collapsing row.
                    showRecorder = false
                    search = ""
                    filter = .voice
                    startRename(track, newRecording: true)
                }

                CollectionTiles()

                Picker("Тип", selection: $filter) {
                    ForEach(KindFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))

                if library.tracks.isEmpty && !showRecorder {
                    emptyLibrary
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                if !items.isEmpty {
                    Button {
                        player.play(items, startAt: 0)
                    } label: {
                        HStack {
                            Image(systemName: "play.fill")
                            Text("Слушать всё").fontWeight(.semibold)
                            Spacer()
                            Text("\(items.count)").foregroundStyle(.white.opacity(0.75))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 13)
                        .glassCapsule(tint: Theme.red)
                        .background(Capsule().fill(Theme.red.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                }

                ForEach(items) { t in
                    TrackRow(track: t)
                        .glassRow()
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
                            if t.kind == .voice {
                                Button {
                                    if let url = library.shareURL(for: t) { shareItem = ShareItem(url: url) }
                                } label: {
                                    Label("Поделиться", systemImage: "square.and.arrow.up")
                                }
                                .tint(Theme.red)
                            }
                            Button { library.toggleFavorite(t) } label: {
                                Label("Избранное", systemImage: library.isFavorite(t) ? "heart.slash" : "heart")
                            }
                            .tint(Theme.red)
                            Button { playlistTrack = t } label: {
                                Label("В плейлист", systemImage: "text.badge.plus")
                            }
                            .tint(Theme.ink)
                        }
                        .contextMenu {
                            if t.kind == .voice, t.remoteURL == nil {
                                Button {
                                    player.pause()
                                    studioTrack = t
                                } label: {
                                    Label("Обработать запись", systemImage: "slider.horizontal.3")
                                }
                                .disabled(recorder.isRecording || recorder.isStarting)
                                .accessibilityIdentifier("voice.studio.open")
                            }
                            Button { player.toggle(t, in: items) } label: { Label("Слушать", systemImage: "play") }
                            Button { library.toggleFavorite(t) } label: {
                                Label(library.isFavorite(t) ? "Убрать из избранного" : "В избранное",
                                      systemImage: library.isFavorite(t) ? "heart.slash" : "heart")
                            }
                            Button { playlistTrack = t } label: { Label("Добавить в плейлист", systemImage: "text.badge.plus") }
                            Button {
                                if let url = library.shareURL(for: t) { shareItem = ShareItem(url: url) }
                            } label: { Label("Поделиться", systemImage: "square.and.arrow.up") }
                            Button { startRename(t) } label: { Label("Переименовать", systemImage: "pencil") }
                            Button(role: .destructive) { deleteTrack = t } label: { Label("Удалить", systemImage: "trash") }
                        }
                }
            }
            .brandedList()
            .overlay {
                if library.isImporting {
                    ProgressView("Импорт…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .searchable(text: $search, prompt: "Поиск")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape").foregroundStyle(Theme.fg)
                    }
                    Menu {
                        Picker("Сортировка", selection: $sortRaw) {
                            ForEach(SortOption.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        Toggle("По возрастанию", isOn: $ascending)
                    } label: {
                        Image(systemName: "arrow.up.arrow.down").foregroundStyle(Theme.fg)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { importFolder = false; showImporter = true } label: {
                            Label("Файлы", systemImage: "doc.badge.plus")
                        }
                        Button { importFolder = true; showImporter = true } label: {
                            Label("Целая папка", systemImage: "folder.badge.plus")
                        }
                    } label: { Image(systemName: "plus").foregroundStyle(Theme.fg) }
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: importFolder ? [.folder] : Self.audioTypes,
                          allowsMultipleSelection: !importFolder) { result in
                if case .success(let urls) = result {
                    if importFolder, let folder = urls.first {
                        Task { await library.importFolder(folder) }
                    } else {
                        Task { await library.importFiles(urls) }
                    }
                }
            }
            .textPrompt(namingNewRecording ? "Название записи" : "Переименовать",
                        isPresented: $showRename, text: $renameText,
                        actionTitle: namingNewRecording ? "Сохранить" : "Готово") { name in
                guard let id = renameID else { return }
                library.rename(id, to: name)
                if let t = library.track(id) { player.trackRenamed(t) }
            }
            .sheet(item: $studioTrack) { t in VoiceStudioView(track: t) }
            .sheet(item: $playlistTrack) { t in AddToPlaylistSheet(trackIDs: [t.id]) }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .shareSheet($shareItem)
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

    private var emptyLibrary: some View {
        VStack(spacing: 14) {
            SDMark(size: 110)
            Text("Нажми «+», чтобы добавить музыку из Файлов, или запиши голосовое.")
                .font(.subheadline).foregroundStyle(Theme.fgSoft).multilineTextAlignment(.center)
            Button { showImporter = true } label: {
                Text("Добавить музыку").fontWeight(.semibold).foregroundStyle(.white)
                    .padding(.horizontal, 22).padding(.vertical, 12)
                    .background(Capsule().fill(Theme.red))
            }
            .buttonStyle(.plain)
        }
        .padding(28)
        .glass(cornerRadius: 28)
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleteTrack != nil }, set: { if !$0 { deleteTrack = nil } })
    }

    private func startRename(_ t: Track, newRecording: Bool = false) {
        namingNewRecording = newRecording
        renameID = t.id
        renameText = t.title
        showRename = true
    }
}
