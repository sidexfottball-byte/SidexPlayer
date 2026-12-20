import SwiftUI
import SafariServices
import UIKit

struct SitesView: View {
    private static let zonaURL = URL(string: "https://w6.zona.plus/")!
    @AppStorage("SidexPlayer.kinogoURL.v1") private var kinogoAddress = ""
    @State private var page: SitePage?
    @State private var editAddress = false

    var body: some View {
        Form {
            Section {
                Button {
                    page = SitePage(url: Self.zonaURL)
                } label: {
                    siteLabel("Zona", detail: "Открыть каталог сайта", icon: "play.rectangle")
                }
            } header: {
                Text("Zona")
            }
            Section {
                if let url = SiteAddress.https(kinogoAddress) {
                    Button {
                        page = SitePage(url: url)
                    } label: {
                        siteLabel("Открыть Kinogo", detail: url.host ?? "Сохранённый адрес", icon: "play.rectangle")
                    }
                    Button("Изменить адрес") { editAddress = true }
                } else {
                    Text("Адрес пока не задан.").foregroundStyle(.secondary)
                    Button { editAddress = true } label: {
                        siteLabel("Добавить адрес", detail: "Вставь HTTPS-ссылку на свой сайт Kinogo", icon: "link.badge.plus")
                    }
                }
            } header: {
                Text("Kinogo")
            } footer: {
                Text("Фильмы и история на стороне сайта. Его каталог, качество и доступность не управляются приложением.")
            }
        }
        .navigationTitle("Сайты")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editAddress) {
            SiteAddressEditor(initialValue: kinogoAddress) { value in kinogoAddress = value }
        }
        .fullScreenCover(item: $page) { item in
            SafariPage(url: item.url) { page = nil }.ignoresSafeArea()
        }
    }

    private func siteLabel(_ title: String, detail: String, icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon)
        }
    }
}

private struct SitePage: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct SafariPage: UIViewControllerRepresentable {
    let url: URL
    let close: () -> Void
    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { close() }
    }
    func makeCoordinator() -> Coordinator { Coordinator(close: close) }
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let view = SFSafariViewController(url: url)
        view.delegate = context.coordinator
        view.dismissButtonStyle = .close
        view.preferredControlTintColor = .systemMint
        return view
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct SiteAddressEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    let save: (String) -> Void

    init(initialValue: String, save: @escaping (String) -> Void) {
        _text = State(initialValue: initialValue)
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://…", text: $text)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("HTTPS-адрес Kinogo")
                } footer: {
                    Text("Вставь полный HTTPS-адрес без логина и пароля. Он сохранится только на этом устройстве.")
                }
            }
            .navigationTitle("Адрес Kinogo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        guard let url = SiteAddress.https(text) else { return }
                        save(url.absoluteString)
                        dismiss()
                    }
                    .disabled(SiteAddress.https(text) == nil)
                }
            }
        }
    }
}
