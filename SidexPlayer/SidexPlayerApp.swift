import SwiftUI

@main
struct SidexPlayerApp: App {
    @StateObject private var library = Library()
    @StateObject private var player = Player()
    @StateObject private var recorder = Recorder()
    @StateObject private var quran = QuranService()
    @StateObject private var audius = AudiusService()
    @StateObject private var equalizer = Equalizer()
    @StateObject private var prayer = PrayerService()
    @AppStorage("appTheme") private var appTheme = "system"

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(recorder)
                .environmentObject(quran)
                .environmentObject(audius)
                .environmentObject(equalizer)
                .environmentObject(prayer)
                .tint(Theme.red)
                .preferredColorScheme(appTheme.colorScheme)
                .onOpenURL { url in
                    Task { await library.importFiles([url]) }
                }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var prayer: PrayerService
    // The legacy recorder screenshot (-tab 4) now opens the inline Library panel.
    @State private var tab: Int = {
        let value = UserDefaults.standard.integer(forKey: "tab")
        return (0...3).contains(value) ? value : 0
    }()
    @State private var demoNowPlaying = false

    var body: some View {
        TabView(selection: $tab) {
            LibraryView()
                .tabItem { Label("Медиатека", systemImage: "music.note.list") }
                .tag(0)
            PlaylistsView()
                .tabItem { Label("Плейлисты", systemImage: "list.bullet.rectangle") }
                .tag(1)
            QuranView()
                .tabItem { Label("Коран", systemImage: "book.closed.fill") }
                .tag(2)
            OnlineMusicView()
                .tabItem { Label("Онлайн", systemImage: "globe") }
                .tag(3)
        }
        .fullScreenCover(isPresented: $demoNowPlaying) { NowPlayingView() }
        .onAppear {
            // Screenshot mode for CI: -demo YES [-tab N] [-nowplaying YES]
            let d = UserDefaults.standard
            guard d.bool(forKey: "demo") else {
                player.onTrackStarted = { [weak library] t in library?.recordPlay(t) }
                return
            }
            library.loadDemo()
            if prayer.city == nil, let c = PrayerCatalog.countries.first?.cities.first { prayer.choose(c) }
            player.loadDemo(library.tracks, start: d.integer(forKey: "demoTrack"))
            if d.bool(forKey: "nowplaying") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { demoNowPlaying = true }
            }
        }
    }
}
