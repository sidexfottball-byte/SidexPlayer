import SwiftUI
import SafariServices
import UIKit

private let screenInk = Color(red:0.039,green:0.053,blue:0.075)
private let accent = Color(red:0.57,green:0.96,blue:0.79)

struct DiscoverView: View {
    @State private var editorial: [WebFilm] = DiscoverView.load()
    @State private var appleSearch: [WebFilm] = []
    @State private var appleChart: [WebFilm] = []
    @State private var query = ""
    @State private var waiting = false
    @State private var searchError = false

    private var clean: String { query.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var ready: [WebFilm] {
        let local = editorial.filter { $0.matches(clean) || ($0.id == "avatar-2009" && WatchCatalog.query(clean) == "Avatar") }
        let onlineKeys = Set(appleSearch.map { $0.providers.first?.address ?? "" })
        let chart = appleChart.filter { $0.matches(clean) && !onlineKeys.contains($0.providers.first?.address ?? "") }
        return WatchCatalog.combine(local,appleSearch + chart)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:22) {
                    if clean.isEmpty {
                        Text("КИНОТЕКА  /  SIDEX").font(.caption.monospaced().bold()).tracking(3).foregroundStyle(accent)
                        if let featured = editorial.first(where:{ $0.category == "featured" }) {
                            NavigationLink { WatchFilmView(film:featured) } label: { Feature(film:featured) }.buttonStyle(.plain)
                        }
                        group("Популярное на Zona", footnote:"Откроется точная страница фильма на сайте.", rows:editorial.filter{ $0.category == "zona" })
                        group("Бесплатно с рекламой", footnote:"Plex: зависит от страны.", rows:editorial.filter{ $0.category == "free" })
                        group("Сейчас в Apple TV", footnote:"Витрина Нидерландов. Прокат или покупка там, где доступны.", rows:appleChart)
                    } else {
                        if waiting { ProgressView("Проверяем Apple TV…") }
                        group("Результаты",footnote:nil,rows:ready)
                        if ready.isEmpty && !waiting {
                            Text(searchError ? "Поиск Apple TV сейчас недоступен. В подборке совпадений нет." : "Ничего не найдено. Попробуй оригинальное название или год.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(20)
            }
            .background(screenInk.ignoresSafeArea())
            .navigationTitle("Фильмы").navigationBarTitleDisplayMode(.inline)
            .searchable(text:$query,prompt:"Название фильма или год")
            .task {
                if let films = try? await WatchCatalog.top() { appleChart = films }
            }
            .task(id:clean) {
                let term = clean
                appleSearch = []; searchError = false
                guard term.count >= 2 else { waiting = false; return }
                waiting = true
                defer { if clean == term && !Task.isCancelled { waiting = false } }
                do {
                    try await Task.sleep(nanoseconds:350_000_000)
                    let films = try await WatchCatalog.search(term)
                    guard clean == term, !Task.isCancelled else { return }
                    appleSearch = films
                } catch {
                    if clean == term && !Task.isCancelled { searchError = true }
                }
            }
        }
    }

    private func group(_ title: String, footnote: String?, rows: [WebFilm]) -> some View {
        Group {
            if !rows.isEmpty {
                VStack(alignment:.leading,spacing:10) {
                    Text(title).font(.title2.bold())
                    if let footnote { Text(footnote).font(.footnote).foregroundStyle(.secondary) }
                    LazyVStack(spacing:3) {
                        ForEach(rows) { film in
                            NavigationLink { WatchFilmView(film:WatchCatalog.enrich(film,with:appleChart)) } label: { WatchRow(film:film) }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }
    }

    private static func load() -> [WebFilm] {
        guard let url = Bundle.main.url(forResource:"viewing-pages",withExtension:"json"),
              let data = try? Data(contentsOf:url),
              let rows = try? WatchCatalog.editorial(data) else { return [] }
        return rows
    }
}

private struct WatchRow: View {
    let film: WebFilm
    var body: some View {
        HStack(spacing:13) {
            PosterTile(film:film,large:false).frame(width:68,height:48).clipShape(RoundedRectangle(cornerRadius:9))
            VStack(alignment:.leading,spacing:4) {
                Text(film.title).font(.headline).multilineTextAlignment(.leading)
                Text(film.metadata).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength:4)
            Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
        }.padding(.vertical,7).contentShape(Rectangle())
    }
}

private struct Feature: View {
    let film: WebFilm
    var body: some View {
        ZStack(alignment:.bottomLeading) {
            PosterTile(film:film,large:true)
            LinearGradient(colors:[.clear,.black.opacity(0.82)],startPoint:.center,endPoint:.bottom)
            VStack(alignment:.leading,spacing:5) {
                Text("В ФОКУСЕ").font(.caption2.bold()).tracking(2).foregroundStyle(accent)
                Text(film.title).font(.largeTitle.bold())
                Text("2009 · Первый фильм").font(.subheadline)
            }.padding(20)
        }.frame(height:214).clipShape(RoundedRectangle(cornerRadius:20))
    }
}

private struct PosterTile: View {
    let film: WebFilm
    let large: Bool
    var body: some View {
        let shades: [Color] = [.teal,.indigo,.cyan,.orange,.purple,.green]
        let index = film.id.unicodeScalars.reduce(0){($0 + Int($1.value)) % shades.count}
        ZStack {
            LinearGradient(colors:[shades[index].opacity(0.75),screenInk],startPoint:.topTrailing,endPoint:.bottomLeading)
            if large {
                Circle().strokeBorder(.white.opacity(0.22),lineWidth:1).frame(width:142,height:142).offset(x:62,y:-18)
                Circle().fill(shades[index].opacity(0.63)).frame(width:108,height:108).offset(x:62,y:-18)
            }
            Image(systemName:large ? "sparkles.tv" : "film").font(.system(size:large ? 42 : 16,weight:.light))
                .foregroundStyle(.white.opacity(0.78)).offset(x:large ? 62 : 0,y:large ? -18 : 0)
        }.accessibilityHidden(true)
    }
}

private struct BrowserItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct WatchFilmView: View {
    let film: WebFilm
    @State private var browser: BrowserItem?
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15) {
                PosterTile(film:film,large:true).frame(height:185).clipShape(RoundedRectangle(cornerRadius:18))
                Text(film.title).font(.largeTitle.bold())
                if film.original != film.title {
                    Text(film.original).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(film.metadata).font(.footnote).foregroundStyle(.secondary)
                if !film.summary.isEmpty { Text(film.summary).font(.body) }
                if let main = film.page, let url = main.page {
                    Button { browser = BrowserItem(url:url) } label: {
                        Label("Смотреть",systemImage:"play.fill").font(.headline).frame(maxWidth:.infinity).padding(.vertical,7)
                    }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                    Text("\(main.service.rawValue) · \(main.service.terms)").font(.caption).foregroundStyle(.secondary)
                    let more = film.providers.filter { $0 != main && $0.page != nil }
                    if !more.isEmpty {
                        Divider()
                        Text("Другие площадки").font(.headline)
                        ForEach(more,id:\.address) { provider in
                            if let page = provider.page {
                                Button {
                                    browser = BrowserItem(url:page)
                                } label: {
                                    VStack(alignment:.leading,spacing:3) {
                                        Label(provider.service.rawValue,systemImage:"arrow.up.right.square")
                                        Text(provider.service.terms).font(.caption).foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain).padding(.vertical,4)
                            }
                        }
                    }
                    Text("Открывается точная страница фильма. Язык, вход и возможность просмотра определяет сайт.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(20)
        }.background(screenInk.ignoresSafeArea()).navigationBarTitleDisplayMode(.inline)
         .fullScreenCover(item:$browser) { item in MovieSafari(url:item.url) { browser = nil }.ignoresSafeArea() }
    }
}

private struct MovieSafari: UIViewControllerRepresentable {
    let url: URL
    let close: () -> Void
    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { close() }
    }
    func makeCoordinator() -> Coordinator { Coordinator(close:close) }
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url:url)
        controller.delegate = context.coordinator
        controller.dismissButtonStyle = .close
        controller.preferredControlTintColor = .systemMint
        return controller
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
