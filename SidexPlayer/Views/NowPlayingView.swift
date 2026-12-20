import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var showAddToPlaylist = false

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        VStack(spacing: 24) {
            Capsule().fill(Color.secondary.opacity(0.4)).frame(width: 40, height: 5).padding(.top, 8)

            Spacer(minLength: 0)

            ArtworkView(track: player.current, size: 300)
                .shadow(radius: 20, y: 10)
                .scaleEffect(player.isPlaying ? 1 : 0.9)
                .animation(.spring(response: 0.4), value: player.isPlaying)

            VStack(spacing: 4) {
                Text(player.current?.title ?? "—")
                    .font(.title2.weight(.bold)).lineLimit(2).multilineTextAlignment(.center)
                Text(player.current?.artist ?? player.current?.kind.title ?? "")
                    .font(.body).foregroundStyle(.secondary)
            }
            .padding(.horizontal)

            VStack(spacing: 4) {
                Slider(
                    value: Binding(get: { player.currentTime }, set: { player.currentTime = $0 }),
                    in: 0...max(player.duration, 1),
                    onEditingChanged: { editing in
                        player.isScrubbing = editing
                        if !editing { player.seek(to: player.currentTime) }
                    }
                )
                HStack {
                    Text(formatTime(player.currentTime))
                    Spacer()
                    Text("-" + formatTime(max(0, player.duration - player.currentTime)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 28)

            HStack(spacing: 28) {
                Button { player.toggleShuffle() } label: {
                    Image(systemName: "shuffle").font(.title3)
                        .foregroundStyle(player.shuffle ? Color.accentColor : Color.secondary)
                }
                Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title) }
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 72))
                }
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.title) }
                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.title3)
                        .foregroundStyle(player.repeatMode == .off ? Color.secondary : Color.accentColor)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)

            HStack(spacing: 32) {
                Button { player.skip(-15) } label: { Image(systemName: "gobackward.15").font(.title3) }
                Menu {
                    ForEach(rates, id: \.self) { r in
                        Button {
                            player.setRate(r)
                        } label: {
                            if r == player.rate { Label(rateText(r), systemImage: "checkmark") } else { Text(rateText(r)) }
                        }
                    }
                } label: {
                    Text(rateText(player.rate)).font(.headline)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Color.secondary.opacity(0.2)))
                }
                Button { showAddToPlaylist = true } label: { Image(systemName: "text.badge.plus").font(.title3) }
                    .disabled(player.current == nil)
                Button { player.skip(15) } label: { Image(systemName: "goforward.15").font(.title3) }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)

            Spacer(minLength: 0)
        }
        .padding(.bottom, 24)
        .sheet(isPresented: $showAddToPlaylist) {
            if let t = player.current { AddToPlaylistSheet(trackIDs: [t.id]) }
        }
        .onChange(of: player.current == nil) { isNil in
            if isNil { dismiss() }
        }
    }

    private func rateText(_ r: Float) -> String {
        let s = r == r.rounded() ? String(format: "%.0f", r) : String(format: "%g", r)
        return s.replacingOccurrences(of: ".", with: ",") + "×"
    }
}
