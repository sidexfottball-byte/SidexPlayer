import Foundation
import UIKit

enum TrackKind: String, Codable, CaseIterable, Identifiable {
    case music, voice, quran
    var id: String { rawValue }
    var title: String {
        switch self {
        case .music: return "Музыка"
        case .voice: return "Голосовое"
        case .quran: return "Коран"
        }
    }
    var icon: String {
        switch self {
        case .music: return "music.note"
        case .voice: return "waveform"
        case .quran: return "book.closed.fill"
        }
    }
}

struct Track: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var artist: String?
    var fileName: String
    var artworkFileName: String?
    var kind: TrackKind
    var dateAdded: Date
    var duration: Double
    /// Set for online tracks that stream instead of playing a local file.
    var remoteURL: URL? = nil
    var remoteArtworkURL: URL? = nil
    /// Identifies where an online track came from, so a download is not repeated.
    var sourceKey: String? = nil

    var fileURL: URL { Storage.mediaDir.appendingPathComponent(fileName) }
    var playbackURL: URL { remoteURL ?? fileURL }
    var artworkURL: URL? { artworkFileName.map { Storage.mediaDir.appendingPathComponent($0) } }

    var subtitle: String {
        var parts: [String] = []
        if kind == .voice {
            parts.append(Self.dateFormatter.string(from: dateAdded))
        } else if let artist, !artist.isEmpty {
            parts.append(artist)
        }
        if duration > 0 { parts.append(formatTime(duration)) }
        return parts.joined(separator: " · ")
    }

    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM, HH:mm"
        return f
    }()
}

struct Playlist: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var trackIDs: [UUID]
    var dateCreated: Date
}

enum SortOption: String, CaseIterable, Identifiable {
    case date, title, duration, kind
    var id: String { rawValue }
    var title: String {
        switch self {
        case .date: return "По дате"
        case .title: return "По названию"
        case .duration: return "По длительности"
        case .kind: return "По типу"
        }
    }
}

enum KindFilter: String, CaseIterable, Identifiable {
    case all, music, voice, quran
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Все"
        case .music: return "Музыка"
        case .voice: return "Голосовые"
        case .quran: return "Коран"
        }
    }
}

enum Storage {
    static let documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let mediaDir: URL = {
        let dir = documents.appendingPathComponent("Media", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    static let storeURL: URL = documents.appendingPathComponent("library.json")
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let s = Int(seconds.rounded())
    let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
    return String(format: "%d:%02d", m, sec)
}

final class ArtworkCache {
    static let shared = ArtworkCache()
    private let cache = NSCache<NSString, UIImage>()

    func image(for track: Track) -> UIImage? {
        guard let url = track.artworkURL else { return nil }
        let key = url.path as NSString
        if let img = cache.object(forKey: key) { return img }
        guard let img = UIImage(contentsOfFile: url.path) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }
}
