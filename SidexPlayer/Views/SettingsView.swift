import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appTheme") private var appTheme = "system"
    @AppStorage("playerStyle") private var playerStyle = "vinyl"
    @AppStorage("visualizer") private var visualizerOn = true

    var body: some View {
        NavigationStack {
            Form {
                Section("Тема") {
                    Picker("Тема", selection: $appTheme) {
                        Text("Как в системе").tag("system")
                        Text("Светлая").tag("light")
                        Text("Тёмная").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Section("Плеер") {
                    Picker("Вид", selection: $playerStyle) {
                        Text("Пластинка").tag("vinyl")
                        Text("Обложка").tag("cover")
                    }
                    Toggle("Волны под музыку", isOn: $visualizerOn).tint(Theme.red)
                    Picker("Кроссфейд", selection: $player.crossfade) {
                        Text("Выключен").tag(0.0)
                        ForEach([3.0, 5, 8, 12], id: \.self) { Text("\(Int($0)) сек").tag($0) }
                    }
                }
            }
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension String {
    var colorScheme: ColorScheme? {
        switch self {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}
