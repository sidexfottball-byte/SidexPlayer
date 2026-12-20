import SwiftUI
import Foundation

struct MediaHTTPFailure: LocalizedError {
    let status: Int
    var errorDescription: String? {
        switch status {
        case 401,403: return "доступ к видео закрыт сервером (HTTP \(status))."
        case 404,410: return "видеофайл отсутствует (HTTP \(status))."
        default: return "сервер видео ответил HTTP \(status)."
        }
    }
}

struct MediaOrigin {
    let url: URL
    let supportsRanges: Bool
}

enum ExternalNetwork {
    static func verifyVideo(_ url: URL) async throws {
        _ = try await resolveVideo(url)
    }

    static func resolveVideo(_ url: URL) async throws -> MediaOrigin {
        let (body,response) = try await request(url,limit:4096,partial:true)
        try DirectSource.validatePrefix(body,mimeType:response.mimeType)
        guard let canonical = response.url, canonical.scheme == "https" else { throw ImportProblem.offline }
        return MediaOrigin(url:canonical,supportsRanges:response.statusCode == 206)
    }

    static func loadCatalog(_ url: URL, name: String) async throws -> ImportedShelf {
        let (body,response) = try await request(url,limit:256 * 1024,partial:false)
        if response.mimeType?.lowercased().contains("html") == true { throw ImportProblem.invalidCatalog }
        do { return try CatalogImport.shelf(from:body,at:url,name:name) }
        catch is DecodingError { throw ImportProblem.invalidCatalog }
    }

    private static func request(_ url: URL, limit: Int, partial: Bool) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:14)
        request.setValue(partial ? "video/mp4, application/vnd.apple.mpegurl, */*" : "application/json, */*",forHTTPHeaderField:"Accept")
        if partial && url.pathExtension.lowercased() == "mp4" {
            request.setValue("bytes=0-4095",forHTTPHeaderField:"Range")
            request.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        }
        let (stream,raw) = try await URLSession.shared.bytes(for:request)
        defer { stream.task.cancel() }
        guard let response = raw as? HTTPURLResponse else { throw ImportProblem.offline }
        guard (200..<300).contains(response.statusCode) else { throw MediaHTTPFailure(status:response.statusCode) }
        guard response.url?.scheme == "https" else { throw URLError(.appTransportSecurityRequiresSecureConnection) }
        if !partial && raw.expectedContentLength > Int64(limit) { throw ImportProblem.tooLarge }
        var body = Data()
        for try await byte in stream {
            if body.count == limit {
                if partial { break }
                throw ImportProblem.tooLarge
            }
            body.append(byte)
            if partial && body.count == limit { break }
        }
        return (body,response)
    }
}

struct ImportsView: View {
    private enum FormKind: String, Identifiable {
        case film, catalog
        var id: String { rawValue }
        var title: String { self == .film ? "Добавить фильм" : "Подключить каталог" }
    }
    @EnvironmentObject private var library: Library
    @State private var form: FormKind?
    @State private var refreshJob: Task<Void,Never>?
    @State private var status: String?

    var body: some View {
        List {
            Section { ARDPicker() }
            Section {
                Button { form = .film } label: { Label("Добавить фильм",systemImage:"play.rectangle") }
                Button { form = .catalog } label: { Label("Подключить каталог",systemImage:"rectangle.stack.badge.plus") }
            } footer: {
                Text("Фильмы из подключённых источников появятся в общем каталоге и откроются во встроенном плеере.")
            }
            if refreshJob != nil { ProgressView("Получаем каталог…") }
            if let status { Text(status).foregroundStyle(.secondary) }
            if !library.shelves.isEmpty {
                Section("Каталоги") {
                    ForEach(library.shelves) { shelf in
                        HStack {
                            VStack(alignment:.leading,spacing:4) {
                                Text(shelf.name)
                                Text("\(shelf.films.count) фильмов").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !shelf.feed.isEmpty {
                                Button { reload(shelf) } label: { Image(systemName:"arrow.clockwise") }
                                    .buttonStyle(.borderless)
                                    .disabled(refreshJob != nil)
                                    .accessibilityLabel("Обновить \(shelf.name)")
                            }
                        }
                    }.onDelete(perform:library.removeShelves)
                }
            }
            if !library.manualFilms.isEmpty {
                Section("Добавлено по ссылке") {
                    ForEach(library.manualFilms) { film in Text(film.title) }
                        .onDelete(perform:library.removeManual)
                }
            }
        }
        .navigationTitle("Источники")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item:$form) { kind in
            ImportEditor(isFilm:kind == .film, title:kind.title).environmentObject(library)
        }
        .onDisappear { refreshJob?.cancel() }
    }

    private func reload(_ shelf: ImportedShelf) {
        guard let url = SiteAddress.https(shelf.feed), refreshJob == nil else { return }
        status = nil
        refreshJob = Task {
            defer { refreshJob = nil }
            do {
                let fresh = try await ExternalNetwork.loadCatalog(url,name:shelf.name)
                guard !Task.isCancelled, library.shelves.contains(where:{ $0.id == shelf.id }) else { return }
                library.refresh(fresh)
                status = "Каталог обновлён."
            } catch {
                if !Task.isCancelled { status = "Не удалось обновить: \(error.localizedDescription)" }
            }
        }
    }
}

private struct ImportEditor: View {
    let isFilm: Bool
    let title: String
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var name = ""
    @State private var address = ""
    @State private var region = ""
    @State private var job: Task<Void,Never>?
    @State private var failure: String?
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(isFilm ? "Название фильма" : "Название каталога (необязательно)",text:$name)
                    TextField(isFilm ? "Прямая HTTPS-ссылка" : "HTTPS-адрес JSON-каталога",text:$address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if isFilm {
                        Picker("Страна фильма",selection:$region) {
                            Text("Выбрать страну").tag("")
                            ForEach(CatalogImport.regions, id:\.code) { region in
                                Text(region.name).tag(region.code)
                            }
                        }.pickerStyle(.navigationLink)
                    }
                } footer: {
                    Text(isFilm ? "Вставь прямую HTTPS-ссылку на MP4 или HLS (.m3u8). Страницы сайтов и веб-плееры не подходят." : "Вставь HTTPS-ссылку на JSON-каталог SIDEX версии 1. Один каталог может содержать фильмы с разных серверов.")
                }
                if job != nil { ProgressView("Проверяем источник…") }
                if let failure { Text(failure).foregroundStyle(.red).accessibilityLabel(failure) }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Отмена") { job?.cancel(); dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Добавить") { submit() }
                        .disabled(job != nil || address.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
        }.onDisappear { job?.cancel() }
    }

    private func submit() {
        guard job == nil else { return }
        failure = nil
        job = Task {
            defer { job = nil }
            do {
                if isFilm {
                    let film = try CatalogImport.movie(title:name, country:region, url:address)
                    guard let url = film.urls.first else { throw ImportProblem.directLink }
                    try await ExternalNetwork.verifyVideo(url)
                    guard !Task.isCancelled else { return }
                    library.update(film)
                } else {
                    guard let url = SiteAddress.https(address) else { throw ImportProblem.catalogLink }
                    let catalog = try await ExternalNetwork.loadCatalog(url,name:name)
                    guard !Task.isCancelled else { return }
                    library.refresh(catalog)
                }
                dismiss()
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}

extension ARDFilms {
    static func fetch() async throws -> [Film] {
        var request = URLRequest(url:URL(string:endpoint)!,timeoutInterval:25)
        request.httpMethod = "POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody = Data(#"{"queries":[{"fields":["description"],"query":"Spielfilm"}],"sortBy":"timestamp","sortOrder":"desc","future":false,"offset":0,"size":500,"duration_min":4200}"#.utf8)
        let (data,response) = try await URLSession.shared.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 4_000_000 else { throw ImportProblem.offline }
        let films = try parse(data)
        guard !films.isEmpty else { throw ImportProblem.invalidCatalog }
        return films
    }

    static func available(_ films: [Film]) async throws -> [Film] {
        var valid = Set<String>()
        for i in stride(from:0,to:films.count,by:4) {
            try Task.checkCancellation()
            await withTaskGroup(of:String?.self) { tasks in
                for film in films[i..<min(i+4,films.count)] {
                    tasks.addTask {
                        guard let url = film.urls.first, let origin = try? await ExternalNetwork.resolveVideo(url),
                              origin.supportsRanges else { return nil }
                        return film.id
                    }
                }
                for await id in tasks { if let id { valid.insert(id) } }
            }
        }
        try Task.checkCancellation()
        return films.filter { valid.contains($0.id) }
    }
}

struct ARDPicker: View {
    @EnvironmentObject private var library: Library
    @State private var waiting = false
    @State private var status = ""
    @State private var pending = [Film]()
    @State private var job: Task<Void,Never>?
    private var current: ImportedShelf? { library.shelves.first { $0.id == ARDFilms.key } }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Button { load() } label: {
                Label(current == nil ? "Подключить кино ARD" : "Загрузить ещё фильмы ARD",systemImage:"film.stack")
            }.buttonStyle(.borderedProminent).disabled(waiting)
            Text("От 2010 года · немецкая озвучка, иногда оригинал. Доступ зависит от региона.").font(.caption).foregroundStyle(.secondary)
            if waiting { ProgressView("Проверяем доступность…") }
            if !status.isEmpty { Text(status).font(.footnote) }
        }.onDisappear { job?.cancel(); waiting = false }
    }
    private func load() {
        waiting = true
        status = ""
        job = Task {
            defer { waiting = false }
            do {
                if pending.isEmpty {
                    let all = try await ARDFilms.fetch()
                    let seen = Set(current?.films.map(\.id) ?? [])
                    pending = all.filter { !seen.contains($0.id) }
                }
                guard !pending.isEmpty else { status = "Все найденные фильмы уже добавлены."; return }
                let batch = Array(pending.prefix(24))
                let good = try await ARDFilms.available(batch)
                pending.removeFirst(batch.count)
                if !good.isEmpty {
                    library.refresh(ImportedShelf(id:ARDFilms.key,name:"Кино ARD",feed:"",films:(current?.films ?? []) + good))
                }
                status = "Добавлено \(good.count) из \(batch.count). Недоступные фильмы пропущены."
            } catch {
                if !Task.isCancelled { status = "Каталог ARD не загрузился. \(error.localizedDescription)" }
            }
        }
    }
}
