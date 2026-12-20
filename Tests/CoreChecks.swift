import Foundation

@main struct CoreChecks {
    static func main() throws {
        let path = CommandLine.arguments[1]
        let all = try Catalog.read(Data(contentsOf:URL(fileURLWithPath:path)))
        precondition(all.filter { $0.series == nil }.count >= 15)
        precondition(all.filter { $0.episode != nil }.count >= 12)
        let live = #"{"id":10026,"type":{"value":"TV"},"name":{"main":"Такопи"},"episodes":[{"ordinal":1,"duration":2268,"hls_1080":"https://media.example.org/1.m3u8?x=1","hls_720":"https://media.example.org/2.m3u8","hls_480":"http://media.example.org/3.m3u8"}]}"#
        let release = try JSONDecoder().decode(Release.self,from:Data(live.utf8))
        let joined = release.videos(local:all)
        precondition(joined.count == 1 && joined[0].heights == [1080,720,1080,480])
        precondition(joined[0].voiceCount == 2 && joined[0].urls.first?.query == "x=1")
        let blocked = live.replacingOccurrences(of:"\"id\":10026",with:"\"id\":10026,\"is_blocked_by_geo\":true")
        let hidden = try JSONDecoder().decode(Release.self,from:Data(blocked.utf8))
        precondition(hidden.videos(local:all).isEmpty)
        var spider = all.first { $0.original == "Spider-Man" }!
        precondition(spider.playbackMirrors.count == 2 && spider.heights == [384])
        spider.mirrors = ["https://bad.example.org/0/items/chelovek-pauk-2002-divx-rus/VideoOut.mp4","https://dn600204.us.archive.org/0/items/different.mp4"]
        precondition(spider.playbackMirrors.isEmpty)
        let cinema = all.first { $0.original == "Emesis Blue" }!
        precondition(cinema.voices == ["Watchman Voice","Bread Maslo"])
        precondition(cinema.heights == [480,480] && cinema.voiceCount == 2)
        precondition(all.first { $0.original == "Postal" }?.russianTracks == ["Гоблин","CP-Digital"])
        precondition(all.first { $0.original == "Pitch Black" }?.heights == [1080])
        let anime = all.filter { $0.series != nil && $0.genre == "Аниме" }
        precondition(anime.count >= 17 && anime.allSatisfy { $0.heights == [1080,480] })
        let heights = [480,1080,480,2160]
        precondition(StreamRoute.preferredSource(indices:[2,3],heights:heights,target:1080) == 2)
        precondition(StreamRoute.preferredSource(indices:[0,1],heights:heights,target:2160) == 1)
        precondition(StreamRoute.preferredSource(indices:[2,3],heights:heights,target:2160) == 3)
        let film = try CatalogImport.movie(title:"Test",country:"US",url:"https://media.example.invalid/fixture.mp4")
        let manual = ImportedShelf(id:"https://example.invalid/catalog.json",name:"Открытое кино",feed:"https://example.invalid/catalog.json",films:[film])
        let oldDemo = ImportedShelf(id:"sidex-examples",name:"Открытое кино",feed:"",films:[film])
        let kept = CatalogImport.userShelves([oldDemo,manual])
        precondition(kept.count == 1 && kept[0].id == manual.id && kept[0].films.count == 1)
        precondition(CatalogImport.userShelves([manual]).count == 1)
        precondition(film.id.hasPrefix("manual:") && film.urls.count == 1)
        precondition(DirectSource.parse("https://media.example.invalid/watch") == nil)
        precondition(DirectSource.parse("http://media.example.invalid/fixture.mp4") == nil)
        precondition(CatalogImport.country(for:"RU") == nil && CatalogImport.country(for:"UZ") == nil)
        precondition(StreamRoute.order(count:3,startingAt:1) == [1,0,2])
        precondition(WatchMark.at(35,duration:100)?.time == 35)
        precondition(WatchMark.at(99,duration:100) == nil)
        let feedURL = URL(string:"https://test.invalid/feed.json")!
        let multi = #"{"version":1,"movies":[{"id":"test","title":"Test","country":"US","sources":["https://media.example.invalid/1.mp4","https://media.example.invalid/2.mp4","https://media.example.invalid/3.mp4"],"russianVoices":["Дубляж","Дубляж","Студия Б"]}]}"#
        let grouped = try CatalogImport.shelf(from:Data(multi.utf8),at:feedURL,name:"RU")
        let labels = grouped.films[0].voices ?? []
        precondition(labels == ["Дубляж","Дубляж","Студия Б"])
        precondition(StreamRoute.startIndex(voices:labels,preferred:"Студия Б") == 2)
        precondition(StreamRoute.startIndex(voices:labels,preferred:"Нет") == 0)
        let bad = multi.replacingOccurrences(of:",\"Студия Б\"",with:"")
        precondition((try? CatalogImport.shelf(from:Data(bad.utf8),at:feedURL,name:"RU")) == nil)
        let bytes = try Data(contentsOf:URL(fileURLWithPath:"Tests/robin.json"))
        let show = try CatalogImport.shelf(from:bytes,at:feedURL,name:"TV")
        let first = show.films[0]
        precondition(first.matches("Робин") && first.season == 1 && first.episode == 1)
        precondition(first.urls.count == 1 && first.genre == "Приключения")
        let oldData = try JSONEncoder().encode(film)
        let oldFilm = try JSONDecoder().decode(Film.self,from:oldData)
        precondition(oldFilm.series == nil && oldFilm == film)
        let invalid = String(decoding:bytes,as:UTF8.self).replacingOccurrences(of:"\"season\": 1",with:"\"season\": 0")
        precondition((try? CatalogImport.shelf(from:Data(invalid.utf8),at:feedURL,name:"TV")) == nil)
        print("OK: bundled cinema and studio formats, remove app-owned example only, preserve manual import and progress model")
    }
}
