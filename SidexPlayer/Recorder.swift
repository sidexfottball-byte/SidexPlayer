import Foundation
import AVFoundation

@MainActor
final class Recorder: ObservableObject {
    @Published private(set) var isStarting = false
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: 40)
    @Published var permissionDenied = false
    @Published var startError = false
    @Published private(set) var peakDB: Float = -160

    private var recorder: AVAudioRecorder?
    private var timer: Timer?

    func start() async {
        guard !isRecording, !isStarting, !Task.isCancelled else { return }
        isStarting = true
        defer { isStarting = false }
        let granted: Bool = await withCheckedContinuation { cont in
            AVAudioSession.sharedInstance().requestRecordPermission { ok in cont.resume(returning: ok) }
        }
        guard !Task.isCancelled else { return }
        guard granted else {
            permissionDenied = true
            return
        }
        let session = AVAudioSession.sharedInstance()
        do {
            // Measurement avoids speech enhancement flattening kick transients and hi-hats.
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth])
            try? session.setPreferredSampleRate(48_000)
            try session.setActive(true)
            let rate = session.sampleRate
            guard rate.isFinite && rate > 0 else { throw CocoaError(.fileWriteUnknown) }
            let url = Storage.mediaDir.appendingPathComponent(UUID().uuidString + ".wav")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 24,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let r = try AVAudioRecorder(url: url, settings: settings)
            r.isMeteringEnabled = true
            guard r.record() else {
                _ = r.deleteRecording()
                throw CocoaError(.fileWriteUnknown)
            }
            peakDB = -160
            recorder = r
            isRecording = true
            isPaused = false
            elapsed = 0
            levels = Array(repeating: 0, count: levels.count)
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        } catch {
            startError = true
            restoreSession()
        }
    }

    func togglePause() {
        guard let r = recorder else { return }
        if isPaused { r.record() } else { r.pause() }
        isPaused.toggle()
    }

    /// Stops and returns the file and its duration.
    func stop() -> (url: URL, duration: Double)? {
        guard let r = recorder else { return nil }
        let d = r.currentTime
        let url = r.url
        r.stop()
        cleanup()
        return (url, d > 0 ? d : elapsed)
    }

    func cancel() {
        guard let r = recorder else { return }
        r.stop()
        r.deleteRecording()
        cleanup()
    }

    private func cleanup() {
        timer?.invalidate()
        timer = nil
        recorder = nil
        isRecording = false
        isPaused = false
        restoreSession()
    }

    private func restoreSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    private func tick() {
        guard let r = recorder, isRecording else { return }
        guard !isPaused else { return }
        elapsed = r.currentTime
        r.updateMeters()
        peakDB = r.peakPower(forChannel: 0)
        let db = r.averagePower(forChannel: 0)
        let norm = max(0, min(1, (db + 50) / 50))
        levels.removeFirst()
        levels.append(norm)
    }
}
