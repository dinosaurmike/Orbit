import Foundation
import Observation

/// Weather in the eyes for a few seconds, and in words when you ask. Uses Open-Meteo (free, no key, no
/// account). Only your town's name is sent, and after that its rough position: never this iPhone's location.
@Observable final class Weather {
    /// The big "zoomed in" view while Orbit talks about it: an icon in one eye, temperatures in the other.
    struct View { var kind: Sky.Kind; var day: Bool; var now: Double?; var label: String; var high: Double; var low: Double; var at: Double }

    private(set) var status = ""
    @ObservationIgnored private(set) var sky: Sky?
    @ObservationIgnored private(set) var view: View?
    @ObservationIgnored private var shownAt = -1000.0
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var last = (asked: "", at: -1000.0)   // so it isn't said twice
    @ObservationIgnored private let settings: Settings

    init(settings: Settings) { self.settings = settings }

    /// Fetches the current weather and shows it in the eyes.
    func show() {
        guard !busy else { return }
        busy = true
        status = tr("Checking the weather…", "Sieht nach dem Wetter …")
        Task {
            defer { busy = false }
            do {
                let now = try await forecast().current
                sky = Sky(kind: Self.kind(now.weather_code), isDay: now.is_day == 1)
                shownAt = uptime()
                status = "\(Self.describe(sky!.kind, day: sky!.isDay)), \(temp(now.temperature_2m))"
            } catch {
                status = tr("Couldn't get the weather: \(error.localizedDescription)", "Wetter nicht erreichbar: \(error.localizedDescription)")
            }
        }
    }

    /// How strongly to show it: fades in, holds for 10 seconds, fades out.
    func strength(_ now: Double) -> Double {
        let t = now - shownAt
        return t > 11 ? 0 : max(0, min(t / 0.8, (11 - t) / 1.2, 1))
    }

    func endView() { view = nil }

    // MARK: For the conversation

    func setTown(_ town: String) async -> String {
        guard !town.isEmpty else { return "Ask them which town or city they're in." }
        do {
            guard let place = try await find(town) else { return "Couldn't find \"\(town)\". Ask them for the town and country or state." }
            settings.weatherTown = place.label
            settings.weatherSpot = "\(place.label)|\(place.latitude)|\(place.longitude)"
            return "Saved their location: \(place.label). Use it for the weather from now on."
        } catch {
            return "Couldn't reach the location service just now (\(error.localizedDescription)). Ask them to try again in a moment."
        }
    }

    /// `wanted`: "now", "tomorrow", a day of the week ("saturday"), a date or "week". Whatever it says is
    /// exactly what the eyes show.
    func report(_ wanted: String) async -> String {
        guard !settings.weatherTown.isEmpty else {
            return "You don't know where they are yet. Ask which town or city they're in, then call set_location."
        }
        let asked = Self.normalize(wanted)
        if asked == last.asked && uptime() - last.at < 8 {
            return "You've just told them this. Don't repeat it; say nothing more about the weather."
        }
        do {
            let forecast = try await forecast()
            guard let (text, view) = Self.report(forecast, asked: asked, town: settings.weatherTown, fahrenheit: settings.tempUnit == "F") else {
                return "The forecast only goes 7 days ahead, so you can't tell them about that day. Say so briefly."
            }
            last = (asked, uptime())
            self.view = view
            sky = Sky(kind: view.kind, isDay: view.day)
            status = Self.describe(view.kind, day: view.day)
            return text
        } catch {
            return "Weather service couldn't be reached just now (\(error.localizedDescription)). Tell them briefly you couldn't "
                + "reach the weather service, and don't guess any temperatures or conditions."
        }
    }

    struct Forecast: Decodable {
        struct Current: Decodable { var time: String; var temperature_2m: Double; var weather_code: Int; var is_day: Int; var wind_speed_10m: Double }
        struct Hourly: Decodable { var time: [String]; var temperature_2m: [Double?] }
        struct Daily: Decodable {
            var time: [String]; var weather_code: [Int?]; var temperature_2m_max: [Double?]; var temperature_2m_min: [Double?]
            var precipitation_probability_max: [Int?]
        }
        var current: Current, hourly: Hourly, daily: Daily
    }

    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static func weekday(_ day: String) -> String {
        Day.date(day).map { weekdays[Calendar(identifier: .gregorian).component(.weekday, from: $0) - 1] } ?? day
    }

    /// nil = that day isn't in the forecast.
    static func report(_ f: Forecast, asked: String, town: String, fahrenheit: Bool) -> (String, View)? {
        let days = f.daily.time, unit = fahrenheit ? "°F" : "°C"
        guard let today = days.first else { return nil }
        func t(_ c: Double) -> String { Self.temp(c, fahrenheit) }
        func rain(_ i: Int) -> Int { f.daily.precipitation_probability_max[safe: i].flatMap { $0 } ?? 0 }
        func code(_ i: Int) -> Sky.Kind { kind(f.daily.weather_code[safe: i].flatMap { $0 } ?? 3) }
        func name(_ day: String) -> String {
            day == today ? "today" : day == days[safe: 1] ? "tomorrow" : weekday(day).capitalized
        }
        // The hottest and coldest hours, with roughly when
        func extremes(_ hours: [Int]) -> (hi: Int, lo: Int)? {
            let known = hours.filter { f.hourly.temperature_2m[safe: $0].flatMap { $0 } != nil }
            guard let hi = known.max(by: { f.hourly.temperature_2m[$0]! < f.hourly.temperature_2m[$1]! }),
                  let lo = known.min(by: { f.hourly.temperature_2m[$0]! < f.hourly.temperature_2m[$1]! }) else { return nil }
            return (hi, lo)
        }
        func when(_ i: Int, sameDay: Bool) -> String {
            let stamp = f.hourly.time[i], day = String(stamp.prefix(10))
            return "around \(hour(Int(stamp.dropFirst(11).prefix(2)) ?? 0))" + (!sameDay && day != today ? " \(name(day))" : "")
        }
        let start = "Weather in \(town), temperatures in \(unit). "
        let now = f.current

        if asked == "week" {
            let highs = f.daily.temperature_2m_max.compactMap { $0 }, lows = f.daily.temperature_2m_min.compactMap { $0 }
            guard let high = highs.max(), let low = lows.min() else { return nil }
            var text = start + "Now: \(t(now.temperature_2m)), \(describe(kind(now.weather_code), day: now.is_day == 1).lowercased()). Coming days: "
            for (i, day) in days.enumerated() {
                guard let hi = f.daily.temperature_2m_max[safe: i].flatMap({ $0 }), let lo = f.daily.temperature_2m_min[safe: i].flatMap({ $0 }) else { continue }
                text += "\(name(day)) \(describe(code(i), day: true).lowercased()) high \(t(hi)) low \(t(lo)), rain chance \(rain(i))%; "
            }
            text += "Say it ONCE in two or three short sentences: the overall picture of the week and any day that stands out. "
                + "Don't list every day. The week's high and low are showing in your eyes."
            let counts = Dictionary(grouping: days.indices.map(code), by: { $0 })
            let common = counts.max { $0.value.count < $1.value.count }?.key ?? .cloudy
            return (text, View(kind: common, day: true, now: nil, label: "THIS WEEK", high: high, low: low, at: uptime()))
        }

        var day: String?
        switch asked {
        case "now": day = nil
        case "tomorrow":
            guard days.count > 1 else { return nil }
            day = days[1]
        case "weekend": day = ["saturday", "sunday"].contains(weekday(today)) ? nil : days.first { weekday($0) == "saturday" }
        default:
            if weekdays.contains(asked) { day = days.first { weekday($0) == asked } } else if Day.date(asked) != nil { day = asked }
        }
        if day == today { day = nil }   // "friday" on a Friday = today

        guard let day else {
            let from = f.hourly.time.firstIndex { $0 >= now.time } ?? 0
            guard let (hi, lo) = extremes(Array(from..<min(from + 24, f.hourly.time.count))) else { return nil }
            let high = f.hourly.temperature_2m[hi]!, low = f.hourly.temperature_2m[lo]!, kind = kind(now.weather_code)
            let wind = fahrenheit ? "\(Int((now.wind_speed_10m / 1.609).rounded())) mph" : "\(Int(now.wind_speed_10m.rounded())) km/h"
            let text = start + "Now: \(t(now.temperature_2m)) and \(describe(kind, day: now.is_day == 1).lowercased()), wind \(wind). "
                + "Next 24 hours: high \(t(high)) \(when(hi, sameDay: false)), low \(t(low)) \(when(lo, sameDay: false)), rain chance \(rain(0))%. "
                + "Say it ONCE, in one or two short sentences: how it is now, then the high and the low with roughly when. "
                + "Don't repeat anything, don't list hours. The temperatures are showing in your eyes as you speak."
            return (text, View(kind: kind, day: now.is_day == 1, now: now.temperature_2m, label: "", high: high, low: low, at: uptime()))
        }
        guard let i = days.firstIndex(of: day),
              let (hi, lo) = extremes(f.hourly.time.indices.filter { f.hourly.time[$0].hasPrefix(day) }) else { return nil }
        let high = f.hourly.temperature_2m[hi]!, low = f.hourly.temperature_2m[lo]!, called = name(day)
        let text = start + "\(called.prefix(1).uppercased() + called.dropFirst()) (\(day)): \(describe(code(i), day: true).lowercased()), "
            + "high \(t(high)) \(when(hi, sameDay: true)), low \(t(low)) \(when(lo, sameDay: true)), rain chance \(rain(i))%. "
            + "Say it ONCE, in one or two short sentences: \(called)'s weather, then the high and the low with roughly when. "
            + "Talk only about \(called), not about today. Don't repeat anything. \(called)'s weather is showing in your eyes."
        return (text, View(kind: code(i), day: true, now: nil, label: called.uppercased(), high: high, low: low, at: uptime()))
    }

    static func hour(_ h: Int) -> String { h == 0 ? "midnight" : h == 12 ? "noon" : h < 12 ? "\(h) AM" : "\(h - 12) PM" }

    static func normalize(_ wanted: String) -> String {
        var clean = wanted.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for start in ["on ", "this "] where clean.hasPrefix(start) { clean = String(clean.dropFirst(start.count)) }
        let german = ["heute": "now", "jetzt": "now", "morgen": "tomorrow", "woche": "week", "wochenende": "weekend", "montag": "monday",
                      "dienstag": "tuesday", "mittwoch": "wednesday", "donnerstag": "thursday", "freitag": "friday", "samstag": "saturday", "sonntag": "sunday"]
        switch clean {
        case "", "today", "tonight": return "now"
        case "forecast", "coming days": return "week"
        default: return german[clean] ?? clean
        }
    }

    /// World Meteorological Organization codes → the looks the eyes can show.
    static func kind(_ code: Int) -> Sky.Kind {
        switch code {
        case 0, 1: .clear
        case 45, 48: .fog
        case 51...67, 80...82: .rain
        case 71...77, 85, 86: .snow
        case 95...99: .storm
        default: .cloudy
        }
    }

    static func describe(_ kind: Sky.Kind, day: Bool) -> String {
        switch kind {
        case .clear: day ? tr("Sunny", "Sonnig") : tr("Clear", "Klar")
        case .cloudy: tr("Cloudy", "Bewölkt")
        case .fog: tr("Foggy", "Neblig")
        case .rain: tr("Rain", "Regen")
        case .snow: tr("Snow", "Schnee")
        case .storm: tr("Thunderstorms", "Gewitter")
        }
    }

    static func temp(_ c: Double, _ fahrenheit: Bool) -> String {
        fahrenheit ? "\(Int((c * 9 / 5 + 32).rounded()))°F" : "\(Int(c.rounded()))°C"
    }
    private func temp(_ c: Double) -> String { Self.temp(c, settings.tempUnit == "F") }
    /// A bare number for the eyes ("14°").
    func degrees(_ c: Double) -> String { String(temp(c).dropLast()) }

    // MARK: Open-Meteo

    private func forecast() async throws -> Forecast {
        let spot = try await spot()
        return try await get("https://api.open-meteo.com/v1/forecast", [
            "latitude": spot.0, "longitude": spot.1,
            "current": "temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m",
            "hourly": "temperature_2m,weather_code,precipitation_probability",
            "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max",
            "timezone": "auto", "forecast_days": "7"
        ])
    }

    /// Looked up once, until the town changes.
    private func spot() async throws -> (String, String) {
        let town = settings.weatherTown.trimmingCharacters(in: .whitespaces)
        guard !town.isEmpty else { throw OrbitError(tr("enter your town first", "gib zuerst deinen Ort ein")) }
        let saved = settings.weatherSpot.components(separatedBy: "|")
        if saved.count == 3 && saved[0] == town { return (saved[1], saved[2]) }
        guard let place = try await find(town) else { throw OrbitError(tr("couldn't find \"\(town)\"", "„\(town)“ nicht gefunden")) }
        settings.weatherSpot = "\(town)|\(place.latitude)|\(place.longitude)"
        return ("\(place.latitude)", "\(place.longitude)")
    }

    struct Place: Decodable {
        var name: String, latitude: Double, longitude: Double, admin1: String?, admin2: String?, country: String?, country_code: String?
        var label: String { [name, admin1, country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }
    }
    private struct Places: Decodable { var results: [Place]? }

    private func find(_ town: String) async throws -> Place? {
        let parts = town.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let found: Places = try await get("https://geocoding-api.open-meteo.com/v1/search",
                                          ["name": parts.first ?? town, "count": "10", "language": settings.german ? "de" : "en"])
        return Self.best(found.results ?? [], hint: parts.count > 1 ? parts[1] : "")
    }

    /// "Portland, Maine": picks between places with the same name by what's after the comma.
    static func best(_ places: [Place], hint: String) -> Place? {
        let tokens = hint.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }.map { regions[$0] ?? $0 }
        func score(_ p: Place) -> Int {
            let fields = [p.admin1, p.admin2, p.country, p.country_code].compactMap { $0?.lowercased() }
            return tokens.filter { token in fields.contains { $0.hasPrefix(token) } }.count
        }
        let top = places.map(score).max() ?? 0
        return places.first { score($0) == top }   // the first of equals: the biggest place
    }

    private static let regions: [String: String] = {
        let pairs = "al alabama,ak alaska,az arizona,ar arkansas,ca california,co colorado,ct connecticut,de delaware,fl florida,ga georgia,"
            + "hi hawaii,id idaho,il illinois,in indiana,ia iowa,ks kansas,ky kentucky,la louisiana,me maine,md maryland,ma massachusetts,"
            + "mi michigan,mn minnesota,ms mississippi,mo missouri,mt montana,ne nebraska,nv nevada,nh new hampshire,nj new jersey,nm new mexico,"
            + "ny new york,nc north carolina,nd north dakota,oh ohio,ok oklahoma,or oregon,pa pennsylvania,ri rhode island,sc south carolina,"
            + "sd south dakota,tn tennessee,tx texas,ut utah,vt vermont,va virginia,wa washington,wv west virginia,wi wisconsin,wy wyoming,"
            + "dc district of columbia,ab alberta,bc british columbia,mb manitoba,nb new brunswick,nl newfoundland,ns nova scotia,on ontario,"
            + "pe prince edward island,qc quebec,sk saskatchewan,uk united kingdom,usa united states"
        return Dictionary(uniqueKeysWithValues: pairs.split(separator: ",").map { pair in
            let words = pair.split(separator: " ", maxSplits: 1)
            return (String(words[0]), String(words[1]))
        })
    }()

    private func get<T: Decodable>(_ address: String, _ query: [String: String]) async throws -> T {
        var parts = URLComponents(string: address)!
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        for attempt in 0...1 {
            do {
                let (data, response) = try await URLSession.shared.data(for: URLRequest(url: parts.url!, timeoutInterval: 15))
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 { return try JSONDecoder().decode(T.self, from: data) }
                if attempt == 1 || code < 500 { throw OrbitError("HTTP \(code)") }
            } catch let error as URLError where attempt == 0 && error.code != .notConnectedToInternet {}
            try await Task.sleep(for: .milliseconds(400))
        }
        throw OrbitError(tr("Weather request failed", "Wetterabfrage fehlgeschlagen"))
    }
}

extension Array {
    nonisolated subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
