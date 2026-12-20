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
    private var voices = [String]()
    private func route(_ index: Int) -> [Int] {
        StreamRoute.order(count:sources.count,startingAt:index).filter {
            voices.count != sources.count || voices[$0] == voices[index]
        }
    }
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

    func start(urls: [URL], voices: [String], resume: Double, probeUnverified: Bool, save: @escaping (Double, Double) -> Void, end: @escaping () -> Void) {
        stop()
        sources = urls; self.voices = voices; position = StreamRoute.resumeTime(resume,duration:.nan)
        preferredIndex = 0; order = route(0)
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
        if !probeUnverified {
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
        order = route(selected)
        open()
    }
    func retry() {
        checkpoint(); wantsPlay = true; finished = false; trace = []
        order = route(preferredIndex)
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
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var screening = Screening()
    private var choices: [URL] { film.playbackURLs(prefer4K:prefer4K) }
    @State private var sizes: [Int:String] = [:]
    @State private var limits: [CGSize] = []
    @State private var limit = CGSize.zero

    @State private var audioGroup: AVMediaSelectionGroup?
    @State private var chosen: AVMediaSelectionOption?
    private var voices: [String] {
        guard let labels = film.voices, labels.count == choices.count else { return [] }
        return labels
    }
    private var active: Int { screening.activeSource ?? 0 }
    private var activeVoice: String { voices.isEmpty ? "" : voices[active] }
    private var qualityIndices: [Int] {
        choices.indices.filter { voices.isEmpty || voices[$0] == activeVoice }
    }
    private var languages: [String] {
        var seen = Set<String>()
        return voices.filter { seen.insert($0).inserted }
    }
    private func switchVoice(_ label: String) {
        let options = voices.indices.filter { voices[$0] == label }
        if let index = options.first(where:{ sizes[active] != nil && sizes[$0] == sizes[active] }) ?? options.first {
            screening.selectSource(index)
        }
    }
    private func readAudio() async {
        audioGroup = nil
        chosen = nil
        guard let item = screening.player.currentItem,
              let group = try? await item.asset.loadMediaSelectionGroup(for:.audible),
              !Task.isCancelled, screening.player.currentItem === item else { return }
        audioGroup = group
        chosen = item.currentMediaSelection.selectedMediaOption(in:group)
    }
    private var soundMenu: some View {
        Menu {
            ForEach(languages,id:\.self) { label in
                Button { switchVoice(label) } label: {
                    if label == activeVoice { Label(label,systemImage:"checkmark") }
                    else { Text(label) }
                }
            }
            if let group = audioGroup, group.options.count > 1 {
                ForEach(group.options.indices,id:\.self) { i in
                    let option = group.options[i]
                    Button {
                        guard let item = screening.player.currentItem else { return }
                        item.select(option,in:group)
                        chosen = item.currentMediaSelection.selectedMediaOption(in:group)
                    } label: {
                        if chosen == option { Label(option.displayName,systemImage:"checkmark") }
                        else { Text(option.displayName) }
                    }
                }
            }
        } label: { Label("Озвучка",systemImage:"speaker.wave.2").font(.caption.bold()) }
    }

    private func readFormats() async {
        limits = []
        limit = .zero
        guard let index = screening.activeSource, choices.indices.contains(index) else { return }
        if choices[index].pathExtension.lowercased() == "m3u8" {
            let asset = AVURLAsset(url:choices[index])
            guard let variants = try? await asset.load(.variants), !Task.isCancelled else { return }
            for variant in variants {
                if let size = variant.videoAttributes?.presentationSize, size.height > 0,
                   size.width > 0, !limits.contains(size) { limits.append(size) }
            }
            limits.sort { $0.height > $1.height }
        }
        for i in choices.indices where choices[i].pathExtension.lowercased() == "mp4" && sizes[i] == nil {
            if Task.isCancelled { return }
            let asset = AVURLAsset(url:choices[i])
            guard let tracks = try? await asset.loadTracks(withMediaType:.video),
                  let track = tracks.first, let size = try? await track.load(.naturalSize),
                  size.width > 0, size.height > 0, !Task.isCancelled else { continue }
            sizes[i] = "\(Int(size.width))×\(Int(size.height))"
        }
    }

    private func setLimit(_ size: CGSize) {
        screening.player.currentItem?.preferredMaximumResolution = size
        limit = size
    }
    private var sourceMenu: some View {
        Menu {
            if limits.count > 1 && screening.player.currentItem != nil {
                Section("Предел качества HLS") {
                    Button(limit == .zero ? "✓ Авто" : "Авто") { setLimit(.zero) }
                    ForEach(limits.indices,id:\.self) { i in
                        let size = limits[i]
                        Button((limit == size ? "✓ " : "") + "До \(Int(size.width))×\(Int(size.height))") {
                            setLimit(size)
                        }
                    }
                }
            }
            ForEach(qualityIndices,id:\.self) { i in
                Button { screening.selectSource(i) } label: {
                    let label = sizes[i] ?? "Источник \(i+1) · \(choices[i].pathExtension.uppercased())"
                    if screening.activeSource == i { Label(label,systemImage:"checkmark") }
                    else { Text(label) }
                }
            }
        } label: { Label("Качество",systemImage:"arrow.left.arrow.right").font(.caption.bold()) }
    }
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text(film.title).font(.headline).lineLimit(1); Spacer()

                Button { dismiss() } label: { Image(systemName:"xmark.circle.fill").font(.title2).foregroundStyle(.secondary) }
                    .accessibilityLabel("Закрыть плеер")
            }.padding()
            HStack(spacing:18) {
                if qualityIndices.count > 1 || limits.count > 1 { sourceMenu }
                else if let size = sizes[active] { Text(size).font(.caption) }
                if languages.count > 1 || (audioGroup?.options.count ?? 0) > 1 { soundMenu }
                else if let option = audioGroup?.options.first { Text(option.displayName).font(.caption) }
            }.padding(.bottom,8)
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
             screening.start(urls:choices,voices:voices,resume:resume,probeUnverified:film.imported && film.nativeHeight == nil,save:{ library.save(film,time:$0,total:$1) },
                             end:{ library.clear(film) })
         }
         .task(id:screening.waiting) {
             if !screening.waiting { await readAudio() }
             else { audioGroup = nil }
         }
         .task(id:screening.activeSource) { await readFormats() }
         .onDisappear {
             screening.stop()
             try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
         }
         .onChange(of:phase) { p in if p != .active { screening.checkpoint() } }
#if DEBUG && targetEnvironment(simulator)
         .task {
             if ProcessInfo.processInfo.environment["SIDEX_TEST_FEED"] != nil {
                 await screening.checkPlayback(episode:film.series != nil, ard:film.voices != nil)
             }
         }
#endif
    }
}


#if DEBUG && targetEnvironment(simulator)
extension Screening {
    func checkPlayback(episode: Bool, ard: Bool) async {
        if ard {
            await checkARD()
            return
        }
        let midpoint = episode ? 742.0 : 2029.0
        let duration = episode ? 1486.0 : 4058.0
        let report = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("playback.txt")
        var samples = [String]()
        func record(_ status: String) {
            let text = ([status] + samples + reasons).joined(separator:" ") + "\n"
            try? text.write(to:report,atomically:true,encoding:.utf8)
        }
        for stage in 0...(episode ? 1 : 2) {
            if stage == 1 {
                guard await player.seek(to:CMTime(seconds:midpoint,preferredTimescale:600),
                                        toleranceBefore:.zero,toleranceAfter:.zero) else {
                    record("FAIL seek"); return
                }
            }
            if stage == 2 { selectSource(1) }
            let target = stage == 0 ? 0.0 : midpoint
            let height = stage == 2 ? 240 : 480
            var anchor: Double?
            var passed = false
            for _ in 0..<180 {
                try? await Task.sleep(nanoseconds:250_000_000)
                if Task.isCancelled { return }
                if failure != nil { break }
                let now = player.currentTime().seconds
                guard let current = player.currentItem, abs(current.duration.seconds - duration) < 2,
                      current.presentationSize.height == CGFloat(height),
                      player.timeControlStatus == .playing, !waiting,
                      now >= target - 1, now < target + 20 else { continue }
                if let first = anchor, now - first >= 1.5 {
                    samples.append("\(height)p \(first)->\(now)")
                    passed = true
                    break
                }
                if anchor == nil { anchor = now }
            }
            if !passed { record("FAIL stage \(stage) \(loadingText)"); return }
        }
        record("PASS")
    }
}
#endif
#if DEBUG && targetEnvironment(simulator)
extension Screening {
    func checkARD() async {
        let report = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("playback.txt")
        var notes = [String]()
        func finish(_ state: String) {
            let text = ([state] + notes + reasons).joined(separator:" ") + "\n"
            try? text.write(to:report,atomically:true,encoding:.utf8)
        }
        guard let alternate = voices.firstIndex(of:"Оригинал"), alternate > 1 else { finish("FAIL no original"); return }
        let low = alternate - 1
        let expected = [0,low,voices.lastIndex(of:"Оригинал")!]
        var previous = 0.0
        var heights = [Int]()
        for index in expected {
            if index != 0 { selectSource(index) }
            var passed = false
            for _ in 0..<160 {
                try? await Task.sleep(nanoseconds:250_000_000)
                if Task.isCancelled { return }
                if failure != nil { break }
                let time = player.currentTime().seconds
                guard let current = player.currentItem, current.duration.seconds >= 4195,
                      player.timeControlStatus == .playing, activeSource == index, !waiting,
                      let asset = current.asset as? AVURLAsset,
                      asset.url.lastPathComponent == sources[index].lastPathComponent,
                      time > previous + 2, time < previous + 12, current.presentationSize.height > 0 else { continue }
                let height = Int(current.presentationSize.height)
                notes.append("\(voices[index]) \(height)p \(time)s")
                heights.append(height)
                previous = time
                passed = true
                break
            }
            if !passed { finish("FAIL ARD index \(index)"); return }
        }
        finish(heights[0] != heights[1] && heights[1] == heights[2] ? "PASS ARD" : "FAIL resolution")
    }
}
#endif
