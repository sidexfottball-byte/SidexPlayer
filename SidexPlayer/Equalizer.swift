import Foundation
import AVFoundation
import MediaToolbox

/// Lock-free storage shared with the audio thread: 5 gains, enabled flag, generation, output level.
final class EQShared {
    static let shared = EQShared()
    static let bandCount = 5
    let storage: UnsafeMutablePointer<Float>

    private init() {
        storage = UnsafeMutablePointer<Float>.allocate(capacity: 8)
        storage.initialize(repeating: 0, count: 8)
    }

    func set(gains: [Float], enabled: Bool) {
        for i in 0..<EQShared.bandCount { storage[i] = i < gains.count ? gains[i] : 0 }
        storage[5] = enabled ? 1 : 0
        storage[6] += 1
    }
}

@MainActor
final class Equalizer: ObservableObject {
    static let frequencies: [Float] = [60, 230, 910, 3600, 14000]
    static let labels = ["60", "230", "910", "3.6к", "14к"]
    static let presets: [(name: String, gains: [Float])] = [
        ("Обычный", [0, 0, 0, 0, 0]),
        ("Бас", [8, 5, 0, -1, 0]),
        ("Рок", [5, 2, -2, 3, 5]),
        ("Поп", [-1, 2, 4, 2, -1]),
        ("Хип-хоп", [6, 4, 0, 1, 3]),
        ("Электроника", [5, 2, 0, 3, 5]),
        ("Голос", [-4, -1, 3, 5, 2])
    ]

    @Published var gains: [Float] { didSet { apply() } }
    @Published var enabled: Bool { didSet { apply() } }

    init() {
        let d = UserDefaults.standard
        gains = (d.array(forKey: "eq.gains") as? [Float]) ?? [0, 0, 0, 0, 0]
        enabled = d.object(forKey: "eq.enabled") as? Bool ?? true
        apply()
    }

    var presetName: String? {
        Equalizer.presets.first { $0.gains == gains }?.name
    }

    func choose(_ preset: [Float]) { gains = preset }

    private func apply() {
        EQShared.shared.set(gains: gains, enabled: enabled)
        UserDefaults.standard.set(gains, forKey: "eq.gains")
        UserDefaults.standard.set(enabled, forKey: "eq.enabled")
    }
}

/// Per-tap filter state; runs on the audio thread.
final class EQTapContext {
    var sampleRate: Double = 44100
    var isFloat = true
    var nonInterleaved = true
    private var generation: Float = -1
    private var active = false
    private let coeffs = UnsafeMutablePointer<Float>.allocate(capacity: 25)
    private let bandOn = UnsafeMutablePointer<Bool>.allocate(capacity: 5)
    private let state = UnsafeMutablePointer<Float>.allocate(capacity: 8 * 5 * 4)

    init() {
        coeffs.initialize(repeating: 0, count: 25)
        bandOn.initialize(repeating: false, count: 5)
        state.initialize(repeating: 0, count: 160)
    }

    deinit {
        coeffs.deallocate()
        bandOn.deallocate()
        state.deallocate()
    }

    func reset() {
        state.update(repeating: 0, count: 160)
        generation = -1
    }

    private func updateIfNeeded() {
        let s = EQShared.shared.storage
        let g = s[6]
        guard g != generation else { return }
        generation = g
        active = false
        guard s[5] > 0.5 else { return }
        for b in 0..<5 {
            let gain = s[b]
            bandOn[b] = abs(gain) > 0.05
            if bandOn[b] { active = true }
            computeCoeffs(band: b, gain: Double(gain))
        }
    }

    private func computeCoeffs(band b: Int, gain: Double) {
        let f = Double(Equalizer.frequencies[b])
        let fs = sampleRate > 0 ? sampleRate : 44100
        let w0 = 2 * Double.pi * min(f, fs * 0.45) / fs
        let cosw = cos(w0), sinw = sin(w0)
        let A = pow(10, gain / 40)
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        if b == 0 || b == 4 {
            let alpha = sinw / 2 * sqrt(2.0)
            let sq = 2 * sqrt(A) * alpha
            if b == 0 {
                b0 = A * ((A + 1) - (A - 1) * cosw + sq)
                b1 = 2 * A * ((A - 1) - (A + 1) * cosw)
                b2 = A * ((A + 1) - (A - 1) * cosw - sq)
                a0 = (A + 1) + (A - 1) * cosw + sq
                a1 = -2 * ((A - 1) + (A + 1) * cosw)
                a2 = (A + 1) + (A - 1) * cosw - sq
            } else {
                b0 = A * ((A + 1) + (A - 1) * cosw + sq)
                b1 = -2 * A * ((A - 1) + (A + 1) * cosw)
                b2 = A * ((A + 1) + (A - 1) * cosw - sq)
                a0 = (A + 1) - (A - 1) * cosw + sq
                a1 = 2 * ((A - 1) - (A + 1) * cosw)
                a2 = (A + 1) - (A - 1) * cosw - sq
            }
        } else {
            let alpha = sinw / (2 * 1.0)
            b0 = 1 + alpha * A
            b1 = -2 * cosw
            b2 = 1 - alpha * A
            a0 = 1 + alpha / A
            a1 = -2 * cosw
            a2 = 1 - alpha / A
        }
        let c = coeffs + b * 5
        c[0] = Float(b0 / a0); c[1] = Float(b1 / a0); c[2] = Float(b2 / a0)
        c[3] = Float(a1 / a0); c[4] = Float(a2 / a0)
    }

    func process(_ abl: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        updateIfNeeded()
        guard isFloat, frames > 0 else { return }
        let list = UnsafeMutableAudioBufferListPointer(abl)
        defer { measureLevel(list, frames: frames) }
        guard active else { return }
        if nonInterleaved {
            for (ch, buf) in list.enumerated() where ch < 8 {
                guard let d = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                filter(d, stride: 1, count: frames, channel: ch)
            }
        } else {
            for buf in list {
                guard let d = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let n = max(1, Int(buf.mNumberChannels))
                for ch in 0..<min(n, 8) { filter(d + ch, stride: n, count: frames, channel: ch) }
            }
        }
    }

    /// Rough loudness for the visualiser (0…1).
    private func measureLevel(_ list: UnsafeMutableAudioBufferListPointer, frames: Int) {
        guard let buf = list.first, let d = buf.mData?.assumingMemoryBound(to: Float.self) else { return }
        let stride = nonInterleaved ? 1 : max(1, Int(buf.mNumberChannels))
        var sum: Float = 0
        var n = 0
        var i = 0
        while i < frames {
            let v = d[i * stride]
            sum += v * v
            n += 1
            i += 4
        }
        let rms = n > 0 ? (sum / Float(n)).squareRoot() : 0
        EQShared.shared.storage[7] = min(1, rms * 3)
    }

    private func filter(_ p: UnsafeMutablePointer<Float>, stride: Int, count: Int, channel: Int) {
        for b in 0..<5 where bandOn[b] {
            let c = coeffs + b * 5
            let c0 = c[0], c1 = c[1], c2 = c[2], c3 = c[3], c4 = c[4]
            let s = state + (channel * 5 + b) * 4
            var x1 = s[0], x2 = s[1], y1 = s[2], y2 = s[3]
            var i = 0
            while i < count {
                let idx = i * stride
                let x = p[idx]
                let y = c0 * x + c1 * x1 + c2 * x2 - c3 * y1 - c4 * y2
                x2 = x1; x1 = x
                y2 = y1; y1 = y
                p[idx] = y
                i += 1
            }
            s[0] = x1; s[1] = x2; s[2] = y1; s[3] = y2
        }
    }
}

enum EQTap {
    static func makeAudioMix(for track: AVAssetTrack) -> AVAudioMix? {
        let ctx = EQTapContext()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(ctx).toOpaque()),
            init: { _, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { tap in
                Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, asbd in
                let ctx = Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let d = asbd.pointee
                ctx.sampleRate = d.mSampleRate
                ctx.isFloat = (d.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && d.mBitsPerChannel == 32
                ctx.nonInterleaved = (d.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
                ctx.reset()
            },
            unprepare: nil,
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
                guard status == noErr else { return }
                let ctx = Unmanaged<EQTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                ctx.process(bufferListInOut, frames: Int(numberFramesOut.pointee))
            }
        )
        var tap: MTAudioProcessingTap?
        let err = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard err == noErr, let tap else {
            Unmanaged<EQTapContext>.fromOpaque(callbacks.clientInfo!).release()
            return nil
        }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }
}
