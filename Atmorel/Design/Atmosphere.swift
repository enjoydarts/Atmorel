import SwiftUI

enum WeatherInsight {
    static func sentence(code: Int?, temperature: Double?, apparent: Double?, wind: Double?, overnightLow: Double?, rainLater: Bool) -> String? {
        if isSnow(code) { return String(localized: "いまは雪です。") }
        if isStorm(code) { return String(localized: "いまは雷を伴う雨です。") }
        if isRain(code) { return String(localized: "いまは雨です。") }
        if rainLater { return String(localized: "このあと、雨の可能性が高まっています。") }
        if let wind, wind >= 10 { return String(localized: "風が強めです。") }
        if let temperature, let apparent, apparent <= temperature - 3 {
            return String(localized: "体感は、気温より低めです。")
        }
        if let temperature, let overnightLow, overnightLow <= temperature - 8 {
            return String(localized: "今夜は冷え込みそうです。")
        }
        if let temperature, (15...26).contains(temperature), isFair(code), (wind ?? 0) < 8 {
            return String(localized: "今日は過ごしやすい陽気です。")
        }
        if isFair(code) { return String(localized: "空が開けています。") }
        if code == 3 { return String(localized: "雲が多い時間です。") }
        if code == 45 || code == 48 { return String(localized: "霧がかかっています。") }
        return nil
    }

    static func shift(todayHigh: Double?, tomorrowHigh: Double?) -> String? {
        guard let todayHigh, let tomorrowHigh, todayHigh.isFinite, tomorrowHigh.isFinite else { return nil }
        let delta = tomorrowHigh - todayHigh
        guard abs(delta) >= 3 else { return nil }
        let amount = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), abs(delta))
        if delta > 0 {
            return String(localized: "明日の最高は、今日より\(amount)℃高くなりそうです。")
        }
        return String(localized: "明日の最高は、今日より\(amount)℃低くなりそうです。")
    }

    static func windLater(current: Double?, upcoming: [Double?]) -> String? {
        guard let current, current.isFinite, current < 6 else { return nil }
        let strong = upcoming.prefix(12).compactMap { $0 }.filter { $0.isFinite && $0 >= 8 }
        guard strong.count >= 2 else { return nil }
        return String(localized: "このあと、風が強まりそうです。")
    }

    static func rainLater(_ hours: [HourPoint]) -> Bool {
        hours.prefix(12).contains { hour in
            if let probability = hour.precipitationProbability, probability >= 40 { return true }
            if let amount = hour.precipitation, amount >= 0.2 { return true }
            return false
        }
    }

    private static func isSnow(_ code: Int?) -> Bool {
        guard let code else { return false }
        return (71...77).contains(code) || code == 85 || code == 86
    }

    private static func isStorm(_ code: Int?) -> Bool {
        code == 95 || code == 96 || code == 99
    }

    private static func isRain(_ code: Int?) -> Bool {
        guard let code else { return false }
        return (51...67).contains(code) || (80...82).contains(code)
    }

    private static func isFair(_ code: Int?) -> Bool {
        code == 0 || code == 1 || code == 2
    }
}

struct SkyBackground: View {
    var code: Int?
    var isDay: Bool?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }

    private var colors: [Color] {
        let night = isDay == false
        let rain = isWet(code)
        let fair = code == 0 || code == 1 || code == 2
        if scheme == .dark {
            if rain { return [Color(red: 0.12, green: 0.18, blue: 0.22), Color(red: 0.07, green: 0.10, blue: 0.13)] }
            if night { return [Color(red: 0.10, green: 0.13, blue: 0.20), Color(red: 0.06, green: 0.08, blue: 0.12)] }
            if fair { return [Color(red: 0.13, green: 0.20, blue: 0.24), Color(red: 0.08, green: 0.12, blue: 0.15)] }
            return [Color(red: 0.12, green: 0.16, blue: 0.18), Color(red: 0.07, green: 0.10, blue: 0.12)]
        }
        if rain { return [Color(red: 0.82, green: 0.89, blue: 0.92), Color(red: 0.94, green: 0.96, blue: 0.96)] }
        if night { return [Color(red: 0.86, green: 0.88, blue: 0.94), Color(red: 0.96, green: 0.95, blue: 0.93)] }
        if fair { return [Color(red: 0.98, green: 0.94, blue: 0.86), Color(red: 0.90, green: 0.95, blue: 0.94), Color(red: 0.96, green: 0.97, blue: 0.97)] }
        return [Color(red: 0.90, green: 0.93, blue: 0.95), Color(red: 0.96, green: 0.97, blue: 0.96)]
    }

    private func isWet(_ code: Int?) -> Bool {
        guard let code else { return false }
        return (51...67).contains(code) || (71...86).contains(code) || (95...99).contains(code) || (80...82).contains(code)
    }
}
