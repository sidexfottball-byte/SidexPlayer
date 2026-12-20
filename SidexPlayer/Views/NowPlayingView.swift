import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @StateObject private var lyrics = LyricsService()
    @State private var showAddToPlaylist = false
    @State private var showEQ = UserDefaults.standard.bool(forKey: "eq")
    @State private var showText = UserDefaults.standard.bool(forKey: "showtext")
    @State private var dragOffset: CGFloat = 0
    @State private var shareItem: ShareItem?
    @AppStorage("playerStyle") private var playerStyle = "vinyl"
    @AppStorage("visualizer") private var visualizerOn = true

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]
    private let paperText = Theme.paper

    private var textLabel: String {
        player.current?.kind == .quran ? "Перевод" : "Текст"
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down").font(.headline).foregroundStyle(paperText)
                        .frame(width: 40, height: 40).glassCircle()
                }
                Spacer()
                SDMark(size: 30, ink: paperText)
                    .padding(.leading, 44)
                Spacer()
                Button { if let t = player.current { library.toggleFavorite(t) } } label: {
                    let fav = player.current.map { library.isFavorite($0) } ?? false
                    Image(systemName: fav ? "heart.fill" : "heart")
                        .font(.headline)
                        .foregroundStyle(fav ? Theme.red : paperText)
                        .frame(width: 40, height: 40).glassCircle()
                }
                .disabled(player.current == nil)
                Button { withAnimation(.easeInOut(duration: 0.25)) { showText.toggle() } } label: {
                    Image(systemName: player.current?.kind == .quran ? "book" : "quote.bubble")
                        .font(.headline)
                        .foregroundStyle(showText ? Theme.red : paperText)
                        .frame(width: 40, height: 40).glassCircle()
                }
                .disabled(player.current == nil || player.current?.kind == .voice)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.top, 12)

            if showText {
                TextPanel(lyrics: lyrics, label: textLabel)
                    .padding(.horizontal, 14)
                    .transition(.opacity)
            } else {
                Spacer(minLength: 0)
                if playerStyle == "vinyl" {
                    VinylView(track: player.current, image: player.artworkImage, isPlaying: player.isPlaying, size: 280)
                } else {
                    ArtworkView(track: player.current, size: 280, image: player.artworkImage)
                        .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
                        .scaleEffect(player.isPlaying ? 1 : 0.88)
                        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)
                }
                if visualizerOn {
                    VisualizerView(isPlaying: player.isPlaying, color: player.artworkColor ?? Theme.red)
                        .padding(.top, 4)
                }
                Spacer(minLength: 0)
            }

            controls
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { background }
        .offset(y: dragOffset)
        .gesture(
            DragGesture(minimumDistance: 15)
                .onChanged { g in
                    let dy = g.translation.height
                    if dy > 0, abs(dy) > abs(g.translation.width) { dragOffset = dy }
                }
                .onEnded { g in
                    if g.translation.height > 140 || g.predictedEndTranslation.height > 400 {
                        dismiss()
                    } else {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { dragOffset = 0 }
                    }
                }
        )
        .clearPresentationBackground()
        .environment(\.colorScheme, .dark)
        .task(id: showText ? player.current?.id : nil) {
            if showText { await lyrics.load(for: player.current) }
        }
        .sheet(isPresented: $showAddToPlaylist) {
            if let t = player.current {
                AddToPlaylistSheet(trackIDs: [t.id]).environment(\.colorScheme, .light)
            }
        }
        .sheet(isPresented: $showEQ) { EqualizerView() }
        .shareSheet($shareItem)
        .onChange(of: player.current == nil) { isNil in
            if isNil { dismiss() }
        }
    }

    private var controls: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text(player.current?.title ?? "—")
                    .font(.title3.weight(.heavy)).foregroundStyle(paperText)
                    .lineLimit(2).multilineTextAlignment(.center)
                Text(player.current?.artist ?? player.current?.kind.title ?? "")
                    .font(.subheadline).foregroundStyle(paperText.opacity(0.6)).lineLimit(1)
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
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 76, height: 76)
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

            HStack {
                sleepMenu
                Spacer()
                Button { player.skip(-15) } label: {
                    Image(systemName: "gobackward.15").font(.title3).foregroundStyle(paperText)
                }
                Spacer()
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
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .glassCapsule()
                }
                Spacer()
                Button { player.skip(15) } label: {
                    Image(systemName: "goforward.15").font(.title3).foregroundStyle(paperText)
                }
                Spacer()
                Button { player.cycleLoop() } label: {
                    Text(loopLabel)
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(player.loopA == nil ? paperText : .white)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(Capsule().fill(player.loopA == nil ? Color.clear : Theme.red))
                        .overlay(Capsule().strokeBorder(paperText.opacity(player.loopA == nil ? 0.5 : 0), lineWidth: 1))
                }
                Spacer()
                moreMenu
            }
            .buttonStyle(.plain)

            if let a = player.loopA {
                Text(player.loopB.map { "Повтор отрезка \(formatTime(a)) – \(formatTime($0))" }
                     ?? "Точка A: \(formatTime(a)). Нажми ещё раз в конце отрезка")
                    .font(.caption2).foregroundStyle(Theme.red)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 20)
        .glass(cornerRadius: 34)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private var loopLabel: String {
        if player.loopA == nil { return "A–B" }
        return player.loopB == nil ? "A…" : "A–B ✕"
    }

    private var moreMenu: some View {
        Menu {
            Button { showEQ = true } label: { Label("Эквалайзер", systemImage: "slider.vertical.3") }
            Picker("Вид плеера", selection: $playerStyle) {
                Label("Пластинка", systemImage: "record.circle").tag("vinyl")
                Label("Обложка", systemImage: "square").tag("cover")
            }
            Toggle(isOn: $visualizerOn) { Label("Волны под музыку", systemImage: "waveform") }
            Menu {
                ForEach([0.0, 3, 5, 8, 12], id: \.self) { sec in
                    Button {
                        player.crossfade = sec
                    } label: {
                        let title = sec == 0 ? "Выключен" : "\(Int(sec)) сек"
                        if player.crossfade == sec { Label(title, systemImage: "checkmark") } else { Text(title) }
                    }
                }
            } label: {
                Label(player.crossfade > 0 ? "Кроссфейд: \(Int(player.crossfade)) сек" : "Кроссфейд",
                      systemImage: "arrow.triangle.merge")
            }
            if let t = player.current, t.remoteURL == nil {
                Button { showAddToPlaylist = true } label: { Label("В плейлист", systemImage: "text.badge.plus") }
                Button {
                    if let url = library.shareURL(for: t) { shareItem = ShareItem(url: url) }
                } label: { Label("Поделиться", systemImage: "square.and.arrow.up") }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(paperText)
        }
    }

    private var sleepMenu: some View {
        Menu {
            Button("Выключить таймер") { player.setSleepTimer(minutes: nil) }
            ForEach([15, 30, 45, 60, 90], id: \.self) { m in
                Button("Через \(m) мин") { player.setSleepTimer(minutes: m) }
            }
            Button("В конце трека") { player.setSleepAtTrackEnd() }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: player.sleepActive ? "moon.zzz.fill" : "moon")
                    .font(.title3)
                    .foregroundStyle(player.sleepActive ? Theme.red : paperText)
                if let end = player.sleepEndDate {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(formatTime(max(0, end.timeIntervalSince(ctx.date))))
                            .font(.system(size: 9, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Theme.red)
                    }
                } else if player.sleepAtTrackEnd {
                    Text("трек").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.red)
                }
            }
        }
    }

    private var background: some View {
        ZStack {
            Theme.ink
            if let tint = player.artworkColor {
                LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.55), Theme.ink],
                               startPoint: .top, endPoint: .bottom)
            }
            if let img = player.artworkImage {
                Image(uiImage: img).resizable().scaledToFill()
                    .blur(radius: 70).opacity(0.45)
            } else {
                SDMark(size: 520, ink: Color.white.opacity(0.05), diamond: false)
                    .rotationEffect(.degrees(-10))
                    .offset(x: 80, y: -120)
            }
            Circle().fill((player.artworkColor ?? Theme.red).opacity(0.45)).frame(width: 380, height: 380)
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

extension View {
    /// Lets the app show through while the full-screen player is dragged down.
    @ViewBuilder func clearPresentationBackground() -> some View {
        if #available(iOS 16.4, *) {
            self.presentationBackground(.clear)
        } else {
            self
        }
    }
}

/// Song lyrics or Quran translation, in a glass panel.
struct TextPanel: View {
    @ObservedObject var lyrics: LyricsService
    let label: String
    @EnvironmentObject var player: Player

    var body: some View {
        Group {
            switch lyrics.state {
            case .idle, .loading:
                ProgressView().tint(Theme.paper).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .none:
                VStack(spacing: 8) {
                    Image(systemName: "text.badge.xmark").font(.largeTitle)
                    Text(label == "Перевод" ? "Перевод не загрузился" : "Текст не нашёлся").font(.subheadline)
                }
                .foregroundStyle(Theme.paper.opacity(0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .plain(let text):
                ScrollView {
                    Text(text).font(.body).foregroundStyle(Theme.paper)
                        .lineSpacing(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                }
            case .synced(let lines):
                syncedView(lines)
            case .quran(let ayahs):
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(ayahs) { a in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top) {
                                    ZStack {
                                        Image(systemName: "diamond").font(.system(size: 26, weight: .light))
                                            .foregroundStyle(Theme.red)
                                        Text("\(a.id)").font(.system(size: 10, weight: .bold).monospacedDigit())
                                            .foregroundStyle(Theme.paper)
                                    }
                                    Text(a.arabic)
                                        .font(.system(size: 22))
                                        .foregroundStyle(Theme.paper)
                                        .multilineTextAlignment(.trailing)
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                        .environment(\.layoutDirection, .rightToLeft)
                                }
                                Text(a.translation).font(.callout).foregroundStyle(Theme.paper.opacity(0.75))
                            }
                        }
                        Text("Перевод смыслов: Э. Кулиев (alquran.cloud)")
                            .font(.caption2).foregroundStyle(Theme.paper.opacity(0.4))
                    }
                    .padding(20)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glass(cornerRadius: 28)
    }

    private func syncedView(_ lines: [LyricLine]) -> some View {
        let currentID = lines.last { $0.time <= player.currentTime + 0.3 }?.id
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(lines) { l in
                        Text(l.text.isEmpty ? "♪" : l.text)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(l.id == currentID ? Theme.paper : Theme.paper.opacity(0.35))
                            .id(l.id)
                            .onTapGesture { player.seek(to: l.time) }
                    }
                }
                .padding(20)
            }
            .onChange(of: currentID) { id in
                guard let id else { return }
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}
