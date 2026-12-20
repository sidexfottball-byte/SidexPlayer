import SwiftUI

struct QuranView: View {
    @EnvironmentObject var quran: QuranService
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @State private var showReciters = false

    var body: some View {
        NavigationStack {
            List {
                ScreenHeader(title: "Коран", subtitle: quran.suwar.isEmpty ? nil : "\(quran.tracks.count) сур у этого чтеца")

                PrayerCard()

                if let r = quran.selected {
                    Button { showReciters = true } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle().fill(Theme.ink)
                                Image(systemName: "person.wave.2.fill").foregroundStyle(Theme.paper)
                            }
                            .frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Чтец").font(.caption).foregroundStyle(Theme.fgSoft)
                                Text(r.name).font(.body.weight(.semibold)).foregroundStyle(Theme.fg).lineLimit(1)
                                Text(r.moshaf).font(.caption2).foregroundStyle(Theme.fgSoft).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Text("Сменить").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.red)
                        }
                    }
                    .buttonStyle(.plain)
                    .glassRow()

                    if !quran.tracks.isEmpty {
                        Button { player.play(quran.tracks, startAt: 0) } label: {
                            HStack {
                                Image(systemName: "play.fill")
                                Text("Слушать по порядку").fontWeight(.semibold)
                                Spacer()
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 13)
                            .background(Capsule().fill(Theme.red))
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                    }
                }

                ForEach(quran.tracks) { t in
                    SuraRow(track: t, sura: quran.sura(for: t))
                        .glassRow()
                        .onTapGesture { player.toggle(t, in: quran.tracks) }
                }
            }
            .brandedList()
            .overlay { OnlineStatus(loading: quran.loading && quran.tracks.isEmpty, error: quran.error) {
                Task { await quran.load(force: true) }
            } }
            .sheet(isPresented: $showReciters) { ReciterPicker() }
            .downloadErrorAlert()
            .task { await quran.load() }
            .refreshable { await quran.load(force: true) }
            .miniPlayerInset()
        }
    }
}

struct SuraRow: View {
    let track: Track
    let sura: SuraInfo?
    @EnvironmentObject var player: Player

    var body: some View {
        let isCurrent = player.current?.sourceKey == track.sourceKey && player.current != nil
        HStack(spacing: 12) {
            ZStack {
                Image(systemName: "diamond")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(isCurrent ? Theme.red : Theme.fg.opacity(0.5))
                Text("\(sura?.id ?? 0)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(Theme.fg)
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(sura?.title ?? track.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isCurrent ? Theme.red : Theme.fg)
                    .lineLimit(1)
                Text(sura.map { s in
                    let place = (s.makkia ?? 1) == 1 ? "Мекканская" : "Мединская"
                    return [s.meaning, place].compactMap { $0 }.joined(separator: " · ")
                } ?? "")
                    .lineLimit(1)
                    .font(.caption).foregroundStyle(Theme.fgSoft)
            }
            Spacer(minLength: 0)
            if isCurrent {
                Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "pause.fill").foregroundStyle(Theme.red)
            }
            DownloadButton(track: track)
        }
        .contentShape(Rectangle())
    }
}

struct ReciterPicker: View {
    @EnvironmentObject var quran: QuranService
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let q = search.trimmingCharacters(in: .whitespaces)
        let items = q.isEmpty ? quran.reciters : quran.reciters.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.moshaf.localizedCaseInsensitiveContains(q)
        }
        NavigationStack {
            List(items) { r in
                Button {
                    quran.select(r)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.name).foregroundStyle(Theme.fg)
                            Text("\(r.moshaf) · \(r.surahs.count) сур").font(.caption).foregroundStyle(Theme.fgSoft)
                        }
                        Spacer()
                        if r.id == quran.selected?.id {
                            Image(systemName: "checkmark").foregroundStyle(Theme.red)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $search, prompt: "Поиск чтеца")
            .navigationTitle("Чтецы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
        }
    }
}

struct OnlineMusicView: View {
    @EnvironmentObject var audius: AudiusService
    @EnvironmentObject var player: Player
    @State private var search = ""
    @State private var showAppleMusic = false

    var body: some View {
        NavigationStack {
            List {
                ScreenHeader(title: "Онлайн", subtitle: audius.query.isEmpty ? "В тренде на Audius" : "Найдено: \(audius.tracks.count)")

                Button { showAppleMusic = true } label: {
                    Label("Apple Music", systemImage: "music.note")
                }
                .glassRow()

                ForEach(audius.tracks) { t in
                    HStack(spacing: 8) {
                        TrackRow(track: t)
                        DownloadButton(track: t)
                    }
                    .glassRow()
                    .onTapGesture { player.toggle(t, in: audius.tracks) }
                }

                if !audius.tracks.isEmpty {
                    Text("Музыка с Audius: бесплатно и легально, треки выкладывают сами артисты.")
                        .font(.caption2).foregroundStyle(Theme.fgSoft)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            .brandedList()
            .sheet(isPresented: $showAppleMusic) { AppleMusicView() }
            .searchable(text: $search, prompt: "Артист или трек")
            .onSubmit(of: .search) { Task { await audius.search(search) } }
            .onChange(of: search) { text in
                if text.isEmpty, !audius.query.isEmpty { Task { await audius.search("") } }
            }
            .overlay { OnlineStatus(loading: audius.loading, error: audius.error) {
                Task { await audius.search(search) }
            } }
            .downloadErrorAlert()
            .task { await audius.loadTrending() }
            .miniPlayerInset()
        }
    }
}

struct OnlineStatus: View {
    let loading: Bool
    let error: String?
    let retry: () -> Void

    var body: some View {
        if loading {
            ProgressView().tint(Theme.fg).padding(24).glass(cornerRadius: 20)
        } else if let error {
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(Theme.fgSoft)
                Text(error).font(.subheadline).foregroundStyle(Theme.fg).multilineTextAlignment(.center)
                Button(action: retry) {
                    Text("Повторить").fontWeight(.semibold).foregroundStyle(.white)
                        .padding(.horizontal, 22).padding(.vertical, 10)
                        .background(Capsule().fill(Theme.red))
                }
                .buttonStyle(.plain)
            }
            .padding(24)
            .glass(cornerRadius: 24)
            .padding(24)
        }
    }
}

private struct DownloadErrorAlert: ViewModifier {
    @EnvironmentObject var library: Library

    func body(content: Content) -> some View {
        content.alert(library.downloadError ?? "", isPresented: Binding(
            get: { library.downloadError != nil },
            set: { if !$0 { library.downloadError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        }
    }
}

extension View {
    func downloadErrorAlert() -> some View { modifier(DownloadErrorAlert()) }
}
