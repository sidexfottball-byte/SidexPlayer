import SwiftUI

struct ArtworkView: View {
    let track: Track?
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let track, let img = ArtworkCache.shared.image(for: track) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: track?.kind == .voice ? [.orange, .pink] : [.purple, .indigo],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: track?.kind.icon ?? "music.note")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
    }
}

struct TrackRow: View {
    let track: Track
    @EnvironmentObject var player: Player

    var body: some View {
        let isCurrent = player.current?.id == track.id
        HStack(spacing: 12) {
            ArtworkView(track: track)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.body)
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                Text(track.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isCurrent {
                Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                    .foregroundStyle(Color.accentColor)
            }
        }
        .contentShape(Rectangle())
    }
}

struct MiniPlayerView: View {
    @EnvironmentObject var player: Player
    @State private var showFull = false

    var body: some View {
        if let t = player.current {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(width: geo.size.width * progress)
                }
                .frame(height: 2)
                HStack(spacing: 12) {
                    ArtworkView(track: t, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(t.artist ?? t.kind.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button { player.togglePlayPause() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                    }
                    .buttonStyle(.plain)
                    .frame(width: 40, height: 40)
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill").font(.title3)
                    }
                    .buttonStyle(.plain)
                    .frame(width: 36, height: 40)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .background(.ultraThinMaterial)
            .contentShape(Rectangle())
            .onTapGesture { showFull = true }
            .sheet(isPresented: $showFull) { NowPlayingView() }
        }
    }

    private var progress: CGFloat {
        guard player.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, player.currentTime / player.duration)))
    }
}

extension View {
    func miniPlayerInset() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerView() }
    }
}

/// Alert with a single text field.
struct TextPrompt: ViewModifier {
    let title: String
    @Binding var isPresented: Bool
    @Binding var text: String
    var actionTitle: String = "Готово"
    let onCommit: (String) -> Void

    func body(content: Content) -> some View {
        content.alert(title, isPresented: $isPresented) {
            TextField("Название", text: $text)
            Button("Отмена", role: .cancel) {}
            Button(actionTitle) { onCommit(text) }
        }
    }
}

extension View {
    func textPrompt(_ title: String, isPresented: Binding<Bool>, text: Binding<String>,
                    actionTitle: String = "Готово", onCommit: @escaping (String) -> Void) -> some View {
        modifier(TextPrompt(title: title, isPresented: isPresented, text: text, actionTitle: actionTitle, onCommit: onCommit))
    }
}

struct AddToPlaylistSheet: View {
    let trackIDs: [UUID]
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Button {
                    newName = ""
                    showNew = true
                } label: {
                    Label("Новый плейлист", systemImage: "plus")
                }
                ForEach(library.playlists) { p in
                    Button {
                        library.add(trackIDs, to: p.id)
                        dismiss()
                    } label: {
                        HStack {
                            Text(p.name).foregroundStyle(.primary)
                            Spacer()
                            Text("\(p.trackIDs.count)").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("В плейлист")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .textPrompt("Новый плейлист", isPresented: $showNew, text: $newName, actionTitle: "Создать") { name in
                let p = library.createPlaylist(named: name)
                library.add(trackIDs, to: p.id)
                dismiss()
            }
        }
        .presentationDetents([.medium, .large])
    }
}
