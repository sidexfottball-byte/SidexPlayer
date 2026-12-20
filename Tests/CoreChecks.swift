import Foundation
@main struct CoreChecks {
    static func main() throws {
        let path = CommandLine.arguments[1]
        let all = try Catalog.read(Data(contentsOf: URL(fileURLWithPath:path)))
        precondition(all.count >= 3 && all.contains(where: {$0.country == "США"}))
        let uhd = all.first(where: {$0.id == "bunny"})!
        precondition(uhd.playbackURLs(prefer4K: false).first?.pathExtension == "m3u8")
        precondition(uhd.playbackURLs(prefer4K: true).first?.absoluteString == uhd.ultraHD)
        precondition(all.allSatisfy{ !$0.country.contains("Россия") && !$0.country.contains("Узбекистан") })
        precondition(all.contains(where: {$0.matches("  siNtEL  ")}))
        precondition(all.contains(where: {$0.matches("фЭнТези")}))
        precondition(all.allSatisfy{$0.matches("\n")})
        precondition(all.allSatisfy{!$0.matches("несуществующий запрос")})
        precondition(WatchMark.at(3,duration:100) == nil && WatchMark.at(96,duration:100) == nil)
        precondition(WatchMark.at(40,duration:100)?.fraction == 0.4)
        precondition(WatchMark.at(.nan,duration:100) == nil)
        precondition(StreamRoute.order(count: 4, startingAt: 2) == [2,0,1,3])
        precondition(StreamRoute.order(count: 0, startingAt: 0).isEmpty)
        precondition(StreamRoute.resumeTime(42, duration: 100) == 42)
        precondition(StreamRoute.resumeTime(101, duration: 100) == 99.75)
        precondition(StreamRoute.resumeTime(42, duration: .nan) == 42)
        precondition(StreamRoute.label(for: uhd.playbackURLs(prefer4K: true)[0], index: 0).contains("4K"))
        precondition(uhd.playbackURLs(prefer4K: false).allSatisfy{ !$0.absoluteString.contains("2160p") })
        precondition(WatchMark.stamp(3700) == "1:01:40")
        precondition(SiteAddress.https("  HTTPS://example.org/catalog?q=1  ")?.absoluteString == "https://example.org/catalog?q=1")
        precondition(SiteAddress.https("https://w6.zona.plus/")?.host == "w6.zona.plus")
        for bad in ["", "http://example.org", "example.org", "file:///tmp/x", "javascript:alert(1)", "https://user:pass@example.org", "https:///film", "https://", "https://a..org/film", "https://example.org/x y", "https://example.org:70000"] {
            precondition(SiteAddress.https(bad) == nil)
        }
        precondition(DirectSource.parse("https://example.org/VIDEO.MP4?v=1") != nil)
        precondition(DirectSource.parse("https://example.org/watch?id=1") == nil)
        precondition(CatalogImport.country(for:"RU") == nil)
        precondition(CatalogImport.country(for:"uz") == nil)
        precondition(CatalogImport.country(for:"US") != nil)
        let examplePath = URL(fileURLWithPath:path).deletingLastPathComponent().appendingPathComponent("example-catalog.json")
        let fixture = try Data(contentsOf:examplePath)
        let base = URL(string:"https://example.org/collection.json")!
        let external = try CatalogImport.shelf(from:fixture, at:base, name:"Open collection")
        precondition(external.films.count == 2 && external.films.allSatisfy(\.imported))
        precondition(Set(external.films.flatMap(\.urls).compactMap(\.host)).count == 2)
        precondition(external.films.allSatisfy{ !$0.metadata.contains("0 мин") })
        let refreshed = try CatalogImport.shelf(from:fixture, at:base, name:"Renamed")
        precondition(external.films.map(\.id) == refreshed.films.map(\.id))
        let direct = try CatalogImport.movie(title:"Open film",country:"US",url:"https://example.org/film.mp4")
        precondition(direct.imported && direct.year == 0 && direct.minutes == 0)
        try DirectSource.validatePrefix(Data("#EXTM3U\n#EXT-X-VERSION:3".utf8), mimeType:"application/vnd.apple.mpegurl")
        try DirectSource.validatePrefix(Data([0,0,0,32] + Array("ftypisom".utf8)), mimeType:"video/mp4")
        do {
            try DirectSource.validatePrefix(Data("<!doctype html><body>Player</body>".utf8), mimeType:"application/octet-stream")
            preconditionFailure("An HTML page must not be accepted by the video player")
        } catch ImportProblem.webPage {}
        let duplicate = Data("{\"version\":1,\"movies\":[]}".utf8)
        do {
            _ = try CatalogImport.shelf(from:duplicate, at:base, name:"Empty")
            preconditionFailure("An empty catalog must not replace a real collection")
        } catch ImportProblem.invalidCatalog {}
        print("OK: HTTPS addresses, HTML rejection, two-provider import and stable resume IDs")
        let features = all.filter(\.isFeature)
        let shorts = all.filter(\.isShort)
        precondition(features.count == 6 && shorts.count == 4)
        precondition(features.allSatisfy{ ($0.runtimeSeconds ?? 0) >= 4620 && $0.nativeHeight != nil })
        precondition(features.allSatisfy{ $0.urls.allSatisfy { DirectSource.parse($0.absoluteString) != nil } })
        precondition(features.contains(where:{ $0.id == "pendatang" && $0.nativeHeight == 1080 && $0.runtimeSeconds == 5902 }))
        precondition(features.contains(where:{ $0.id == "star-wreck" && $0.runtimeSeconds == 6212 }))
        precondition(features.contains(where:{ $0.id == "nasty-old-people" && $0.runtimeSeconds == 5065 }))
        let oldImportedID = try CatalogImport.shelf(from:fixture,at:URL(string:"https://www.openbeelden.nl/")!,name:"Example")
            .films.first(where:{ $0.id.hasSuffix(":internets-own-boy") })?.id
        precondition(features.contains { $0.id == oldImportedID })
        print("OK: only verified full-length native titles, short-film separation, migrated watch IDs")
        print("OK: catalog, search, progress, end-of-film, formatting")
    }
}
