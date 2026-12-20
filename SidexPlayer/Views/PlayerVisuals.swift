import SwiftUI
import Combine

/// Artwork shown as a spinning vinyl record.
struct VinylView: View {
    let track: Track?
    let image: UIImage?
    let isPlaying: Bool
    var size: CGFloat = 280
    @State private var angle: Double = 0
    private let timer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.06, green: 0.055, blue: 0.05))
            ForEach(0..<7, id: \.self) { i in
                Circle()
                    .stroke(Color.white.opacity(0.05), lineWidth: 1)
                    .frame(width: size * (0.95 - CGFloat(i) * 0.05), height: size * (0.95 - CGFloat(i) * 0.05))
            }
            Circle()
                .fill(AngularGradient(colors: [.clear, .white.opacity(0.10), .clear, .white.opacity(0.06), .clear],
                                      center: .center))
            ArtworkView(track: track, size: size * 0.42, image: image)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Theme.ink, lineWidth: 2))
            Circle().fill(Theme.ink).frame(width: size * 0.05, height: size * 0.05)
            Image(systemName: "diamond.fill")
                .font(.system(size: size * 0.03))
                .foregroundStyle(Theme.red)
                .offset(y: -size * 0.13)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(angle))
        .shadow(color: .black.opacity(0.55), radius: 28, y: 14)
        .onReceive(timer) { _ in
            if isPlaying { angle = (angle + 1.2).truncatingRemainder(dividingBy: 360) }
        }
    }
}

/// Bars that move with the music (uses the loudness measured in the audio tap).
struct VisualizerView: View {
    let isPlaying: Bool
    var color: Color = Theme.red
    var bars = 28
    @State private var levels: [CGFloat] = Array(repeating: 0.05, count: 28)
    @State private var smooth: CGFloat = 0
    private let timer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            ForEach(0..<bars, id: \.self) { i in
                Capsule()
                    .fill(color.opacity(0.35 + 0.65 * Double(levels[i])))
                    .frame(width: 4, height: max(4, levels[i] * 46))
            }
        }
        .frame(height: 48)
        .onReceive(timer) { date in
            let raw = CGFloat(EQShared.shared.storage[7])
            let target: CGFloat = isPlaying ? max(raw, 0.12) : 0
            smooth += (target - smooth) * 0.25
            let t = date.timeIntervalSinceReferenceDate
            levels = (0..<bars).map { i in
                let x = Double(i)
                let wave = (sin(t * 6 + x * 0.7) + sin(t * 3.7 + x * 1.3) + 2) / 4
                let shape = 1 - abs(x - Double(bars) / 2) / Double(bars)
                return isPlaying ? min(1, smooth * CGFloat(0.4 + wave * 1.4 * shape)) + 0.04 : 0.05
            }
        }
    }
}
