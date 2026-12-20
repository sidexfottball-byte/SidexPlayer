import SwiftUI

/// Small card on the Quran tab: next prayer and countdown.
struct PrayerCard: View {
    @EnvironmentObject var prayer: PrayerService
    @State private var showSheet = UserDefaults.standard.bool(forKey: "prayer")

    var body: some View {
        Button { showSheet = true } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Theme.red)
                    Image(systemName: "moon.stars.fill").foregroundStyle(.white)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    if let city = prayer.city {
                        if let n = prayer.next {
                            Text("\(n.name) в \(n.clock)").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                                Text("через \(countdown(to: n.date, now: ctx.date)) · \(city.name)")
                                    .font(.caption).foregroundStyle(Theme.inkSoft)
                            }
                        } else {
                            Text("Время намаза").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(prayer.loading ? "Загружаю…" : city.name).font(.caption).foregroundStyle(Theme.inkSoft)
                        }
                    } else {
                        Text("Время намаза").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("Выбери свой город").font(.caption).foregroundStyle(Theme.inkSoft)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.inkSoft)
            }
        }
        .buttonStyle(.plain)
        .glassRow()
        .sheet(isPresented: $showSheet) { PrayerSheet() }
        .task { await prayer.load() }
    }
}

func countdown(to date: Date, now: Date) -> String {
    let mins = max(0, Int(date.timeIntervalSince(now) / 60))
    let h = mins / 60, m = mins % 60
    return h > 0 ? "\(h) ч \(m) мин" : "\(m) мин"
}

struct PrayerSheet: View {
    @EnvironmentObject var prayer: PrayerService
    @Environment(\.dismiss) private var dismiss
    @State private var showCities = false

    var body: some View {
        NavigationStack {
            List {
                ScreenHeader(title: "Намаз", subtitle: prayer.city?.name ?? "Город не выбран")

                Button { showCities = true } label: {
                    HStack {
                        Image(systemName: "mappin.and.ellipse").foregroundStyle(Theme.red)
                        Text(prayer.city == nil ? "Выбрать город" : "Сменить город")
                            .fontWeight(.semibold).foregroundStyle(Theme.ink)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Theme.inkSoft)
                    }
                }
                .buttonStyle(.plain)
                .glassRow()

                if prayer.city != nil {
                    Toggle(isOn: $prayer.notificationsOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Напоминания").fontWeight(.semibold).foregroundStyle(Theme.ink)
                            Text("Уведомление в начале каждого намаза").font(.caption).foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .tint(Theme.red)
                    .glassRow()
                }

                let next = prayer.next
                ForEach(prayer.today) { p in
                    HStack {
                        Text(p.name).font(.body.weight(.semibold))
                            .foregroundStyle(p.id == next?.id && Calendar.current.isDateInToday(p.date) ? Theme.red : Theme.ink)
                        Spacer()
                        Text(p.clock).font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(p.key == "Sunrise" ? Theme.inkSoft : Theme.ink)
                    }
                    .glassRow()
                }

                if !prayer.today.isEmpty {
                    Text("Время по городу, источник: Aladhan. Метод расчёта выбирается по стране.")
                        .font(.caption2).foregroundStyle(Theme.inkSoft)
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
            }
            .brandedList()
            .overlay {
                if prayer.city == nil {
                    EmptyView()
                } else {
                    OnlineStatus(loading: prayer.loading && prayer.today.isEmpty, error: prayer.today.isEmpty ? prayer.error : nil) {
                        Task { await prayer.load(force: true) }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }.foregroundStyle(Theme.ink)
                }
            }
            .sheet(isPresented: $showCities) { CityPicker() }
            .task { await prayer.load() }
        }
    }
}

struct CityPicker: View {
    @EnvironmentObject var prayer: PrayerService
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var showCustom = false
    @State private var customCity = ""
    @State private var customCountry = ""

    var body: some View {
        let q = search.trimmingCharacters(in: .whitespaces)
        NavigationStack {
            List {
                Section {
                    Button { showCustom = true } label: {
                        Label("Другой город…", systemImage: "magnifyingglass").foregroundStyle(Theme.red)
                    }
                }
                ForEach(PrayerCatalog.countries) { country in
                    let cities = q.isEmpty ? country.cities : country.cities.filter {
                        $0.name.localizedCaseInsensitiveContains(q) || $0.city.localizedCaseInsensitiveContains(q)
                            || country.name.localizedCaseInsensitiveContains(q)
                    }
                    if !cities.isEmpty {
                        Section(country.name) {
                            ForEach(cities) { c in
                                Button {
                                    prayer.choose(c)
                                    dismiss()
                                } label: {
                                    HStack {
                                        Text(c.name).foregroundStyle(Theme.ink)
                                        Spacer()
                                        if c.id == prayer.city?.id { Image(systemName: "checkmark").foregroundStyle(Theme.red) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Город или страна")
            .navigationTitle("Город")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .alert("Другой город", isPresented: $showCustom) {
                TextField("Город (например Kokand)", text: $customCity)
                TextField("Страна (например Uzbekistan)", text: $customCountry)
                Button("Отмена", role: .cancel) {}
                Button("Готово") {
                    let c = customCity.trimmingCharacters(in: .whitespaces)
                    let k = customCountry.trimmingCharacters(in: .whitespaces)
                    guard !c.isEmpty else { return }
                    prayer.choose(PrayerCity(name: c, city: c, country: k))
                    dismiss()
                }
            } message: {
                Text("Лучше писать латиницей.")
            }
        }
    }
}
