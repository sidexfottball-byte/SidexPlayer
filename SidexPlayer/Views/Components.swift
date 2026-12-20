import SwiftUI

struct ArtworkView: View {
    let track: Track?
    var size: CGFloat = 44
    var image: UIImage? = nil

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let track, let img = ArtworkCache.shared.image(for: track) {
                Image(uiImage: img).resizable().scaledToFill()
            } else if let url = track?.remoteArtworkURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        fallback
                    }
                }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
    }

    @ViewBuilder private var fallback: some View {
        switch track?.kind {
        case .voice?:
            ZStack {
                LinearGradient(colors: [Theme.ink, Color(red: 0.2, green: 0.17, blue: 0.15)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "waveform")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(Theme.red)
            }
        case .quran?:
            ZStack {
                LinearGradient(colors: [Theme.ink, Color(red: 0.2, green: 0.17, blue: 0.15)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "book.closed.fill")
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(Theme.paper)
                Image(systemName: "diamond.fill")
                    .font(.system(size: size * 0.16))
                    .foregroundStyle(Theme.red)
                    .offset(x: size * 0.22, y: -size * 0.22)
            }
        default:
            ZStack {
                LinearGradient(colors: [Theme.paper, Theme.paperDeep],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                SDMark(size: size * 0.78, ink: Theme.ink)
            }
        }
    }
}

/// Save an online track into the library.
struct DownloadButton: View {
    let track: Track
    @EnvironmentObject var library: Library

    var body: some View {
        Group {
            if library.isDownloaded(track.sourceKey) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.red)
            } else if let key = track.sourceKey, library.downloading.contains(key) {
                ProgressView().tint(Theme.fg)
            } else {
                Button {
                    Task { await library.download(track) }
                } label: {
                    Image(systemName: "arrow.down.circle").foregroundStyle(Theme.fg)
                }
                .buttonStyle(.plain)
            }
        }
        .font(.title2)
        .frame(width: 36, height: 36)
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
                    .foregroundStyle(isCurrent ? Theme.red : Theme.fg)
                    .lineLimit(1)
                Text(track.subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.fgSoft)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isCurrent {
                Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                    .foregroundStyle(Theme.red)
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
            HStack(spacing: 12) {
                ArtworkView(track: t, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.fg).lineLimit(1)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.fg.opacity(0.12))
                            Capsule().fill(Theme.red).frame(width: geo.size.width * progress)
                        }
                    }
                    .frame(height: 3)
                }
                Spacer(minLength: 0)
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3).foregroundStyle(Theme.fg)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.body).foregroundStyle(Theme.fg)
                        .frame(width: 34, height: 40)
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .glassCapsule()
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
            .onTapGesture { showFull = true }
            .fullScreenCover(isPresented: $showFull) { NowPlayingView() }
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

/// System share sheet (Telegram, Messages, Files…).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ShareTrackModifier: ViewModifier {
    @Binding var item: ShareItem?

    func body(content: Content) -> some View {
        content.sheet(item: $item) { s in
            ShareSheet(items: [s.url])
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
    }
}

extension View {
    func shareSheet(_ item: Binding<ShareItem?>) -> some View { modifier(ShareTrackModifier(item: item)) }
}
