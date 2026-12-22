import SwiftUI

/// The recorder lives in the Library list, so saved voices stay in the same tab.
struct LibraryRecorderRow: View {
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player
    @Binding var expanded: Bool
    let onSave: (Track) -> Void
    @State private var startTask: Task<Void, Never>?

    private var busy: Bool { recorder.isStarting || recorder.isRecording }

    var body: some View {
        VStack(spacing: 8) {
            Button {
                expanded.toggle()
            } label: {
                HStack {
                    Label("Запись", systemImage: "mic.fill")
                        .font(.headline)
                    Spacer()
                    Image(systemName: expanded || busy ? "chevron.up" : "chevron.down")
                        .foregroundStyle(Theme.fgSoft)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityLabel(expanded || busy ? "Свернуть запись" : "Запись")
            .accessibilityIdentifier("library.recorder")

            if expanded || busy {
                controls.padding(.bottom, 18)
            }
        }
        .foregroundStyle(Theme.fg)
        .frame(maxWidth: .infinity)
        .glass(cornerRadius: 20)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
        .onDisappear { startTask?.cancel() } // Do not start after a late permission response.
        .alert("Не удалось начать запись", isPresented: $recorder.startError) {
            Button("Закрыть", role: .cancel) {}
        } message: {
            Text("Проверь, что микрофон доступен и в памяти достаточно места.")
        }
        .alert("Нет доступа к микрофону", isPresented: $recorder.permissionDenied) {
            Button("Настройки") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Разреши доступ к микрофону в настройках, чтобы записывать голосовые.")
        }
    }

    private var controls: some View {
        VStack(spacing: 22) {
            Text(formatTime(recorder.isRecording ? recorder.elapsed : 0))
                .font(.system(size: 60, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(recorder.isRecording ? Theme.fg : Theme.fgSoft)

            LevelMeter(levels: recorder.levels, active: recorder.isRecording && !recorder.isPaused)
                .frame(height: 60)

            if recorder.isRecording && !recorder.isPaused {
                let peak = recorder.peakDB
                Text(peak >= -1 ? "Почти перегруз · отодвинь микрофон" :
                     (peak > -90 ? String(format: "Пик %.0f дБ", peak) : "Пик ниже −90 дБ"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(peak >= -1 ? Theme.red : Theme.fgSoft)
            }

            HStack(spacing: 34) {
                if recorder.isRecording {
                    Button { recorder.cancel() } label: {
                        Image(systemName: "xmark").font(.title3.weight(.bold)).foregroundStyle(Theme.fg)
                            .frame(width: 56, height: 56)
                            .glassCircle()
                    }
                    .accessibilityLabel("Отменить запись")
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
                .disabled(recorder.isStarting)
                .accessibilityLabel(recorder.isRecording ? "Остановить запись" : "Начать запись")
                .accessibilityIdentifier("voice.record.toggle")
                if recorder.isRecording {
                    Button { recorder.togglePause() } label: {
                        Image(systemName: recorder.isPaused ? "record.circle" : "pause.fill")
                            .font(.title3.weight(.bold)).foregroundStyle(Theme.fg)
                            .frame(width: 56, height: 56)
                            .glassCircle()
                    }
                    .accessibilityLabel(recorder.isPaused ? "Продолжить запись" : "Приостановить запись")
                }
            }
            .buttonStyle(.plain)

            Text(recorder.isRecording ? (recorder.isPaused ? "Пауза" : "Идёт запись…") : "Нажми, чтобы записать голосовое")
                .font(.footnote).foregroundStyle(Theme.fgSoft)
        }
    }

    private func toggleRecording() {
        if recorder.isRecording {
            guard let result = recorder.stop() else { return }
            onSave(library.addRecording(url: result.url, duration: result.duration))
        } else {
            guard !recorder.isStarting else { return }
            player.pause()
            startTask?.cancel()
            startTask = Task { await recorder.start() }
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
