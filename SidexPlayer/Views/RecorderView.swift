import SwiftUI

struct RecorderView: View {
    @EnvironmentObject var recorder: Recorder
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player

    @State private var savedID: UUID?
    @State private var showName = false
    @State private var nameText = ""

    private var recentVoices: [Track] {
        Array(library.sortedTracks(sort: .date, ascending: false, filter: .voice, search: "").prefix(20))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 24) {
                        Text(formatTime(recorder.elapsed))
                            .font(.system(size: 56, weight: .light, design: .rounded).monospacedDigit())
                            .foregroundStyle(recorder.isRecording ? .primary : .secondary)

                        LevelMeter(levels: recorder.levels, active: recorder.isRecording && !recorder.isPaused)
                            .frame(height: 60)

                        HStack(spacing: 36) {
                            if recorder.isRecording {
                                Button { recorder.cancel() } label: {
                                    Image(systemName: "xmark").font(.title2)
                                        .frame(width: 56, height: 56)
                                        .background(Circle().fill(Color.secondary.opacity(0.2)))
                                }
                            }
                            Button { toggleRecording() } label: {
                                ZStack {
                                    Circle().stroke(Color.red.opacity(0.4), lineWidth: 4).frame(width: 84, height: 84)
                                    if recorder.isRecording {
                                        RoundedRectangle(cornerRadius: 8).fill(Color.red).frame(width: 34, height: 34)
                                    } else {
                                        Circle().fill(Color.red).frame(width: 68, height: 68)
                                    }
                                }
                            }
                            if recorder.isRecording {
                                Button { recorder.togglePause() } label: {
                                    Image(systemName: recorder.isPaused ? "record.circle" : "pause.fill").font(.title2)
                                        .frame(width: 56, height: 56)
                                        .background(Circle().fill(Color.secondary.opacity(0.2)))
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        Text(recorder.isRecording ? (recorder.isPaused ? "Пауза" : "Идёт запись…") : "Нажми, чтобы записать голосовое")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }

                if !recentVoices.isEmpty {
                    Section("Голосовые") {
                        ForEach(recentVoices) { t in
                            TrackRow(track: t)
                                .onTapGesture { player.toggle(t, in: recentVoices) }
                        }
                    }
                }
            }
            .navigationTitle("Запись")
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
                    .fill(active ? Color.red : Color.secondary.opacity(0.5))
                    .frame(width: 4, height: max(4, CGFloat(level) * 60))
            }
        }
        .animation(.linear(duration: 0.1), value: levels)
    }
}
