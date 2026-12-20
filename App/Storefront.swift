import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum FilmService: String, Codable, Hashable {
    case apple = "Apple TV"
    case disney = "Disney+"
    case plex = "Plex"
    case zona = "Zona"

    var terms: String {
        switch self {
        case .apple: return "Прокат или покупка, если доступны"
        case .disney: return "Может потребоваться подписка"
        case .plex: return "Бесплатно с рекламой, где доступно"
        case .zona: return "Откроется страница фильма на сайте"
        }
    }

    func page(_ address: String) -> URL? {
        guard let url = SiteAddress.https(address), let host = url.host?.lowercased() else { return nil }
        let path = url.pathComponents
        let last = url.lastPathComponent
        switch self {
        case .apple:
            guard ["tv.apple.com","itunes.apple.com"].contains(host), path.contains("movie"),
                  last.hasPrefix("umc.cmc.") || (last.hasPrefix("id") && Int(last.dropFirst(2)) != nil) else { return nil }
        case .disney:
            guard host == "www.disneyplus.com", path.contains("browse"), last.hasPrefix("entity-"), last.count > 25 else { return nil }
        case .plex:
            guard host == "watch.plex.tv", path.count == 3, path[1] == "movie", !last.isEmpty else { return nil }
        case .zona:
            guard host == "w140.zona.plus", path.count == 3, path[1] == "movies", !last.isEmpty else { return nil }
        }
        return url
    }
}

struct ViewingProvider: Codable, Hashable {
    let service: FilmService
    let address: String
    var page: URL? { service.page(address) }
}

struct WebFilm: Identifiable, Codable, Hashable {
    let id, title, original, category, genre, summary: String
    let year: Int?
    let providers: [ViewingProvider]
    var page: ViewingProvider? { providers.first { $0.page != nil } }
    var metadata: String {
        ([year.map { String($0) }, genre.isEmpty ? nil : genre, page?.service.rawValue] as [String?]).compactMap { $0 }.joined(separator:" · ")
    }
    static func normal(_ s: String) -> String {
        s.folding(options:[.diacriticInsensitive,.caseInsensitive], locale:Locale(identifier:"ru-RU"))
            .replacingOccurrences(of:"ё",with:"е").trimmingCharacters(in:.whitespacesAndNewlines)
    }
    func matches(_ text: String) -> Bool {
        let terms = Self.normal(text).split(whereSeparator:{ $0.isWhitespace })
        let haystack = Self.normal([title,original,year.map{String($0)} ?? ""].joined(separator:" "))
        return terms.allSatisfy{ haystack.contains($0) }
    }
}

enum WatchCatalog {
    private struct StoreReply: Decodable { let results: [StoreEntry] }
    private struct StoreEntry: Decodable {
        let trackId: Int?
        let kind, trackName, trackViewUrl, releaseDate, primaryGenreName, longDescription, shortDescription: String?
    }
    static func editorial(_ data: Data) throws -> [WebFilm] {
        let result = try JSONDecoder().decode([WebFilm].self, from:data)
        guard Set(result.map(\.id)).count == result.count, result.allSatisfy({ $0.page != nil && $0.providers.allSatisfy { $0.page != nil } }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return result
    }
    static func query(_ raw: String) -> String {
        let q = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        switch WebFilm.normal(q) {
        case "аватар", "аватар 2009", "аватар (2009)", "avatar (2009)": return "Avatar"
        default: return q
        }
    }
    static func appleResults(_ data: Data) throws -> [WebFilm] {
        let response = try JSONDecoder().decode(StoreReply.self,from:data)
        var used = Set<Int>()
        return response.results.compactMap { movie in
            guard movie.kind == "feature-movie", let id = movie.trackId, let title = movie.trackName,
                  let link = movie.trackViewUrl, FilmService.apple.page(link) != nil,
                  used.insert(id).inserted else { return nil }
            let year = movie.releaseDate.flatMap { Int($0.prefix(4)) }
            return WebFilm(id:"apple-\(id)",title:title,original:title,category:"apple",genre:movie.primaryGenreName ?? "",
                           summary:String((movie.longDescription ?? movie.shortDescription ?? "").prefix(1100)),year:year,
                           providers:[ViewingProvider(service:.apple,address:link)])
        }
    }
    static func combine(_ first: [WebFilm], _ apple: [WebFilm]) -> [WebFilm] {
        let keys = Set(first.compactMap { key($0) })
        let originalAvatar = first.contains { $0.id == "avatar-2009" }
        return first.map { enrich($0, with:apple) } + apple.filter { film in
            if originalAvatar && WebFilm.normal(film.title) == "avatar" && film.year == 2009 { return false }
            return key(film).map { !keys.contains($0) } ?? true
        }
    }
    static func enrich(_ film: WebFilm, with catalog: [WebFilm]) -> WebFilm {
        guard let id = key(film), let exact = catalog.first(where:{ key($0) == id }) else { return film }
        var providers = film.providers
        for provider in exact.providers where provider.page != nil {
            if !providers.contains(where:{ $0.service == provider.service }) { providers.append(provider) }
        }
        guard providers.count != film.providers.count else { return film }
        return WebFilm(id:film.id,title:film.title,original:film.original,category:film.category,genre:film.genre,
                       summary:film.summary,year:film.year,providers:providers)
    }
    private static func key(_ film: WebFilm) -> String? {
        guard let year = film.year else { return nil }
        return WebFilm.normal(film.original) + ":" + String(year)
    }
    static func searchURL(_ raw: String) -> URL? {
        let term = query(raw)
        guard term.count >= 2 else { return nil }
        var c = URLComponents(string:"https://itunes.apple.com/search")
        c?.queryItems = [URLQueryItem(name:"term",value:String(term.prefix(100))), URLQueryItem(name:"country",value:"NL"),
                         URLQueryItem(name:"media",value:"movie"), URLQueryItem(name:"entity",value:"movie"),
                         URLQueryItem(name:"attribute",value:"movieTerm"), URLQueryItem(name:"limit",value:"30")]
        return c?.url
    }
    static func search(_ raw: String) async throws -> [WebFilm] {
        guard let url = searchURL(raw) else { return [] }
        let (data,response) = try await URLSession.shared.data(for: URLRequest(url:url,timeoutInterval:10))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.url?.host == "itunes.apple.com" else { throw URLError(.badServerResponse) }
        return try appleResults(data)
    }
}

extension WatchCatalog {
    private struct Chart: Decodable {
        let feed: Feed
        struct Feed: Decodable { let entry: [Entry] }
        struct Entry: Decodable {
            let name, id, date: Label
            enum CodingKeys: String, CodingKey { case name = "im:name", id, date = "im:releaseDate" }
        }
        struct Label: Decodable { let label: String }
    }

    static let chartURL = URL(string:"https://itunes.apple.com/nl/rss/topmovies/limit=50/json")!

    static func appleChart(_ data: Data) throws -> [WebFilm] {
        let decoded = try JSONDecoder().decode(Chart.self,from:data)
        var used = Set<String>()
        return decoded.feed.entry.compactMap { record in
            let link = record.id.label
            guard let page = FilmService.apple.page(link), used.insert(page.lastPathComponent).inserted else { return nil }
            let title = record.name.label
            return WebFilm(id:"chart-" + page.lastPathComponent,title:title,original:title,category:"apple",genre:"",summary:"",
                           year:Int(record.date.label.prefix(4)),providers:[ViewingProvider(service:.apple,address:link)])
        }
    }

    static func top() async throws -> [WebFilm] {
        let (data,response) = try await URLSession.shared.data(for: URLRequest(url:chartURL,timeoutInterval:10))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.url?.host == "itunes.apple.com" else { throw URLError(.badServerResponse) }
        return try appleChart(data)
    }
}
