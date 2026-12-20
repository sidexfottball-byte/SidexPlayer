import SwiftUI
import AVKit
import AVFoundation

@MainActor final class Screening: ObservableObject {
    let player = AVPlayer()
    @Published var failure: String?
    @Published var waiting = true
    @Published private(set) var activeSource: Int?
    private var watch: NSKeyValueObservation?
    private var clock: Any?
    private var ends: NSObjectProtocol?
    private var fails: NSObjectProtocol?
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
    private var timeout: Task<Void, Never>?
    func start(urls: [URL], resume: Double, save: @escaping (Double, Double) -> Void, end: @escaping () -> Void) {
        stop()
        sources = urls; position = StreamRoute.resumeTime(resume, duration: .nan)
        preferredIndex = 0; order = StreamRoute.order(count: urls.count, startingAt: 0)
        finished = false; wantsPlay = true; onSave = save; onFinish = end
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        open()
    }
    private func open() {
        clearObservers(); generation += 1
        let token = generation
        player.pause()
        guard let index = order.first, sources.indices.contains(index) else {
            activeSource = nil; item = nil; player.replaceCurrentItem(with: nil)
            waiting = false; failure = "Не удалось загрузить фильм. Проверь интернет или выбери другой источник."
            return
        }
        activeSource = index; failure = nil; waiting = true
        let media = AVPlayerItem(url: sources[index])
        item = media; player.replaceCurrentItem(with: media)
        watch = media.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            let status = observed.status
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                if status == .failed { self.next(); return }
                if status == .readyToPlay {
                    let seconds = StreamRoute.resumeTime(self.position, duration: observed.duration.seconds)
                    if seconds > 0 {
                        let time = CMTime(seconds: seconds, preferredTimescale: 600)
                        let tolerance = CMTime(seconds: 0.25, preferredTimescale: 600)
                        self.player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] done in
                            Task { @MainActor in
                                guard let self, self.generation == token else { return }
                                if done { self.finishLoading() } else { self.next() }
                            }
                        }
                    } else { self.finishLoading() }
                }
            }
        }
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 4, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in guard let self, self.generation == token else { return }; self.checkpoint() }
        }
        ends = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: media, queue: .main) { [weak self] _ in
            Task { @MainActor in guard let self, self.generation == token else { return }; self.finished = true; self.onFinish?() }
        }
        fails = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: media, queue: .main) { [weak self] _ in
            Task { @MainActor in guard let self, self.generation == token else { return }; self.next() }
        }
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 35_000_000_000)
            guard !Task.isCancelled, let self, self.generation == token, self.waiting else { return }
            self.next()
        }
    }
    private func finishLoading() {
        timeout?.cancel(); waiting = false
        if wantsPlay { player.play() }
    }
    func checkpoint() {
        guard let item, !finished, !waiting else { return }
        let t = player.currentTime().seconds, d = item.duration.seconds
        if t.isFinite && t >= 0 {
            position = t
            if d.isFinite && t >= 5 && d > 0 { onSave?(t,d) }
        }
    }
    private func next() {
        checkpoint()
        if !order.isEmpty { order.removeFirst() }
        open()
    }
    func selectSource(_ selected: Int) {
        guard sources.indices.contains(selected), selected != activeSource else { return }
        if !waiting && failure == nil { wantsPlay = player.timeControlStatus != .paused || finished }
        checkpoint()
        if finished { position = 0; finished = false }
        preferredIndex = selected
        order = StreamRoute.order(count: sources.count, startingAt: selected)
        open()
    }
    func retry() {
        checkpoint(); wantsPlay = true
        order = StreamRoute.order(count: sources.count, startingAt: preferredIndex)
        open()
    }
    private func clearObservers() {
        timeout?.cancel(); timeout = nil; watch?.invalidate(); watch = nil
        if let clock { player.removeTimeObserver(clock); self.clock = nil }
        if let ends { NotificationCenter.default.removeObserver(ends); self.ends = nil }
        if let fails { NotificationCenter.default.removeObserver(fails); self.fails = nil }
    }
    func stop() {
        checkpoint(); generation += 1; clearObservers(); player.pause(); player.replaceCurrentItem(with: nil)
        item = nil; activeSource = nil; onSave = nil; onFinish = nil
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
    private var choices: [URL] { film.playbackURLs(prefer4K: prefer4K) }
    private var sourceMenu: some View {
        Menu {
            ForEach(choices.indices, id: \.self) { i in
                Button { screening.selectSource(i) } label: {
                    let label = StreamRoute.label(for: choices[i], index: i)
                    if screening.activeSource == i { Label(label, systemImage: "checkmark") }
                    else { Text(label) }
                }
            }
        } label: {
            Label("Другой источник", systemImage: "arrow.left.arrow.right").font(.caption.bold())
        }
        .accessibilityHint("Переключает видео того же фильма, не сбрасывая время просмотра")
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text(film.title).font(.headline).lineLimit(1); Spacer()
                if choices.count > 1 { sourceMenu }
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary) }.accessibilityLabel("Закрыть плеер")
            }.padding()
            ZStack {
                Color.black
                if let failure = screening.failure {
                    VStack(spacing: 15) { Image(systemName: "wifi.exclamationmark").font(.largeTitle); Text(failure).multilineTextAlignment(.center); Button("Повторить") { screening.retry() }.buttonStyle(.borderedProminent) }.padding()
                } else {
                    VideoPlayer(player: screening.player)
                    if screening.waiting { ProgressView("Загрузка фильма…").padding(14).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12)).allowsHitTesting(false) }
                }
            }
        }.background(Color.black).onAppear {
            screening.start(urls: choices, resume: resume, save: { library.save(film, time: $0, total: $1) }, end: { library.clear(film) })
        }.onDisappear { screening.stop(); try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
         .onChange(of: phase) { p in if p != .active { screening.checkpoint() } }
    }
}
