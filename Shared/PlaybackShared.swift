import Foundation
import AppIntents

enum PlaybackCommand {
    case toggle, next, previous
}

/// The app sets this so widget buttons can control the player.
@MainActor
enum PlaybackBridge {
    static var handler: (@MainActor (PlaybackCommand) -> Void)?
}

/// Now-playing info shared with the widget through the app group (if the signing keeps it).
enum SharedNowPlaying {
    static let group = "group.com.sidex.player"
    static var defaults: UserDefaults { UserDefaults(suiteName: group) ?? .standard }

    static func write(title: String?, subtitle: String?, isPlaying: Bool) {
        let d = defaults
        d.set(title, forKey: "np.title")
        d.set(subtitle, forKey: "np.subtitle")
        d.set(isPlaying, forKey: "np.playing")
    }

    static func read() -> (title: String?, subtitle: String?, isPlaying: Bool) {
        let d = defaults
        return (d.string(forKey: "np.title"), d.string(forKey: "np.subtitle"), d.bool(forKey: "np.playing"))
    }
}

@available(iOS 17.0, *)
struct TogglePlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Пауза или воспроизведение"
    init() {}
    func perform() async throws -> some IntentResult {
        await MainActor.run { PlaybackBridge.handler?(.toggle) }
        return .result()
    }
}

@available(iOS 17.0, *)
struct NextTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Следующий трек"
    init() {}
    func perform() async throws -> some IntentResult {
        await MainActor.run { PlaybackBridge.handler?(.next) }
        return .result()
    }
}

@available(iOS 17.0, *)
struct PreviousTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Предыдущий трек"
    init() {}
    func perform() async throws -> some IntentResult {
        await MainActor.run { PlaybackBridge.handler?(.previous) }
        return .result()
    }
}
