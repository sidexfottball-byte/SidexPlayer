import SwiftUI

@main
struct SidexPlayerApp: App {
    @StateObject private var library = Library()
    var body: some Scene {
        WindowGroup { CatalogView().environmentObject(library).preferredColorScheme(.dark).tint(.mint) }
    }
}

@MainActor final class Library: ObservableObject {
    @Published private(set) var films: [Film] = []
    @Published private(set) var loadError = false
    @Published private(set) var progress: [String: WatchMark]
    private let store = UserDefaults.standard
    private let key = "SidexPlayer.progress.v1"
    init() {
        progress = (UserDefaults.standard.data(forKey: "SidexPlayer.progress.v1").flatMap { try? JSONDecoder().decode([String:WatchMark].self, from:$0) }) ?? [:]
        do {
            guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
            films = try Catalog.read(Data(contentsOf: url))
        } catch { loadError = true }
    }
    func save(_ film: Film, time: Double, total: Double) {
        guard total.isFinite, total > 0, time.isFinite, time >= 5 else { return }
        if let m = WatchMark.at(time, duration: total) { progress[film.id] = m } else { progress.removeValue(forKey: film.id) }
        persist()
    }
    func clear(_ film: Film) { progress.removeValue(forKey: film.id); persist() }
    private func persist() { if let data = try? JSONEncoder().encode(progress) { store.set(data, forKey: key) } }
}
