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
        print("OK: catalog, search, progress, end-of-film, formatting")
    }
}
