import Foundation
import AVFoundation
import SwiftOGG

@MainActor
final class Library: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var favoriteItems: [Track] = []
    @Published private(set) var historyItems: [Track] = []
    @Published private(set) var playCounts: [String: Int] = [:]
    @Published private(set) var lastPlayed: [String: Date] = [:]
    @Published private(set) var isImporting = false
    @Published private(set) var downloading: Set<String> = []
    @Published var downloadError: String?

    private struct Store: Codable {
        var tracks: [Track]
        var playlists: [Playlist]
        var favorites: [Track]?
        var history: [Track]?
        var playCounts: [String: Int]?
        var lastPlayed: [String: Date]?
    }

    init() { load() }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: Storage.storeURL),
              let store = try? JSONDecoder().decode(Store.self, from: data) else { return }
        let fm = FileManager.default
        tracks = store.tracks.filter { fm.fileExists(atPath: $0.fileURL.path) }
        let ids = Set(tracks.map(\.id))
        playlists = store.playlists.map { p in
            var p = p
            p.trackIDs = p.trackIDs.filter { ids.contains($0) }
            return p
        }
        favoriteItems = store.favorites ?? []
        historyItems = store.history ?? []
        playCounts = store.playCounts ?? [:]
        lastPlayed = store.lastPlayed ?? [:]
    }

    private func save() { try? persist() }

    private func persist() throws {
        let store = Store(tracks: tracks, playlists: playlists, favorites: favoriteItems, history: historyItems,
                          playCounts: playCounts, lastPlayed: lastPlayed)
        try JSONEncoder().encode(store).write(to: Storage.storeURL, options: .atomic)
    }

    // MARK: - Tracks

    func track(_ id: UUID) -> Track? { tracks.first { $0.id == id } }

    func sortedTracks(sort: SortOption, ascending: Bool, filter: KindFilter, search: String) -> [Track] {
        var list = tracks
        switch filter {
        case .all: break
        case .music: list = list.filter { $0.kind == .music }
        case .voice: list = list.filter { $0.kind == .voice }
        case .quran: list = list.filter { $0.kind == .quran }
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(q) || ($0.artist ?? "").localizedCaseInsensitiveContains(q)
            }
        }
        list.sort { a, b in
            let inOrder: Bool
            switch sort {
            case .date:
                inOrder = a.dateAdded < b.dateAdded
            case .title:
                inOrder = a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .duration:
                inOrder = a.duration < b.duration
            case .kind:
                if a.kind != b.kind {
                    let order: [TrackKind] = [.music, .quran, .voice]
                    inOrder = (order.firstIndex(of: a.kind) ?? 0) < (order.firstIndex(of: b.kind) ?? 0)
                } else {
                    inOrder = a.title.localizedStandardCompare(b.title) == .orderedAscending
                }
            }
            return ascending ? inOrder : !inOrder
        }
        return list
    }

    func importFiles(_ urls: [URL]) async {
        isImporting = true
        defer { isImporting = false }
        for src in urls {
            let access = src.startAccessingSecurityScopedResource()
            let srcExt = src.pathExtension.lowercased()
            let isOgg = Library.oggExtensions.contains(srcExt)
            let ext = isOgg ? "m4a" : (srcExt.isEmpty ? "m4a" : srcExt)
            let name = UUID().uuidString + "." + ext
            let dest = Storage.mediaDir.appendingPathComponent(name)
            let ok: Bool
            if isOgg {
                // Telegram voice notes are Ogg/Opus, which iOS can't play: convert to m4a.
                ok = await Task.detached { Library.convertOgg(from: src, to: dest) }.value
            } else {
                ok = await Task.detached { Library.coordinatedCopy(from: src, to: dest) }.value
            }
            if access { src.stopAccessingSecurityScopedResource() }
            if src.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: src) }
            guard ok else {
                if isOgg { downloadError = "Не удалось открыть «\(src.lastPathComponent)»" }
                continue
            }

            let meta = await Library.metadata(for: dest)
            var artName: String?
            if let art = meta.artwork {
                let n = UUID().uuidString + ".art"
                if (try? art.write(to: Storage.mediaDir.appendingPathComponent(n))) != nil { artName = n }
            }
            let fallback = src.deletingPathExtension().lastPathComponent
            let title = (meta.title?.isEmpty == false) ? meta.title! : fallback
            tracks.append(Track(id: UUID(), title: title, artist: meta.artist, fileName: name,
                                artworkFileName: artName, kind: isOgg ? .voice : .music, dateAdded: Date(),
                                duration: meta.duration))
            save()
        }
    }

    @discardableResult
    func addRecording(url: URL, duration: Double) -> Track {
        let title = "Голосовое " + Track.dateFormatter.string(from: Date())
        let t = Track(id: UUID(), title: title, artist: nil, fileName: url.lastPathComponent,
                      artworkFileName: nil, kind: .voice, dateAdded: Date(), duration: duration)
        tracks.append(t)
        save()
        return t
    }

    /// Takes ownership of a completed temporary WAV, not of the source recording.
    /// Keep library.json and the media directory in sync even if storage is full.
    @discardableResult
    func addProcessedRecording(url: URL, duration: Double, source: Track) throws -> Track {
        guard url.standardizedFileURL != source.fileURL.standardizedFileURL,
              url.pathExtension.lowercased() == "wav", duration.isFinite, duration > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let titleBase = source.title + " · Обработка"
        var title = titleBase
        var n = 1
        let existingTitles = Set(tracks.map(\.title))
        while existingTitles.contains(title) { n += 1; title = titleBase + " \(n)" }
        let id = UUID()
        let name = id.uuidString + ".wav"
        let final = Storage.mediaDir.appendingPathComponent(name)
        try FileManager.default.moveItem(at: url, to: final)
        let copy = Track(id: id, title: title, artist: source.artist, fileName: name,
                         artworkFileName: nil, kind: .voice, dateAdded: Date(), duration: duration)
        tracks.append(copy)
        do {
            try persist()
        } catch {
            tracks.removeAll { $0.id == id }
            try? FileManager.default.removeItem(at: final)
            throw error
        }
        return copy
    }

    func rename(_ id: UUID, to newTitle: String) {
        let name = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[i].title = name
        save()
    }

    func delete(_ id: UUID) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        let t = tracks.remove(at: i)
        try? FileManager.default.removeItem(at: t.fileURL)
        if let art = t.artworkURL { try? FileManager.default.removeItem(at: art) }
        for p in playlists.indices { playlists[p].trackIDs.removeAll { $0 == id } }
        favoriteItems.removeAll { $0.id == id && $0.remoteURL == nil }
        historyItems.removeAll { $0.id == id && $0.remoteURL == nil }
        save()
    }

    // MARK: - Favourites and history

    static func key(_ t: Track) -> String { t.sourceKey ?? t.id.uuidString }

    func isFavorite(_ t: Track) -> Bool {
        let k = Library.key(t)
        return favoriteItems.contains { Library.key($0) == k || $0.id == t.id }
    }

    func toggleFavorite(_ t: Track) {
        let k = Library.key(t)
        if isFavorite(t) {
            favoriteItems.removeAll { Library.key($0) == k || $0.id == t.id }
        } else {
            favoriteItems.insert(t, at: 0)
        }
        save()
    }

    func recordPlay(_ t: Track) {
        let k = Library.key(t)
        historyItems.removeAll { Library.key($0) == k || $0.id == t.id }
        historyItems.insert(t, at: 0)
        if historyItems.count > 50 { historyItems.removeLast(historyItems.count - 50) }
        playCounts[k, default: 0] += 1
        lastPlayed[k] = Date()
        rememberForSmartLists(t)
        save()
    }

    /// Online tracks are kept so "Часто слушаю" can still play them.
    @Published private(set) var smartItems: [Track] = []

    private func rememberForSmartLists(_ t: Track) {
        guard t.remoteURL != nil else { return }
        let k = Library.key(t)
        smartItems.removeAll { Library.key($0) == k }
        smartItems.insert(t, at: 0)
        if smartItems.count > 200 { smartItems.removeLast(smartItems.count - 200) }
    }

    /// Most played tracks.
    var frequent: [Track] {
        var pool: [String: Track] = [:]
        for t in historyItems + smartItems + tracks { pool[Library.key(t)] = pool[Library.key(t)] ?? t }
        let ranked = playCounts.filter { $0.value > 0 }.sorted { $0.value > $1.value }
        return resolve(ranked.prefix(50).compactMap { pool[$0.key] })
    }

    /// Library tracks not played for the longest time (never played first).
    var forgotten: [Track] {
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 3600)
        return tracks
            .filter { $0.kind != .voice }
            .filter { (lastPlayed[Library.key($0)] ?? .distantPast) < weekAgo }
            .sorted { (lastPlayed[Library.key($0)] ?? .distantPast) < (lastPlayed[Library.key($1)] ?? .distantPast) }
            .prefix(50)
            .map { $0 }
    }

    func playCount(_ t: Track) -> Int { playCounts[Library.key(t)] ?? 0 }

    func clearHistory() {
        historyItems = []
        save()
    }

    /// Up-to-date versions of saved items; drops local files that were deleted.
    func resolve(_ items: [Track]) -> [Track] {
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        var byKey: [String: Track] = [:]
        for t in tracks { if let k = t.sourceKey { byKey[k] = t } }
        return items.compactMap { t in
            if let local = byID[t.id] { return local }
            if let k = t.sourceKey, let local = byKey[k] { return local }
            return t.remoteURL != nil ? t : nil
        }
    }

    var favorites: [Track] { resolve(favoriteItems) }
    var history: [Track] { resolve(historyItems) }

    // MARK: - Folder import

    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "alac", "m4b", "mp4", "ogg", "oga", "opus"]
    static let oggExtensions: Set<String> = ["ogg", "oga", "opus"]

    func importFolder(_ folder: URL) async {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        var files: [URL] = []
        if let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                  options: [.skipsHiddenFiles]) {
            for case let url as URL in e where Library.audioExtensions.contains(url.pathExtension.lowercased()) {
                files.append(url)
            }
        }
        files.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        await importFiles(files)
    }

    // MARK: - Downloads from online sources

    func isDownloaded(_ key: String?) -> Bool {
        guard let key else { return false }
        return tracks.contains { $0.sourceKey == key }
    }

    func download(_ t: Track) async {
        guard let key = t.sourceKey, let url = t.remoteURL,
              !downloading.contains(key), !isDownloaded(key) else { return }
        downloading.insert(key)
        defer { downloading.remove(key) }
        do {
            let (tmp, response) = try await URLSession.shared.download(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                try? FileManager.default.removeItem(at: tmp)
                downloadError = "Не удалось скачать «\(t.title)»"
                return
            }
            var ext = (response.suggestedFilename.map { ($0 as NSString).pathExtension } ?? "").lowercased()
            if ext.isEmpty || ext.count > 5 { ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension.lowercased() }
            let name = UUID().uuidString + "." + ext
            let dest = Storage.mediaDir.appendingPathComponent(name)
            try FileManager.default.moveItem(at: tmp, to: dest)

            var artName: String?
            if let a = t.remoteArtworkURL, let res = try? await URLSession.shared.data(from: a) {
                let n = UUID().uuidString + ".art"
                if (try? res.0.write(to: Storage.mediaDir.appendingPathComponent(n))) != nil { artName = n }
            }
            var duration = t.duration
            if duration <= 0 { duration = await Library.metadata(for: dest).duration }
            tracks.append(Track(id: UUID(), title: t.title, artist: t.artist, fileName: name,
                                artworkFileName: artName, kind: t.kind, dateAdded: Date(),
                                duration: duration, sourceKey: key))
            save()
        } catch {
            downloadError = "Не удалось скачать «\(t.title)». Проверь интернет."
        }
    }

    // MARK: - Playlists

    func playlist(_ id: UUID) -> Playlist? { playlists.first { $0.id == id } }

    func tracks(in playlist: Playlist) -> [Track] {
        let map = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        return playlist.trackIDs.compactMap { map[$0] }
    }

    @discardableResult
    func createPlaylist(named name: String) -> Playlist {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = Playlist(id: UUID(), name: n.isEmpty ? "Новый плейлист" : n, trackIDs: [], dateCreated: Date())
        playlists.append(p)
        save()
        return p
    }

    func renamePlaylist(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].name = n
        save()
    }

    func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        save()
    }

    func add(_ trackIDs: [UUID], to playlistID: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        for id in trackIDs where !playlists[i].trackIDs.contains(id) {
            playlists[i].trackIDs.append(id)
        }
        save()
    }

    func removeFromPlaylist(_ playlistID: UUID, at offsets: IndexSet) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[i].trackIDs.remove(atOffsets: offsets)
        save()
    }

    func movePlaylistTracks(_ playlistID: UUID, from: IndexSet, to: Int) {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[i].trackIDs.move(fromOffsets: from, toOffset: to)
        save()
    }

    // MARK: - Demo (screenshots only, never saved)

    func loadDemo() {
        let now = Date()
        func t(_ title: String, _ artist: String?, _ kind: TrackKind, _ dur: Double, _ ago: Double) -> Track {
            Track(id: UUID(), title: title, artist: artist, fileName: "demo", artworkFileName: nil,
                  kind: kind, dateAdded: now.addingTimeInterval(-ago), duration: dur)
        }
        tracks = [
            t("Ночной город", "SIDEX", .music, 214, 100),
            t("Голосовое 20 дек, 11:02", nil, .voice, 37, 300),
            Track(id: UUID(), title: "1. Ал-Фатиха", artist: "Мишари Рашид Аль-Афаси", fileName: "demo",
                  artworkFileName: nil, kind: .quran, dateAdded: now.addingTimeInterval(-1000), duration: 52,
                  sourceKey: "quran-demo-1"),
            t("Красный ромб", "SIDEX", .music, 188, 3600),
            t("Тушь и бумага", "Kuro", .music, 251, 7200),
            t("Идея для трека", nil, .voice, 64, 9000),
            t("Ветер с гор", "Aoi", .music, 199, 20000),
            t("Последний поезд", "SIDEX", .music, 232, 40000)
        ]
        favoriteItems = [tracks[0], tracks[2], tracks[3]]
        playCounts = [Library.key(tracks[0]): 24, Library.key(tracks[3]): 17, Library.key(tracks[2]): 9, Library.key(tracks[5]): 4]
        historyItems = Array(tracks.prefix(5))
        playlists = [
            Playlist(id: UUID(), name: "Для тренировки", trackIDs: tracks.filter { $0.kind == .music }.map(\.id), dateCreated: now),
            Playlist(id: UUID(), name: "Мои голосовые", trackIDs: tracks.filter { $0.kind == .voice }.map(\.id), dateCreated: now),
            Playlist(id: UUID(), name: "Вечер", trackIDs: Array(tracks.prefix(3).map(\.id)), dateCreated: now)
        ]
    }

    // MARK: - Helpers

    nonisolated static func convertOgg(from src: URL, to dest: URL) -> Bool {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ogg")
        guard coordinatedCopy(from: src, to: tmp) else { return false }
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try OGGConverter.convertOpusOGGToM4aFile(src: tmp, dest: dest)
            return FileManager.default.fileExists(atPath: dest.path)
        } catch {
            try? FileManager.default.removeItem(at: dest)
            return false
        }
    }

    /// A copy of the track with a readable file name, for sharing to Telegram and other apps.
    func shareURL(for t: Track) -> URL? {
        guard t.remoteURL == nil, FileManager.default.fileExists(atPath: t.fileURL.path) else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|")
        var base = t.title.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "SidexPlayer" }
        let ext = t.fileURL.pathExtension.isEmpty ? "m4a" : t.fileURL.pathExtension
        let url = dir.appendingPathComponent(base).appendingPathExtension(ext)
        do {
            try FileManager.default.copyItem(at: t.fileURL, to: url)
            return url
        } catch {
            return nil
        }
    }

    nonisolated static func coordinatedCopy(from src: URL, to dest: URL) -> Bool {
        var ok = false
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: src, options: [], error: &error) { readURL in
            ok = (try? FileManager.default.copyItem(at: readURL, to: dest)) != nil
        }
        if !ok { ok = (try? FileManager.default.copyItem(at: src, to: dest)) != nil }
        return ok
    }

    struct Meta {
        var title: String?
        var artist: String?
        var artwork: Data?
        var duration: Double
    }

    nonisolated static func metadata(for url: URL) async -> Meta {
        let asset = AVURLAsset(url: url)
        var meta = Meta(duration: 0)
        if let d = try? await asset.load(.duration), d.seconds.isFinite {
            meta.duration = d.seconds
        }
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                if key == .commonKeyTitle {
                    meta.title = try? await item.load(.stringValue)
                } else if key == .commonKeyArtist {
                    meta.artist = try? await item.load(.stringValue)
                } else if key == .commonKeyArtwork {
                    meta.artwork = try? await item.load(.dataValue)
                }
            }
        }
        return meta
    }
}
