import SwiftUI

/// Non-destructive, local editing of a finished recording. The media item remains untouched.
@MainActor
struct VoiceStudioView: View {
    let track: Track
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @StateObject private var audio = VoiceStudioAudio()
    @State private var settings = VoiceSettings.neutral
    @State private var original = false
    @State private var advancedExpanded = false
    @State private var saveTask: Task<Void, Never>?
    @State private var isSaving = false
    @State private var saveError: String?

    private let muted = Theme.paper.opacity(0.76)
    private let accent = Color(red: 0.96, green: 0.43, blue: 0.34)

    private struct Preset: Identifiable {
        let title: String
        let symbol: String
        let settings: VoiceSettings
        var id: String { title }
    }

    private static let presets: [Preset] = [
        Preset(title: "Ритм", symbol: "waveform", settings: build(bass: 5, presence: 3, compression: 38, deEss: 18, attack: 14, multiband: 12, saturation: 8)),
        Preset(title: "Глубокий бас", symbol: "speaker.wave.2.fill", settings: build(bass: 9, presence: -1, compression: 27, deEss: 0)),
        Preset(title: "Чистый вокал", symbol: "mic.fill", settings: build(bass: 0, presence: 2, compression: 30, deEss: 35, reverb: 7)),
        Preset(title: "Студия", symbol: "slider.horizontal.3", settings: build(bass: 2, presence: 2, compression: 35, deEss: 25, reverb: 18, delay: 4))
    ]

    private static func build(bass: Double = 0, presence: Double = 0, compression: Double = 0,
                              deEss: Double = 0, reverb: Double = 0, delay: Double = 0, pitch: Double = 0, attack: Double = 0, multiband: Double = 0,
                              saturation: Double = 0, formant: Double = 0) -> VoiceSettings {
        var result = VoiceSettings.neutral
        result.bass = bass
        result.presence = presence
        result.compression = compression
        result.deEss = deEss
        result.reverb = reverb
        result.delay = delay
        result.pitch = pitch
        result.attack = attack; result.multiband = multiband; result.saturation = saturation; result.formant = formant
        return result
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    previewCard
                    presetsCard
                    advancedCard
                    effectCard(title: "Тембр", symbol: "waveform.path") {
                        effectSlider("Бас", symbol: "speaker.wave.1", value: $settings.bass,
                                     range: -12...12, step: 0.5, unit: "дБ", signed: true, id: "bass")
                        separator
                        effectSlider("Разборчивость", symbol: "waveform", value: $settings.presence,
                                     range: -12...12, step: 0.5, unit: "дБ", signed: true, id: "presence")
                    }
                    effectCard(title: "Динамика", symbol: "waveform") {
                        effectSlider("Компрессия", symbol: "arrow.down.right.and.arrow.up.left", value: $settings.compression,
                                     range: 0...100, unit: "%", id: "compression")
                        separator
                        effectSlider("Смягчение шипящих", symbol: "s.circle", value: $settings.deEss,
                                     range: 0...100, unit: "%", id: "deesser")
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.shield.fill").foregroundStyle(accent)
                            Text("Лимитер автоматически защищает обработанную запись от перегрузки. Перегрузку исходного микрофона он не исправляет.")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.footnote)
                        .foregroundStyle(muted)
                    }
                    effectCard(title: "Пространство", symbol: "sparkles") {
                        effectSlider("Реверберация", symbol: "mic", value: $settings.reverb,
                                     range: 0...100, unit: "%", id: "reverb")
                        separator
                        effectSlider("Эхо", symbol: "repeat", value: $settings.delay,
                                     range: 0...100, unit: "%", id: "delay")
                        separator
                        effectSlider("Высота голоса", symbol: "music.note", value: $settings.pitch,
                                     range: -12...12, unit: "полутон.", signed: true, id: "pitch")
                        Text("Изменяет высоту голоса без ускорения записи.")
                            .font(.footnote).foregroundStyle(muted)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .disabled(isSaving)
            }
            .background(AppBackground())
            .safeAreaInset(edge: .bottom, spacing: 0) { saveBar }
            .navigationTitle("Обработка записи")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                        .foregroundStyle(Theme.paper)
                        .disabled(isSaving)
                        .accessibilityIdentifier("voice.studio.close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        settings = .neutral
                        original = false
                    } label: { Image(systemName: "arrow.counterclockwise") }
                    .foregroundStyle(Theme.paper)
                    .disabled(isSaving || settings == .neutral)
                    .accessibilityLabel("Сбросить эффекты")
                    .accessibilityIdentifier("voice.studio.reset")
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isSaving)
        .onChange(of: settings) { next in audio.update(settings: next, original: original) }
        .onChange(of: original) { next in audio.update(settings: settings, original: next) }
        .onDisappear {
            audio.stop()
            saveTask?.cancel()
        }
        .alert("Не удалось сохранить", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: { Text(saveError ?? "Попробуй ещё раз.") }
    }

    private var advancedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { advancedExpanded.toggle() }
                voiceStudioTrace(advancedExpanded ? "advanced.open" : "advanced.close")
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.3")
                    Text("Дополнительные эффекты").font(.headline.weight(.bold))
                    Spacer(minLength: 4)
                    Image(systemName: advancedExpanded ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(muted)
                }
                .foregroundStyle(Theme.paper)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(advancedExpanded ? "Развернуто" : "Свернуто")
            .accessibilityIdentifier("voice.studio.advanced")
            if advancedExpanded {
                effectSlider("Контур атаки", symbol: "bolt", value: $settings.attack,
                             range: 0...100, unit: "%", id: "attack")
                separator
                effectSlider("Компрессия по полосам", symbol: "waveform.path", value: $settings.multiband,
                             range: 0...100, unit: "%", id: "multiband")
                separator
                effectSlider("Насыщение", symbol: "waveform", value: $settings.saturation,
                             range: 0...100, unit: "%", id: "saturation")
                separator
                effectSlider("Формантный фильтр", symbol: "mic", value: $settings.formant,
                             range: 0...100, unit: "%", id: "formant")
                Text("Подчёркивает резонансы голоса, не меняя высоту ноты.")
                    .font(.footnote).foregroundStyle(muted)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.05)))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
        }
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [Theme.red.opacity(0.9), Theme.red.opacity(0.26)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "waveform")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("СТУДИЯ SIDEX").font(.caption2.weight(.heavy)).tracking(1.6).foregroundStyle(accent)
                    Text(track.title).font(.headline.weight(.bold)).foregroundStyle(Theme.paper).lineLimit(2)
                    Text(track.duration > 0 ? "Голосовое · \(formatTime(track.duration))" : "Голосовое")
                        .font(.footnote).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
            }
            Picker("Сравнение", selection: $original) {
                Text("Оригинал").tag(true)
                Text("С эффектами").tag(false)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("voice.studio.compare")
            Button {
                if audio.isPreparing { audio.stop() }
                else { audio.togglePreview(url: track.fileURL, settings: settings, original: original) }
            } label: {
                HStack(spacing: 10) {
                    if audio.isPreparing {
                        ProgressView().tint(Theme.ink)
                        Text("Подготовка…")
                    } else {
                        Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                        Text(audio.isPlaying ? "Пауза" : "Прослушать")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Capsule().fill(Theme.paper))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("voice.studio.preview")
            HStack(spacing: 4) {
                Text("Предпрослушивание до 12 сек.")
                Spacer(minLength: 0)
                if let db = audio.outputPeakDB, db.isFinite {
                    Text("Пик: \(String(format: "%.1f", db)) дБFS")
                        .monospacedDigit()
                        .accessibilityLabel("Пик звучания \(String(format: "%.1f", db)) децибел")
                }
            }
            .font(.caption).foregroundStyle(muted)
            if let error = audio.errorText {
                Text(error).font(.footnote).foregroundStyle(accent)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white.opacity(0.06)))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Theme.red.opacity(0.55), .white.opacity(0.09)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
    }

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Быстрые настройки").font(.headline).foregroundStyle(Theme.paper)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 142), spacing: 10)], spacing: 10) {
                ForEach(Self.presets) { preset in
                    let selected = settings == preset.settings && !original
                    Button {
                        settings = preset.settings
                        original = false
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: preset.symbol).foregroundStyle(selected ? .white : accent)
                            Text(preset.title).font(.subheadline.weight(.semibold))
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(selected ? .white : Theme.paper)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected ? Theme.red : .white.opacity(0.07)))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? accent.opacity(0.65) : .white.opacity(0.1), lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                    .accessibilityIdentifier("voice.studio.preset.\(preset.title == "Ритм" ? "Битбокс" : preset.title)")
                }
            }
        }
    }

    private var separator: some View { Divider().overlay(Theme.paper.opacity(0.07)) }

    private func effectCard<Content: View>(title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol)
                .font(.headline.weight(.bold)).foregroundStyle(Theme.paper)
                .padding(.bottom, 3)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.05)))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
        }
    }

    private func effectSlider(_ label: String, symbol: String, value: Binding<Double>,
                              range: ClosedRange<Double>, step: Double = 1, unit: String,
                              signed: Bool = false, id: String) -> some View {
        let number = signed && value.wrappedValue != 0 ? String(format: "%+.1f", value.wrappedValue)
            : String(format: step == 0.5 ? "%.1f" : "%.0f", value.wrappedValue)
        let display = "\(number) \(unit)"
        return VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: symbol).foregroundStyle(muted).accessibilityHidden(true)
                Text(label).font(.subheadline).foregroundStyle(Theme.paper)
                Spacer(minLength: 4)
                Text(display).font(.subheadline.monospacedDigit().weight(.medium)).foregroundStyle(accent)
            }
            Slider(value: Binding(get: { value.wrappedValue }, set: { next in
                value.wrappedValue = next
                original = false
            }), in: range, step: step)
                .tint(accent)
                .frame(minHeight: 38)
                .accessibilityLabel(label)
                .accessibilityValue(display)
                .accessibilityIdentifier("voice.studio.slider.\(id)")
        }
        .accessibilityElement(children: .contain)
    }

    private var saveBar: some View {
        VStack(spacing: 8) {
            if isSaving {
                ProgressView("Обрабатываем запись…").font(.footnote).tint(accent).foregroundStyle(Theme.paper)
                Button("Отменить обработку") { saveTask?.cancel() }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paper)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("voice.studio.cancelRender")
            } else {
                Button { saveCopy() } label: {
                    Label("Сохранить копию", systemImage: "square.and.arrow.down.fill")
                        .font(.headline).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.red))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("voice.studio.saveCopy")
                Text("WAV с эффектами. Оригинал останется в медиатеке.")
                    .font(.caption).foregroundStyle(muted).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.regularMaterial)
    }

    private func saveCopy() {
        guard !isSaving else { return }
        audio.stop()
        isSaving = true
        let parameters = settings
        let source = track.fileURL
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        saveTask = Task {
            defer {
                try? FileManager.default.removeItem(at: destination)
                isSaving = false
                saveTask = nil
            }
            // File processing never blocks UI updates, and cancel propagates to the worker.
            let worker = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                return try VoiceStudioAudio.render(source: source, to: destination, settings: parameters)
            }
            do {
                let duration = try await withTaskCancellationHandler(operation: {
                    try await worker.value
                }, onCancel: { worker.cancel() })
                try Task.checkCancellation()
                _ = try library.addProcessedRecording(url: destination, duration: duration, source: track)
                dismiss()
            } catch is CancellationError {
                // The original has never been opened for writing. The temporary file is discarded.
            } catch {
                if !Task.isCancelled { saveError = "\(error.localizedDescription) Оригинал сохранён." }
            }
        }
    }
}
