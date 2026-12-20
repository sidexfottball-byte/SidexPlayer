import SwiftUI

private let mint = Color(red: 0.53, green: 0.94, blue: 0.77)
private let ink = Color(red: 0.045, green: 0.058, blue: 0.070)

private struct Art: View {
    let film: Film
    var colors: [Color] {
        let tones: [[Color]] = [[.indigo,.blue],[.teal,.green],[.purple,.pink],[.orange,.purple]]
        let index = film.id.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % tones.count }
        return tones[index]
    }
    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: colors.map{$0.opacity(0.7)} + [ink], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: film.icon).font(.system(size: min(g.size.height * 0.48, g.size.width * 0.55), weight: .light)).foregroundStyle(.white.opacity(0.65))
                if let poster = film.poster, let url = URL(string:poster) {
                    AsyncImage(url:url,transaction:Transaction(animation:.easeOut(duration:0.22))) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill().frame(width:g.size.width,height:g.size.height).clipped()
                        }
                    }
                }
                LinearGradient(colors: [.clear, .black.opacity(0.44)], startPoint: .center, endPoint: .bottom)
            }.frame(width:g.size.width,height:g.size.height).clipped()
        }.accessibilityHidden(true)
    }
}

private struct CatalogPlayback: Identifiable {
    let id = UUID()
    let film: Film
    let time: Double
}

struct CatalogView: View {
    @EnvironmentObject private var library: Library
    @State private var section = "Все"
    private func includes(_ film: Film) -> Bool {
        switch section {
        case "Фильмы": return film.series == nil
        case "Сериалы": return film.series != nil
        case "Аниме": return film.genre == "Аниме"
        case "1080p": return film.heights?.contains(1080) == true
        case "Озвучки": return film.voiceCount > 1
        default: return true
        }
    }
    private var categories: some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack {
                ForEach(["Все","Фильмы","Сериалы","Аниме","1080p","Озвучки"],id:\.self) { value in
                    Button(value) { withAnimation(.easeInOut(duration:0.22)) { section = value; genre = "" } }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                        .tint(section == value ? mint : Color.white.opacity(0.12))
                        .foregroundStyle(section == value ? Color.black : Color.white)
                        .font(.subheadline.bold())
                }
            }
        }
    }
    @State private var genre = ""
    @State private var query = ""
    @State private var playback: CatalogPlayback?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:22) {
                    HStack { Text("SIDEX  /  CINEMA  ·  0.8.1").font(.caption.monospaced().weight(.bold)).tracking(3).foregroundStyle(mint); Spacer(); Image(systemName:"film.stack").foregroundStyle(mint) }
                    Text("Твой кинозал").font(.system(size:38,weight:.heavy,design:.rounded))
                    if library.fetching && library.films.isEmpty {
                        ProgressView("Загружаем фильмы…")
                    } else if library.catalogFailed && library.films.isEmpty {
                        Text("Не удалось загрузить фильмы.").font(.headline)
                        Button("Повторить") { Task { await library.loadCinema() } }
                    } else if library.loadError && library.films.isEmpty {
                        Text("Не удалось открыть каталог.").foregroundStyle(.secondary)
                    } else if library.films.isEmpty {
                        VStack(alignment:.leading,spacing:12) {
                            Text("Каталог пуст").font(.title2.bold())
                            Text("Добавь свою прямую ссылку на фильм или подключи каталог.").foregroundStyle(.secondary)
                            NavigationLink { ImportsView() } label: {
                                Label("Добавить источник",systemImage:"plus.circle")
                            }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black)
                        }.padding(.vertical,24)
                    } else {
                        categories
                        let subset = library.films.filter { includes($0) }
                        let genres = Set(subset.map(\.genre)).sorted()
                        let filter = genres.contains(genre) ? genre : ""
                        Menu {
                            Button("Все жанры") { genre = "" }
                            ForEach(genres,id:\.self) { value in
                                Button(value) { genre = value }
                            }
                        } label: {
                            Label(filter.isEmpty ? "Все жанры" : filter,systemImage:"line.3.horizontal.decrease.circle")
                        }
                        let results = subset.filter { $0.matches(query) && (filter.isEmpty || $0.genre == filter) }
                        let movies = results.filter { $0.series == nil }
                        if query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                           let featured = movies.first(where: { $0.isFeature }) { feature(featured) }
                        if query.isEmpty {
                            let watching = results.filter { library.progress[$0.id] != nil }.sorted {
                                (library.progress[$0.id]?.updated ?? .distantPast) > (library.progress[$1.id]?.updated ?? .distantPast)
                            }
                            if !watching.isEmpty {
                                Text("Продолжить просмотр").font(.title3.bold())
                                ForEach(watching) { f in row(f,resume:true) }
                            }
                        }
                        if results.isEmpty {
                            Text("Ничего не найдено. Попробуй оригинальное название или жанр.").foregroundStyle(.secondary)
                        }
                        seriesGroups(results)
                        group("Полнометражные",films:movies.filter(\.isFeature))
                        group("Короткометражки",films:movies.filter(\.isShort))
                        group("Другие добавленные фильмы",films:movies.filter { $0.length == nil })
                    }
                }.padding(.horizontal,20).padding(.vertical,16)
            }.background(ink.ignoresSafeArea())
             .navigationTitle("Каталог").navigationBarTitleDisplayMode(.inline)
             .searchable(text:$query,prompt:"Название, страна или жанр")
             .toolbar {
                 ToolbarItem(placement:.navigationBarTrailing) {
                     NavigationLink { ImportsView() } label: { Label("Источники",systemImage:"plus.circle") }
                         .accessibilityLabel("Источники")
                 }
             }
        }
        .refreshable { await library.loadCinema() }
        .task {
            if ProcessInfo.processInfo.environment["SIDEX_TEST_FEED"] == nil {
                await library.loadCinema()
            }
        }
        .fullScreenCover(item:$playback) { request in
            ScreeningView(film:request.film,resume:request.time,prefer4K:false).environmentObject(library)
        }
#if DEBUG && targetEnvironment(simulator)
        .task {
            if ProcessInfo.processInfo.environment["SIDEX_TEST_FEED"] == "online" {
                do {
                    let info = try await Online.detail(10026)
                    guard let f = info.videos(local:library.films).first, f.voiceCount == 2,
                          f.heights == [1080,720,480,1080,480] else { throw ImportProblem.invalidCatalog }
                    start(f)
                } catch {
                    let file = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("playback.txt")
                    try? ("FAIL online " + error.localizedDescription).write(to:file,atomically:true,encoding:.utf8)
                }
                return
            }
            let tests = ["spider":"Spider-Man","cinema":"Emesis Blue","fullhd":"Pitch Black","anime":"Gunsmith Cats","postal":"Postal"]
            if let target = tests[ProcessInfo.processInfo.environment["SIDEX_TEST_FEED"] ?? ""] {
                guard library.films.count >= 55, let first = library.films.first(where:{ $0.original == target }) else {
                    let report = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("playback.txt")
                    try? "FAIL bundled feed".write(to:report,atomically:true,encoding:.utf8)
                    return
                }
                start(first)
                return
            }
            guard let raw = ProcessInfo.processInfo.environment["SIDEX_TEST_FEED"],
                  let url = URL(string:"https://test.invalid/feed.json"),
                  let shelf = try? CatalogImport.shelf(from:Data(raw.utf8),at:url,name:"CI"),
                  let first = shelf.films.first else { return }
            library.refresh(shelf)
            start(first)
        }
#endif
    }

    @ViewBuilder private func seriesGroups(_ films: [Film]) -> some View {
        let shows = Set(films.compactMap(\.series)).sorted()
        ForEach(shows,id:\.self) { show in
            let episodes = films.filter { $0.series == show }
            DisclosureGroup(show) {
                ForEach(Set(episodes.compactMap(\.season)).sorted(),id:\.self) { number in
                    let season = episodes.filter { $0.season == number }
                    DisclosureGroup("Сезон \(number)") {
                        ForEach(season.sorted { ($0.episode ?? 0) < ($1.episode ?? 0) }) { film in
                            row(film,resume:library.progress[film.id] != nil)
                        }
                    }.padding(.vertical,6)
                }
            }.font(.headline)
        }
    }

    private func start(_ f: Film) {
        playback = CatalogPlayback(film:f,time:library.progress[f.id]?.time ?? 0)
    }

    private func feature(_ f: Film) -> some View {
        VStack(spacing:10) {
            NavigationLink { Detail(film:f) } label: {
                ZStack(alignment:.bottomLeading) {
                    Art(film:f).frame(height:205)
                    LinearGradient(colors:[.clear,.black.opacity(0.8)],startPoint:.center,endPoint:.bottom)
                    VStack(alignment:.leading,spacing:4) {
                        Text("В ФОКУСЕ").font(.caption2.bold()).tracking(2).foregroundStyle(mint)
                        Text(f.displayTitle).font(.title2.bold())
                        Text(f.metadata).font(.caption)
                    }.padding(16)
                }.clipShape(RoundedRectangle(cornerRadius:20)).frame(height:205)
            }.buttonStyle(.plain)
            Button { start(f) } label: {
                Label(library.progress[f.id] == nil ? "Смотреть" : "Продолжить",systemImage:"play.fill")
                    .font(.headline).frame(maxWidth:.infinity).padding(.vertical,6)
            }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black)
             .accessibilityIdentifier("hero-watch-" + f.id)
        }
    }

    @ViewBuilder private func group(_ title: String, films: [Film]) -> some View {
        if !films.isEmpty {
            VStack(alignment:.leading,spacing:12) {
                HStack { Text(title).font(.title3.bold()); Spacer(); Text("\(films.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                LazyVStack(spacing:12) { ForEach(films) { f in row(f,resume:false) } }
            }
        }
    }

    private func row(_ f: Film, resume: Bool) -> some View {
        HStack(spacing:12) {
            NavigationLink { Detail(film:f) } label: {
                HStack(spacing:10) {
                    Art(film:f).frame(width:68,height:56).clipShape(RoundedRectangle(cornerRadius:9))
                    VStack(alignment:.leading,spacing:5) {
                        Text(f.displayTitle).font(.headline).multilineTextAlignment(.leading).lineLimit(2)
                        if resume, let m = library.progress[f.id] {
                            ProgressView(value:m.fraction).tint(mint)
                            Text("С \(WatchMark.stamp(m.time))").font(.caption).foregroundStyle(.secondary)
                        } else { Text(f.metadata).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength:0)
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { start(f) } label: {
                Label(resume ? "Дальше" : "Смотреть",systemImage:"play.fill").font(.caption.bold())
            }.buttonStyle(.bordered).tint(mint)
             .accessibilityIdentifier((resume ? "resume-" : "watch-") + f.id)
        }
    }
}
private struct PlayRequest: Identifiable {
    let id = UUID()
    let start: Double
}

private struct Detail: View {
    let film: Film
    @EnvironmentObject private var library: Library
    @State private var play: PlayRequest?
    @State private var prefer4K = false
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:19) {
                Art(film:film).frame(height:220).clipShape(RoundedRectangle(cornerRadius:18))
                Text(film.original.uppercased()).font(.caption2.monospaced().bold()).tracking(2).foregroundStyle(mint)
                Text(film.displayTitle).font(.largeTitle.bold())
                Text(film.detailMetadata).font(.subheadline).foregroundStyle(.secondary)
                if let height = film.nativeHeight {
                    Text("Основной файл: \(height)p").font(.caption).foregroundStyle(.secondary)
                }
                if film.ultraHD != nil {
                    Picker("Качество",selection:$prefer4K) { Text("Авто").tag(false); Text("Исходник 4K").tag(true) }.pickerStyle(.segmented)
                    Text(prefer4K ? "3840×2160. Больше трафика; при ошибке плеер попробует обычный поток." : "Качество потока подстроится под соединение. Исходник 4K доступен отдельно.").font(.caption).foregroundStyle(.secondary)
                }
                let saved = library.progress[film.id]
                Button { play = PlayRequest(start:saved?.time ?? 0) } label: {
                    Label(saved.map { "Продолжить с " + WatchMark.stamp($0.time) } ?? "Смотреть",systemImage:"play.fill")
                        .font(.headline).frame(maxWidth:.infinity).padding(.vertical,7)
                }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black)
                if saved != nil {
                    Button("Начать сначала") { library.clear(film); play = PlayRequest(start:0) }.font(.subheadline)
                }
                Text(film.blurb).font(.body).lineSpacing(4)
                Divider()
                Text("Об источнике").font(.headline)
                Text(film.credit).font(.footnote).foregroundStyle(.secondary)
                if let u = SiteAddress.https(film.sourcePage) { Link("Страница фильма ↗",destination:u).font(.subheadline) }
                if let u = SiteAddress.https(film.licensePage) { Link("Условия использования ↗",destination:u).font(.subheadline) }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(20)
        }.background(ink.ignoresSafeArea()).navigationBarTitleDisplayMode(.inline)
         .fullScreenCover(item:$play) { r in ScreeningView(film:film,resume:r.start,prefer4K:prefer4K).environmentObject(library) }
    }
}
