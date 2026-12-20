import SwiftUI
import UIKit

private let mint = Color(red: 0.53, green: 0.94, blue: 0.77)
private let ink = Color(red: 0.045, green: 0.058, blue: 0.070)

private struct Art: View {
    let film: Film
    var colors: [Color] {
        switch film.id {
        case "sita": return [.orange, .purple]
        case "sintel": return [.blue, .indigo]
        case "spring": return [.teal, .green]
        case "bunny": return [.purple, .pink]
        default: return [.indigo, .teal]
        }
    }
    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: colors.map{$0.opacity(0.7)} + [ink], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: film.icon).font(.system(size: min(g.size.height * 0.48, g.size.width * 0.55), weight: .light)).foregroundStyle(.white.opacity(0.65))
                if let p = film.poster, let local = UIImage(named: p) {
                    Image(uiImage: local).resizable().scaledToFill().frame(width:g.size.width,height:g.size.height).clipped()
                }
                LinearGradient(colors: [.clear, .black.opacity(0.44)], startPoint: .center, endPoint: .bottom)
            }.frame(width:g.size.width,height:g.size.height).clipped()
        }.accessibilityHidden(true)
    }
}

struct CatalogView: View {
    @EnvironmentObject private var library: Library
    @State private var query = ""
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack { Text("SIDEX  /  CINEMA").font(.caption.monospaced().weight(.bold)).tracking(3).foregroundStyle(mint); Spacer(); Image(systemName: "film.stack").foregroundStyle(mint) }
                    Text("Твой кинозал").font(.system(size: 38, weight: .heavy, design: .rounded))
                    if library.loadError {
                        Text("Не удалось открыть встроенный каталог. Переустанови приложение.").foregroundStyle(.secondary)
                    } else {
                        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           let f = library.films.first {
                            NavigationLink { Detail(film: f) } label: {
                                ZStack(alignment: .bottomLeading) {
                                    Art(film:f).frame(height:230)
                                    LinearGradient(colors:[.clear,.black.opacity(0.8)],startPoint:.center,endPoint:.bottom)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text("В ФОКУСЕ").font(.caption2.bold()).tracking(2).foregroundStyle(mint)
                                        Text(f.title).font(.title2.bold()); Text("\(f.year)  ·  \(f.minutes) мин  ·  \(f.genre)").font(.caption)
                                    }.padding(16)
                                }.clipShape(RoundedRectangle(cornerRadius:20)).frame(height:230)
                            }.buttonStyle(.plain)
                        }
                        if query.isEmpty {
                            let watching = library.films.filter { library.progress[$0.id] != nil }.sorted {
                                (library.progress[$0.id]?.updated ?? .distantPast) > (library.progress[$1.id]?.updated ?? .distantPast)
                            }
                            if !watching.isEmpty {
                                Text("Продолжить просмотр").font(.title3.bold())
                                ForEach(watching) { f in row(f, resume:true) }
                            }
                        }
                        let results = library.films.filter { $0.matches(query) }
                        HStack(alignment:.firstTextBaseline) { Text(query.isEmpty ? "Все фильмы" : "Результаты").font(.title3.bold()); Spacer();Text("\(results.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        if results.isEmpty { Text("Ничего не найдено. Попробуй оригинальное название или жанр.").foregroundStyle(.secondary) }
                        else { ForEach(results) { f in row(f, resume:false) } }
                        if query.isEmpty {
                            Divider()
                            NavigationLink { FilmRiseList() } label: {
                                Label("Проверить FilmRise",systemImage:"play.rectangle.on.rectangle").font(.headline)
                            }
                            Text("Отдельно: два официальных фильма на YouTube. Доступность зависит от региона.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.horizontal,20).padding(.vertical,16)
            }.background(ink.ignoresSafeArea())
             .navigationTitle("Каталог").navigationBarTitleDisplayMode(.inline)
             .searchable(text:$query,prompt:"Название, страна или жанр")
        }
    }
    private func row(_ f: Film, resume:Bool) -> some View {
        NavigationLink { Detail(film:f) } label: {
            HStack(spacing:14) {
                Art(film:f).frame(width:95,height:65).clipShape(RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:5) {
                    Text(f.title).font(.headline).multilineTextAlignment(.leading)
                    if resume, let m = library.progress[f.id] {
                        ProgressView(value:m.fraction).tint(mint); Text("С \(WatchMark.stamp(m.time))").font(.caption).foregroundStyle(.secondary)
                    } else { Text("\(f.year)  ·  \(f.minutes) мин  ·  \(f.genre)").font(.caption).foregroundStyle(.secondary) }
                }; Spacer(); Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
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
                Text(film.title).font(.largeTitle.bold())
                Text("\(film.year)  ·  \(film.country)  ·  \(film.minutes) мин").font(.subheadline).foregroundStyle(.secondary)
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
                if let u = URL(string:film.sourcePage) { Link("Страница фильма ↗",destination:u).font(.subheadline) }
                if let u = URL(string:film.licensePage) { Link("Условия использования ↗",destination:u).font(.subheadline) }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(20)
        }.background(ink.ignoresSafeArea()).navigationBarTitleDisplayMode(.inline)
         .fullScreenCover(item:$play) { r in ScreeningView(film:film,resume:r.start,prefer4K:prefer4K).environmentObject(library) }
    }
}
