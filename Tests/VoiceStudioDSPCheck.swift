import Foundation
import AVFoundation

private enum TestError: Error { case assertion(String) }
private func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw TestError.assertion(message) }
}
private func writeFixture(_ url: URL, channels: AVAudioChannelCount, high: Bool = false, seconds: Double = 2) throws {
    let rate = 48000.0
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * rate))!
    buffer.frameLength = buffer.frameCapacity
    for ch in 0..<Int(channels) {
        for i in 0..<Int(buffer.frameLength) {
            let time = Double(i) / rate
            let wave = high ? 0.75 * sin(time * 2 * .pi * 7600) :
                0.48 * sin(time * 2 * .pi * 85) + 0.28 * sin(time * 2 * .pi * 3100) + 0.17 * sin(time * 2 * .pi * 7600)
            buffer.floatChannelData![ch][i] = Float(time < seconds - 0.35 ? wave * (ch == 0 ? 1 : 0.45) : 0)
        }
    }
    let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16])
    try file.write(from: buffer)
}
private func read(_ url: URL) throws -> ([Float], Double, Int) {
    let file = try AVAudioFile(forReading: url)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buffer)
    let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    return (samples, file.processingFormat.sampleRate, Int(file.processingFormat.channelCount))
}
private func rms(_ samples: [Float]) -> Double {
    sqrt(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(1, samples.count)))
}

@main
struct VoiceStudioDSPCheck {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceStudioTest-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try checkVoiceTone(in: dir)
        let source = dir.appendingPathComponent("dry.wav")
        try writeFixture(source, channels: 2)
        let original = try Data(contentsOf: source)
        let neutralURL = dir.appendingPathComponent("neutral.wav")
        let neutralDuration = try VoiceStudioAudio.render(source: source, to: neutralURL, settings: .neutral)
        let (neutral, rate, channels) = try read(neutralURL)
        try require(channels == 2 && rate == 48000 && abs(neutralDuration - 2) < 0.01, "Format or duration changed")
        try require(rms(neutral) > 0.05, "Processed output is silent")
        let effects: [(String, VoiceSettings)] = [
            ("bass", .init(bass: 12)), ("presence", .init(presence: 12)),
            ("compressor", .init(compression: 100)), ("deesser", .init(deEss: 100)),
            ("delay", .init(delay: 70)), ("reverb", .init(reverb: 70)),
            ("pitch", .init(pitch: 7))
        ]
        for (name, setting) in effects {
            let dest = dir.appendingPathComponent(name + ".wav")
            let duration = try VoiceStudioAudio.render(source: source, to: dest, settings: setting)
            let (samples, _, ch) = try read(dest)
            let maxPeak = samples.map { abs($0) }.max() ?? 0
            let difference = rms(zip(neutral, samples).map { $0.0 - $0.1 })
            try require(ch == 2 && samples.allSatisfy(\.isFinite), "Invalid samples/channels: " + name)
            try require(maxPeak <= 0.893, "Limiter exceeded ceiling: " + name)
            try require(difference > 0.001, "Effect did not alter samples: " + name)
            try require(duration >= 1.99, "Unexpected truncation: " + name)
            print(name, "RMS difference:", difference, "sample peak:", maxPeak)
        }
        // Measure the actual first processed samples, not button state.
        let long = dir.appendingPathComponent("preview.wav")
        try writeFixture(long, channels: 1, seconds: 14)
        let dry = try read(long).0
        let now = ProcessInfo.processInfo.systemUptime
        var blocks = 0, frames = 0
        var first: Double?, audible: Double?
        var peak: Float = 0, delta: Double = 0
        let length = try VoiceStudioAudio.streamPreview(source: long, settings: .init(bass: 5, presence: 3, compression: 38, deEss: 18, attack: 14, multiband: 12, saturation: 8, formant: 10), startSeconds: 1) { b in
            if first == nil { first = ProcessInfo.processInfo.systemUptime-now }
            guard let d = b.floatChannelData, b.frameLength > 0 else { throw TestError.assertion("No PCM") }
            for i in 0..<Int(b.frameLength) {
                let v = d[0][i]; if !v.isFinite { throw TestError.assertion("Nonfinite PCM") }
                if audible == nil && abs(v)>0.001 { audible = ProcessInfo.processInfo.systemUptime-now }
                peak = max(peak, abs(v)); let diff = Double(v - dry[48000+frames+i]); delta += diff*diff
            }
            blocks += 1; frames += Int(b.frameLength)
        }
        try require(frames == 576000 && abs(length - 12) < 0.001 && blocks > 1, "Not a streamed 12s clip")
        try require(audible != nil && peak <= 0.893 && sqrt(delta/Double(frames))>0.001, "Invalid wet PCM")
        print("PREVIEW 12s: firstPCM", first ?? -1, "firstAudible", audible ?? -1, "total", ProcessInfo.processInfo.systemUptime-now, "blocks", blocks, "sample peak", peak)
        let mono = dir.appendingPathComponent("mono.wav")
        let monoOut = dir.appendingPathComponent("mono-processed.wav")
        try writeFixture(mono, channels: 1, high: true)
        _ = try VoiceStudioAudio.render(source: mono, to: monoOut,
            settings: .init(bass: 8, presence: 3, compression: 65, deEss: 70, reverb: 24, delay: 16, pitch: -2, attack: 14, multiband: 18, saturation: 20, formant: 30))
        let (monoSamples, _, monoChannels) = try read(monoOut)
        try require(monoChannels == 1 && rms(monoSamples) > 0.001, "Mono recorder format failed")
        try require((monoSamples.map { abs($0) }.max() ?? 1) <= 0.893, "Mono limiter failed")
        // Old AAC/m4a recordings still use the same path.
        let legacy = dir.appendingPathComponent("legacy.m4a")
        let legacyFile = try AVAudioFile(forReading: mono)
        let legacyBuffer = AVAudioPCMBuffer(pcmFormat: legacyFile.processingFormat, frameCapacity: AVAudioFrameCount(legacyFile.length))!
        try legacyFile.read(into: legacyBuffer)
        do {
            let aac = try AVAudioFile(forWriting: legacy, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000])
            try aac.write(from: legacyBuffer)
        }
        let legacyOut = dir.appendingPathComponent("legacy-processed.wav")
        _ = try VoiceStudioAudio.render(source: legacy, to: legacyOut, settings: .init(compression: 30, attack: 14, multiband: 20, saturation: 25, formant: 15))
        let (legacySamples, _, legacyChannels) = try read(legacyOut)
        try require(legacyChannels == 1 && rms(legacySamples) > 0.001, "Legacy m4a failed")
        try require(try Data(contentsOf: source) == original, "Original was changed")
        do {
            _ = try VoiceStudioAudio.render(source: source, to: source, settings: .neutral)
            throw TestError.assertion("Source overwrite allowed")
        } catch {
            if error is TestError { throw error }
        }
        try require(try Data(contentsOf: source) == original, "Original changed after overwrite request")
        print("PASS: audio effects, stereo, source preservation, limiter and export duration")
    }
}
