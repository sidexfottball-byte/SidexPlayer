import Foundation

struct Film: Identifiable, Codable, Hashable {
    let id, title, original, genre, country, blurb, credit, sourcePage, licensePage, icon: String
    let year, minutes: Int
    let sources: [String]
    let poster: String?
    let ultraHD: String?
    func playbackURLs(prefer4K: Bool) -> [URL] {
        guard prefer4K, let raw = ultraHD, let url = URL(string:raw), url.scheme == "https", url.host != nil else { return urls }
        return [url] + urls
    }
    var urls: [URL] { sources.compactMap(URL.init(string:)).filter { $0.scheme == "https" && $0.host != nil } }
    func matches(_ text: String) -> Bool {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty || [title, original, genre, country, String(year)].joined(separator: " ").localizedCaseInsensitiveContains(q)
    }
}

enum StreamRoute {
    static func order(count: Int, startingAt first: Int) -> [Int] {
        guard count > 0, (0..<count).contains(first) else { return [] }
        return [first] + (0..<count).filter { $0 != first }
    }

    static func label(for url: URL, index: Int) -> String {
        if url.pathExtension.lowercased() == "m3u8" { return "Поток · авто (HLS)" }
        let name = url.lastPathComponent.lowercased()
        if name.contains("2160p") { return "Исходник 4K · MP4" }
        if name.contains("1080p") || name.hasSuffix("-1080.mp4") { return "Файл 1080p · MP4" }
        if name.contains("720p") || name.hasSuffix("-720.mp4") { return "Файл 720p · MP4" }
        if name.hasSuffix("-360.mp4") { return "Файл 360p · MP4" }
        return "Файл издателя \(index + 1) · MP4"
    }

    static func resumeTime(_ saved: Double, duration: Double) -> Double {
        guard saved.isFinite, saved > 0 else { return 0 }
        return duration.isFinite && duration > 0 ? min(saved, max(0, duration - 0.25)) : saved
    }
}

struct WatchMark: Codable, Equatable {
    let time: Double
    let total: Double
    let updated: Date
    var fraction: Double { total > 0 ? min(max(time / total, 0), 1) : 0 }
    static func at(_ seconds: Double, duration: Double, now: Date = Date()) -> WatchMark? {
        guard seconds.isFinite, duration.isFinite, duration > 0, seconds >= 5, seconds < duration - 5 else { return nil }
        return WatchMark(time: seconds, total: duration, updated: now)
    }
    static func stamp(_ value: Double) -> String {
        guard value.isFinite && value >= 0 && value <= 864000 else { return "0:00" }
        let s = Int(value)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s/3600, s/60%60, s%60) : String(format: "%d:%02d", s/60, s%60)
    }
}

enum Catalog {
    static func read(_ data: Data) throws -> [Film] {
        let rows = try JSONDecoder().decode([Film].self, from: data)
        guard !rows.isEmpty, Set(rows.map(\.id)).count == rows.count,
              rows.allSatisfy({ !$0.id.isEmpty && !$0.urls.isEmpty && $0.urls.count == $0.sources.count && !$0.country.isEmpty }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return rows
    }
}

enum SiteAddress {
    static func https(_ text: String) -> URL? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, input.utf8.count <= 2048,
              input.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              !input.contains("\\"),
              var parts = URLComponents(string: input), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, let host = parts.host,
              !host.isEmpty else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }), !host.contains(":"),
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        parts.scheme = "https"
        return parts.url
    }
}
