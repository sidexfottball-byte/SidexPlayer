import Foundation

struct LyricLine: Identifiable, Hashable {
    let id: Int
    let time: Double
    let text: String
}

struct Ayah: Identifiable, Hashable {
    let id: Int
    let arabic: String
    let translation: String
}

/// Song lyrics from LRCLIB and Quran translation from alquran.cloud (both free, no key).
@MainActor
final class LyricsService: ObservableObject {
    enum State: Equatable {
        case idle, loading, none
        case plain(String)
        case synced([LyricLine])
        case quran([Ayah])
    }

    @Published private(set) var state: State = .idle
    private var loadedKey: String?
    private var cache: [String: State] = [:]

    func load(for track: Track?) async {
        guard let track else { state = .idle; return }
        let key = track.sourceKey ?? track.id.uuidString
        if key == loadedKey, state != .loading { return }
        loadedKey = key
        if let cached = cache[key] { state = cached; return }
        state = .loading
        let result: State
        switch track.kind {
        case .voice:
            result = .none
        case .quran:
            result = await loadQuran(track)
        case .music:
            result = await loadLyrics(track)
        }
        cache[key] = result
        if loadedKey == key { state = result }
    }

    // MARK: Quran translation

    private struct QuranEditions: Decodable {
        let data: [Edition]
        struct Edition: Decodable { let ayahs: [A] }
        struct A: Decodable { let numberInSurah: Int; let text: String }
    }

    static func suraNumber(of track: Track) -> Int? {
        guard track.kind == .quran, let key = track.sourceKey, key.hasPrefix("quran-") else { return nil }
        return Int(key.split(separator: "-").last ?? "")
    }

    private func loadQuran(_ track: Track) async -> State {
        guard let n = LyricsService.suraNumber(of: track) else { return .none }
        for edition in ["ru.kuliev", "ru.osmanov"] {
            guard let url = URL(string: "https://api.alquran.cloud/v1/surah/\(n)/editions/quran-uthmani,\(edition)"),
                  let fetched = try? await URLSession.shared.data(from: url),
                  let res = try? JSONDecoder().decode(QuranEditions.self, from: fetched.0),
                  res.data.count >= 2 else { continue }
            let arabic = res.data[0].ayahs
            let ru = Dictionary(uniqueKeysWithValues: res.data[1].ayahs.map { ($0.numberInSurah, $0.text) })
            let ayahs = arabic.map { Ayah(id: $0.numberInSurah, arabic: $0.text, translation: ru[$0.numberInSurah] ?? "") }
            if !ayahs.isEmpty { return .quran(ayahs) }
        }
        return .none
    }

    // MARK: Song lyrics

    private struct LrcResult: Decodable {
        let plainLyrics: String?
        let syncedLyrics: String?
        let instrumental: Bool?
    }

    private func loadLyrics(_ track: Track) async -> State {
        var title = track.title
        var artist = track.artist ?? ""
        if artist.isEmpty, let r = title.range(of: " - ") {
            artist = String(title[..<r.lowerBound])
            title = String(title[r.upperBound...])
        }
        var comps = URLComponents(string: "https://lrclib.net/api/search")!
        comps.queryItems = artist.isEmpty
            ? [URLQueryItem(name: "q", value: title)]
            : [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        guard let url = comps.url else { return .none }
        var req = URLRequest(url: url)
        req.setValue("SidexPlayer/1.0", forHTTPHeaderField: "User-Agent")
        guard let fetched = try? await URLSession.shared.data(for: req),
              let list = try? JSONDecoder().decode([LrcResult].self, from: fetched.0) else { return .none }
        let best = list.first { ($0.syncedLyrics?.isEmpty == false) } ?? list.first { ($0.plainLyrics?.isEmpty == false) }
        guard let best else { return .none }
        if let synced = best.syncedLyrics, !synced.isEmpty {
            let lines = LyricsService.parse(synced)
            if !lines.isEmpty { return .synced(lines) }
        }
        if let plain = best.plainLyrics, !plain.isEmpty { return .plain(plain) }
        return .none
    }

    static func parse(_ lrc: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for raw in lrc.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { continue }
            let stamp = line[line.index(after: line.startIndex)..<close]
            let parts = stamp.split(separator: ":")
            guard parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) else { continue }
            let text = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
            out.append(LyricLine(id: out.count, time: m * 60 + s, text: text))
        }
        return out
    }
}
