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

    @Published private(set) var alternateQuality = false
    @Published private(set) var readyID: Int?
    private var watch: NSKeyValueObservation?
    private var control: NSKeyValueObservation?
    private var clock: Any?
    private var observers: [NSObjectProtocol] = []
    private var item: AVPlayerItem?
    private var sources: [URL] = []
    private var mirrors: [URL] = []
    private var server = 0
    private var standby: AVURLAsset?
    @Published private(set) var elapsed = 0
    @Published private(set) var canSwitchServer = false
#if DEBUG && targetEnvironment(simulator)
    private var startedAt = 0.0
#endif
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

    func start(urls: [URL], mirrors: [URL], voices: [String], preferredVoice: String, heights: [Int], preferredHeight: Int, resume: Double, probeUnverified: Bool, save: @escaping (Double, Double) -> Void, end: @escaping () -> Void) {
        stop()
#if DEBUG && targetEnvironment(simulator)
        startedAt = timeNow
#endif
        self.mirrors = urls.count == 1 ? mirrors : []
        server = 0
        sources = urls; self.voices = voices; position = StreamRoute.resumeTime(resume,duration:.nan)
        let first = StreamRoute.startIndex(voices:voices,preferred:preferredVoice)
        let options = urls.indices.filter { voices.isEmpty || voices[$0] == voices[first] }
        preferredIndex = StreamRoute.preferredSource(indices:options,heights:heights,target:preferredHeight) ?? first
        order = route(preferredIndex)
        finished = false; wantsPlay = true; onSave = save; onFinish = end; trace = []
        self.probeUnverified = probeUnverified
        try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        open()
    }

    private func open(prepared: AVURLAsset? = nil) {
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
        readyID = nil
        alternateQuality = index != preferredIndex
        activeSource = index; failure = nil; reasons = []; waiting = true
        elapsed = 0
        canSwitchServer = server < mirrors.count
        let source = canSwitchServer ? mirrors[server] : sources[index]
        currentHost = source.host ?? "Локальный тест"
        loadingText = "Проверяем источник \(index + 1)…"
        if canSwitchServer {
            install(source,generation:token,prepared:prepared)
            if server + 1 < mirrors.count {
                // Start the alternate only if the primary is still fetching metadata.
                loadJob = Task { [weak self] in
                    try? await Task.sleep(nanoseconds:3_000_000_000)
                    guard !Task.isCancelled, let self, self.generation == token,
                          self.item?.status == .unknown else { return }
                    let alternate = AVURLAsset(url:self.mirrors[self.server+1])
                    self.standby = alternate
                    guard let d = try? await alternate.load(.duration), d.seconds > 0,
                          !Task.isCancelled, self.generation == token,
                          self.item?.status == .unknown else { return }
                    self.standby = nil
                    self.server += 1
                    self.open(prepared:alternate)
                }
            }
            return
        }
        if !probeUnverified || !mirrors.isEmpty {
            install(source,generation:token)
            if mirrors.isEmpty && sources.count == 1 && source.host == "archive.org" {
                loadJob = Task { [weak self] in
                    try? await Task.sleep(nanoseconds:3_000_000_000)
                    guard !Task.isCancelled, self?.item?.status == .unknown,
                          let alternatives = try? await ArchiveServers.lookup(source),
                          !alternatives.isEmpty, !Task.isCancelled, let self,
                          self.generation == token, self.item?.status == .unknown else { return }
                    self.mirrors = [source] + alternatives
                    self.canSwitchServer = true
                }
            }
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

    private func install(_ url: URL, generation token: Int, prepared: AVURLAsset? = nil) {
        monitor?.cancel()
        openingAt = timeNow
        loadingText = "Подключаем видео…"
        if canSwitchServer { loadingText = "Сервер \(server+1) · Подключаем видео…" }
        let media = AVPlayerItem(asset:prepared ?? AVURLAsset(url:url))
        if url.pathExtension.lowercased() == "mp4" { media.preferredForwardBufferDuration = 5 }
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
                if self.waiting && !self.moving { self.elapsed = Int(self.timeNow - self.openingAt) }
                if let failure = self.player.error {
                    self.fail(PlaybackFailure.label(failure)); return
                }
                if let asked = self.playAskedAt, !self.moving {
                    let seconds = self.timeNow - asked
                    if seconds >= 4 && !self.triedImmediate {
                        self.triedImmediate = true
                        self.loadingText = "Пробуем начать с меньшим буфером…"
                        self.player.playImmediately(atRate:1)
                    }
                    if seconds >= (self.canSwitchServer ? 10 : 24) {
                        self.fail("плеер получил файл, но не начал воспроизведение вовремя"); return
                    }
                } else if self.playAskedAt == nil && self.waiting && self.timeNow - self.openingAt >= (self.canSwitchServer && self.item?.status == .unknown ? 12 : 30) {
                    self.fail("видео слишком долго не становится готовым к запуску."); return
                }
                if let stalled = self.stalledAt, self.timeNow - stalled >= 23 {
                    self.fail("воспроизведение остановилось на буферизации."); return
                }
            }
        }
    }

    private func prepare(_ media: AVPlayerItem, generation token: Int) {
        standby?.cancelLoading(); standby = nil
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
        readyID = generation
        readyForUser = true
        let current = player.currentTime().seconds
        playAnchor = current.isFinite ? current : 0
        if wantsPlay {
            playAskedAt = timeNow
            loadingText = "Буферизация перед стартом…"
            if !mirrors.isEmpty { player.playImmediately(atRate:1) }
            else { player.play() }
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
        if server < mirrors.count {
            server += 1
            open()
            return
        }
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
    func nextServer() {
        guard waiting, server < mirrors.count else { return }
        checkpoint()
        server += 1
        open()
    }
    func retry() {
        server = 0
        checkpoint(); wantsPlay = true; finished = false; trace = []
        order = route(preferredIndex)
        open()
    }

    private func clearObservers() {
        standby?.cancelLoading(); standby = nil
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
#if DEBUG && targetEnvironment(simulator)
    @MainActor static var firstFrame: Double?
    final class Coordinator { var observation: NSKeyValueObservation? }
    func makeCoordinator() -> Coordinator { Coordinator() }
#endif
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
#if DEBUG && targetEnvironment(simulator)
        Self.firstFrame = nil
        context.coordinator.observation = controller.observe(\.isReadyForDisplay, options:[.new]) { view, _ in
            guard view.isReadyForDisplay else { return }
            let now = ProcessInfo.processInfo.systemUptime
            Task { @MainActor in
                if NativeVideoSurface.firstFrame == nil { NativeVideoSurface.firstFrame = now }
            }
        }
#endif
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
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
    @State private var resolved: Film?
    private var needsLookup: Bool {
        film.sourcePage == "https://archive.org/details/takopii-no-genzai-01-topaz-hdr" && film.episode != nil
    }
    var body: some View {
        if let ready = resolved ?? (needsLookup ? nil : film) {
            NativeScreen(film:ready,resume:resume,prefer4K:prefer4K)
        } else {
            VStack(spacing:18) {
                ProgressView("Получаем озвучки…")
                Button("Смотреть из архива") { resolved = film }
                Button("Закрыть") { dismiss() }
            }.task {
                let info = try? await Online.detail(10026)
                if !Task.isCancelled && resolved == nil {
                    resolved = info?.videos(local:library.films).first(where:{ $0.id == film.id }) ?? film
                }
            }
        }
    }
}

private struct NativeScreen: View {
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

    @AppStorage("SidexPlayer.preferredRussianStudio") private var preferredVoice = ""
    @AppStorage("SidexPlayer.preferredHeight") private var preferredHeight = 0
    private var heights: [Int] {
        guard let values = film.heights, values.count == choices.count else { return [] }
        return values
    }
    private func qualityLabel(_ i: Int) -> String {
        if heights.indices.contains(i) { return "\(heights[i])p" }
        return sizes[i] ?? "Источник \(i+1) · \(choices[i].pathExtension.uppercased())"
    }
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
        let sameSize = options.first { sizes[active] != nil && sizes[$0] == sizes[active] }
        let target = preferredHeight > 0 ? preferredHeight : (heights.indices.contains(active) ? heights[active] : 0)
        if let index = sameSize ?? StreamRoute.preferredSource(indices:options,heights:heights,target:target) {
            preferredVoice = label
            screening.selectSource(index)
        }
    }
    private func audioOptions(_ group: AVMediaSelectionGroup) -> [AVMediaSelectionOption] {
        let matches = group.options.filter { option in
            let code = option.extendedLanguageTag ?? option.locale?.identifier ?? ""
            return ["ru","rus"].contains(code.lowercased().split(whereSeparator:{ $0 == "-" || $0 == "_" }).first.map(String.init) ?? "")
        }
        return matches.isEmpty ? group.options : matches
    }
    private func audioName(_ option: AVMediaSelectionOption, in group: AVMediaSelectionGroup) -> String {
        let options = audioOptions(group)
        guard let i = options.firstIndex(of:option) else { return option.displayName }
        if let labels = film.russianTracks, labels.count == options.count { return labels[i] }
        let repeated = options.filter { $0.displayName == option.displayName }.count > 1
        return repeated ? "\(option.displayName) · \(i+1)" : option.displayName
    }
    private var audioTitle: String {
        if let group = audioGroup, let option = chosen, audioOptions(group).count > 1 {
            return audioName(option,in:group)
        }
        return activeVoice.isEmpty ? "Озвучка" : activeVoice
    }
    private func readAudio() async {
        audioGroup = nil
        chosen = nil
        guard let item = screening.player.currentItem,
              let group = try? await item.asset.loadMediaSelectionGroup(for:.audible),
              !Task.isCancelled, screening.player.currentItem === item else { return }
        audioGroup = group
        let russian = audioOptions(group)
        let current = item.currentMediaSelection.selectedMediaOption(in:group)
        if let match = russian.first(where:{ audioName($0,in:group) == preferredVoice }) ?? russian.first,
           current != match {
            item.select(match,in:group)
        }
        chosen = item.currentMediaSelection.selectedMediaOption(in:group)
    }
    private var soundMenu: some View {
        Menu {
            ForEach(languages.count > 1 ? languages : [],id:\.self) { label in
                Button { switchVoice(label) } label: {
                    if label == activeVoice { Label(label,systemImage:"checkmark") }
                    else { Text(label) }
                }
            }
            if let group = audioGroup, audioOptions(group).count > 1 {
                ForEach(audioOptions(group).indices,id:\.self) { i in
                    let option = audioOptions(group)[i]
                    let name = audioName(option,in:group)
                    Button {
                        guard let item = screening.player.currentItem else { return }
                        preferredVoice = name
                        item.select(option,in:group)
                        chosen = item.currentMediaSelection.selectedMediaOption(in:group)
                    } label: {
                        if chosen == option { Label(name,systemImage:"checkmark") }
                        else { Text(name) }
                    }
                }
            }
        } label: { Label(audioTitle,systemImage:"speaker.wave.2").font(.caption.bold()).lineLimit(1) }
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
        if !heights.isEmpty { return }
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
                Button {
                    if heights.indices.contains(i) { preferredHeight = heights[i] }
                    screening.selectSource(i)
                } label: {
                    let label = qualityLabel(i)
                    if screening.activeSource == i { Label(label,systemImage:"checkmark") }
                    else { Text(label) }
                }
            }
        } label: { Label(choices.indices.contains(active) ? qualityLabel(active) : "Качество",systemImage:"slider.horizontal.3").font(.caption.bold()) }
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
                else if heights.indices.contains(active) { Text(qualityLabel(active)).font(.caption) }
                else if let size = sizes[active] { Text(size).font(.caption) }
                if languages.count > 1 || (audioGroup.map { audioOptions($0).count } ?? 0) > 1 { soundMenu }
                else if !activeVoice.isEmpty { Text(activeVoice).font(.caption) }
                else if let option = audioGroup?.options.first { Text(option.displayName).font(.caption) }
            }.padding(.bottom,8)
            if screening.alternateQuality && !screening.waiting && screening.failure == nil {
                Text("Выбранный вариант недоступен. Включён запасной источник той же озвучки.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
            }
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
                        VStack(spacing:10) {
                            ProgressView(screening.loadingText)
                            if screening.elapsed >= 3 && screening.readyID == nil {
                                if screening.canSwitchServer {
                                    Button("Другой сервер") { screening.nextServer() }
                                        .buttonStyle(.bordered)
                                } else {
                                    Text("Ожидание · \(screening.elapsed) с").font(.caption.monospacedDigit())
                                }
                            }
                        }.padding(14).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:12))
                    }
                }
            }
        }.background(Color.black)
         .statusBarHidden(true)
         .persistentSystemOverlays(.hidden)
         .onAppear {
             screening.start(urls:choices,mirrors:film.playbackMirrors,voices:voices,preferredVoice:preferredVoice,heights:heights,preferredHeight:preferredHeight,resume:resume,probeUnverified:film.imported && film.nativeHeight == nil,save:{ library.save(film,time:$0,total:$1) },
                             end:{ library.clear(film) })
         }
         .task(id:screening.readyID) {
             if screening.readyID != nil {
                 // Request rotation after the cover presentation, once the item is ready.
                 try? await Task.sleep(nanoseconds:350_000_000)
                 guard !Task.isCancelled else { return }
                 CinemaOrientation.playback(true)
                 await readAudio()
             }
             else { audioGroup = nil }
         }
         .task(id:screening.activeSource) { await readFormats() }
         .onDisappear {
             CinemaOrientation.playback(false)
             screening.stop()
             try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
         }
         .onChange(of:phase) { p in if p != .active { screening.checkpoint() } else if screening.readyID != nil { CinemaOrientation.playback(true) } }
#if DEBUG && targetEnvironment(simulator)
         .task {
             if ProcessInfo.processInfo.environment["SIDEX_TEST_FEED"] != nil {
                 await screening.checkPlayback(episode:film.series != nil)
             }
         }
#endif
    }
}


#if DEBUG && targetEnvironment(simulator)
extension Screening {
    func checkPlayback(episode: Bool) async {
        let fixture = ProcessInfo.processInfo.environment["SIDEX_TEST_FEED"] ?? ""
        let steps: [(source:Int, height:Int, duration:Double)]
        let midpoint: Double
        switch fixture {
        case "online":
            steps = [(0,1080,2267),(0,1080,2267),(1,720,2267),(3,1080,2267)]
            midpoint = 420
        case "spider":
            steps = [(0,384,7273),(0,384,7273)]
            midpoint = 3600
        case "cinema":
            steps = [(0,480,6582),(0,480,6582),(1,480,6514),(0,480,6582)]
            midpoint = 420
        case "anime":
            steps = [(0,1080,1757),(0,1080,1757),(1,480,1757),(0,1080,1757)]
            midpoint = 420
        case "fullhd":
            steps = [(0,1080,6712),(0,1080,6712)]
            midpoint = 3300
        case "postal":
            steps = [(0,480,6138),(0,480,6138),(1,1080,6138)]
            midpoint = 420
        default:
            steps = episode ? [(0,480,1486),(0,480,1486)] : [(0,480,4058),(0,480,4058),(1,240,4058)]
            midpoint = episode ? 742 : 2029
        }
        let report = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("playback.txt")
        var samples = [String]()
        func record(_ status: String) {
            let text = ([status] + samples + reasons).joined(separator:" ") + "\n"
            try? text.write(to:report,atomically:true,encoding:.utf8)
        }
        for (stage,step) in steps.enumerated() {
            if stage == 1 {
                guard await player.seek(to:CMTime(seconds:midpoint,preferredTimescale:600),
                                        toleranceBefore:.zero,toleranceAfter:.zero) else {
                    record("FAIL seek"); return
                }
            }
            if stage >= 2 { selectSource(step.source) }
            let duration = step.duration
            let height = step.height
            let target = stage == 0 ? 0.0 : midpoint

            var anchor: Double?
            var passed = false
            for _ in 0..<180 {
                try? await Task.sleep(nanoseconds:250_000_000)
                if Task.isCancelled { return }
                if failure != nil { break }
                let now = player.currentTime().seconds
                guard activeSource == step.source, let current = player.currentItem, abs(current.duration.seconds - duration) < 2,
                      current.presentationSize.height == CGFloat(height),
                      player.timeControlStatus == .playing, !waiting,
                      now >= target - 1, now < target + 40 else { continue }
                if let first = anchor, now - first >= 1.5 {
                    if ["online","spider","cinema","fullhd","anime","postal"].contains(fixture) {
                        guard current.tracks.contains(where:{ $0.isEnabled && $0.assetTrack?.mediaType == .audio }) else {
                            record("FAIL audio"); return
                        }
                        samples.append(voices[step.source])
                    }
                    if stage == 0, fixture == "spider" {
                        guard let frame = NativeVideoSurface.firstFrame else { continue }
                        samples.append("firstFrame=\(Int((frame-startedAt)*1000))ms")
                    }
                    if fixture == "postal", stage == 2 {
                        guard let group = try? await current.asset.loadMediaSelectionGroup(for:.audible) else {
                            record("FAIL missing group"); return
                        }
                        let ru = group.options.filter { ($0.extendedLanguageTag ?? $0.locale?.identifier ?? "").hasPrefix("ru") }
                        guard ru.count == 2 else { record("FAIL missing Russian tracks"); return }
                        current.select(ru[1],in:group)
                        try? await Task.sleep(nanoseconds:2_000_000_000)
                        guard current.currentMediaSelection.selectedMediaOption(in:group) == ru[1],
                              player.currentTime().seconds > now else { record("FAIL audio switch"); return }
                    }
                    samples.append("\(height)p \(first)->\(now)")
                    passed = true
                    break
                }
                if anchor == nil {
                    anchor = now
                    if stage == 0 { samples.append("start=\(Int((timeNow-startedAt)*1000))ms \(currentHost)") }
                }
            }
            if !passed { record("FAIL stage \(stage) \(loadingText)"); return }
        }
        record("PASS")
    }
}
#endif
