import Foundation

@main struct CoreChecks {
    static func main() throws {
        let path = CommandLine.arguments[1]
        let all = try Catalog.read(Data(contentsOf:URL(fileURLWithPath:path)))
        precondition(all.isEmpty)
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
        print("OK: empty bundled catalog, remove app-owned example only, preserve manual import and progress model")
    }
}
