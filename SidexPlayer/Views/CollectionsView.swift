import SwiftUI

/// Favourites or recently played.
struct CollectionView: View {
    enum Mode { case favorites, history }
    let mode: Mode
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player

    var body: some View {
        let items = mode == .favorites ? library.favorites : library.history
        List {
            ScreenHeader(title: mode == .favorites ? "Избранное" : "Недавно слушал", subtitle: countText(items.count))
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
                    Button { library.toggleFavorite(t) } label: {
                        Image(systemName: library.isFavorite(t) ? "heart.fill" : "heart")
                            .foregroundStyle(library.isFavorite(t) ? Theme.red : Theme.inkSoft)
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
                    Image(systemName: mode == .favorites ? "heart" : "clock.arrow.circlepath")
                        .font(.system(size: 40)).foregroundStyle(Theme.inkSoft)
                    Text(mode == .favorites ? "Нажми на сердечко у трека, и он появится здесь." : "Здесь будут треки, которые ты слушал.")
                        .font(.subheadline).foregroundStyle(Theme.inkSoft).multilineTextAlignment(.center)
                }
                .padding(28).glass(cornerRadius: 24).padding(24)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if mode == .history, !items.isEmpty {
                    Button("Очистить") { library.clearHistory() }.foregroundStyle(Theme.ink)
                }
            }
        }
        .miniPlayerInset()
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
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("\(count)").font(.caption).foregroundStyle(Theme.inkSoft)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .glass(cornerRadius: 18)
    }
}
