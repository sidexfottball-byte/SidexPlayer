import Foundation

struct Film: Identifiable, Codable, Hashable {
    let id, title, original, genre, country, blurb, credit, sourcePage, licensePage, icon: String
    let year, minutes: Int
    let sources: [String]
    let poster: String?
    let ultraHD: String?
    var runtimeSeconds: Int? = nil
    var voices: [String]? = nil
    var mirrors: [String]? = nil
    var playbackMirrors: [URL] {
        guard sources.count == 1, let first = urls.first, first.host == "archive.org",
              first.path.hasPrefix("/download/"), first.pathExtension == "mp4" else { return [] }
        let suffix = "/items/" + first.path.dropFirst("/download/".count)
        return (mirrors ?? []).prefix(2).compactMap { value in
            guard let url = DirectSource.parse(value), url.host?.hasSuffix(".archive.org") == true,
                  url.path.hasSuffix(suffix) else { return nil }
            return url
        }
    }
    var russianTracks: [String]? = nil
    var voiceCount: Int { max(Set(voices ?? []).count, russianTracks?.count ?? 0) }
    var heights: [Int]? = nil
    var series: String? = nil
    var season: Int? = nil
    var episode: Int? = nil
    var displayTitle: String {
        guard let series, let season, let episode else { return title }
        return "\(series) · С\(season) Э\(episode) · \(title)"
    }
    var nativeHeight: Int? = nil
    func playbackURLs(prefer4K: Bool) -> [URL] {
        guard prefer4K, let raw = ultraHD, let url = URL(string:raw), url.scheme == "https", url.host != nil else { return urls }
        return [url] + urls
    }
    var urls: [URL] { sources.compactMap(URL.init(string:)).filter { $0.scheme == "https" && $0.host != nil } }
    func matches(_ text: String) -> Bool {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty || [displayTitle, original, genre, country, String(year)].joined(separator: " ").localizedCaseInsensitiveContains(q)
    }
}

enum StreamRoute {
    static func startIndex(voices: [String], preferred: String) -> Int {
        voices.firstIndex(of:preferred) ?? 0
    }

    static func preferredSource(indices: [Int], heights: [Int], target: Int) -> Int? {
        guard target > 0, indices.allSatisfy({ heights.indices.contains($0) }) else { return indices.first }
        return indices.filter { heights[$0] <= target }.max { heights[$0] < heights[$1] }
            ?? indices.min { heights[$0] < heights[$1] }
    }

    static func order(count: Int, startingAt first: Int) -> [Int] {
        guard count > 0, (0..<count).contains(first) else { return [] }
        return [first] + (0..<count).filter { $0 != first }
    }

    static func label(for url: URL, index: Int) -> String {
        if url.pathExtension.lowercased() == "m3u8" { return "Поток · авто (HLS)" }
        let name = url.lastPathComponent.lowercased()
        let host = url.host?.lowercased() ?? ""
        let suffix = host == "archive.org" ? " · Архив" : (host.hasSuffix(".archive.org") ? " · Прямой CDN" : "")
        if name.contains("2160p") { return "Исходник 4K · MP4" + suffix }
        if name.contains("1080p") || name.hasSuffix("-1080.mp4") { return "Файл 1080p · MP4" + suffix }
        if name.contains("720p") || name.hasSuffix("-720.mp4") { return "Файл 720p · MP4" + suffix }
        if name.hasSuffix("-360.mp4") { return "Файл 360p · MP4" + suffix }
        return "Файл издателя \(index + 1) · MP4" + suffix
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
    static let feed = URL(string:"https://raw.githubusercontent.com/sidexfottball-byte/SidexPlayer/astra/6-3-handoff/cinema.json")!
    static func read(_ data: Data) throws -> [Film] {
        if let first = data.first(where:{ $0 > 32 }), first == 123 {
            return try CatalogImport.shelf(from:data,at:feed,name:"SIDEX Cinema").films
        }
        let rows = try JSONDecoder().decode([Film].self, from: data)
        guard Set(rows.map(\.id)).count == rows.count,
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

enum ImportProblem: LocalizedError {
    case directLink, catalogLink, unsupportedCountry, emptyTitle, invalidCatalog, unsupportedVideo, webPage, offline, tooLarge
    var errorDescription: String? {
        switch self {
        case .directLink: return "Нужна прямая HTTPS-ссылка на файл .mp4 или плейлист .m3u8, не страница сайта."
        case .catalogLink: return "Укажи полный HTTPS-адрес файла каталога."
        case .unsupportedCountry: return "Выбери страну фильма. Российские и узбекские фильмы не добавляются."
        case .emptyTitle: return "Укажи название фильма."
        case .invalidCatalog: return "Каталог не соответствует формату SIDEX или содержит неверные записи."
        case .unsupportedVideo: return "Сервер не отдал видео MP4 или HLS."
        case .webPage: return "По этой ссылке открывается страница или веб-плеер, а не видео. Нужна прямая ссылка .mp4 или .m3u8."
        case .offline: return "Источник недоступен. Проверь адрес и соединение."
        case .tooLarge: return "Размер каталога больше допустимых 256 КБ."
        }
    }
}

enum DirectSource {
    static func parse(_ text: String) -> URL? {
        guard let url = SiteAddress.https(text),
              ["mp4","m3u8"].contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }
    static func validatePrefix(_ bytes: Data, mimeType: String?) throws {
        let header = String(decoding: bytes.prefix(1024), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        if mimeType?.lowercased().contains("html") == true || header.hasPrefix("<") { throw ImportProblem.webPage }
        if header.hasPrefix("#EXTM3U") { return }
        if bytes.count >= 12, bytes.dropFirst(4).prefix(4).elementsEqual("ftyp".utf8) { return }
        throw ImportProblem.unsupportedVideo
    }
}

struct ImportedShelf: Identifiable, Codable {
    let id: String
    let name: String
    let feed: String
    let films: [Film]
}

enum CatalogImport {
    static func userShelves(_ shelves: [ImportedShelf]) -> [ImportedShelf] {
        shelves.filter { $0.id != "sidex-examples" }
    }

    private struct Wire: Decodable {
        let version: Int
        let movies: [Entry]
    }
    private struct Entry: Decodable {
        let id, title, country: String
        let original, genre, description, credit, sourcePage, licensePage: String?
        let series: String?
        let season, episode: Int?
        let year, minutes: Int?
        let sources: [String]
        let russianVoices: [String]?
        let mirrors: [String]?
        let russianTracks: [String]?
        let heights: [Int]?
        let poster: String?
    }

    static let regions: [(code: String, name: String)] = Locale.isoRegionCodes.compactMap { code -> (String,String)? in
        country(for: code).map { (code, $0) }
    }.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }

    static func country(for code: String) -> String? {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 2, code != "RU", code != "UZ", Locale.isoRegionCodes.contains(code) else { return nil }
        return Locale(identifier:"ru_RU").localizedString(forRegionCode: code)
    }

    static func movie(title: String, country code: String, url raw: String) throws -> Film {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...140).contains(title.count) else { throw ImportProblem.emptyTitle }
        guard let country = country(for: code) else { throw ImportProblem.unsupportedCountry }
        guard let url = DirectSource.parse(raw) else { throw ImportProblem.directLink }
        return Film(id:"manual:" + url.absoluteString, title:title, original:title, genre:"Внешний источник",
                    country:country, blurb:"Прямая ссылка, добавленная на этом устройстве.",
                    credit:"Внешний источник. Используй видео, к которому у тебя есть доступ.",
                    sourcePage:"", licensePage:"", icon:"film", year:0, minutes:0,
                    sources:[url.absoluteString], poster:nil, ultraHD:nil)
    }

    static func shelf(from data: Data, at url: URL, name rawName: String) throws -> ImportedShelf {
        guard data.count <= 256 * 1024 else { throw ImportProblem.tooLarge }
        let doc = try JSONDecoder().decode(Wire.self, from: data)
        guard doc.version == 1, (1...150).contains(doc.movies.count),
              Set(doc.movies.map(\.id)).count == doc.movies.count else { throw ImportProblem.invalidCatalog }
        let films = try doc.movies.map { f -> Film in
            let title = f.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...120).contains(f.id.count), (1...140).contains(title.count),
                  let country = country(for:f.country), (1...(f.russianVoices == nil ? 6 : 36)).contains(f.sources.count) else { throw ImportProblem.invalidCatalog }
            let urls = f.sources.compactMap(DirectSource.parse).map(\.absoluteString)
            guard urls.count == f.sources.count, Set(urls).count == urls.count else { throw ImportProblem.invalidCatalog }
            if let heights = f.heights {
                guard heights.count == urls.count, heights.allSatisfy({ (1...16384).contains($0) }) else {
                    throw ImportProblem.invalidCatalog
                }
            }
            let studios = f.russianVoices?.map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
            if let studios {
                guard studios.count == urls.count, studios.allSatisfy({ (1...80).contains($0.count) }) else {
                    throw ImportProblem.invalidCatalog
                }
            }
            let series = f.series?.trimmingCharacters(in:.whitespacesAndNewlines)
            if series != nil || f.season != nil || f.episode != nil {
                guard (1...140).contains(series?.count ?? 0),
                      (1...999).contains(f.season ?? 0), (1...9999).contains(f.episode ?? 0)
                else { throw ImportProblem.invalidCatalog }
            }
            return Film(id:"feed:" + Data(url.absoluteString.utf8).base64EncodedString() + ":" + f.id,
                        title:title, original:String((f.original ?? title).prefix(140)), genre:String((f.genre ?? "Внешний источник").prefix(60)),
                        country:country, blurb:String((f.description ?? "").prefix(1200)), credit:String((f.credit ?? "Внешний источник").prefix(400)),
                        sourcePage: SiteAddress.https(f.sourcePage ?? "")?.absoluteString ?? "",
                        licensePage:SiteAddress.https(f.licensePage ?? "")?.absoluteString ?? "", icon:"film",
                        year:(1900...2100).contains(f.year ?? 0) ? (f.year ?? 0) : 0,
                        minutes:(1...600).contains(f.minutes ?? 0) ? (f.minutes ?? 0) : 0, sources:urls, poster:SiteAddress.https(f.poster ?? "")?.absoluteString, ultraHD:nil,
                        voices:studios, mirrors:f.mirrors, russianTracks:f.russianTracks, heights:f.heights, series:series, season:f.season, episode:f.episode)
        }
        let title = String(rawName.trimmingCharacters(in:.whitespacesAndNewlines).prefix(80))
        return ImportedShelf(id:url.absoluteString, name:title.isEmpty ? (url.host ?? "Каталог") : title, feed:url.absoluteString, films:films)
    }
}

extension Film {
    var imported: Bool { id.hasPrefix("feed:") || id.hasPrefix("manual:") }
    var length: Int? {
        if let runtimeSeconds, runtimeSeconds > 0 { return runtimeSeconds }
        return minutes > 0 && minutes <= 600 ? minutes * 60 : nil
    }
    var isFeature: Bool { (length ?? 0) >= 40 * 60 }
    var isShort: Bool { length != nil && !isFeature }
    var timeLabel: String? {
        if let runtimeSeconds, runtimeSeconds > 0 { return WatchMark.stamp(Double(runtimeSeconds)) }
        return minutes > 0 ? "\(minutes) мин" : nil
    }
    var metadata: String {
        let quality = heights?.max().map { "\($0)p" }
        let audio = voiceCount > 1 ? "Озвучки · \(voiceCount)" : nil
        return [year > 0 ? String(year) : nil, timeLabel, genre, quality, audio].compactMap { $0 }.joined(separator:"  ·  ")
    }
    var detailMetadata: String {
        [year > 0 ? String(year) : nil, country, timeLabel].compactMap { $0 }.joined(separator:"  ·  ")
    }
}

struct Release: Decodable, Identifiable {
    struct Name: Decodable { let main: String; let english: String? }
    struct Kind: Decodable { let value: String }
    struct Art: Decodable { let src: String?; let thumbnail: String? }
    struct Episode: Decodable {
        let ordinal: Double
        let name: String?
        let duration: Int?
        let hls_1080, hls_720, hls_480: String?
    }
    let id: Int
    let name: Name
    let type: Kind
    let year: Int?
    let poster: Art?
    let description: String?
    let episodes: [Episode]?
    let is_blocked_by_geo, is_blocked_by_copyrights: Bool?
    var available: Bool { is_blocked_by_geo != true && is_blocked_by_copyrights != true }
    var movie: Bool { type.value == "MOVIE" }
    var image: URL? {
        guard let path = poster?.src ?? poster?.thumbnail, path.hasPrefix("/storage/") else { return nil }
        return URL(string:"https://aniliberty.top" + path)
    }
    func videos(local: [Film]) -> [Film] {
        guard available else { return [] }
        return (episodes ?? []).sorted { $0.ordinal < $1.ordinal }.compactMap { ep -> Film? in
            let variants: [(Int,String?)] = [(1080,ep.hls_1080),(720,ep.hls_720),(480,ep.hls_480)]
            let streams = variants.compactMap { pair -> (Int,String)? in
                guard let raw = pair.1, let url = DirectSource.parse(raw), url.pathExtension == "m3u8" else { return nil }
                return (pair.0,url.absoluteString)
            }
            guard !streams.isEmpty, (0...100000).contains(ep.ordinal) else { return nil }
            let number = Int(ep.ordinal)
            let label = Double(number) == ep.ordinal ? String(number) : String(ep.ordinal)
            let standalone = movie && episodes?.count == 1
            var links = streams.map { $0.1 }
            var sizes = streams.map { $0.0 }
            var voices = links.map { _ in "AniLiberty" }
            var key = "live:\(id):\(label)"
            if id == 10026, Double(number) == ep.ordinal,
               let match = local.first(where:{ $0.id.hasSuffix(":rus4-3-\(number)") && $0.sourcePage == "https://archive.org/details/takopii-no-genzai-01-topaz-hdr" }),
               let heights = match.heights, heights.count == match.sources.count {
                key = match.id
                links += match.sources
                sizes += heights
                voices += match.sources.map { _ in "Русская · Архив" }
            }
            return Film(id:key,title:standalone ? name.main : "\(name.main) · \(label)",
                        original:name.english ?? name.main,genre:"Аниме",country:"",blurb:description ?? "",
                        credit:"AniLiberty",sourcePage:"",licensePage:"",icon:"play.tv",year:year ?? 0,
                        minutes:(ep.duration ?? 0)/60,sources:links,poster:image?.absoluteString,ultraHD:nil,
                        runtimeSeconds:ep.duration,voices:voices,heights:sizes,series:standalone ? nil : name.main,
                        season:standalone ? nil : 1,episode:standalone ? nil : number)
        }
    }
}

