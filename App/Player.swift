import SwiftUI
import AVKit
import AVFoundation
import UIKit

@MainActor final class Screening: ObservableObject {
    static let offlineTitle = "Фильм пока не запустился."
    @Published private(set) var player = AVPlayer()
    @Published private(set) var failure: String?
    @Published private(set) var reasons: [String] = []
    @Published private(set) var waiting = true
    @Published private(set) var loadingText = "Открываем плеер…"
    @Published private(set) var activeSource: Int?

    private var watch: NSKeyValueObservation?
    private var control: NSKeyValueObservation?
    private var clock: Any?
    private var observers: [NSObjectProtocol] = []
    private var item: AVPlayerItem?
    private var sources: [URL] = []
    private var position = 0.0
    private var generation = 0
    private var order: [Int] = []
    private var preferredIndex = 0
    private var wantsPlay = true
    private var finished = false
    private var onSave: ((Double, Double) -> Void)?
    private var onFinish: (() -> Void)?
    private var loadJob: Task<Void,Never>?
    private var monitor: Task<Void,Never>?

    private var openingAt = 0.0
    private var playAskedAt: Double?
    private var playAnchor = 0.0
    private var moving = false
    private var triedImmediate = false
    private var stalledAt: Double?
    private var currentHost = ""
    private var trace: [String] = []
    private var probeUnverified = false
    private var readyForUser = false
    private var timeNow: Double { ProcessInfo.processInfo.systemUptime }

    func start(urls: [URL], resume: Double, probeUnverified: Bool, save: @escaping (Double, Double) -> Void, end: @escaping () -> Void) {
        stop()
        sources = urls; position = StreamRoute.resumeTime(resume,duration:.nan)
        preferredIndex = 0; order = StreamRoute.order(count:urls.count,startingAt:0)
        finished = false; wantsPlay = true; onSave = save; onFinish = end; trace = []
        self.probeUnverified = probeUnverified
        try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        open()
    }

    private func open() {
        clearObservers(); generation += 1
        let token = generation
        player.pause()
        item = nil; player.replaceCurrentItem(with:nil)
        if player.status == .failed { player = AVPlayer() }
        moving = false; playAskedAt = nil; triedImmediate = false; stalledAt = nil; readyForUser = false
        guard let index = order.first, sources.indices.contains(index) else {
            activeSource = nil; waiting = false; failure = Self.offlineTitle; reasons = trace
            return
        }
        activeSource = index; failure = nil; reasons = []; waiting = true
        let source = sources[index]
        currentHost = source.host ?? "Локальный тест"
        loadingText = "Проверяем источник \(index + 1)…"
        if source.isFileURL || !probeUnverified {
            install(source,generation:token)
            return
        }
        monitor = Task { [weak self] in
            try? await Task.sleep(nanoseconds:8_000_000_000)
            guard !Task.isCancelled, let self, self.generation == token, self.item == nil else { return }
            self.loadJob?.cancel()
            self.install(source,generation:token)
        }
        loadJob = Task { [weak self] in
            do {
                let origin = try await ExternalNetwork.resolveVideo(source)
                guard !Task.isCancelled, let self, self.generation == token, self.item == nil else { return }
                self.currentHost = origin.url.host ?? self.currentHost
                self.install(origin.url,generation:token)
            } catch {
                guard !Task.isCancelled, let self, self.generation == token, self.item == nil else { return }
                self.fail(PlaybackFailure.label(error))
            }
        }
    }

    private func install(_ url: URL, generation token: Int) {
        monitor?.cancel()
        openingAt = timeNow
        loadingText = "Подключаем видео…"
        let media = AVPlayerItem(url:url)
        item = media
        player.replaceCurrentItem(with:media)
        watch = media.observe(\.status,options:[.initial,.new]) { [weak self] observed, _ in
            let status = observed.status
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                if status == .failed { self.fail(PlaybackFailure.label(observed.error)); return }
                if status == .readyToPlay { self.prepare(observed,generation:token) }
            }
        }
        control = player.observe(\.timeControlStatus,options:[.new]) { [weak self] watched, _ in
            let status = watched.timeControlStatus
            Task { @MainActor in
                guard let self, self.generation == token, !self.finished else { return }
                if status == .playing && self.readyForUser && self.playAskedAt == nil {
                    let current = self.player.currentTime().seconds
                    self.playAnchor = current.isFinite ? current : 0
                    self.playAskedAt = self.timeNow
                }
                guard self.moving else { return }
                if status == .waitingToPlayAtSpecifiedRate {
                    self.stalledAt = self.stalledAt ?? self.timeNow
                    self.waiting = true; self.loadingText = "Догружаем видео…"
                } else {
                    self.stalledAt = nil; self.waiting = false
                }
            }
        }
        clock = player.addPeriodicTimeObserver(forInterval:CMTime(seconds:0.5,preferredTimescale:600),queue:.main) { [weak self] time in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.tick(time.seconds)
            }
        }
        observers.append(NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:media,queue:.main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.finished = true; self.waiting = false; self.stalledAt = nil; self.onFinish?()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName:.AVPlayerItemFailedToPlayToEndTime,object:media,queue:.main) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.fail(PlaybackFailure.label(error))
            }
        })
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:1_000_000_000)
                guard !Task.isCancelled, let self, self.generation == token else { return }
                if self.finished { return }
                if let failure = self.player.error {
                    self.fail(PlaybackFailure.label(failure)); return
                }
                if let asked = self.playAskedAt, !self.moving {
                    let seconds = self.timeNow - asked
                    if seconds >= 8 && !self.triedImmediate {
                        self.triedImmediate = true
                        self.loadingText = "Пробуем начать с меньшим буфером…"
                        self.player.playImmediately(atRate:1)
                    }
                    if seconds >= 24 {
                        self.fail("плеер получил файл, но не начал воспроизведение за 24 сек."); return
                    }
                } else if self.playAskedAt == nil && self.waiting && self.timeNow - self.openingAt >= 36 {
                    self.fail("видео слишком долго не становится готовым к запуску."); return
                }
                if let stalled = self.stalledAt, self.timeNow - stalled >= 23 {
                    self.fail("воспроизведение остановилось на буферизации."); return
                }
            }
        }
    }

    private func prepare(_ media: AVPlayerItem, generation token: Int) {
        let resume = StreamRoute.resumeTime(position,duration:media.duration.seconds)
        if resume > 0 {
            loadingText = "Возвращаемся к \(WatchMark.stamp(resume))…"
            let time = CMTime(seconds:resume,preferredTimescale:600)
            let tolerance = CMTime(seconds:0.3,preferredTimescale:600)
            player.seek(to:time,toleranceBefore:tolerance,toleranceAfter:tolerance) { [weak self] done in
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    if done { self.askToPlay() }
                    else { self.fail("не удалось перейти к сохранённой позиции.") }
                }
            }
        } else { askToPlay() }
    }

    private func askToPlay() {
        guard !readyForUser else { return }
        readyForUser = true
        let current = player.currentTime().seconds
        playAnchor = current.isFinite ? current : 0
        if wantsPlay {
            playAskedAt = timeNow
            loadingText = "Буферизация перед стартом…"
            player.play()
        } else { waiting = false }
    }

    private func tick(_ seconds: Double) {
        guard !finished, seconds.isFinite else { return }
        if !moving, playAskedAt != nil, seconds > playAnchor + 0.15,
           player.timeControlStatus == .playing {
            moving = true; waiting = false; stalledAt = nil
        }
        #if DEBUG
        if moving, seconds > 1 {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--sidex-autoplay-smoke") || args.contains("--sidex-local-smoke"),
               let folder = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first {
                let name = args.contains("--sidex-local-smoke") ? "sidex-local-smoke.txt" : "sidex-autoplay-smoke.txt"
                let report = folder.appendingPathComponent(name)
                try? "native-time=\(seconds)\n".write(to:report,atomically:true,encoding:.utf8)
            }
        }
        #endif
        if moving, abs(seconds - position) >= 3 { checkpoint() }
    }

    func checkpoint() {
        guard let item, !finished, moving else { return }
        let t = player.currentTime().seconds, d = item.duration.seconds
        if t.isFinite && t >= 0 {
            position = t
            if d.isFinite && t >= 5 && d > 0 { onSave?(t,d) }
        }
    }

    private func fail(_ reason: String) {
        checkpoint()
        let eventCode = item?.errorLog()?.events.last?.errorStatusCode
        let status = eventCode.flatMap { (400...599).contains($0) ? " HTTP \($0)." : nil } ?? ""
        trace.append("\(currentHost) · \(reason)" + status)
        if !order.isEmpty { order.removeFirst() }
        open()
    }

    func selectSource(_ selected: Int) {
        guard sources.indices.contains(selected), selected != activeSource else { return }
        if moving && failure == nil { wantsPlay = player.timeControlStatus != .paused || finished } else { wantsPlay = true }
        checkpoint()
        if finished { position = 0; finished = false }
        preferredIndex = selected; trace = []
        order = StreamRoute.order(count:sources.count,startingAt:selected)
        open()
    }
    func retry() {
        checkpoint(); wantsPlay = true; finished = false; trace = []
        order = StreamRoute.order(count:sources.count,startingAt:preferredIndex)
        open()
    }

    private func clearObservers() {
        loadJob?.cancel(); loadJob = nil; monitor?.cancel(); monitor = nil
        watch?.invalidate(); watch = nil; control?.invalidate(); control = nil
        if let clock { player.removeTimeObserver(clock); self.clock = nil }
        observers.forEach{ NotificationCenter.default.removeObserver($0) }; observers.removeAll()
    }
    func stop() {
        checkpoint(); generation += 1; clearObservers()
        player.pause(); player.replaceCurrentItem(with:nil)
        item = nil; activeSource = nil; onSave = nil; onFinish = nil
    }
}

enum PlaybackFailure {
    static func label(_ error: Error?) -> String {
        guard let error else { return "AVPlayer не смог прочитать видео." }
        if let message = error as? ImportProblem { return message.localizedDescription }
        if let message = error as? MediaHTTPFailure { return message.localizedDescription }
        let e = error as NSError
        if e.domain == NSURLErrorDomain {
            switch e.code {
            case NSURLErrorTimedOut: return "сервер не ответил вовремя."
            case NSURLErrorNotConnectedToInternet: return "нет подключения к сети."
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "адрес сервера не найден."
            case NSURLErrorSecureConnectionFailed, NSURLErrorAppTransportSecurityRequiresSecureConnection:
                return "не удалось установить защищённое HTTPS-соединение."
            case NSURLErrorNetworkConnectionLost: return "соединение с источником прервалось."
            default: break
            }
        }
        let underlying = (e.userInfo[NSUnderlyingErrorKey] as? NSError).map { ", " + $0.domain + " " + String($0.code) } ?? ""
        return "ошибка медиаплеера (\(e.domain) \(e.code)\(underlying))."
    }
}

private struct NativeVideoSurface: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        return controller
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}

struct ScreeningView: View {
    let film: Film
    let resume: Double
    let prefer4K: Bool
    var localDebugURL: URL? = nil
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var screening = Screening()
    private var choices: [URL] { localDebugURL.map{[$0]} ?? film.playbackURLs(prefer4K:prefer4K) }
    private var sourceMenu: some View {
        Menu {
            ForEach(choices.indices,id:\.self) { i in
                Button { screening.selectSource(i) } label: {
                    let label = film.imported ? "Источник \(i+1) · \(choices[i].pathExtension.uppercased())" : StreamRoute.label(for:choices[i],index:i)
                    if screening.activeSource == i { Label(label,systemImage:"checkmark") }
                    else { Text(label) }
                }
            }
        } label: { Label("Другой источник",systemImage:"arrow.left.arrow.right").font(.caption.bold()) }
    }
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text(localDebugURL == nil ? film.title : "Локальный тест плеера").font(.headline).lineLimit(1); Spacer()
                if choices.count > 1 { sourceMenu }
                Button { dismiss() } label: { Image(systemName:"xmark.circle.fill").font(.title2).foregroundStyle(.secondary) }
                    .accessibilityLabel("Закрыть плеер")
            }.padding()
            ZStack {
                Color.black
                if let failure = screening.failure {
                    ScrollView {
                        VStack(spacing:14) {
                            Image(systemName:"play.slash").font(.largeTitle)
                            Text(failure).font(.headline)
                            ForEach(screening.reasons.indices,id:\.self) { i in
                                Text(screening.reasons[i]).font(.footnote).foregroundStyle(.secondary)
                            }
                            Button("Повторить") { screening.retry() }.buttonStyle(.borderedProminent)
                        }.frame(maxWidth:.infinity).multilineTextAlignment(.center).padding(24)
                    }
                } else {
                    NativeVideoSurface(player:screening.player).accessibilityIdentifier("native-player")
                    if screening.waiting {
                        ProgressView(screening.loadingText).padding(14)
                            .background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:12))
                            .allowsHitTesting(false)
                    }
                }
            }
        }.background(Color.black)
         .onAppear {
             screening.start(urls:choices,resume:resume,probeUnverified:film.imported && film.nativeHeight == nil,save:{ if localDebugURL == nil { library.save(film,time:$0,total:$1) } },
                             end:{ if localDebugURL == nil { library.clear(film) } })
         }
         .onDisappear {
             screening.stop()
             try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
         }
         .onChange(of:phase) { p in if p != .active { screening.checkpoint() } }
    }
}

#if DEBUG
enum DebugVideo {
    static func localControl() -> URL? {
        guard let cache = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first,
              let data = Data(base64Encoded: """
AAAAIGZ0eXBpc29tAAACAGlzb21pc28yYXZjMW1wNDEAAAlRbW9vdgAAAGxtdmhkAAAAAAAAAAAAAAAAAAAD6AAAE4gAAQAAAQAA
AAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAwAA
A4t0cmFrAAAAXHRraGQAAAADAAAAAAAAAAAAAAABAAAAAAAAE4gAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAA
AAAAAAAAAAAAAABAAAAAAIAAAABIAAAAAAAkZWR0cwAAABxlbHN0AAAAAAAAAAEAABOIAAAAAAABAAAAAAMDbWRpYQAAACBtZGhk
AAAAAAAAAAAAAAAAAABAAAABQABVxAAAAAAALWhkbHIAAAAAAAAAAHZpZGUAAAAAAAAAAAAAAABWaWRlb0hhbmRsZXIAAAACrm1p
bmYAAAAUdm1oZAAAAAEAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAAm5zdGJsAAAAunN0c2QA
AAAAAAAAAQAAAKphdmMxAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAIAASABIAAAASAAAAAAAAAABFUxhdmM2MS4xOS4xMDEgbGli
eDI2NAAAAAAAAAAAAAAAGP//AAAAMGF2Y0MBQsAK/+EAGGdCwArbCC/lwEQAAAMABAAAAwBAPEibgAEABWjKgRLIAAAAEHBhc3AA
AAABAAAAAQAAABRidHJ0AAAAAAAAnFMAAAAAAAAAGHN0dHMAAAAAAAAAAQAAACgAAAgAAAAAFHN0c3MAAAAAAAAAAQAAAAEAAAAc
c3RzYwAAAAAAAAABAAAAAQAAAAEAAAABAAAAtHN0c3oAAAAAAAAAAAAAACgAAAi9AAACcgAAAhkAAAIwAAACaAAAAokAAAJRAAAC
LAAAAmAAAAHbAAACkAAAAf8AAAIkAAABzQAAAkAAAAH3AAACdQAAAjAAAAJuAAAB+QAAAlEAAAI/AAACfwAAAeoAAAKDAAAB4QAA
AlMAAAHrAAACNAAAAhwAAAJxAAAChAAAAsoAAAKCAAACaAAAAkQAAAKIAAAC1QAAAmgAAAIzAAAAsHN0Y28AAAAAAAAAKAAACoAA
ABWNAAAaAwAAHf8AACI+AAAmxgAAK0sAAC9wAAAzngAAOCoAADwRAABAZwAARJgAAEjIAABMkQAAUCgAAFQgAABYaQAAXL4AAGEi
AABlAwAAaZMAAG28AAByRgAAdk0AAHrGAAB+pAAAgvQAAIbtAACKYwAAjlMAAJLPAACXWwAAnDYAAKCzAAClOQAAqXgAAK3jAACy
6AAAt1MAAATxdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAgAAAAAAABOIAAAAAAAAAAAAAAABAQAAAAABAAAAAAAAAAAAAAAA
AAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAJGVkdHMAAAAcZWxzdAAAAAAAAAABAAATiAAABAAAAQAAAAAEaW1kaWEA
AAAgbWRoZAAAAAAAAAAAAAAAAAAAXcAAAdjAVcQAAAAAAC1oZGxyAAAAAAAAAABzb3VuAAAAAAAAAAAAAAAAU291bmRIYW5kbGVy
AAAABBRtaW5mAAAAEHNtaGQAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAA9hzdGJsAAAAfnN0
c2QAAAAAAAAAAQAAAG5tcDRhAAAAAAAAAAEAAAAAAAAAAAABABAAAAAAXcAAAAAAADZlc2RzAAAAAAOAgIAlAAIABICAgBdAFQAA
AAAAfp4AAH6eBYCAgAUTCFblAAaAgIABAgAAABRidHJ0AAAAAAAAfp4AAH6eAAAAIHN0dHMAAAAAAAAAAgAAAHYAAAQAAAAAAQAA
AMAAAABYc3RzYwAAAAAAAAAGAAAAAQAAAAEAAAABAAAAAgAAAAMAAAABAAAAEAAAAAIAAAABAAAAEQAAAAMAAAABAAAAHgAAAAIA
AAABAAAAHwAAAAMAAAABAAAB8HN0c3oAAAAAAAAAAAAAAHcAAAD/AAAA/QAAAKkAAACqAAAAswAAANIAAAB/AAAAoAAAAJsAAACo
AAAApQAAALkAAACxAAAAzAAAAJ8AAAC1AAAAlAAAALEAAAC3AAAAtAAAAIAAAACgAAAAvAAAAJ0AAACpAAAArgAAAJkAAADlAAAA
pgAAAMAAAACmAAAAqwAAAIoAAACRAAAAyAAAAJYAAADUAAAAswAAAKcAAACyAAAAtAAAALMAAACVAAAAsAAAAKcAAACXAAAAmQAA
ANEAAACkAAAAnQAAAJMAAACwAAAAoAAAANUAAACmAAAAtwAAAJkAAACaAAAAnQAAALEAAAC8AAAApQAAAN4AAACJAAAAzgAAAJMA
AACyAAAAngAAALsAAACZAAAAxAAAAMAAAAClAAAArAAAAKUAAACfAAAApwAAALcAAACXAAAArQAAALkAAACSAAAAwQAAALsAAAC6
AAAAiAAAAI4AAACYAAAArgAAAMsAAACSAAAArgAAAKkAAAClAAAAugAAAJsAAADMAAAAqgAAALgAAACjAAAAoAAAALkAAAC8AAAA
qQAAALkAAACYAAAAqgAAALYAAACLAAAAogAAAKwAAADBAAAAwwAAALIAAACrAAAApgAAAJUAAADlAAAABQAAALRzdGNvAAAAAAAA
ACkAAAmBAAATPQAAF/8AABwcAAAgLwAAJKYAAClPAAAtnAAAMZwAADX+AAA6BQAAPqEAAEJmAABGvAAASpUAAE7RAABSHwAAVpUA
AFqZAABfLAAAYxsAAGdUAABr0gAAcDsAAHQwAAB40AAAfKcAAID3AACE3wAAiSEAAIx/AACQxAAAlVMAAJolAACeuAAAoxsAAKd9
AACsAAAAsLgAALVQAAC5hgAAABpzZ3BkAQAAAHJvbGwAAAACAAAAAf//AAAAHHNiZ3AAAAAAcm9sbAAAAAEAAAB3AAAAAQAAAGF1
ZHRhAAAAWW1ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAG1kaXJhcHBsAAAAAAAAAAAAAAAALGlsc3QAAAAkqXRvbwAAABxkYXRhAAAA
AQAAAABMYXZmNjEuNy4xMDMAAAAIZnJlZQAAsYxtZGF03gIATGF2YzYxLjE5LjEwMQACPKxcagRNOXuJidzol74y1TJiSSdoe8AP
qX1H6l9R/5YCD1r1389+t/bf6cCHnUlnByaEkMBEgySHkYxsnQyNMBPS7aW8NKMGW3SjGoaJWqaCRdIKmB8z9S8V5i5J3FyTsbZu
auydvbF29icdYbF33q3C8axtisNiynHYnHWHHWGxVmxVmOjY6Njo2OjX6NflKpSqUmlKpSqUqlK4kokokokokokokokokokokoko
kokokokokokokokokokokokokokokokokokokokokokokokpwVFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFwAAACcAYF//9s3EXp
vebZSLeWLNgg2SPu73gyNjQgLSBjb3JlIDE2NCByMzEwOCAzMWUxOWY5IC0gSC4yNjQvTVBFRy00IEFWQyBjb2RlYyAtIENvcHls
ZWZ0IDIwMDMtMjAyMyAtIGh0dHA6Ly93d3cudmlkZW9sYW4ub3JnL3gyNjQuaHRtbCAtIG9wdGlvbnM6IGNhYmFjPTAgcmVmPTIg
ZGVibG9jaz0xOjA6MCBhbmFseXNlPTB4MToweDExMSBtZT1oZXggc3VibWU9NiBwc3k9MSBwc3lfcmQ9MS4wMDowLjAwIG1peGVk
X3JlZj0xIG1lX3JhbmdlPTE2IGNocm9tYV9tZT0xIHRyZWxsaXM9MSA4eDhkY3Q9MCBjcW09MCBkZWFkem9uZT0yMSwxMSBmYXN0
X3Bza2lwPTEgY2hyb21hX3FwX29mZnNldD0tMiB0aHJlYWRzPTIgbG9va2FoZWFkX3RocmVhZHM9MSBzbGljZWRfdGhyZWFkcz0w
IG5yPTAgZGVjaW1hdGU9MSBpbnRlcmxhY2VkPTAgYmx1cmF5X2NvbXBhdD0wIGNvbnN0cmFpbmVkX2ludHJhPTAgYmZyYW1lcz0w
IHdlaWdodHA9MCBrZXlpbnQ9MjUwIGtleWludF9taW49OCBzY2VuZWN1dD00MCBpbnRyYV9yZWZyZXNoPTAgcmNfbG9va2FoZWFk
PTMwIHJjPWNyZiBtYnRyZWU9MSBjcmY9MzAuMCBxY29tcD0wLjYwIHFwbWluPTAgcXBtYXg9NjkgcXBzdGVwPTQgaXBfcmF0aW89
MS40MCBhcT0xOjEuMDAAgAAABkVliIQvxCIq4MCF+AhWRAACADWoMMACl43yEj4XVf/gtx9yyTFV6w3/2qzHkaLiqbv8T4knIhzK
zX/YPFaGkNxn99dLowSOo+avUrjBoyiXq9QdRE0UPsf3yg4qLqoTN/vgQABIBhSYQAvQAEACfYkQuGZeLpHBrnLz+Qef/7DBcQpR
tTADryiohV4BDSpzvWBEM/+/FBWY6NFURWIjg1xFPAQkyDJWoBpaJln7v/8V8B8ACl5jyNFx1N/+pdGEiqLmrwZlZGhpq9Q3RKD5
f/bOTJxmkHUGuU+HqlcYaIojtXnEzRGJUHVQ1xqC5r/bAYzCAAIAKYGwlB388VtMN4PgYTqhT//vyuDvhzf/vwCDi0hHYpGYJMAP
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
TQcEJyuAQAOKk1Zhc9ipwADqN5EWRIkZAkbQqLRK5xm64f/2vH//q9xNTfVZLZdSt8MVEx/yKCIDImQMDRgawtuiOR7fBYxkxYb/
8j/U/kZkDAwMzlKZYtIyyo2EcICikwq0cqMZA2qqxRFxZPbT9FUOBGtbrquQrR4m5PByywEOIfZYln06MYk5kVEn27l1q3oPPVUL
PTP4l1oxDqgFHXj4xMVwA5jkp1mlYAELGcQHDmlfeMJUoisUOzOoA1+4wWWwZIZ499LFziYEGZtetReESYWYtFT7+U1N8AD2N5EW
RCDLQiLQmlWYmuT/0/P/8eQua74nOpMiZWntu8CmXQmKtTTBPynTJ5ZWm+lIiXUh1QoN5+UhIScmmmtbZG3DZFa3r9XwlS0yMnAc
OEhtnGJCykbtfL+WSMiExNJmy8PjPHeV560iJwnRWS0+KDWnRHQ2S00+h57LykK14U+ovY30SC+oBu0nV3qycUxLSnFrer6K67Ri
CyoNorasgXmFEbLiSIs4AAACfkGaIN5Pf/CuXH7u6IFl4CEYc7Tds53g2//hYu5+eT8xahKp4QW63VvU/IFI7p/w5xcFYXAfG5no
EwJHvJHf5/4b4dyXKnqnM/k+sI84TBgbDa53ADM/tFV/gBMybSl6U5flpc/FTWOkfyfAYiY454fJgm2n6cPMvO3eD2/Kf359fCf6
p9RHBLNdgxduOEBxC5MW6r+GEcKDqEPnW1J6/pHr/p/mm5IVO2smai9AwDC+LGyjVFvX+HFAQOjKva/007+HyhCALH5NEkz8Amvb
QPHXjAQhcrjbufe9eH+Df+YRxx8OpPf1FrrXAwoMEhJ3rBDD1j7d5sPgGocePFAAN4e97/cIIBKEAcAHi+oI1Le4I/efgEWmcLvh
wZAAe3NFXmr7haiRVmYP9CIkGf/llgiI+X5bVujdDT54hoHS/8awiGyQYceexH3H0es8a3G9vu8i9G2YdLbpubfUKp6WpkuV4fBY
GJcBttAoPK20fCQ0IFTeAK2g6US8GIWSfd5wkLEwv81eqhX2CIkNPeLsKz3Cx4oxXPgHDWIggD2BES7H/WBug/CIaLeFFRAkWx6f
Yzcv2b/+GIoGDSkHkU5MEAALAVBAuRvAcMgPaSwACy68AKc2jIBJVe5vwQA9D5PAe75rWWGFA420Ci0BAFH4ZRwT3NaNJjwyC18B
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
tG7Ru0btG7Ru0bmDZg3nlnlnlnlnlwEYgbRw
""".replacingOccurrences(of:"\n",with:"")) else { return nil }
        do {
            try FileManager.default.createDirectory(at:cache,withIntermediateDirectories:true)
            let url = cache.appendingPathComponent("sidex-local-control.mp4")
            try data.write(to:url,options:.atomic)
            return url
        } catch { return nil }
    }
}
#endif
