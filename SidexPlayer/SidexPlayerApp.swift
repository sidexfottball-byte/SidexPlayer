import SwiftUI

@main
struct SidexPlayerApp: App {
    @StateObject private var library = Library()
    @StateObject private var player = Player()
    @StateObject private var recorder = Recorder()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(recorder)
                .tint(.purple)
                .onOpenURL { url in
                    Task { await library.importFiles([url]) }
                }
        }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("Медиатека", systemImage: "music.note.list") }
            PlaylistsView()
                .tabItem { Label("Плейлисты", systemImage: "list.bullet.rectangle") }
            RecorderView()
                .tabItem { Label("Запись", systemImage: "mic.fill") }
        }
    }
}
