import Foundation

// MARK: - Quran (mp3quran.net open API, no key)

struct SuraInfo: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let makkia: Int?

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// "Открывающая Книгу (Ал-Фатиха)" -> "Ал-Фатиха"
    var title: String {
        let n = cleanName
        if let open = n.lastIndex(of: "("), let close = n.lastIndex(of: ")"), open < close {
            let inner = n[n.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty { return inner }
        }
        return n
    }

    /// "Открывающая Книгу (Ал-Фатиха)" -> "Открывающая Книгу"
    var meaning: String? {
        let n = cleanName
        guard let open = n.lastIndex(of: "(") else { return nil }
        let head = n[..<open].trimmingCharacters(in: .whitespaces)
        return head.isEmpty ? nil : head
    }
}

struct ReciterOption: Identifiable, Hashable {
    let id: String
    let name: String
    let moshaf: String
    let server: String
    let surahs: [Int]
}

@MainActor
final class QuranService: ObservableObject {
    @Published private(set) var suwar: [SuraInfo] = []
    @Published private(set) var reciters: [ReciterOption] = []
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var selected: ReciterOption?
    @Published private(set) var loading = false
    @Published private(set) var error: String?

    private let base = "https://mp3quran.net/api/v3"
    private let savedKey = "quranReciter"

    private struct SuwarResponse: Decodable { let suwar: [SuraInfo] }
    private struct RecitersResponse: Decodable { let reciters: [ReciterDTO] }
    private struct ReciterDTO: Decodable {
        let id: Int
        let name: String
        let moshaf: [MoshafDTO]
    }
    private struct MoshafDTO: Decodable {
        let id: Int
        let name: String
        let server: String
        let surah_list: String
    }

    func load(force: Bool = false) async {
        guard force || reciters.isEmpty, !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let (s, r) = try await fetchAll(language: "ru")
            apply(suwar: s, reciters: r)
        } catch {
            do {
                let (s, r) = try await fetchAll(language: "eng")
                apply(suwar: s, reciters: r)
            } catch {
                self.error = "Не удалось загрузить Коран. Проверь интернет."
            }
        }
    }

    private func fetchAll(language: String) async throws -> ([SuraInfo], [ReciterDTO]) {
        async let s: SuwarResponse = fetch("\(base)/suwar?language=\(language)")
        async let r: RecitersResponse = fetch("\(base)/reciters?language=\(language)")
        return try await (s.suwar, r.reciters)
    }

    private func fetch<T: Decodable>(_ urlString: String) async throws -> T {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func apply(suwar s: [SuraInfo], reciters r: [ReciterDTO]) {
        suwar = s.sorted { $0.id < $1.id }
        var options: [ReciterOption] = []
        for rec in r {
            for m in rec.moshaf {
                let list = m.surah_list.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                guard !list.isEmpty else { continue }
                var server = m.server
                if !server.hasSuffix("/") { server += "/" }
                if server.hasPrefix("http://") { server = "https://" + server.dropFirst(7) }
                options.append(ReciterOption(id: "\(rec.id)-\(m.id)", name: rec.name, moshaf: m.name,
                                             server: server, surahs: list.sorted()))
            }
        }
        reciters = options.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let saved = UserDefaults.standard.string(forKey: savedKey)
        let isHafs: (ReciterOption) -> Bool = { $0.moshaf.contains("Хафс") || $0.moshaf.localizedCaseInsensitiveContains("hafs") }
        let alafasy: (ReciterOption) -> Bool = { r in
            ["Мишари", "Афаси", "Alafasy", "Afasy"].contains { r.name.localizedCaseInsensitiveContains($0) } || r.server.contains("/afs/")
        }
        let pick = reciters.first { $0.id == saved }
            ?? reciters.first { alafasy($0) && isHafs($0) && $0.surahs.count == 114 }
            ?? reciters.first { alafasy($0) }
            ?? reciters.first { isHafs($0) && $0.surahs.count == 114 }
            ?? reciters.first
        if let pick { select(pick) }
    }

    func select(_ r: ReciterOption) {
        selected = r
        UserDefaults.standard.set(r.id, forKey: savedKey)
        let names = Dictionary(uniqueKeysWithValues: suwar.map { ($0.id, $0) })
        tracks = r.surahs.map { n in
            let sura = names[n]
            return Track(id: UUID(), title: "\(n). \(sura?.title ?? "Сура \(n)")", artist: r.name, fileName: "",
                         artworkFileName: nil, kind: .quran, dateAdded: .distantPast, duration: 0,
                         remoteURL: URL(string: r.server + String(format: "%03d.mp3", n)),
                         sourceKey: "quran-\(r.id)-\(n)")
        }
    }

    func sura(for track: Track) -> SuraInfo? {
        guard let key = track.sourceKey, let n = Int(key.split(separator: "-").last ?? "") else { return nil }
        return suwar.first { $0.id == n }
    }
}

// MARK: - Music (Audius open API, no key)

@MainActor
final class AudiusService: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var query = ""

    static let appName = "SidexPlayer"
    private let base = "https://api.audius.co/v1"

    private struct Response: Decodable { let data: [DTO] }
    private struct DTO: Decodable {
        let id: String
        let title: String
        let duration: Double?
        let user: User
        let artwork: Artwork?
        let is_streamable: Bool?
        struct User: Decodable { let name: String }
        struct Artwork: Decodable {
            let small: String?
            let medium: String?
            enum CodingKeys: String, CodingKey {
                case small = "150x150"
                case medium = "480x480"
            }
        }
    }

    func loadTrending() async {
        guard tracks.isEmpty || !query.isEmpty else { return }
        query = ""
        await run("\(base)/tracks/trending?app_name=\(Self.appName)")
    }

    func search(_ text: String) async {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            query = ""
            tracks = []
            await loadTrending()
            return
        }
        query = q
        let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
        await run("\(base)/tracks/search?query=\(enc)&app_name=\(Self.appName)")
    }

    private func run(_ urlString: String) async {
        guard let url = URL(string: urlString) else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let res = try JSONDecoder().decode(Response.self, from: data)
            tracks = res.data.filter { $0.is_streamable ?? true }.prefix(60).map { d in
                let art = d.artwork?.medium ?? d.artwork?.small
                return Track(id: UUID(), title: d.title, artist: d.user.name, fileName: "", artworkFileName: nil,
                             kind: .music, dateAdded: .distantPast, duration: d.duration ?? 0,
                             remoteURL: URL(string: "\(base)/tracks/\(d.id)/stream?app_name=\(Self.appName)"),
                             remoteArtworkURL: art.flatMap(URL.init(string:)),
                             sourceKey: "audius-\(d.id)")
            }
        } catch {
            self.error = "Не удалось загрузить музыку. Проверь интернет."
        }
    }
}
