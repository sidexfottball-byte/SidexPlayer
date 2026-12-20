import SwiftUI

struct EqualizerView: View {
    @EnvironmentObject var eq: Equalizer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Text("Эквалайзер").font(.title2.weight(.heavy)).foregroundStyle(Theme.paper)
                Spacer()
                Toggle("", isOn: $eq.enabled).labelsHidden().tint(Theme.red)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Equalizer.presets, id: \.name) { p in
                        let on = eq.presetName == p.name
                        Button { eq.choose(p.gains) } label: {
                            Text(p.name).font(.subheadline.weight(.semibold))
                                .foregroundStyle(on ? .white : Theme.paper)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Capsule().fill(on ? Theme.red : Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<Equalizer.frequencies.count, id: \.self) { i in
                    VStack(spacing: 8) {
                        Text(String(format: "%+.0f", eq.gains[i]))
                            .font(.caption.monospacedDigit()).foregroundStyle(Theme.paper.opacity(0.7))
                        BandSlider(value: Binding(
                            get: { eq.gains[i] },
                            set: { v in var g = eq.gains; g[i] = (v * 2).rounded() / 2; eq.gains = g }
                        ))
                        .frame(width: 36, height: 190)
                        Text(Equalizer.labels[i]).font(.caption2.weight(.semibold)).foregroundStyle(Theme.paper.opacity(0.7))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .opacity(eq.enabled ? 1 : 0.4)
            .disabled(!eq.enabled)

            Text("Работает для музыки из медиатеки и онлайн.")
                .font(.caption2).foregroundStyle(Theme.paper.opacity(0.5))
        }
        .padding(22)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.ink.ignoresSafeArea())
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

/// Vertical slider, -12…+12 dB.
struct BandSlider: View {
    @Binding var value: Float
    private let range: ClosedRange<Float> = -12...12

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let t = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.white.opacity(0.1)).frame(width: 6)
                Rectangle().fill(Color.white.opacity(0.25)).frame(width: 18, height: 1)
                    .offset(y: -h / 2)
                Capsule().fill(Theme.red).frame(width: 6, height: max(6, h * t))
                Circle().fill(Theme.paper).frame(width: 24, height: 24)
                    .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                    .offset(y: -(h - 24) * t)
            }
            .frame(width: geo.size.width, height: h)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let p = 1 - min(max(g.location.y / h, 0), 1)
                value = range.lowerBound + Float(p) * (range.upperBound - range.lowerBound)
            })
        }
    }
}
