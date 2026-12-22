import Foundation
import AVFoundation

/// Mild streaming tone processing; final limiter runs downstream.
struct VoiceToneDSP {
    private let channels: Int
    private let attack, multiband, saturation, formant: Float
    private let bassAlpha, highAlpha, bandAttack, bandRelease: Float
    private let fastRise, fastFall, slowRise, slowFall: Float
    private var low, broad, lows, mids, highs: [Float]
    private var lowerBand = VoiceToneBand()
    private var middleBand = VoiceToneBand()
    private var upperBand = VoiceToneBand()
    private var fast: Float = 0
    private var slow: Float = 0
    private var firstResonance, secondResonance: [VoiceToneResonance]

    init(rate: Double, channels: Int, settings: VoiceSettings) {
        let hz = rate.isFinite && rate > 0 ? rate : 48000
        let n = max(1, channels)
        self.channels = n
        func normalized(_ v: Double) -> Float { v.isFinite ? Float(min(100, max(0, v)) / 100) : 0 }
        func time(_ seconds: Double) -> Float { Float(1 - exp(-1 / (seconds * hz))) }
        func split(_ f: Double) -> Float { Float(1 - exp(-2 * Double.pi * min(f, hz * 0.4) / hz)) }
        attack = normalized(settings.attack)
        multiband = normalized(settings.multiband)
        saturation = normalized(settings.saturation)
        formant = normalized(settings.formant)
        bassAlpha = split(180)
        highAlpha = split(3400)
        bandAttack = time(0.007)
        bandRelease = time(0.105)
        fastRise = time(0.0015)
        fastFall = time(0.018)
        slowRise = time(0.025)
        slowFall = time(0.090)
        low = Array(repeating: 0, count: n)
        broad = Array(repeating: 0, count: n)
        lows = Array(repeating: 0, count: n)
        mids = Array(repeating: 0, count: n)
        highs = Array(repeating: 0, count: n)
        firstResonance = Array(repeating: VoiceToneResonance(rate: hz, frequency: 700, q: 1.65), count: n)
        secondResonance = Array(repeating: VoiceToneResonance(rate: hz, frequency: 1500, q: 2.15), count: n)
    }

    mutating func process(_ b: AVAudioPCMBuffer) {
        // Exact bypass at zero, no gain or filter coloration.
        guard attack > 0 || multiband > 0 || saturation > 0 || formant > 0 else { return }
        guard !b.format.isInterleaved, b.format.channelCount == AVAudioChannelCount(channels), let samples = b.floatChannelData else { return }
        let shape = saturation * 0.85
        let wet = saturation * 0.70
        for i in 0..<Int(b.frameLength) {
            // Complementary first-order crossovers: low + mid + high = dry.
            if multiband > 0 {
                var lowPeak: Float = 0
                var midPeak: Float = 0
                var highPeak: Float = 0
                for c in 0..<channels {
                    let x = samples[c][i].isFinite ? samples[c][i] : 0
                    low[c] += bassAlpha * (x - low[c])
                    broad[c] += highAlpha * (x - broad[c])
                    let l = low[c], m = broad[c] - l, h = x - broad[c]
                    lows[c] = l; mids[c] = m; highs[c] = h
                    lowPeak = max(lowPeak, abs(l)); midPeak = max(midPeak, abs(m)); highPeak = max(highPeak, abs(h))
                }
                // Shared band gains maintain the stereo image.
                let g0 = lowerBand.update(peak: lowPeak, threshold: 0.17, amount: multiband, attack: bandAttack, release: bandRelease)
                let g1 = middleBand.update(peak: midPeak, threshold: 0.14, amount: multiband, attack: bandAttack, release: bandRelease)
                let g2 = upperBand.update(peak: highPeak, threshold: 0.085, amount: multiband, attack: bandAttack, release: bandRelease)
                for c in 0..<channels { samples[c][i] = lows[c] * g0 + mids[c] * g1 + highs[c] * g2 }
            }
            // Positive onset contrast only, bounded by +2.6 dB (x1.35).
            var transientGain: Float = 1
            if attack > 0 {
                var peak: Float = 0
                for c in 0..<channels {
                    let x = samples[c][i]
                    if x.isFinite { peak = max(peak, abs(x)) }
                }
                fast += (peak > fast ? fastRise : fastFall) * (peak - fast)
                slow += (peak > slow ? slowRise : slowFall) * (peak - slow)
                let onset = min(1, max(0, (fast - slow) / (fast + slow + 0.018)))
                transientGain = 1 + 0.35 * attack * onset
            }
            for c in 0..<channels {
                let raw = samples[c][i]
                var y = (raw.isFinite ? raw : 0) * transientGain
                if formant > 0 {
                    // Fixed-frequency resonant timbre: not formant shifting, pitch correction or voice replacement.
                    let resonant = 0.24 * firstResonance[c].process(y) + 0.19 * secondResonance[c].process(y)
                    y += formant * resonant
                }
                if saturation > 0 {
                    // Monotonic odd soft saturation, unity slope at zero, no makeup-volume boost.
                    let shaped = y / sqrtf(1 + (shape * y) * (shape * y))
                    y += wet * (shaped - y)
                }
                samples[c][i] = y.isFinite ? y : 0
            }
        }
    }
}

private struct VoiceToneBand {
    var envelope: Float = 0
    private var gain: Float = 1
    /// Smooth downward compression with no more than -3.1 dB reduction at maximum, no makeup.
    mutating func update(peak: Float, threshold: Float, amount: Float, attack: Float, release: Float) -> Float {
        envelope += (peak > envelope ? attack : release) * (peak - envelope)
        let over = max(0, envelope - threshold) / (envelope + threshold)
        let target = 1 - amount * min(0.30, 0.45 * over)
        gain += (target < gain ? attack : release) * (target - gain)
        return gain
    }
}

private struct VoiceToneResonance {
    private let b0, b2, a1, a2: Float
    private var z1: Float = 0
    private var z2: Float = 0
    init(rate: Double, frequency: Double, q: Double) {
        // RBJ constant-peak band-pass, stable for clamped frequency and Q.
        let omega = 2 * Double.pi * min(frequency, rate * 0.4) / rate
        let alpha = sin(omega) / (2 * q)
        let scale = 1 + alpha
        let first = Float(alpha / scale)
        b0 = first; b2 = -first
        a1 = Float(-2 * cos(omega) / scale)
        a2 = Float((1 - alpha) / scale)
    }
    mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = -a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}
