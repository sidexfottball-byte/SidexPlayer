import Foundation
import AVFoundation
import MediaPlayer
import UIKit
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
    var isScrubbing = false

    var current: Track? {
        guard let index, queue.indices.contains(index) else { return nil }
        return queue[index]
    }

    private let player = AVPlayer()
    private var originalQueue: [Track] = []
    private var timeObserver: Any?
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

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor in self?.tick(seconds) }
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

    private func loadCurrent(autoplay: Bool) {
        guard let t = current else { stop(); return }
        let item = AVPlayerItem(url: t.playbackURL)
        player.replaceCurrentItem(with: item)
        Task { await attachEqualizer(to: item) }
        if let art = t.remoteArtworkURL, remoteArtwork?.url != art { Task { await loadRemoteArtwork(art) } }
        duration = t.duration
        currentTime = 0
        if autoplay { resume() } else { updateNowPlaying() }
    }

    private func attachEqualizer(to item: AVPlayerItem) async {
        guard let tracks = try? await item.asset.loadTracks(withMediaType: .audio),
              let track = tracks.first, player.currentItem === item else { return }
        item.audioMix = EQTap.makeAudioMix(for: track)
    }

    private func loadRemoteArtwork(_ url: URL) async {
        guard let res = try? await URLSession.shared.data(from: url), let img = UIImage(data: res.0) else { return }
        remoteArtwork = (url, img)
        updateNowPlaying()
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
        configureSession()
        player.playImmediately(atRate: rate)
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        queue = []
        originalQueue = []
        index = nil
        isPlaying = false
        currentTime = 0
        duration = 0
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

    private func tick(_ seconds: Double) {
        guard player.currentItem != nil else { return }
        if !isScrubbing, seconds.isFinite { currentTime = seconds }
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0, abs(d - duration) > 0.5 {
            duration = d
            updateNowPlaying()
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
        if let img = ArtworkCache.shared.image(for: t) {
            info[MPMediaItemPropertyArtwork] = Player.makeArtwork(img)
        } else if let ra = remoteArtwork, ra.url == t.remoteArtworkURL {
            info[MPMediaItemPropertyArtwork] = Player.makeArtwork(ra.image)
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
