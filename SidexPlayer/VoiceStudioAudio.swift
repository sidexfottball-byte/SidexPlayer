import Foundation
import AVFoundation
import Combine

struct VoiceSettings: Equatable, Sendable {
    var bass: Double = 0
    var presence: Double = 0
    var compression: Double = 0
    var deEss: Double = 0
    var reverb: Double = 0
    var delay: Double = 0
    var pitch: Double = 0
    static let neutral = VoiceSettings()
}

private enum VoiceStudioFailure: LocalizedError {
    case empty, format, destination, rendering
    var errorDescription: String? {
        switch self {
        case .empty: return "Пустая запись."
        case .format: return "Не удалось прочитать формат записи."
        case .destination: return "Файл для копии уже существует."
        case .rendering: return "Не удалось обработать запись."
        }
    }
}

/// Stereo-linked, streaming dynamics, after the effects graph. The de-esser
/// attenuates only the detected high-frequency residual. The final limiter
/// uses instantaneous attack, smooth release and a -1 dBFS sample ceiling.
private struct VoiceDynamics {
    let settings: VoiceSettings
    let channels: Int
    let splitAlpha: Float
    let detectorAttack: Float
    let detectorRelease: Float
    let compressorAttack: Float
    let compressorRelease: Float
    let limiterRelease: Float
    var low: [Float]
    var essEnvelope: Float = 0
    var envelope: Float = 0
    var limiterGain: Float = 1
    let ceiling: Float = 0.89125094

    init(sampleRate: Double, channels: Int, settings: VoiceSettings) {
        self.settings = settings
        self.channels = channels
        low = Array(repeating: 0, count: channels)
        splitAlpha = Float(1 - exp(-2 * Double.pi * 5400 / sampleRate))
        detectorAttack = Float(1 - exp(-1 / (0.001 * sampleRate)))
        detectorRelease = Float(1 - exp(-1 / (0.045 * sampleRate)))
        compressorAttack = Float(1 - exp(-1 / (0.004 * sampleRate)))
        compressorRelease = Float(1 - exp(-1 / (0.09 * sampleRate)))
        limiterRelease = Float(1 - exp(-1 / (0.065 * sampleRate)))
    }

    mutating func process(_ b: AVAudioPCMBuffer) {
        guard let data = b.floatChannelData else { return }
        let c = Float(min(100, max(0, settings.compression)) / 100)
        let d = Float(min(100, max(0, settings.deEss)) / 100)
        let threshold = powf(10, (-12 - 16 * c) / 20)
        let essThreshold = powf(10, (-18 - 18 * d) / 20)
        let compressionExponent = 1 - 1 / (1 + 3 * c)
        let makeup = powf(10, 3 * c / 20)
        for frame in 0..<Int(b.frameLength) {
            var ess: Float = 0
            for channel in 0..<channels {
                let raw = data[channel][frame]
                let sample = raw.isFinite ? raw : 0
                data[channel][frame] = sample
                low[channel] += splitAlpha * (sample - low[channel])
                ess = max(ess, abs(sample - low[channel]))
            }
            essEnvelope += (ess > essEnvelope ? detectorAttack : detectorRelease) * (ess - essEnvelope)
            let essGain: Float = d > 0 && essEnvelope > essThreshold
                ? max(0.23, powf(essThreshold / essEnvelope, 0.8 * d)) : 1
            var peak: Float = 0
            for channel in 0..<channels {
                let sample = data[channel][frame]
                let s = d > 0 ? low[channel] + (sample - low[channel]) * essGain : sample
                data[channel][frame] = s
                peak = max(peak, abs(s))
            }
            envelope += (peak > envelope ? compressorAttack : compressorRelease) * (peak - envelope)
            let compressionGain = c > 0 && envelope > threshold
                ? powf(threshold / envelope, compressionExponent) * makeup : makeup
            let target = peak * compressionGain > ceiling ? ceiling / (peak * compressionGain) : 1
            if target < limiterGain { limiterGain = target }
            else { limiterGain = min(target, limiterGain + limiterRelease * (1 - limiterGain)) }
            let gain = compressionGain * limiterGain
            for channel in 0..<channels {
                data[channel][frame] = min(ceiling, max(-ceiling, data[channel][frame] * gain))
            }
        }
    }
}

@MainActor
final class VoiceStudioAudio: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var isPreparing = false
    @Published private(set) var outputPeakDB: Float?
    @Published var errorText: String?

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var worker: Task<Double, Error>?
    private var pending: Task<Void, Never>?
    private var renderedURL: URL?
    private var sourceURL: URL?
    private var settings = VoiceSettings.neutral
    private var original = false
    private var position: TimeInterval = 0
    private var previewStart: TimeInterval = 0
    private var generation = UUID()

    func togglePreview(url: URL, settings: VoiceSettings, original: Bool) {
        if isPlaying || isPreparing {
            rememberPosition()
            cancelRender()
            releasePlayer()
            return
        }
        if sourceURL != url { position = 0 }
        sourceURL = url
        self.settings = settings
        self.original = original
        beginPreview(debounce: false)
    }

    func update(settings: VoiceSettings, original: Bool) {
        guard self.settings != settings || self.original != original else { return }
        let wasActive = isPlaying || isPreparing
        rememberPosition()
        self.settings = settings
        self.original = original
        if wasActive { beginPreview(debounce: !original) }
    }

    func stop() {
        cancelRender()
        releasePlayer()
        position = 0
        sourceURL = nil
    }

    private func rememberPosition() {
        if let player { position = previewStart + player.currentTime }
    }

    private func cancelRender() {
        generation = UUID()
        pending?.cancel()
        worker?.cancel()
        pending = nil
        worker = nil
        isPreparing = false
    }

    private func releasePlayer() {
        player?.stop()
        player = nil
        isPlaying = false
        outputPeakDB = nil
        timer?.invalidate()
        timer = nil
        if let file = renderedURL { try? FileManager.default.removeItem(at: file) }
        renderedURL = nil
    }

    private func beginPreview(debounce: Bool) {
        guard let source = sourceURL else { return }
        cancelRender()
        releasePlayer()
        errorText = nil
        let duration = (try? AVAudioPlayer(contentsOf: source).duration) ?? 0
        if position >= duration - 0.1 { position = 0 }
        let start = position
        if original {
            do { try playFile(source, position: start, offset: 0, limit: 12) }
            catch { errorText = error.localizedDescription }
            return
        }
        isPreparing = true
        let token = generation
        let snapshot = settings
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sidex-preview-" + UUID().uuidString + ".wav")
        pending = Task { [weak self] in
            if debounce {
                do { try await Task.sleep(nanoseconds: 300_000_000) }
                catch { return }
            }
            guard let self, self.generation == token, !Task.isCancelled else { return }
            let job = Task.detached(priority: .userInitiated) {
                try Self.renderSegment(source: source, to: file, settings: snapshot, startSeconds: start, limitSeconds: 12)
            }
            self.worker = job
            do {
                _ = try await job.value
                guard self.generation == token, !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: file)
                    return
                }
                self.renderedURL = file
                self.isPreparing = false
                self.worker = nil
                try self.playFile(file, position: 0, offset: start, limit: 12)
            } catch {
                try? FileManager.default.removeItem(at: file)
                guard self.generation == token else { return }
                self.isPreparing = false
                self.worker = nil
                if !(error is CancellationError) { self.errorText = error.localizedDescription }
            }
        }
    }

    private func playFile(_ url: URL, position: Double, offset: Double, limit: Double) throws {
        let next = try AVAudioPlayer(contentsOf: url)
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        #endif
        next.isMeteringEnabled = true
        next.prepareToPlay()
        next.currentTime = position
        let end = min(next.duration, position + limit)
        guard next.play() else { throw VoiceStudioFailure.rendering }
        player = next
        previewStart = offset
        isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying, let p = self.player else { return }
                if !p.isPlaying || p.currentTime >= end {
                    self.position = offset + end
                    self.releasePlayer()
                } else {
                    p.updateMeters()
                    self.outputPeakDB = (0..<p.numberOfChannels).map { p.peakPower(forChannel: $0) }.max()
                }
            }
        }
    }

    /// Entire recording for export. The preview uses the same graph with a
    /// short window of the source; memory usage is bounded in both cases.
    nonisolated static func render(source: URL, to dest: URL, settings: VoiceSettings) throws -> Double {
        try renderSegment(source: source, to: dest, settings: settings, startSeconds: 0, limitSeconds: nil)
    }

    private nonisolated static func renderSegment(source: URL, to dest: URL, settings: VoiceSettings,
                                                   startSeconds: Double, limitSeconds: Double?) throws -> Double {
        try Task.checkCancellation()
        guard source.standardizedFileURL != dest.standardizedFileURL,
              !FileManager.default.fileExists(atPath: dest.path) else { throw VoiceStudioFailure.destination }
        let input = try AVAudioFile(forReading: source)
        guard input.length > 0 else { throw VoiceStudioFailure.empty }
        let rate = input.processingFormat.sampleRate
        let channelCount = input.processingFormat.channelCount
        guard rate.isFinite, rate > 0, channelCount > 0, channelCount <= 2,
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channelCount),
              let fxFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: fxFormat, frameCapacity: 4096),
              let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { throw VoiceStudioFailure.format }
        let start = min(input.length - 1, max(0, AVAudioFramePosition(startSeconds * rate)))
        let length = limitSeconds.map { min(input.length - start, AVAudioFramePosition($0 * rate)) } ?? input.length
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        let pitch = AVAudioUnitTimePitch()
        pitch.rate = 1
        pitch.pitch = Float(min(12, max(-12, settings.pitch)) * 100)
        pitch.bypass = settings.pitch == 0
        let eq = AVAudioUnitEQ(numberOfBands: 2)
        let bass = eq.bands[0]
        bass.filterType = .lowShelf
        bass.frequency = 140
        bass.gain = Float(min(12, max(-12, settings.bass)))
        bass.bypass = settings.bass == 0
        let presence = eq.bands[1]
        presence.filterType = .highShelf
        presence.frequency = 2600
        presence.gain = Float(min(12, max(-12, settings.presence)))
        presence.bypass = settings.presence == 0
        let echo = AVAudioUnitDelay()
        echo.delayTime = 0.21
        echo.feedback = 27
        echo.lowPassCutoff = 5200
        echo.wetDryMix = Float(min(100, max(0, settings.delay))) * 0.65
        echo.bypass = settings.delay == 0
        let space = AVAudioUnitReverb()
        space.loadFactoryPreset(.mediumRoom)
        space.wetDryMix = Float(min(100, max(0, settings.reverb))) * 0.65
        space.bypass = settings.reverb == 0
        // The system reverb may reject a mono bus with a non-catchable NSException.
        // Explicitly adapt all sources to standard stereo before the effect chain.
        // Keep the player's source format and fold the result back to mono for mono files.
        let inputMixer = AVAudioMixerNode()
        for effect in [node as AVAudioNode, inputMixer, pitch, eq, echo, space] { engine.attach(effect) }
        engine.connect(node, to: inputMixer, format: format)
        engine.connect(inputMixer, to: pitch, format: fxFormat)
        engine.connect(pitch, to: eq, format: fxFormat)
        engine.connect(eq, to: echo, format: fxFormat)
        engine.connect(echo, to: space, format: fxFormat)
        engine.connect(space, to: engine.mainMixerNode, format: fxFormat)
        try engine.enableManualRenderingMode(.offline, format: fxFormat, maximumFrameCount: 4096)
        defer { node.stop(); engine.stop() }
        if limitSeconds == nil {
            node.scheduleFile(input, at: nil, completionHandler: nil)
        } else {
            node.scheduleSegment(input, startingFrame: start, frameCount: AVAudioFrameCount(length), at: nil, completionHandler: nil)
        }
        try engine.start()
        node.play()
        let tail = settings.reverb > 0 || settings.delay > 0 ? 2.0 : (settings.pitch != 0 ? 0.1 : 0)
        let total = length + AVAudioFramePosition(tail * rate)
        var dynamics = VoiceDynamics(sampleRate: rate, channels: Int(channelCount), settings: settings)
        var frames: AVAudioFramePosition = 0
        var retries = 0
        do {
            let output = try AVAudioFile(forWriting: dest, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: channelCount,
                AVLinearPCMBitDepthKey: 24,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ])
            while frames < total {
                try Task.checkCancellation()
                let count = AVAudioFrameCount(min(total - frames, 4096))
                let status = try engine.renderOffline(count, to: buffer)
                switch status {
                case .success:
                    guard buffer.frameLength > 0 else { throw VoiceStudioFailure.rendering }
                    retries = 0
                    if channelCount == 1 {
                        mono.frameLength = buffer.frameLength
                        guard let leftRight = buffer.floatChannelData, let out = mono.floatChannelData else {
                            throw VoiceStudioFailure.format
                        }
                        for i in 0..<Int(buffer.frameLength) {
                            out[0][i] = 0.5 * (leftRight[0][i] + leftRight[1][i])
                        }
                        dynamics.process(mono)
                        try output.write(from: mono)
                    } else {
                        dynamics.process(buffer)
                        try output.write(from: buffer)
                    }
                    frames += AVAudioFramePosition(buffer.frameLength)
                case .cannotDoInCurrentContext, .insufficientDataFromInputNode:
                    retries += 1
                    guard retries < 20 else { throw VoiceStudioFailure.rendering }
                case .error:
                    throw VoiceStudioFailure.rendering
                @unknown default:
                    throw VoiceStudioFailure.rendering
                }
            }
            try Task.checkCancellation()
            return Double(frames) / rate
        } catch {
            try? FileManager.default.removeItem(at: dest)
            throw error
        }
    }
}
