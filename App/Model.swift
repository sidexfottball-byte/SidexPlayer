import Foundation

struct Film: Identifiable, Codable, Hashable {
    let id, title, original, genre, country, blurb, credit, sourcePage, licensePage, icon: String
    let year, minutes: Int
    let sources: [String]
    let poster: String?
    let ultraHD: String?
    var runtimeSeconds: Int? = nil
    var voices: [String]? = nil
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
    static func read(_ data: Data) throws -> [Film] {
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
                  let country = country(for:f.country), (1...6).contains(f.sources.count) else { throw ImportProblem.invalidCatalog }
            let urls = f.sources.compactMap(DirectSource.parse).map(\.absoluteString)
            guard urls.count == f.sources.count, Set(urls).count == urls.count else { throw ImportProblem.invalidCatalog }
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
                        minutes:(1...600).contains(f.minutes ?? 0) ? (f.minutes ?? 0) : 0, sources:urls, poster:nil, ultraHD:nil,
                        series:series, season:f.season, episode:f.episode)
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
        [year > 0 ? String(year) : nil, timeLabel, genre].compactMap { $0 }.joined(separator:"  ·  ")
    }
    var detailMetadata: String {
        [year > 0 ? String(year) : nil, country, timeLabel].compactMap { $0 }.joined(separator:"  ·  ")
    }
}

enum ARDFilms {
    static let endpoint = "https://mediathekviewweb.de/api/query"
    static let key = "ard-feature-v1"
    struct Response: Decodable {
        struct Page: Decodable { let results: [Row] }
        let result: Page
    }
    struct Row: Decodable {
        let channel, title, description, url_website: String
        let duration: Int
        let url_video, url_video_low, url_video_hd: String?
    }
    struct Variant {
        let title, voice, country: String
        let year: Int
        let row: Row
        let links: [String]
    }

    static func parse(_ data: Data) throws -> [Film] {
        let rows = try JSONDecoder().decode(Response.self,from:data).result.results
        var groups = [String:[Variant]]()
        var ids = [String]()
        let now = Calendar.current.component(.year,from:Date())
        let pattern = try NSRegularExpression(pattern:#"^Spielfilm\s+([\p{L} /,.-]{2,80}?)\s+(20[12]\d)\b"#)
        for row in rows where row.channel == "ARD" && (4200...18000).contains(row.duration) {
            let desc = row.description as NSString
            guard let m = pattern.firstMatch(in:row.description,range:NSRange(location:0,length:desc.length)),
                  let year = Int(desc.substring(with:m.range(at:2))), year <= now else { continue }
            let country = desc.substring(with:m.range(at:1))
            guard country.range(of:"Russland|Russisch|Usbek|Uzbek|Sowjet|UdSSR",options:[.regularExpression,.caseInsensitive]) == nil else { continue }
            var name = row.title
            if name.hasSuffix("(Gebärdensprache)") { continue }
            var voice = "Немецкая"
            for (suffix,label) in [(" (Originalversion)","Оригинал"),(" (Audiodeskription)","Тифлокомментарий"),(" (AD)","Тифлокомментарий")] where name.hasSuffix(suffix) {
                name.removeLast(suffix.count)
                voice = label
                break
            }
            name = name.trimmingCharacters(in:.whitespacesAndNewlines)
            let links = [row.url_video,row.url_video_hd,row.url_video_low].compactMap { raw -> String? in
                guard let raw, let u = DirectSource.parse(raw), u.host == "ctv-videos.daserste.de",
                      u.port == nil, u.pathExtension.lowercased() == "mp4" else { return nil }
                return u.absoluteString
            }
            guard !links.isEmpty, !name.isEmpty else { continue }
            let id = "feed:ard:\(year):\(name)"
            if groups[id] == nil { ids.append(id) }
            groups[id,default:[]].append(Variant(title:name,voice:voice,country:country,year:year,row:row,links:links))
        }
        return ids.compactMap { id -> Film? in
            guard let group = groups[id], let main = group.first(where:{ $0.voice == "Немецкая" }) else { return nil }
            var sources = [String](), voices = [String]()
            for part in [main] + group where abs(part.row.duration - main.row.duration) <= 2 && !voices.contains(part.voice) {
                for link in part.links where !sources.contains(link) {
                    sources.append(link)
                    voices.append(part.voice)
                }
            }
            let row = main.row
            return Film(id:id,title:main.title,original:main.title,genre:"Кино ARD",country:main.country,
                        blurb:String(row.description.prefix(1200)),credit:"ARD · MediathekView",
                        sourcePage:SiteAddress.https(row.url_website)?.absoluteString ?? "",licensePage:"",icon:"film",
                        year:main.year,minutes:row.duration/60,sources:sources,poster:nil,ultraHD:nil,
                        runtimeSeconds:row.duration,voices:voices)
        }
    }
}
