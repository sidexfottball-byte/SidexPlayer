import SwiftUI

struct RecorderView: View {
    @EnvironmentObject var recorder: Recorder
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player

    @State private var savedID: UUID?
    @State private var showName = false
    @State private var nameText = ""
    @State private var deleteTrack: Track?
    @State private var shareItem: ShareItem?
    @State private var renameID: UUID?
    @State private var showRename = false
    @State private var renameText = ""

    private var recentVoices: [Track] {
        Array(library.sortedTracks(sort: .date, ascending: false, filter: .voice, search: "").prefix(20))
    }

    var body: some View {
        NavigationStack {
            List {
                ScreenHeader(title: "Запись", subtitle: "Голосовые попадают в медиатеку")

                VStack(spacing: 22) {
                    Text(formatTime(recorder.elapsed))
                        .font(.system(size: 60, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(recorder.isRecording ? Theme.fg : Theme.fgSoft)

                    LevelMeter(levels: recorder.levels, active: recorder.isRecording && !recorder.isPaused)
                        .frame(height: 60)

                    HStack(spacing: 34) {
                        if recorder.isRecording {
                            Button { recorder.cancel() } label: {
                                Image(systemName: "xmark").font(.title3.weight(.bold)).foregroundStyle(Theme.fg)
                                    .frame(width: 56, height: 56)
                                    .glassCircle()
                            }
                        }
                        Button { toggleRecording() } label: {
                            ZStack {
                                Circle().fill(Color.clear).frame(width: 92, height: 92).glassCircle()
                                if recorder.isRecording {
                                    RoundedRectangle(cornerRadius: 9).fill(Theme.red).frame(width: 34, height: 34)
                                } else {
                                    Circle().fill(Theme.red).frame(width: 70, height: 70)
                                        .shadow(color: Theme.red.opacity(0.5), radius: 12, y: 4)
                                }
                            }
                        }
                        if recorder.isRecording {
                            Button { recorder.togglePause() } label: {
                                Image(systemName: recorder.isPaused ? "record.circle" : "pause.fill")
                                    .font(.title3.weight(.bold)).foregroundStyle(Theme.fg)
                                    .frame(width: 56, height: 56)
                                    .glassCircle()
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    Text(recorder.isRecording ? (recorder.isPaused ? "Пауза" : "Идёт запись…") : "Нажми, чтобы записать голосовое")
                        .font(.footnote).foregroundStyle(Theme.fgSoft)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .glass(cornerRadius: 30)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 12, trailing: 16))

                if !recentVoices.isEmpty {
                    Text("Голосовые").font(.headline).foregroundStyle(Theme.fg)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 0, trailing: 20))
                    ForEach(recentVoices) { t in
                        TrackRow(track: t)
                            .glassRow()
                            .onTapGesture { player.toggle(t, in: recentVoices) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) { deleteTrack = t } label: {
                                    Label("Удалить", systemImage: "trash")
                                }
                                Button {
                                    renameID = t.id
                                    renameText = t.title
                                    showRename = true
                                } label: {
                                    Label("Имя", systemImage: "pencil")
                                }
                                .tint(Theme.ink)
                            }
                            .swipeActions(edge: .leading) {
                                Button {
                                    if let url = library.shareURL(for: t) { shareItem = ShareItem(url: url) }
                                } label: {
                                    Label("Поделиться", systemImage: "square.and.arrow.up")
                                }
                                .tint(Theme.red)
                            }
                    }
                }
            }
            .brandedList()
            .alert("Нет доступа к микрофону", isPresented: $recorder.permissionDenied) {
                Button("Настройки") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Разреши доступ к микрофону в настройках, чтобы записывать голосовые.")
            }
            .textPrompt("Название записи", isPresented: $showName, text: $nameText, actionTitle: "Сохранить") { name in
                guard let id = savedID else { return }
                library.rename(id, to: name)
                if let t = library.track(id) { player.trackRenamed(t) }
            }
            .confirmationDialog("Удалить голосовое?", isPresented: Binding(
                get: { deleteTrack != nil }, set: { if !$0 { deleteTrack = nil } }
            ), titleVisibility: .visible, presenting: deleteTrack) { t in
                Button("Удалить «\(t.title)»", role: .destructive) {
                    player.trackDeleted(t.id)
                    library.delete(t.id)
                }
            }
            .textPrompt("Переименовать", isPresented: $showRename, text: $renameText) { name in
                guard let id = renameID else { return }
                library.rename(id, to: name)
                if let t = library.track(id) { player.trackRenamed(t) }
            }
            .shareSheet($shareItem)
            .miniPlayerInset()
        }
    }

    private func toggleRecording() {
        if recorder.isRecording {
            if let result = recorder.stop() {
                let t = library.addRecording(url: result.url, duration: result.duration)
                savedID = t.id
                nameText = t.title
                showName = true
            }
        } else {
            player.pause()
            Task { await recorder.start() }
        }
    }
}

struct LevelMeter: View {
    let levels: [Float]
    let active: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(active ? Theme.red : Theme.fg.opacity(0.2))
                    .frame(width: 4, height: max(4, CGFloat(level) * 60))
            }
        }
        .animation(.linear(duration: 0.1), value: levels)
    }
}
