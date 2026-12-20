import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var showAddToPlaylist = false

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]
    private let paperText = Theme.paper

    var body: some View {
        VStack(spacing: 22) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down").font(.headline).foregroundStyle(paperText)
                            .frame(width: 40, height: 40).glassCircle()
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        SDMark(size: 24, ink: paperText)
                        Wordmark(height: 12, color: paperText)
                    }
                    Spacer()
                    Button { showAddToPlaylist = true } label: {
                        Image(systemName: "text.badge.plus").font(.headline).foregroundStyle(paperText)
                            .frame(width: 40, height: 40).glassCircle()
                    }
                    .disabled(player.current == nil)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
                .padding(.top, 12)

                Spacer(minLength: 0)

                ArtworkView(track: player.current, size: 290)
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
                    .scaleEffect(player.isPlaying ? 1 : 0.88)
                    .animation(.spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)

                Spacer(minLength: 0)

                VStack(spacing: 18) {
                    VStack(spacing: 4) {
                        Text(player.current?.title ?? "—")
                            .font(.title2.weight(.heavy)).foregroundStyle(paperText)
                            .lineLimit(2).multilineTextAlignment(.center)
                        Text(player.current?.artist ?? player.current?.kind.title ?? "")
                            .font(.subheadline).foregroundStyle(paperText.opacity(0.6))
                    }

                    VStack(spacing: 4) {
                        Slider(
                            value: Binding(get: { player.currentTime }, set: { player.currentTime = $0 }),
                            in: 0...max(player.duration, 1),
                            onEditingChanged: { editing in
                                player.isScrubbing = editing
                                if !editing { player.seek(to: player.currentTime) }
                            }
                        )
                        .tint(Theme.red)
                        HStack {
                            Text(formatTime(player.currentTime))
                            Spacer()
                            Text("-" + formatTime(max(0, player.duration - player.currentTime)))
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(paperText.opacity(0.55))
                    }

                    HStack {
                        Button { player.toggleShuffle() } label: {
                            Image(systemName: "shuffle").font(.title3)
                                .foregroundStyle(player.shuffle ? Theme.red : paperText.opacity(0.6))
                        }
                        Spacer()
                        Button { player.previous() } label: {
                            Image(systemName: "backward.fill").font(.title).foregroundStyle(paperText)
                        }
                        Spacer()
                        Button { player.togglePlayPause() } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 80, height: 80)
                                .background(Circle().fill(Theme.red))
                                .glassCircle(tint: Theme.red)
                                .shadow(color: Theme.red.opacity(0.55), radius: 18, y: 6)
                        }
                        Spacer()
                        Button { player.next() } label: {
                            Image(systemName: "forward.fill").font(.title).foregroundStyle(paperText)
                        }
                        Spacer()
                        Button { player.cycleRepeat() } label: {
                            Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.title3)
                                .foregroundStyle(player.repeatMode == .off ? paperText.opacity(0.6) : Theme.red)
                        }
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 28) {
                        Button { player.skip(-15) } label: {
                            Image(systemName: "gobackward.15").font(.title3).foregroundStyle(paperText)
                        }
                        Menu {
                            ForEach(rates, id: \.self) { r in
                                Button {
                                    player.setRate(r)
                                } label: {
                                    if r == player.rate { Label(rateText(r), systemImage: "checkmark") } else { Text(rateText(r)) }
                                }
                            }
                        } label: {
                            Text(rateText(player.rate)).font(.subheadline.weight(.bold)).foregroundStyle(paperText)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .glassCapsule()
                        }
                        Button { player.skip(15) } label: {
                            Image(systemName: "goforward.15").font(.title3).foregroundStyle(paperText)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 24)
                .glass(cornerRadius: 34)
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { background }
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $showAddToPlaylist) {
            if let t = player.current {
                AddToPlaylistSheet(trackIDs: [t.id]).environment(\.colorScheme, .light)
            }
        }
        .onChange(of: player.current == nil) { isNil in
            if isNil { dismiss() }
        }
    }

    private var background: some View {
        ZStack {
            Theme.ink
            if let t = player.current, let img = ArtworkCache.shared.image(for: t) {
                Image(uiImage: img).resizable().scaledToFill()
                    .blur(radius: 60).opacity(0.55)
            } else {
                SDMark(size: 520, ink: Color.white.opacity(0.05), diamond: false)
                    .rotationEffect(.degrees(-10))
                    .offset(x: 80, y: -120)
            }
            Circle().fill(Theme.red.opacity(0.45)).frame(width: 380, height: 380)
                .blur(radius: 120).offset(x: -120, y: 260)
            Circle().fill(Theme.paper.opacity(0.12)).frame(width: 300, height: 300)
                .blur(radius: 100).offset(x: 150, y: -280)
        }
        .ignoresSafeArea()
    }

    private func rateText(_ r: Float) -> String {
        let s = r == r.rounded() ? String(format: "%.0f", r) : String(format: "%g", r)
        return s.replacingOccurrences(of: ".", with: ",") + "×"
    }
}
