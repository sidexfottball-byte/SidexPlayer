import Foundation
import UserNotifications

struct PrayerCity: Identifiable, Hashable, Codable {
    var id: String { "\(city)|\(country)" }
    let name: String      // shown in the app
    let city: String      // sent to the API
    let country: String   // sent to the API
}

struct PrayerCountry: Identifiable {
    var id: String { name }
    let name: String
    let cities: [PrayerCity]
}

enum PrayerCatalog {
    static func c(_ name: String, _ city: String, _ country: String) -> PrayerCity {
        PrayerCity(name: name, city: city, country: country)
    }

    static let countries: [PrayerCountry] = [
        PrayerCountry(name: "Узбекистан", cities: [
            c("Ташкент", "Tashkent", "Uzbekistan"), c("Самарканд", "Samarkand", "Uzbekistan"),
            c("Бухара", "Bukhara", "Uzbekistan"), c("Наманган", "Namangan", "Uzbekistan"),
            c("Андижан", "Andijan", "Uzbekistan"), c("Фергана", "Fergana", "Uzbekistan"),
            c("Карши", "Qarshi", "Uzbekistan"), c("Нукус", "Nukus", "Uzbekistan"),
            c("Хива", "Khiva", "Uzbekistan"), c("Термез", "Termez", "Uzbekistan")
        ]),
        PrayerCountry(name: "Саудовская Аравия", cities: [
            c("Мекка", "Makkah", "Saudi Arabia"), c("Медина", "Madinah", "Saudi Arabia"),
            c("Эр-Рияд", "Riyadh", "Saudi Arabia"), c("Джидда", "Jeddah", "Saudi Arabia"),
            c("Даммам", "Dammam", "Saudi Arabia")
        ]),
        PrayerCountry(name: "США", cities: [
            c("Нью-Йорк", "New York", "United States"), c("Лос-Анджелес", "Los Angeles", "United States"),
            c("Чикаго", "Chicago", "United States"), c("Хьюстон", "Houston", "United States"),
            c("Майами", "Miami", "United States"), c("Сан-Франциско", "San Francisco", "United States"),
            c("Вашингтон", "Washington", "United States"), c("Детройт", "Detroit", "United States")
        ]),
        PrayerCountry(name: "Россия", cities: [
            c("Москва", "Moscow", "Russia"), c("Санкт-Петербург", "Saint Petersburg", "Russia"),
            c("Казань", "Kazan", "Russia"), c("Уфа", "Ufa", "Russia"), c("Грозный", "Grozny", "Russia"),
            c("Махачкала", "Makhachkala", "Russia"), c("Екатеринбург", "Yekaterinburg", "Russia"),
            c("Новосибирск", "Novosibirsk", "Russia")
        ]),
        PrayerCountry(name: "Казахстан", cities: [
            c("Алматы", "Almaty", "Kazakhstan"), c("Астана", "Astana", "Kazakhstan"),
            c("Шымкент", "Shymkent", "Kazakhstan")
        ]),
        PrayerCountry(name: "Таджикистан", cities: [c("Душанбе", "Dushanbe", "Tajikistan"), c("Худжанд", "Khujand", "Tajikistan")]),
        PrayerCountry(name: "Кыргызстан", cities: [c("Бишкек", "Bishkek", "Kyrgyzstan"), c("Ош", "Osh", "Kyrgyzstan")]),
        PrayerCountry(name: "Туркменистан", cities: [c("Ашхабад", "Ashgabat", "Turkmenistan")]),
        PrayerCountry(name: "Азербайджан", cities: [c("Баку", "Baku", "Azerbaijan")]),
        PrayerCountry(name: "Турция", cities: [
            c("Стамбул", "Istanbul", "Turkey"), c("Анкара", "Ankara", "Turkey"), c("Измир", "Izmir", "Turkey"),
            c("Анталья", "Antalya", "Turkey")
        ]),
        PrayerCountry(name: "ОАЭ", cities: [
            c("Дубай", "Dubai", "United Arab Emirates"), c("Абу-Даби", "Abu Dhabi", "United Arab Emirates"),
            c("Шарджа", "Sharjah", "United Arab Emirates")
        ]),
        PrayerCountry(name: "Египет", cities: [c("Каир", "Cairo", "Egypt"), c("Александрия", "Alexandria", "Egypt")]),
        PrayerCountry(name: "Катар", cities: [c("Доха", "Doha", "Qatar")]),
        PrayerCountry(name: "Кувейт", cities: [c("Эль-Кувейт", "Kuwait City", "Kuwait")]),
        PrayerCountry(name: "Иордания", cities: [c("Амман", "Amman", "Jordan")]),
        PrayerCountry(name: "Палестина", cities: [c("Иерусалим", "Jerusalem", "Palestine")]),
        PrayerCountry(name: "Пакистан", cities: [c("Карачи", "Karachi", "Pakistan"), c("Лахор", "Lahore", "Pakistan"), c("Исламабад", "Islamabad", "Pakistan")]),
        PrayerCountry(name: "Индонезия", cities: [c("Джакарта", "Jakarta", "Indonesia")]),
        PrayerCountry(name: "Малайзия", cities: [c("Куала-Лумпур", "Kuala Lumpur", "Malaysia")]),
        PrayerCountry(name: "Великобритания", cities: [c("Лондон", "London", "United Kingdom"), c("Бирмингем", "Birmingham", "United Kingdom")]),
        PrayerCountry(name: "Германия", cities: [c("Берлин", "Berlin", "Germany"), c("Франкфурт", "Frankfurt", "Germany")]),
        PrayerCountry(name: "Франция", cities: [c("Париж", "Paris", "France")]),
        PrayerCountry(name: "Канада", cities: [c("Торонто", "Toronto", "Canada"), c("Монреаль", "Montreal", "Canada")]),
        PrayerCountry(name: "Марокко", cities: [c("Касабланка", "Casablanca", "Morocco")]),
        PrayerCountry(name: "Индия", cities: [c("Дели", "Delhi", "India"), c("Мумбаи", "Mumbai", "India")])
    ]
}

struct PrayerTime: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let name: String
    let date: Date
    let clock: String
}

/// Prayer times from the Aladhan API (free, no key) with local notifications.
@MainActor
final class PrayerService: ObservableObject {
    static let prayers: [(key: String, name: String)] = [
        ("Fajr", "Фаджр"), ("Sunrise", "Восход"), ("Dhuhr", "Зухр"),
        ("Asr", "Аср"), ("Maghrib", "Магриб"), ("Isha", "Иша")
    ]

    @Published private(set) var city: PrayerCity?
    @Published private(set) var days: [[PrayerTime]] = []   // today first
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published var notificationsOn: Bool = UserDefaults.standard.bool(forKey: "prayer.notify") {
        didSet {
            UserDefaults.standard.set(notificationsOn, forKey: "prayer.notify")
            Task { await rescheduleNotifications() }
        }
    }

    private var timeZone = TimeZone.current

    init() {
        if let data = UserDefaults.standard.data(forKey: "prayer.city"),
           let c = try? JSONDecoder().decode(PrayerCity.self, from: data) {
            city = c
        }
    }

    var today: [PrayerTime] { days.first ?? [] }

    /// Next prayer (Sunrise is not a prayer, so it is skipped).
    var next: PrayerTime? {
        let now = Date()
        return days.joined().first { $0.date > now && $0.key != "Sunrise" }
    }

    func choose(_ c: PrayerCity) {
        city = c
        if let data = try? JSONEncoder().encode(c) { UserDefaults.standard.set(data, forKey: "prayer.city") }
        days = []
        Task { await load(force: true) }
    }

    private struct CalendarResponse: Decodable {
        let data: [Day]
        struct Day: Decodable {
            let timings: [String: String]
            let date: DateInfo
            let meta: Meta
        }
        struct DateInfo: Decodable {
            let gregorian: Greg
            struct Greg: Decodable { let date: String }   // "DD-MM-YYYY"
        }
        struct Meta: Decodable { let timezone: String }
    }

    func load(force: Bool = false) async {
        guard let city, !loading else { return }
        if !force, let first = today.first, Calendar.current.isDateInToday(first.date) { return }
        loading = true
        error = nil
        defer { loading = false }
        let now = Date()
        var all: [CalendarResponse.Day] = []
        let cal = Calendar(identifier: .gregorian)
        for offset in 0..<2 {
            guard let monthDate = cal.date(byAdding: .month, value: offset, to: now) else { continue }
            let y = cal.component(.year, from: monthDate), m = cal.component(.month, from: monthDate)
            var comps = URLComponents(string: "https://api.aladhan.com/v1/calendarByCity/\(y)/\(m)")!
            comps.queryItems = [URLQueryItem(name: "city", value: city.city),
                                URLQueryItem(name: "country", value: city.country)]
            guard let url = comps.url,
                  let fetched = try? await URLSession.shared.data(from: url),
                  let res = try? JSONDecoder().decode(CalendarResponse.self, from: fetched.0) else {
                if offset == 0 { error = "Не удалось загрузить время намаза. Проверь интернет." }
                continue
            }
            all += res.data
        }
        guard let tzName = all.first?.meta.timezone else { return }
        timeZone = TimeZone(identifier: tzName) ?? .current
        days = parse(all)
        await rescheduleNotifications()
    }

    private func parse(_ raw: [CalendarResponse.Day]) -> [[PrayerTime]] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let startOfToday = cal.startOfDay(for: Date())
        var out: [[PrayerTime]] = []
        for day in raw {
            let parts = day.date.gregorian.date.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { continue }
            var list: [PrayerTime] = []
            for p in PrayerService.prayers {
                guard let s = day.timings[p.key] else { continue }
                let clock = String(s.prefix(5))
                let hm = clock.split(separator: ":").compactMap { Int($0) }
                guard hm.count == 2 else { continue }
                var dc = DateComponents()
                dc.year = parts[2]; dc.month = parts[1]; dc.day = parts[0]
                dc.hour = hm[0]; dc.minute = hm[1]
                guard let d = cal.date(from: dc) else { continue }
                list.append(PrayerTime(key: p.key, name: p.name, date: d, clock: clock))
            }
            if let first = list.first, first.date >= startOfToday || cal.isDate(first.date, inSameDayAs: Date()) {
                out.append(list)
            }
        }
        return Array(out.prefix(10))
    }

    func rescheduleNotifications() async {
        let center = UNUserNotificationCenter.current()
        let ids = (0..<80).map { "prayer-\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard notificationsOn, let city else { return }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else {
            notificationsOn = false
            return
        }
        let now = Date()
        let upcoming = days.joined().filter { $0.date > now && $0.key != "Sunrise" }.prefix(60)
        for (i, p) in upcoming.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = "Время намаза: \(p.name)"
            content.body = "\(p.clock) · \(city.name)"
            content.sound = .default
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: p.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "prayer-\(i)", content: content, trigger: trigger))
        }
    }
}
