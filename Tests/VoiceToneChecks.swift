import Foundation
import AVFoundation

private enum ToneQAError: Error { case failed(String) }
private func qa(_ ok: Bool, _ why: String) throws { if !ok { throw ToneQAError.failed(why) } }

private enum ToneControl: String, CaseIterable {
    case attack, multiband, saturation, formant
    func settings(_ amount: Double) -> VoiceSettings {
        var s = VoiceSettings.neutral
        switch self {
        case .attack: s.attack = amount
        case .multiband: s.multiband = amount
        case .saturation: s.saturation = amount
        case .formant: s.formant = amount
        }
        return s
    }
}

private func fixture(_ rate: Double, _ seconds: Double, _ channels: Int) -> [[Float]] {
    let a = (0..<Int(rate*seconds)).map { i -> Float in
        let t = Double(i)/rate, p = t.truncatingRemainder(dividingBy: 0.4)
        let accent = Int(t/0.4)%4 == 0 ? 1.0 : 0.48
        let bass = 0.60*accent*exp(-p*16)*sin(2 * .pi*85*t)
        let click = 0.13*exp(-p*100)*sin(2 * .pi*4800*t)
        let hum = (0.08+0.06*sin(2 * .pi*t))*sin(2 * .pi*240*t)
        let voice = 0.045*(sin(2 * .pi*700*t)+sin(2 * .pi*1500*t))
        return Float(bass+click+hum+voice+0.06*sin(2 * .pi*6800*t))
    }
    return channels == 1 ? [a] : [a,a.map{$0*0.5}]
}

private func process(_ src: [[Float]], rate: Double, settings: VoiceSettings, block: Int = 4096) throws -> [[Float]] {
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(src.count))!
    let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block))!
    let d = b.floatChannelData!
    var dst = src
    var tone = VoiceToneDSP(rate: rate, channels: src.count, settings: settings)
    for begin in stride(from: 0, to: src[0].count, by: block) {
        let n = min(block, src[0].count-begin)
        b.frameLength = AVAudioFrameCount(n)
        for c in src.indices { src[c].withUnsafeBufferPointer { d[c].update(from: $0.baseAddress!.advanced(by: begin), count: n) } }
        tone.process(b)
        try qa(b.frameLength == AVAudioFrameCount(n), "Changed frame count")
        for c in src.indices { dst[c].withUnsafeMutableBufferPointer { $0.baseAddress!.advanced(by: begin).update(from: d[c], count: n) } }
    }
    return dst
}

private func rmsTone(_ s: [Float]) -> Double { sqrt(s.reduce(0.0){$0+Double($1)*Double($1)}/Double(max(1,s.count))) }
private func peakTone(_ s: [Float]) -> Double { Double(s.map{abs($0)}.max() ?? 0) }

/// Least squares gain matching: a plain volume multiplier cannot pass.
private func shapeDelta(_ r: [Float], _ a: [Float]) -> Double {
    var rr=0.0, ra=0.0, aa=0.0
    for i in r.indices { let x=Double(r[i]), y=Double(a[i]); rr += x*x; ra += x*y; aa += y*y }
    let g=ra/max(1e-12,rr)
    var err=0.0
    for i in r.indices { let d=Double(a[i])-g*Double(r[i]); err += d*d }
    return sqrt(err/max(1e-12,aa))
}

private func projection(_ s: [Float], _ hz: Double, rate: Double) -> Double {
    let start=Int(rate*0.5)
    var re=0.0, im=0.0
    for i in start..<s.count {
        let a=2 * Double.pi * hz * Double(i)/rate, x=Double(s[i])
        re += x*cos(a); im += x*sin(a)
    }
    return 2*sqrt(re*re+im*im)/Double(s.count-start)
}

private func writeTone(_ x:[[Float]], rate:Double, url:URL) throws {
    let fmt=AVAudioFormat(standardFormatWithSampleRate:rate,channels:AVAudioChannelCount(x.count))!
    let b=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:AVAudioFrameCount(x[0].count))!
    b.frameLength=AVAudioFrameCount(x[0].count)
    for c in x.indices { x[c].withUnsafeBufferPointer { b.floatChannelData![c].update(from:$0.baseAddress!,count:x[c].count) } }
    let f=try AVAudioFile(forWriting:url,settings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:rate,AVNumberOfChannelsKey:x.count,AVLinearPCMBitDepthKey:16])
    try f.write(from:b)
}

func checkVoiceTone(in dir: URL) throws {
    for rate in [44100.0,48000.0] {
        for channels in [1,2] {
            let dry=fixture(rate,2,channels)
            let bypass=try process(dry,rate:rate,settings:.neutral)
            try qa(bypass==dry,"Neutral bypass is not bit-exact")
            for effect in ToneControl.allCases {
                let medium=try process(dry,rate:rate,settings:effect.settings(50))
                let strong=try process(dry,rate:rate,settings:effect.settings(100))
                for ch in dry.indices {
                    let d=shapeDelta(dry[ch],medium[ch]), s=shapeDelta(dry[ch],strong[ch])
                    let ratio=rmsTone(medium[ch])/rmsTone(dry[ch])
                    try qa(medium[ch].allSatisfy(\.isFinite) && strong[ch].allSatisfy(\.isFinite),"\(effect) NaN/Inf")
                    try qa(d>0.0007 && s>0.001 && shapeDelta(medium[ch],strong[ch])>0.0007,"\(effect) not audible shaping or no amount response")
                    try qa(ratio>0.5 && ratio<1.6 && peakTone(strong[ch])<2,"\(effect) excessive gain")
                    print("TONE",effect.rawValue,rate,channels,ch,"shape50",d,"shape100",s,"rms ratio",ratio)
                }
                let fragmented=try process(dry,rate:rate,settings:effect.settings(100),block:257)
                let mismatch=zip(strong,fragmented).flatMap { zip($0.0,$0.1).map{abs($0.0-$0.1)} }.max() ?? 0
                try qa(mismatch<=1e-5,"\(effect) block-boundary discontinuity \(mismatch)")
                if channels==2 && (effect == .multiband || effect == .attack || effect == .formant) {
                    let err=zip(strong[0],strong[1]).map{$0.1-0.5*$0.0}
                    try qa(rmsTone(err)<0.001,"\(effect) shifts stereo balance")
                }
            }
        }
    }

    let rate=48000.0
    // Saturation should gently generate harmonics and attenuate loud peaks, not turn up quiet input.
    let sine=(0..<Int(rate*2)).map{Float(0.8*sin(2 * .pi*160*Double($0)/rate))}
    let sat=try process([sine],rate:rate,settings:ToneControl.saturation.settings(100))[0]
    let h=projection(sat,480,rate:rate)/projection(sat,160,rate:rate)
    try qa(h>0.003 && h<0.15 && peakTone(sat)<peakTone(sine),"Saturation harmonic/peak behavior")
    let quiet=sine.map{$0*0.05}
    let quietSat=try process([quiet],rate:rate,settings:ToneControl.saturation.settings(100))[0]
    try qa(abs(rmsTone(quietSat)/rmsTone(quiet)-1)<0.01,"Saturation unexpectedly changes low-level gain")
    print("TONE saturation 3rd harmonic ratio",h)

    // Formant is a resonance-envelope EQ: verify gain at known resonance centers
    // vs neighboring frequencies, while every original spectral line remains in place.
    let tones:[Double]=[100,300,700,1100,1500,2400,6000]
    let chord=(0..<Int(rate*2)).map { i -> Float in
        Float(tones.reduce(0.0){$0+0.025*sin(2 * .pi*$1*Double(i)/rate)})
    }
    let form=try process([chord],rate:rate,settings:ToneControl.formant.settings(100))[0]
    let gain=tones.map{projection(form,$0,rate:rate)/projection(chord,$0,rate:rate)}
    try qa(gain[2]>gain[0]*1.05 && gain[4]>gain[6]*1.05,"Formant resonance centers do not shape spectral envelope: \(gain)")
    for f in tones {
        let same=projection(form,f,rate:rate), moved=max(projection(form,f+23,rate:rate),projection(form,f-23,rate:rate))
        try qa(same>6*moved,"Formant shifted tonal frequency \(f)")
    }
    print("TONE formant spectral gains",gain)

    // Attack: a transient followed by sustained tone. Compare peak onset and settled RMS.
    let transient=(0..<Int(rate*2)).map { i -> Float in
        let t=Double(i)/rate
        return t < 0.5 ? 0 : Float(0.50*sin(2 * .pi*100*t))
    }
    let attack=try process([transient],rate:rate,settings:ToneControl.attack.settings(100))[0]
    let onset=Int(rate*0.5)..<Int(rate*0.54)
    let early=peakTone(Array(attack[onset]))/peakTone(Array(transient[onset]))
    let late=rmsTone(Array(attack.suffix(Int(rate*0.5))))/rmsTone(Array(transient.suffix(Int(rate*0.5))))
    try qa(early>1.01 && early<1.4 && early>late+0.01 && late<1.15,"Attack does not emphasize initial transient")
    print("TONE attack onset",early,"settled",late)

    // A loud low/mid/high mixture should be compressed, but quiet mixture preserved.
    let loud = (0..<Int(rate*2)).map { i -> Float in
        let phase = (2.0 * Double.pi / rate) * Double(i)
        let low = sin(100.0 * phase)
        let mid = sin(900.0 * phase)
        let high = sin(6500.0 * phase)
        return Float(0.28 * (low + mid + high))
    }
    let mb=try process([loud],rate:rate,settings:ToneControl.multiband.settings(100))[0]
    let q=loud.map{$0*0.05}
    let mbQuiet=try process([q],rate:rate,settings:ToneControl.multiband.settings(100))[0]
    try qa(rmsTone(mb)/rmsTone(loud)<0.98 && rmsTone(mb)/rmsTone(loud)>0.6,"Multiband not moderate compression")
    try qa(abs(rmsTone(mbQuiet)/rmsTone(q)-1)<0.02,"Multiband compresses quiet signal")
    print("TONE multiband loud ratio",rmsTone(mb)/rmsTone(loud),"quiet",rmsTone(mbQuiet)/rmsTone(q))

    // 12s combined two-channel DSP timing and actual WAV exports through final limiter.
    let dry=fixture(rate,12,2)
    var all=VoiceSettings.neutral
    all.attack=100; all.multiband=100; all.saturation=100; all.formant=100
    let time=Date()
    let wet=try process(dry,rate:rate,settings:all)
    let elapsed=Date().timeIntervalSince(time)
    try qa(elapsed<10,"12s direct stereo DSP too slow: \(elapsed)")
    try qa(wet.allSatisfy{$0.allSatisfy(\.isFinite)},"Combined effects invalid")
    print("TONE direct 12s stereo seconds",elapsed)
    for channels in [1,2] {
        let src=dir.appendingPathComponent("tone-input-\(channels).wav")
        let dst=dir.appendingPathComponent("tone-output-\(channels).wav")
        let hot=Array(dry.prefix(channels)).map{$0.map{max(-0.99,min(0.99,$0*2.4))}}
        try writeTone(hot,rate:rate,url:src)
        let bytes=try Data(contentsOf:src), start=Date()
        let duration=try VoiceStudioAudio.render(source:src,to:dst,settings:all)
        let file=try AVAudioFile(forReading:dst)
        try qa(file.processingFormat.channelCount==AVAudioChannelCount(channels) && file.processingFormat.sampleRate==rate && abs(duration-12)<0.015,"Export changed format/duration")
        let buf=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.length))!
        try file.read(into:buf)
        for c in 0..<channels {
            let y=Array(UnsafeBufferPointer(start:buf.floatChannelData![c],count:Int(buf.frameLength)))
            try qa(y.allSatisfy(\.isFinite) && peakTone(y)<=0.893 && rmsTone(y)>0.001,"Final limiter/audio failure")
        }
        try qa(try Data(contentsOf:src)==bytes,"Source was modified")
        print("TONE real 12s WAV",channels,"ch seconds",Date().timeIntervalSince(start))
    }
    print("PASS: VoiceTone zero bypass, 4 real effects, semantic/amount tests, stereo/mono, streaming, 12s timing and export limiter")
}
