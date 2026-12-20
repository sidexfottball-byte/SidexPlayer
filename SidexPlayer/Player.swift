import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import CoreImage
import SwiftUI
import WidgetKit

@MainActor
final class Player: ObservableObject {
    enum RepeatMode: Int { case off, all, one }

    @Published private(set) var queue: [Track] = []
    @Published private(set) var index: Int?
    @Published private(set) var isPlaying = false
    @Published var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var shuffle = false
    @Published var repeatMode: RepeatMode = .off
    @Published private(set) var rate: Float = 1.0
    @Published private(set) var sleepEndDate: Date?
    @Published private(set) var sleepAtTrackEnd = false
    /// A–B repeat points in seconds.
    @Published private(set) var loopA: Double?
    @Published private(set) var loopB: Double?
    /// Colour taken from the current artwork, for the player background.
    @Published private(set) var artworkColor: Color?
    @Published private(set) var artworkImage: UIImage?
    /// Crossfade length in seconds (0 = off).
    @Published var crossfade: Double = UserDefaults.standard.double(forKey: "crossfade") {
        didSet { UserDefaults.standard.set(crossfade, forKey: "crossfade") }
    }
    var isScrubbing = false
    /// Called when a track starts, used for "Недавно слушал".
    var onTrackStarted: (@MainActor (Track) -> Void)?

    var current: Track? {
        guard let index, queue.indices.contains(index) else { return nil }
        return queue[index]
    }

    private let players = [AVPlayer(), AVPlayer()]
    private var active = 0
    private var player: AVPlayer { players[active] }
    private var fadeTimer: Timer?
    private var crossfading = false
    private var loopObserver: Any?
    private var loopObserverPlayer: AVPlayer?

    private var originalQueue: [Track] = []
    private var timeObservers: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var sleepTimer: Timer?
    private var remoteArtwork: (url: URL, image: UIImage)?
    private var lastShared: String?

    init() {
        configureSession()
        setupRemoteCommands()
        PlaybackBridge.handler = { [weak self] cmd in
            guard let self else { return }
            switch cmd {
            case .toggle: self.togglePlayPause()
            case .next: self.next()
            case .previous: self.previous()
            }
        }

        for (i, p) in players.enumerated() {
            let obs = p.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
            ) { [weak self] time in
                let seconds = time.seconds
                Task { @MainActor in self?.tick(seconds, from: i) }
            }
            timeObservers.append(obs)
        }

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            let id = (note.object as AnyObject?).map { ObjectIdentifier($0) }
            Task { @MainActor in self?.itemEnded(id) }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in self?.handleInterruption(typeRaw: typeRaw, optionsRaw: optRaw) }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
            }
        })
    }

    func configureSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    // MARK: - Queue

    func play(_ tracks: [Track], startAt i: Int) {
        guard tracks.indices.contains(i) else { return }
        originalQueue = tracks
        if shuffle {
            var rest = tracks
            let first = rest.remove(at: i)
            queue = [first] + rest.shuffled()
            index = 0
        } else {
            queue = tracks
            index = i
        }
        loadCurrent(autoplay: true)
    }

    func toggle(_ track: Track, in list: [Track]) {
        if current?.id == track.id {
            togglePlayPause()
        } else if let i = list.firstIndex(where: { $0.id == track.id }) {
            play(list, startAt: i)
        }
    }

    func toggleShuffle() {
        shuffle.toggle()
        guard let cur = current else { return }
        if shuffle {
            queue = [cur] + originalQueue.filter { $0.id != cur.id }.shuffled()
            index = 0
        } else {
            queue = originalQueue
            index = originalQueue.firstIndex { $0.id == cur.id } ?? 0
        }
    }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
    }

    private func makeItem(for t: Track) -> AVPlayerItem {
        let item = AVPlayerItem(url: t.playbackURL)
        Task { await attachEqualizer(to: item) }
        return item
    }

    private func loadCurrent(autoplay: Bool) {
        cancelCrossfade()
        clearLoop()
        guard let t = current else { stop(); return }
        player.replaceCurrentItem(with: makeItem(for: t))
        player.volume = 1
        trackChanged(t)
        if autoplay { resume() } else { updateNowPlaying() }
    }

    private func trackChanged(_ t: Track) {
        duration = t.duration
        currentTime = 0
        updateArtwork(for: t)
        onTrackStarted?(t)
    }

    private func attachEqualizer(to item: AVPlayerItem) async {
        guard let tracks = try? await item.asset.loadTracks(withMediaType: .audio),
              let track = tracks.first else { return }
        item.audioMix = EQTap.makeAudioMix(for: track)
    }

    // MARK: - Artwork colour

    private func updateArtwork(for t: Track) {
        if let img = ArtworkCache.shared.image(for: t) {
            setArtwork(img)
        } else if let art = t.remoteArtworkURL {
            if let ra = remoteArtwork, ra.url == art {
                setArtwork(ra.image)
            } else {
                setArtwork(nil)
                Task { await loadRemoteArtwork(art, for: t.id) }
            }
        } else {
            setArtwork(nil)
        }
    }

    private func setArtwork(_ img: UIImage?) {
        artworkImage = img
        artworkColor = img.flatMap { $0.playerTint }.map { Color(uiColor: $0) }
    }

    private func loadRemoteArtwork(_ url: URL, for id: UUID) async {
        guard let res = try? await URLSession.shared.data(from: url), let img = UIImage(data: res.0) else { return }
        remoteArtwork = (url, img)
        if current?.id == id { setArtwork(img) }
        updateNowPlaying()
    }

    // MARK: - Crossfade

    private func nextIndexForAuto() -> Int? {
        guard let i = index else { return nil }
        if i + 1 < queue.count { return i + 1 }
        if repeatMode == .all, !queue.isEmpty { return 0 }
        return nil
    }

    private func startCrossfade(to next: Int) {
        guard !crossfading else { return }
        crossfading = true
        clearLoop()
        let old = player
        active = 1 - active
        let new = player
        index = next
        guard let t = current else { crossfading = false; return }
        new.replaceCurrentItem(with: makeItem(for: t))
        new.volume = 0
        new.playImmediately(atRate: rate)
        trackChanged(t)
        updateNowPlaying()

        let total = max(0.5, crossfade)
        let start = Date()
        fadeTimer?.invalidate()
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                let p = Float(min(1, Date().timeIntervalSince(start) / total))
                new.volume = p
                old.volume = 1 - p
                if p >= 1 {
                    timer.invalidate()
                    self.finishCrossfade(old: old)
                }
            }
        }
    }

    private func finishCrossfade(old: AVPlayer) {
        old.pause()
        old.replaceCurrentItem(with: nil)
        old.volume = 1
        player.volume = 1
        fadeTimer = nil
        crossfading = false
    }

    private func cancelCrossfade() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        let other = players[1 - active]
        if other.currentItem != nil {
            other.pause()
            other.replaceCurrentItem(with: nil)
        }
        other.volume = 1
        player.volume = 1
        crossfading = false
    }

    // MARK: - A–B repeat

    /// Tap 1 sets A, tap 2 sets B, tap 3 clears.
    func cycleLoop() {
        if loopA == nil {
            loopA = currentTime
        } else if loopB == nil {
            let b = currentTime
            guard let a = loopA, b > a + 0.5 else { return }
            loopB = b
            installLoopObserver()
            seek(to: a)
        } else {
            clearLoop()
        }
    }

    func clearLoop() {
        if let obs = loopObserver { loopObserverPlayer?.removeTimeObserver(obs) }
        loopObserver = nil
        loopObserverPlayer = nil
        loopA = nil
        loopB = nil
    }

    private func installLoopObserver() {
        if let obs = loopObserver { loopObserverPlayer?.removeTimeObserver(obs) }
        guard let b = loopB else { return }
        let p = player
        loopObserverPlayer = p
        loopObserver = p.addBoundaryTimeObserver(forTimes: [NSValue(time: CMTime(seconds: b, preferredTimescale: 600))], queue: .main) { [weak self] in
            Task { @MainActor in
                guard let self, let a = self.loopA else { return }
                self.seek(to: a)
            }
        }
    }

    // MARK: - Sleep timer

    func setSleepTimer(minutes: Int?) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepAtTrackEnd = false
        guard let minutes, minutes > 0 else {
            sleepEndDate = nil
            return
        }
        let seconds = TimeInterval(minutes * 60)
        sleepEndDate = Date().addingTimeInterval(seconds)
        sleepTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.pause()
                self?.sleepEndDate = nil
            }
        }
    }

    func setSleepAtTrackEnd() {
        setSleepTimer(minutes: nil)
        sleepAtTrackEnd = true
    }

    var sleepActive: Bool { sleepEndDate != nil || sleepAtTrackEnd }

    // MARK: - Controls

    func togglePlayPause() { isPlaying ? pause() : resume() }

    func resume() {
        guard current != nil else { return }
        SidexApplePlayback.yieldToLocalPlayback()
        configureSession()
        player.playImmediately(atRate: rate)
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        if crossfading { cancelCrossfade() }
        player.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func stop() {
        cancelCrossfade()
        clearLoop()
        player.pause()
        player.replaceCurrentItem(with: nil)
        queue = []
        originalQueue = []
        index = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        setArtwork(nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        shareNowPlaying(nil)
    }

    func next() { advance(auto: false) }

    func previous() {
        guard let i = index else { return }
        if currentTime > 3 {
            seek(to: 0)
        } else if i > 0 {
            index = i - 1
            loadCurrent(autoplay: true)
        } else if repeatMode == .all, !queue.isEmpty {
            index = queue.count - 1
            loadCurrent(autoplay: true)
        } else {
            seek(to: 0)
        }
    }

    private func advance(auto: Bool) {
        guard let i = index else { return }
        if i + 1 < queue.count {
            index = i + 1
            loadCurrent(autoplay: true)
        } else if repeatMode == .all || !auto {
            if repeatMode == .all {
                index = 0
                loadCurrent(autoplay: true)
            } else {
                pause()
                seek(to: 0)
            }
        } else {
            pause()
            seek(to: 0)
        }
    }

    func seek(to seconds: Double) {
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }

    func skip(_ delta: Double) {
        seek(to: min(max(0, currentTime + delta), max(duration, 0)))
    }

    func setRate(_ r: Float) {
        rate = r
        if isPlaying { player.rate = r }
        updateNowPlaying()
    }

    /// Screenshot mode: show a track as playing without loading audio.
    func loadDemo(_ tracks: [Track], start: Int = 0) {
        guard tracks.indices.contains(start) else { return }
        let first = tracks[start]
        originalQueue = tracks
        queue = tracks
        index = start
        duration = first.duration
        currentTime = first.duration * 0.38
        isPlaying = true
        if UserDefaults.standard.bool(forKey: "demoArt") {
            let r = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600))
            let img = r.image { ctx in
                let colors = [UIColor(red: 0.05, green: 0.45, blue: 0.55, alpha: 1).cgColor,
                              UIColor(red: 0.1, green: 0.2, blue: 0.5, alpha: 1).cgColor]
                let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])!
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 600, y: 600), options: [])
                UIColor(white: 1, alpha: 0.18).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: 160, y: 120, width: 320, height: 320))
                UIColor(red: 0.95, green: 0.6, blue: 0.3, alpha: 0.9).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: 250, y: 210, width: 140, height: 140))
            }
            setArtwork(img)
        }
        if UserDefaults.standard.bool(forKey: "demoLoop") {
            loopA = first.duration * 0.2
            loopB = first.duration * 0.55
        }
    }

    // MARK: - Library sync

    func trackRenamed(_ t: Track) {
        for i in queue.indices where queue[i].id == t.id { queue[i] = t }
        for i in originalQueue.indices where originalQueue[i].id == t.id { originalQueue[i] = t }
        updateNowPlaying()
    }

    func trackDeleted(_ id: UUID) {
        if current?.id == id {
            stop()
            return
        }
        let curID = current?.id
        queue.removeAll { $0.id == id }
        originalQueue.removeAll { $0.id == id }
        index = queue.firstIndex { $0.id == curID }
    }

    // MARK: - Callbacks

    private func tick(_ seconds: Double, from playerIndex: Int) {
        guard playerIndex == active, player.currentItem != nil else { return }
        if !isScrubbing, seconds.isFinite { currentTime = seconds }
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0, abs(d - duration) > 0.5 {
            duration = d
            updateNowPlaying()
        }
        if crossfade > 0, isPlaying, !crossfading, !isScrubbing, loopB == nil,
           repeatMode != .one, !sleepAtTrackEnd,
           duration > crossfade * 2 + 2, duration - currentTime <= crossfade,
           let n = nextIndexForAuto() {
            startCrossfade(to: n)
        }
    }

    private func itemEnded(_ id: ObjectIdentifier?) {
        guard let item = player.currentItem, id == ObjectIdentifier(item) else { return }
        if sleepAtTrackEnd {
            sleepAtTrackEnd = false
            pause()
            seek(to: 0)
            return
        }
        if repeatMode == .one {
            seek(to: 0)
            resume()
        } else {
            advance(auto: true)
        }
    }

    private func handleInterruption(typeRaw: UInt?, optionsRaw: UInt?) {
        guard let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        if type == .began {
            if crossfading { cancelCrossfade() }
            isPlaying = false
            updateNowPlaying()
        } else if let optionsRaw,
                  AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume),
                  current != nil {
            resume()
        }
    }

    // MARK: - Lock screen

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let pos = e.positionTime
            Task { @MainActor in self?.seek(to: pos) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let t = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if let a = t.artist, !a.isEmpty {
            info[MPMediaItemPropertyArtist] = a
        } else if t.kind == .voice {
            info[MPMediaItemPropertyArtist] = "Голосовое"
        }
        if let img = artworkImage {
            info[MPMediaItemPropertyArtwork] = Player.makeArtwork(img)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        shareNowPlaying(t)
    }

    private func shareNowPlaying(_ t: Track?) {
        let subtitle = t.map { $0.artist ?? $0.kind.title }
        let key = "\(t?.id.uuidString ?? "-")|\(isPlaying)"
        guard key != lastShared else { return }
        lastShared = key
        SharedNowPlaying.write(title: t?.title, subtitle: subtitle, isPlaying: isPlaying && t != nil)
        WidgetCenter.shared.reloadAllTimelines()
    }

    nonisolated static func makeArtwork(_ img: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: img.size) { _ in img }
    }
}

extension UIImage {
    /// Average colour of the image, tuned to look good behind the player.
    var playerTint: UIColor? {
        guard let input = CIImage(image: self) else { return nil }
        let extent = CIVector(cgRect: input.extent)
        guard let filter = CIFilter(name: "CIAreaAverage",
                                    parameters: [kCIInputImageKey: input, kCIInputExtentKey: extent]),
              let output = filter.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()])
            .render(output, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                    format: .RGBA8, colorSpace: nil)
        let c = UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: min(1, max(0.35, s * 1.2)), brightness: min(0.7, max(0.42, b)), alpha: 1)
    }
}
