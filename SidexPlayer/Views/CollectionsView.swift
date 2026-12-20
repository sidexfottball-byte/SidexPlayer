import SwiftUI

/// Favourites or recently played.
struct CollectionView: View {
    enum Mode { case favorites, history, frequent, forgotten }
    let mode: Mode
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player

    var body: some View {
        let items: [Track] = {
            switch mode {
            case .favorites: return library.favorites
            case .history: return library.history
            case .frequent: return library.frequent
            case .forgotten: return library.forgotten
            }
        }()
        List {
            ScreenHeader(title: title, subtitle: countText(items.count))
            if !items.isEmpty {
                Button { player.play(items, startAt: 0) } label: {
                    HStack {
                        Image(systemName: "play.fill")
                        Text("Слушать").fontWeight(.semibold)
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 13)
                    .background(Capsule().fill(Theme.red))
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
            }
            ForEach(items) { t in
                HStack(spacing: 8) {
                    TrackRow(track: t)
                    if mode == .frequent {
                        Text("\(library.playCount(t))×").font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(Theme.fgSoft)
                    }
                    Button { library.toggleFavorite(t) } label: {
                        Image(systemName: library.isFavorite(t) ? "heart.fill" : "heart")
                            .foregroundStyle(library.isFavorite(t) ? Theme.red : Theme.fgSoft)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                }
                .glassRow()
                .onTapGesture { player.toggle(t, in: items) }
            }
        }
        .brandedList()
        .overlay {
            if items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.system(size: 40)).foregroundStyle(Theme.fgSoft)
                    Text(emptyText)
                        .font(.subheadline).foregroundStyle(Theme.fgSoft).multilineTextAlignment(.center)
                }
                .padding(28).glass(cornerRadius: 24).padding(24)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if mode == .history, !items.isEmpty {
                    Button("Очистить") { library.clearHistory() }.foregroundStyle(Theme.fg)
                }
            }
        }
        .miniPlayerInset()
    }
}

extension CollectionView {
    var title: String {
        switch mode {
        case .favorites: return "Избранное"
        case .history: return "Недавно слушал"
        case .frequent: return "Часто слушаю"
        case .forgotten: return "Давно не слушал"
        }
    }

    var icon: String {
        switch mode {
        case .favorites: return "heart"
        case .history: return "clock.arrow.circlepath"
        case .frequent: return "flame"
        case .forgotten: return "hourglass"
        }
    }

    var emptyText: String {
        switch mode {
        case .favorites: return "Нажми на сердечко у трека, и он появится здесь."
        case .history: return "Здесь будут треки, которые ты слушал."
        case .frequent: return "Слушай музыку, и здесь появятся твои любимые треки."
        case .forgotten: return "Ты слушал всё за последнюю неделю."
        }
    }
}

/// Auto-made playlists at the top of the Playlists tab.
struct SmartPlaylistRows: View {
    @EnvironmentObject var library: Library

    var body: some View {
        row(.frequent, "flame.fill", "Часто слушаю", library.frequent.count)
        row(.forgotten, "hourglass", "Давно не слушал", library.forgotten.count)
    }

    private func row(_ mode: CollectionView.Mode, _ icon: String, _ title: String, _ count: Int) -> some View {
        NavigationLink { CollectionView(mode: mode) } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.red)
                    Image(systemName: icon).foregroundStyle(.white)
                }
                .frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.fg)
                    Text("Умный плейлист · \(countText(count))").font(.caption).foregroundStyle(Theme.fgSoft)
                }
            }
        }
        .glassRow()
    }
}

/// Two shortcut tiles at the top of the library.
struct CollectionTiles: View {
    @EnvironmentObject var library: Library

    var body: some View {
        HStack(spacing: 10) {
            NavigationLink { CollectionView(mode: .favorites) } label: {
                tile("heart.fill", "Избранное", library.favorites.count)
            }
            NavigationLink { CollectionView(mode: .history) } label: {
                tile("clock.arrow.circlepath", "Недавние", library.history.count)
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 6, trailing: 16))
    }

    private func tile(_ icon: String, _ title: String, _ count: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Theme.red).font(.title3)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.fg)
                Text("\(count)").font(.caption).foregroundStyle(Theme.fgSoft)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .glass(cornerRadius: 18)
    }
}
