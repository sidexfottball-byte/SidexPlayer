import SwiftUI

enum Online {
    struct Page: Decodable {
        struct Meta: Decodable {
            struct Pagination: Decodable { let total_pages: Int }
            let pagination: Pagination
        }
        let data: [Release]
        let meta: Meta
    }
    static func fetch<T: Decodable>(_ path: String, _ items: [URLQueryItem] = []) async throws -> T {
        var parts = URLComponents()
        parts.scheme = "https"; parts.host = "api.anilibria.app"; parts.path = "/api/v1/" + path
        if !items.isEmpty { parts.queryItems = items }
        guard let url = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:14)
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let (data,raw) = try await URLSession.shared.data(for:request)
        try Task.checkCancellation()
        guard let response = raw as? HTTPURLResponse, response.url?.scheme == "https",
              data.count <= 12_000_000 else { throw ImportProblem.invalidCatalog }
        guard response.statusCode == 200 else { throw MediaHTTPFailure(status:response.statusCode) }
        return try JSONDecoder().decode(T.self,from:data)
    }
    static func detail(_ id: Int) async throws -> Release {
        let result: Release = try await fetch("anime/releases/\(id)")
        guard result.id == id, result.available else { throw MediaHTTPFailure(status:403) }
        return result
    }
    static func list(_ query: String, category: Int, page: Int) async throws -> ([Release],Int) {
        if !query.isEmpty {
            let results: [Release] = try await fetch("app/search/releases",[.init(name:"query",value:query)])
            return (results.filter(\.available),1)
        }
        if category == 0 {
            let results: [Release] = try await fetch("anime/releases/latest",[.init(name:"limit",value:"16")])
            return (results.filter(\.available),1)
        }
        let result: Page = try await fetch("anime/catalog/releases",[
            .init(name:"f[types][]",value:category == 1 ? "MOVIE" : "TV"),
            .init(name:"limit",value:"18"),.init(name:"page",value:String(page))])
        return (result.data.filter(\.available),result.meta.pagination.total_pages)
    }
}

private extension View {
    func swipeToHome(_ tab: Binding<Int>) -> some View {
        simultaneousGesture(DragGesture(minimumDistance:16,coordinateSpace:.local).onEnded { drag in
            let dx = drag.translation.width
            guard drag.startLocation.x <= 22, dx > 32,
                  dx > 1.5 * abs(drag.translation.height),
                  dx >= 74 || drag.predictedEndTranslation.width > 165 else { return }
            withAnimation(.easeOut(duration:0.2)) { tab.wrappedValue = 0 }
        })
    }
}

struct CinemaRoot: View {
#if DEBUG && targetEnvironment(simulator)
    @State private var tab = Int(ProcessInfo.processInfo.environment["SIDEX_PREVIEW_TAB"] ?? "") ?? 0
#else
    @State private var tab = 0
#endif
    var body: some View {
        TabView(selection:$tab) {
            CatalogView().tabItem { Label("Главная",systemImage:"house.fill") }.tag(0)
            Discovery(search:false,tab:$tab).tabItem { Label("Подборки",systemImage:"square.grid.2x2.fill") }.tag(1)
            Profile(tab:$tab).tabItem { Label("Профиль",systemImage:"person.crop.circle.fill") }.tag(2)
            Discovery(search:true,tab:$tab).tabItem { Label("Поиск",systemImage:"magnifyingglass") }.tag(3)
        }.tint(.red)
    }
}

private struct Profile: View {
    @Binding var tab: Int
    @EnvironmentObject private var library: Library
    @AppStorage("SidexPlayer.preferredHeight") private var quality = 0
    @AppStorage("SidexPlayer.preferredRussianStudio") private var voice = ""
    var body: some View {
        NavigationStack {
            List {
                Section("Просмотр") {
                    Picker("Качество",selection:$quality) {
                        Text("По источнику").tag(0)
                        ForEach(Array(Set([480,720,1080,2160,quality])).filter { $0 > 0 }.sorted(),id:\.self) { h in
                            Text("\(h)p").tag(h)
                        }
                    }
                    LabeledContent("Озвучка",value:voice.isEmpty ? "Русская" : voice)
                    if !voice.isEmpty { Button("Сбросить выбор озвучки") { voice = "" } }
                    NavigationLink { ImportsView() } label: { Label("Мои источники",systemImage:"link") }
                }
                Section("Информация") {
                    Label("SIDEX Cinema",systemImage:"play.circle.fill").font(.title2.bold())
                    Label("Internet Archive · Фильмы и сериалы",systemImage:"film")
                    Label("AniLiberty · Аниме",systemImage:"tv")
                    Text("В приложении хранятся карточки и история просмотра. Видео загружается с внешних серверов. Качество и озвучки зависят от источника. Запросы во вкладке поиска передаются AniLiberty.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    let info = Bundle.main.infoDictionary
                    Text("v\(info?["CFBundleShortVersionString"] as? String ?? "") · сборка \(info?["CFBundleVersion"] as? String ?? "") · iOS \(UIDevice.current.systemVersion)")
                        .font(.footnote).foregroundStyle(.secondary)
                }.listRowBackground(Color.clear)
            }.swipeToHome($tab).navigationTitle("Профиль")
        }
    }
}

private struct Discovery: View {
    let search: Bool
    @Binding var tab: Int
    @EnvironmentObject private var library: Library
#if DEBUG && targetEnvironment(simulator)
    @State private var text = ProcessInfo.processInfo.environment["SIDEX_PREVIEW_QUERY"] ?? ""
#else
    @State private var text = ""
#endif
    @State private var category = 0
    @State private var page = 1
    @State private var pages = 1
    @State private var busy = false
    @State private var error = ""
    @State private var items: [Release] = []
    @State private var revision = 0
    @State private var active: Film?
    @State private var pending: Int?
    @State private var playJob: Task<Void,Never>?
    private var query: String { text.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var key: String { "\(category):\(page):\(revision):\(query)" }
    private var local: [Film] {
        let films = library.films
        if search { return query.isEmpty ? [] : films.filter { $0.matches(query) } }
        return films.filter { $0.voiceCount > 1 || ($0.series == nil && $0.heights?.contains(1080) == true) }
    }
    private func load() async {
        let token = key
        items = []; error = ""; busy = false
        if search && query.count < 2 { return }
        busy = true
        defer { if token == key { busy = false } }
        do {
            if search { try await Task.sleep(nanoseconds:450_000_000) }
            let (results,total) = try await Online.list(query,category:category,page:page)
            guard !Task.isCancelled, token == key else { return }
            items = results; pages = total
        } catch {
            if !Task.isCancelled && token == key { self.error = "AniLiberty не отвечает. Проверь подключение или повтори запрос." }
        }
    }
    private func play(_ release: Release) {
        playJob?.cancel()
        pending = release.id
        playJob = Task {
            defer { if !Task.isCancelled { pending = nil } }
            do {
                let info = try await Online.detail(release.id)
                let films = info.videos(local:library.films)
                try Task.checkCancellation()
                let saved = films.compactMap { f in library.progress[f.id].map { (f,$0.updated) } }
                guard let film = saved.max(by:{ $0.1 < $1.1 })?.0 ?? films.first else { throw ImportProblem.offline }
                active = film
            } catch {
                if !Task.isCancelled { self.error = "Сейчас нет доступного потока для «\(release.name.main)»." }
            }
        }
    }
    private func poster(_ item: Release) -> some View {
        VStack(alignment:.leading,spacing:7) {
            NavigationLink { ReleaseDetail(release:item) } label: {
                VStack(alignment:.leading,spacing:6) {
                    Color(white:0.11).aspectRatio(0.71,contentMode:.fit)
                        .overlay {
                            AsyncImage(url:item.image,transaction:Transaction(animation:.easeOut(duration:0.22))) { phase in
                                if let cover = phase.image { cover.resizable().scaledToFill() }
                                else { Image(systemName:"film.stack").font(.title).foregroundStyle(.secondary) }
                            }
                        }.clipShape(RoundedRectangle(cornerRadius:15))
                    Text(item.name.main).font(.subheadline.bold()).lineLimit(2,reservesSpace:true).multilineTextAlignment(.leading)
                    Text((item.movie ? "Фильм" : "Аниме") + (item.year.map { " · \($0)" } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.buttonStyle(.plain)
            Button { play(item) } label: {
                Label(pending == item.id ? "Загрузка…" : "Смотреть",systemImage:"play.fill")
                    .font(.subheadline.bold()).frame(maxWidth:.infinity)
            }.buttonStyle(.bordered).disabled(pending == item.id)
        }
    }
    private var bodyList: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:16) {
                    let matches = local
                    if !matches.isEmpty {
                        Text(search ? "В медиатеке" : "Full HD или несколько озвучек").font(.headline)
                        ForEach(matches) { film in
                            Button { playJob?.cancel(); pending = nil; active = film } label: {
                                HStack {
                                    VStack(alignment:.leading) {
                                        Text(film.displayTitle).font(.subheadline.bold()).foregroundStyle(.white)
                                        Text(film.metadata).font(.caption).foregroundStyle(Color.white.opacity(0.72))
                                    }.multilineTextAlignment(.leading)
                                    Spacer()
                                    Image(systemName:"play.circle.fill").font(.title2)
                                }.padding(12).background(Color(white:0.085),in:RoundedRectangle(cornerRadius:14))
                            }
                        }
                    }
                    Text("AniLiberty").font(.title2.bold()).id("provider")
                    if !search {
                        Picker("Раздел",selection:$category) {
                            Text("Новинки").tag(0); Text("Фильмы").tag(1); Text("Сериалы").tag(2)
                        }.pickerStyle(.segmented).onChange(of:category) { _ in page = 1 }
                    }
                    if busy { ProgressView("Получаем каталог…") }
                    else if !error.isEmpty {
                        Text(error).font(.subheadline)
                        Button("Обновить список") { revision += 1 }
                    } else if search && query.count < 2 {
                        Text("Введи от двух символов. Поиск по медиатеке и каталогу аниме AniLiberty.").foregroundStyle(.secondary)
                    } else if items.isEmpty { Text("Нет доступных релизов.").foregroundStyle(.secondary) }
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:145),spacing:14)],alignment:.leading,spacing:22) {
                        ForEach(items) { item in poster(item) }
                    }
                    if !busy && !search && category != 0 && pages > 1 {
                        HStack {
                            Button("Назад") { page -= 1; reader.scrollTo("provider",anchor:.top) }.disabled(page == 1)
                            Spacer()
                            Text("\(page) / \(pages)").monospacedDigit()
                            Spacer()
                            Button("Дальше") { page += 1; reader.scrollTo("provider",anchor:.top) }.disabled(page >= pages)
                        }.buttonStyle(.bordered)
                    }
                }.padding()
            }
        }
    }
    var body: some View {
        NavigationStack {
            Group {
                if search { bodyList.searchable(text:$text,prompt:"Название фильма или аниме") }
                else { bodyList }
            }.swipeToHome($tab).animation(.easeOut(duration:0.2),value:busy).navigationTitle(search ? "Поиск" : "Подборки")
             .task(id:key) { await load() }
             .onDisappear { playJob?.cancel(); pending = nil }
        }
        .fullScreenCover(item:$active) { f in
            ScreeningView(film:f,resume:library.progress[f.id]?.time ?? 0,prefer4K:false).environmentObject(library)
        }
    }
}

private struct ReleaseDetail: View {
    let release: Release
    @EnvironmentObject private var library: Library
    @State private var films: [Film] = []
    @State private var active: Film?
    @State private var message = ""
    @State private var retry = 0
    var body: some View {
        List {
            Section {
                Text(release.name.main).font(.title.bold())
                if let info = release.description { Text(info).font(.subheadline).lineLimit(6) }
            }
            if films.isEmpty {
                if message.isEmpty { ProgressView("Получаем серии и качество…") }
                else { Text(message); Button("Повторить") { retry += 1 } }
            }
            ForEach(films) { f in
                Button { active = f } label: {
                    VStack(alignment:.leading,spacing:6) {
                        Label(f.series == nil ? "Смотреть фильм" : f.title,systemImage:"play.fill").font(.headline)
                        Text(f.metadata).font(.caption).foregroundStyle(.secondary)
                        if let mark = library.progress[f.id] { ProgressView(value:mark.fraction) }
                    }
                }
            }
        }.navigationTitle("AniLiberty").navigationBarTitleDisplayMode(.inline)
        .task(id:retry) {
            message = ""
            do {
                let info = try await Online.detail(release.id)
                films = info.videos(local:library.films)
                if films.isEmpty { message = "Источник пока не опубликовал видео." }
            } catch { if !Task.isCancelled { message = "Релиз сейчас недоступен." } }
        }
        .fullScreenCover(item:$active) { f in
            ScreeningView(film:f,resume:library.progress[f.id]?.time ?? 0,prefer4K:false).environmentObject(library)
        }
    }
}

enum ArchiveServers {
    struct Location: Decodable {
        let dir: String
        let workable_servers: [String]
    }
    static func lookup(_ url: URL) async throws -> [URL] {
        let parts = url.pathComponents
        guard url.host == "archive.org", parts.count > 3, parts[1] == "download",
              url.pathExtension.lowercased() == "mp4", url.query == nil,
              parts[2].range(of:"^[A-Za-z0-9._-]+$",options:.regularExpression) != nil else { return [] }
        let metadata = URL(string:"https://archive.org/metadata/")!.appendingPathComponent(parts[2])
        let (data,raw) = try await URLSession.shared.data(for:URLRequest(url:metadata,timeoutInterval:7))
        guard (raw as? HTTPURLResponse)?.statusCode == 200, data.count <= 4_000_000 else { return [] }
        let location = try JSONDecoder().decode(Location.self,from:data)
        guard location.dir.hasSuffix("/items/" + parts[2]) else { return [] }
        return location.workable_servers.prefix(2).compactMap { host in
            guard host.hasSuffix(".archive.org"), host.range(of:"^[a-z0-9.-]+$",options:.regularExpression) != nil else { return nil }
            var components = URLComponents()
            components.scheme = "https"; components.host = host
            components.path = location.dir + "/" + parts.dropFirst(3).joined(separator:"/")
            return components.url
        }
    }
}
