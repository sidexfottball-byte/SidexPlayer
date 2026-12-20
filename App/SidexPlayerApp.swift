import SwiftUI

@main
struct SidexPlayerApp: App {
    @UIApplicationDelegateAdaptor(CinemaOrientation.self) private var orientation
    @StateObject private var library = Library()
    var body: some Scene {
        WindowGroup {
            PlayerHome().environmentObject(library).preferredColorScheme(.dark)
        }
    }
}

@MainActor final class Library: ObservableObject {
    @Published private var bundled: [Film] = []
    @Published private(set) var shelves: [ImportedShelf]
    @Published private(set) var manualFilms: [Film]
    @Published private(set) var loadError = false
    @Published private(set) var progress: [String: WatchMark]
    var films: [Film] {
        var ids = Set<String>()
        let cached = shelves.first { $0.id == Self.feed.absoluteString }?.films ?? []
        let previousVersion = cached.contains { $0.original == "Emesis Blue" && $0.heights?.contains(2160) == true }
        let personal = shelves.filter { $0.id != Self.feed.absoluteString }.flatMap(\.films)
        let withMirrors = bundled.filter { $0.mirrors != nil }
        let updated = cached.map { film -> Film in
            guard film.mirrors == nil, let local = withMirrors.first(where: { $0.id == film.id && $0.sources == film.sources }) else { return film }
            var copy = film
            copy.mirrors = local.mirrors
            return copy
        }
        let cinema = previousVersion ? bundled + cached : updated + bundled
        return (cinema + manualFilms + personal).filter { ids.insert($0.id).inserted }
    }
    private static let feed = Catalog.feed
    @Published private(set) var fetching = false
    @Published private(set) var catalogFailed = false
    func loadCinema() async {
        guard !fetching else { return }
        fetching = true
        defer { fetching = false }
        do {
            let shelf = try await ExternalNetwork.loadCatalog(Self.feed,name:"SIDEX Cinema")
            try Task.checkCancellation()
            refresh(shelf)
            catalogFailed = false
        } catch {
            if !Task.isCancelled { catalogFailed = true }
        }
    }

    private let store = UserDefaults.standard
    private let key = "SidexPlayer.progress.v1"
    private static let shelvesKey = "SidexPlayer.shelves.v1"
    private static let manualKey = "SidexPlayer.manual.v1"
    init() {
        let store = UserDefaults.standard
        progress = store.data(forKey: "SidexPlayer.progress.v1").flatMap { try? JSONDecoder().decode([String:WatchMark].self, from:$0) } ?? [:]
        let savedShelves = store.data(forKey: Self.shelvesKey).flatMap { try? JSONDecoder().decode([ImportedShelf].self, from:$0) } ?? []
        let importedByUser = CatalogImport.userShelves(savedShelves)
        shelves = importedByUser
        manualFilms = store.data(forKey: Self.manualKey).flatMap { try? JSONDecoder().decode([Film].self, from:$0) } ?? []
        if savedShelves.count != importedByUser.count, let updated = try? JSONEncoder().encode(importedByUser) {
            store.set(updated,forKey:Self.shelvesKey)
        }
        do {
            guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
            bundled = try Catalog.read(Data(contentsOf: url))
        } catch { loadError = true }
    }
    func save(_ film: Film, time: Double, total: Double) {
        guard total.isFinite, total > 0, time.isFinite, time >= 5 else { return }
        if let m = WatchMark.at(time, duration: total) { progress[film.id] = m } else { progress.removeValue(forKey: film.id) }
        persist(progress, key:key)
    }
    func clear(_ film: Film) { progress.removeValue(forKey: film.id); persist(progress, key:key) }
    func update(_ film: Film) {
        manualFilms.removeAll { $0.id == film.id }; manualFilms.insert(film, at:0)
        persist(manualFilms, key:Self.manualKey)
    }
    func refresh(_ shelf: ImportedShelf) {
        if let i = shelves.firstIndex(where:{ $0.id == shelf.id }) { shelves[i] = shelf }
        else { shelves.append(shelf) }
        persist(shelves, key:Self.shelvesKey)
    }
    func removeManual(at indexes: IndexSet) {
        manualFilms.remove(atOffsets:indexes); persist(manualFilms, key:Self.manualKey)
    }
    func removeShelves(at indexes: IndexSet) {
        shelves.remove(atOffsets:indexes); persist(shelves, key:Self.shelvesKey)
    }
    private func persist<Value: Encodable>(_ value: Value, key: String) {
        if let data = try? JSONEncoder().encode(value) { store.set(data, forKey:key) }
    }
}
