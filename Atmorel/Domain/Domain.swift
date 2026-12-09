import Foundation

enum TemperatureUnit: String, CaseIterable, Identifiable, Sendable {
    case celsius
    case fahrenheit
    var id: String { rawValue }
}

enum WindUnit: String, CaseIterable, Identifiable, Sendable {
    case metersPerSecond
    case kilometersPerHour
    var id: String { rawValue }
}

enum ThemeChoice: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark
    var id: String { rawValue }
}

enum ModelChoice: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case jma
    case ecmwf
    case gfs
    var id: String { rawValue }

    var openMeteoID: String? {
        switch self {
        case .automatic: return nil
        case .jma: return "jma_seamless"
        case .ecmwf: return "ecmwf_ifs025"
        case .gfs: return "gfs_seamless"
        }
    }
}

enum LocationMode: String, Sendable {
    case manual
    case current
}

enum ReadingKind: String, Codable, Sendable {
    case observation
    case modelEstimate
    case forecast
    case analysis
}

enum DataOrigin: String, Codable, Sendable {
    case openMeteo
    case jma
}

enum Quality: String, Codable, Sendable {
    case normal
    case missing
    case unverified
}

struct Qualified<T: Sendable>: Sendable {
    var value: T?
    var quality: Quality
    var flag: Int?

    static var missing: Qualified<T> { Qualified(value: nil, quality: .missing, flag: nil) }
}

extension Qualified: Equatable where T: Equatable {}

enum StationKind: String, Codable, Sendable {
    case comprehensive
    case rainOnly
    case other
}

struct Place: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var name: String
    var detail: String
    var latitude: Double
    var longitude: Double
    var timeZoneID: String
    var countryCode: String
    var administrativeArea: String
    var locality: String
    var isCurrentLocation: Bool
    var officeCode: String
    var altitudeMeters: Double?
    var altitudeAccuracy: Double?

    var isJapan: Bool {
        let code = countryCode.uppercased()
        if code == "JP" || code == "JPN" { return true }
        if administrativeArea.hasSuffix("都") || administrativeArea.hasSuffix("道")
            || administrativeArea.hasSuffix("府") || administrativeArea.hasSuffix("県") {
            return true
        }
        return false
    }

    var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? .current }
}

struct Station: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var name: String
    var kana: String
    var englishName: String?
    var latitude: Double
    var longitude: Double
    var elevationMeters: Double?
    var kind: StationKind
    var elements: String
}

struct StationCandidate: Identifiable, Hashable, Sendable {
    var station: Station
    var meters: Double
    var id: String { station.id }
}

struct ObservationReading: Identifiable, Equatable, Sendable {
    var time: Date
    var temperature: Qualified<Double>
    var humidity: Qualified<Double>
    var windSpeed: Qualified<Double>
    var windDirection: Qualified<Int>
    var precipitation10m: Qualified<Double>
    var precipitation1h: Qualified<Double>
    var precipitation3h: Qualified<Double>
    var precipitation24h: Qualified<Double>
    var stationPressure: Qualified<Double>
    var seaLevelPressure: Qualified<Double>
    var visibility: Qualified<Double>
    var snow: Qualified<Double>
    var sunshine1h: Qualified<Double>
    var dailyGust: Qualified<Double>
    var id: Date { time }

    static func empty(at time: Date) -> ObservationReading {
        ObservationReading(
            time: time,
            temperature: .missing,
            humidity: .missing,
            windSpeed: .missing,
            windDirection: .missing,
            precipitation10m: .missing,
            precipitation1h: .missing,
            precipitation3h: .missing,
            precipitation24h: .missing,
            stationPressure: .missing,
            seaLevelPressure: .missing,
            visibility: .missing,
            snow: .missing,
            sunshine1h: .missing,
            dailyGust: .missing
        )
    }
}

struct ObservationSpan: Equatable, Sendable {
    var high: Double?
    var low: Double?
    var tenMinutePrecipitation: Double?
    var temperatureCount: Int
    var precipitationCount: Int
}

enum ObservationMath {
    /// Sums 10-minute precipitation only. Hourly totals overlap, so they are not added.
    static func span(_ readings: [ObservationReading]) -> ObservationSpan {
        let temperatures = readings.compactMap { normal($0.temperature) }
        let rain = readings.compactMap { normal($0.precipitation10m) }
        return ObservationSpan(
            high: temperatures.max(),
            low: temperatures.min(),
            tenMinutePrecipitation: rain.isEmpty ? nil : rain.reduce(0, +),
            temperatureCount: temperatures.count,
            precipitationCount: rain.count
        )
    }

    private static func normal(_ qualified: Qualified<Double>) -> Double? {
        guard qualified.quality == .normal, let value = qualified.value, value.isFinite else { return nil }
        return value
    }
}

enum StationElements {
    /// Digit positions other than 0, 1, and 2 are not claimed. They are not a published contract.
    static func flag(_ elements: String, index: Int) -> Bool {
        let chars = Array(elements)
        return index < chars.count && chars[index] != "0"
    }

    static func caption(_ elements: String) -> String {
        let names = [
            (0, String(localized: "気温")),
            (1, String(localized: "降水")),
            (2, String(localized: "風"))
        ].filter { flag(elements, index: $0.0) }.map(\.1)
        let known = names.isEmpty
            ? String(localized: "気温・降水・風の桁は立っていません")
            : names.joined(separator: "・")
        if Array(elements).dropFirst(3).contains(where: { $0 != "0" }) {
            return known + String(localized: "。ほかの桁も立っていますが、意味は未確認です")
        }
        return known
    }
}

struct HourPoint: Identifiable, Equatable, Codable, Sendable {
    var time: Date
    var temperature: Double?
    var apparent: Double?
    var humidity: Double?
    var dewPoint: Double?
    var code: Int?
    var precipitationProbability: Double?
    var precipitation: Double?
    var windSpeed: Double?
    var windDirection: Double?
    var gust: Double?
    var pressureMSL: Double?
    var surfacePressure: Double?
    var visibility: Double?
    var uvIndex: Double?
    var snowDepth: Double?
    var cloudCover: Double?
    var id: Date { time }
}

struct DayPoint: Identifiable, Equatable, Codable, Sendable {
    var time: Date
    var code: Int?
    var maximum: Double?
    var minimum: Double?
    var precipitationSum: Double?
    var precipitationProbability: Double?
    var windMax: Double?
    var gustMax: Double?
    var sunrise: Date?
    var sunset: Date?
    var uvMax: Double?
    var id: Date { time }
}

struct ForecastBundle: Equatable, Codable, Sendable {
    var timeZoneID: String
    var utcOffsetSeconds: Int
    var modelID: String?
    var fetchedAt: Date
    var currentTime: Date?
    var temperature: Double?
    var apparent: Double?
    var humidity: Double?
    var code: Int?
    var isDay: Bool?
    var precipitation: Double?
    var rain: Double?
    var showers: Double?
    var snowfall: Double?
    var pressureMSL: Double?
    var surfacePressure: Double?
    var windSpeed: Double?
    var windDirection: Double?
    var gust: Double?
    var cloudCover: Double?
    var hourly: [HourPoint]
    var daily: [DayPoint]
    var notes: [String]

    var dewPointNow: Double? { nearestHour?.dewPoint }
    var visibilityNow: Double? { nearestHour?.visibility }
    var uvNow: Double? { nearestHour?.uvIndex }
    var snowDepthNow: Double? { nearestHour?.snowDepth }

    private var nearestHour: HourPoint? {
        guard let currentTime else { return hourly.first }
        return hourly.min { abs($0.time.timeIntervalSince(currentTime)) < abs($1.time.timeIntervalSince(currentTime)) }
    }
}

enum PlaceMoment: String, CaseIterable, Identifiable, Sendable {
    case now, morning, afternoon, evening
    var id: String { rawValue }
    var title: String {
        switch self {
        case .now: return String(localized: "いま")
        case .morning: return String(localized: "朝")
        case .afternoon: return String(localized: "昼")
        case .evening: return String(localized: "夜")
        }
    }
    var hour: Int? {
        switch self {
        case .now: return nil
        case .morning: return 9
        case .afternoon: return 15
        case .evening: return 21
        }
    }
}

struct PlaceSnapshot: Equatable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var zoneID: String
    var valid: Date?
    var temperature: Double?
    var apparent: Double?
    var maximum: Double?
    var minimum: Double?
    var probability: Double?
    var precipitation: Double?
    var dayPrecipitation: Double?
    var wind: Double?
    var gust: Double?
    var snowDepth: Double?
    var aqi: Double?
    var sunrise: Date?
    var sunset: Date?
    var modelID: String?
    var zone: TimeZone { TimeZone(identifier: zoneID) ?? .current }
}

enum PlaceContrast {
    static func snapshot(place: Place, bundle: ForecastBundle, air: AirReading?, dayOffset: Int, moment: PlaceMoment, now: Date = Date()) -> PlaceSnapshot {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = place.timeZone
        let day = calendar.date(byAdding: .day, value: moment == .now ? 0 : dayOffset, to: calendar.startOfDay(for: now))
        let daily = day.flatMap { start in bundle.daily.first { calendar.isDate($0.time, inSameDayAs: start) } }
        let hourPoint: HourPoint?
        let valid: Date?
        let temperature: Double?
        let apparent: Double?
        let precipitation: Double?
        let wind: Double?
        let gust: Double?
        let snow: Double?
        if moment == .now {
            valid = bundle.currentTime
            temperature = finite(bundle.temperature)
            apparent = finite(bundle.apparent)
            precipitation = finite(bundle.precipitation)
            wind = finite(bundle.windSpeed)
            gust = finite(bundle.gust)
            snow = finite(bundle.snowDepthNow)
            hourPoint = matched(bundle.hourly, to: bundle.currentTime ?? now)
        } else if let day, let hour = moment.hour, let target = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day),
                  let point = matched(bundle.hourly, to: target) {
            hourPoint = point
            valid = point.time
            temperature = finite(point.temperature)
            apparent = finite(point.apparent)
            precipitation = finite(point.precipitation)
            wind = finite(point.windSpeed)
            gust = finite(point.gust)
            snow = finite(point.snowDepth)
        } else {
            hourPoint = nil
            valid = nil
            temperature = nil
            apparent = nil
            precipitation = nil
            wind = nil
            gust = nil
            snow = nil
        }
        return PlaceSnapshot(
            id: place.id,
            name: place.name,
            zoneID: place.timeZoneID,
            valid: valid,
            temperature: temperature,
            apparent: apparent,
            maximum: finite(daily?.maximum),
            minimum: finite(daily?.minimum),
            probability: finite(hourPoint?.precipitationProbability),
            precipitation: precipitation,
            dayPrecipitation: finite(daily?.precipitationSum),
            wind: wind,
            gust: gust,
            snowDepth: snow,
            aqi: moment == .now ? finite(air?.usAQI) : nil,
            sunrise: daily?.sunrise,
            sunset: daily?.sunset,
            modelID: bundle.modelID
        )
    }

    static func sentence(_ rows: [PlaceSnapshot], moment: PlaceMoment) -> String? {
        let temperatures = rows.compactMap { row -> (String, Double)? in
            guard let value = row.temperature else { return nil }
            return (row.name, value)
        }
        if let warm = temperatures.max(by: { $0.1 < $1.1 }),
           let cool = temperatures.min(by: { $0.1 < $1.1 }),
           warm.0 != cool.0 {
            let delta = warm.1 - cool.1
            if delta >= 3 {
                let amount = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), delta)
                if moment == .now {
                    return String(localized: "\(warm.0)は\(cool.0)より\(amount)℃高いです。")
                }
                return String(localized: "\(warm.0)は\(cool.0)より\(amount)℃高くなりそうです。")
            }
        }
        guard let gust = rows.compactMap({ row -> (String, Double)? in
            guard let value = row.gust, value >= 10 else { return nil }
            return (row.name, value)
        }).max(by: { $0.1 < $1.1 }) else { return nil }
        let amount = Measure.number(gust.1, digits: 1)
        if moment == .now {
            return String(localized: "\(gust.0)の瞬間風速は\(amount) m/sです。")
        }
        return String(localized: "\(gust.0)の瞬間風速は\(amount) m/sになりそうです。")
    }

    private static func matched(_ hours: [HourPoint], to target: Date?) -> HourPoint? {
        guard let target else { return nil }
        guard let nearest = hours.min(by: { abs($0.time.timeIntervalSince(target)) < abs($1.time.timeIntervalSince(target)) }) else { return nil }
        guard abs(nearest.time.timeIntervalSince(target)) <= 90 * 60 else { return nil }
        return nearest
    }

    private static func finite(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }
}

struct AirReading: Equatable, Codable, Sendable {
    var fetchedAt: Date
    var validAt: Date?
    var pm25: Double?
    var pm10: Double?
    var usAQI: Double?
    var europeanAQI: Double?
    var pollen: [String: Double]
}

struct OverviewArticle: Equatable, Sendable {
    var officeCode: String
    var publishingOffice: String
    var targetArea: String
    var headline: String?
    var text: String
    var issuedAt: Date?
    var fetchedAt: Date
}

enum TextDiff {
    struct Change: Equatable {
        enum Kind: Equatable { case removed, added }
        var kind: Kind
        var line: String
    }

    /// Line comparison. Each returned line is copied from the source text and is not rewritten.
    static func changes(before: String, after: String) -> [Change] {
        let old = before.components(separatedBy: "\n")
        let new = after.components(separatedBy: "\n")
        if old == new { return [] }
        if old == [""] { return new.map { Change(kind: .added, line: $0) } }
        if new == [""] { return old.map { Change(kind: .removed, line: $0) } }
        let table = lengths(old, new)
        var reversed: [Change] = []
        var i = old.count
        var j = new.count
        while i > 0 || j > 0 {
            if i > 0, j > 0, old[i - 1] == new[j - 1] {
                i -= 1
                j -= 1
            } else if j > 0, i == 0 || table[i][j - 1] >= table[i - 1][j] {
                reversed.append(Change(kind: .added, line: new[j - 1]))
                j -= 1
            } else {
                reversed.append(Change(kind: .removed, line: old[i - 1]))
                i -= 1
            }
        }
        return reversed.reversed()
    }

    private static func lengths(_ old: [String], _ new: [String]) -> [[Int]] {
        var table = Array(repeating: Array(repeating: 0, count: new.count + 1), count: old.count + 1)
        guard old.count > 0, new.count > 0 else { return table }
        for i in 1...old.count {
            for j in 1...new.count {
                if old[i - 1] == new[j - 1] {
                    table[i][j] = table[i - 1][j - 1] + 1
                } else {
                    table[i][j] = max(table[i - 1][j], table[i][j - 1])
                }
            }
        }
        return table
    }
}

struct ForecastSlot: Identifiable, Equatable, Sendable {
    var time: Date
    var weather: String?
    var wind: String?
    var pop: String?
    var reliability: String?
    var minimum: String?
    var maximum: String?
    var id: Date { time }
}

struct OfficeForecast: Equatable, Sendable {
    var publishingOffice: String
    var issuedAt: Date?
    var shortRange: [ForecastSlot]
    var week: [ForecastSlot]
}

struct WarningLine: Identifiable, Equatable, Sendable {
    var areaCode: String
    var areaName: String
    var code: String?
    var name: String?
    var status: String
    var id: String { "\(areaCode)-\(code ?? "none")-\(status)" }

    var isOfficialNone: Bool { status.contains("なし") }
    var isActive: Bool { status == "発表" || status == "継続" }
    var isLifted: Bool { status == "解除" }
}

struct WarningBulletin: Equatable, Sendable {
    var officeName: String
    var issuedAt: Date?
    var headline: String
    var lines: [WarningLine]
    var officialNoneCount: Int
    var parsed: Bool
}

enum WarningOutlookLevel: Int, Comparable, Sendable {
    case advisory = 2
    case warning = 3
    case danger = 4
    case imminent = 5

    static func < (lhs: WarningOutlookLevel, rhs: WarningOutlookLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var word: String {
        switch self {
        case .advisory: "注意"
        case .warning: "警戒"
        case .danger: "危険"
        case .imminent: "災害切迫"
        }
    }
}

struct WarningOutlookBand: Identifiable, Equatable, Sendable {
    var type: String
    var title: String
    var localName: String
    var level: WarningOutlookLevel
    var start: Date
    var end: Date

    var id: String {
        "\(type)|\(localName)|\(level.rawValue)|\(start.timeIntervalSince1970)|\(end.timeIntervalSince1970)"
    }

    var label: String {
        localName.isEmpty ? title : "\(title)・\(localName)"
    }
}

struct WarningOutlook: Equatable, Sendable {
    var areaCode: String
    var areaName: String
    var issuedAt: Date?
    var publishingOffice: String
    var bands: [WarningOutlookBand]
    var sawComparableCode: Bool
    var areaListed: Bool
    var identified: Bool

    static let unidentified = WarningOutlook(
        areaCode: "", areaName: "", issuedAt: nil, publishingOffice: "",
        bands: [], sawComparableCode: false, areaListed: false, identified: false
    )
}

struct ComparisonSeries: Identifiable, Equatable, Sendable {
    var id: String
    var points: [ComparisonPoint]
}

struct ComparisonPoint: Identifiable, Equatable, Sendable {
    var time: Date
    var value: Double?
    var id: Date { time }
}

struct ComparisonBundle: Equatable, Sendable {
    var metric: ComparisonMetric
    var series: [ComparisonSeries]
    var missing: [String] = []
    var fetchedAt: Date
}

enum ComparisonMetric: String, CaseIterable, Identifiable, Sendable {
    case temperature, high, low, precipitation, probability, wind, gust, humidity, pressure, cloud, snow
    var id: String { rawValue }

    var isDaily: Bool {
        switch self {
        case .high, .low: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .temperature: return String(localized: "気温")
        case .high: return String(localized: "日最高")
        case .low: return String(localized: "日最低")
        case .precipitation: return String(localized: "降水量")
        case .probability: return String(localized: "降水確率")
        case .wind: return String(localized: "風速")
        case .gust: return String(localized: "最大瞬間風速")
        case .humidity: return String(localized: "湿度")
        case .pressure: return String(localized: "気圧")
        case .cloud: return String(localized: "雲量")
        case .snow: return String(localized: "降雪量")
        }
    }

    var unit: String {
        switch self {
        case .temperature, .high, .low: return "°C"
        case .precipitation: return "mm"
        case .probability, .humidity, .cloud: return "%"
        case .wind, .gust: return "m/s"
        case .pressure: return "hPa"
        case .snow: return "cm"
        }
    }

    var hourlyKey: String {
        switch self {
        case .temperature: return "temperature_2m"
        case .high: return "temperature_2m_max"
        case .low: return "temperature_2m_min"
        case .precipitation: return "precipitation"
        case .probability: return "precipitation_probability"
        case .wind: return "wind_speed_10m"
        case .gust: return "wind_gusts_10m"
        case .humidity: return "relative_humidity_2m"
        case .pressure: return "pressure_msl"
        case .cloud: return "cloud_cover"
        case .snow: return "snowfall"
        }
    }
}

enum ForecastModelName {
    static func short(_ id: String) -> String {
        switch id {
        case "jma_msm": return "MSM"
        case "jma_gsm": return "GSM"
        case "jma_seamless": return "JMA"
        case "ecmwf_ifs025": return "ECMWF"
        case "gfs_seamless": return "GFS"
        case "icon_global": return "ICON"
        default: return id
        }
    }
}

enum ForecastSpread {
    struct Summary: Equatable {
        var comparableHours: Int
        var meanRange: Double?
        var widest: Double?
    }

    static func summarize(_ series: [ComparisonSeries]) -> Summary {
        let times = Set(series.flatMap { $0.points.map(\.time) })
        var ranges: [Double] = []
        for time in times {
            let values = series.compactMap { item in item.points.first { $0.time == time }?.value }.filter(\.isFinite)
            guard values.count >= 2, let low = values.min(), let high = values.max() else { continue }
            ranges.append(high - low)
        }
        guard !ranges.isEmpty else { return Summary(comparableHours: 0, meanRange: nil, widest: nil) }
        let mean = ranges.reduce(0, +) / Double(ranges.count)
        return Summary(comparableHours: ranges.count, meanRange: mean, widest: ranges.max())
    }

    /// Agreement among models is not forecast skill.
    static func sentence(_ summary: Summary, metric: ComparisonMetric) -> String? {
        guard let mean = summary.meanRange, mean.isFinite, summary.comparableHours > 0 else { return nil }
        let close: Double
        switch metric {
        case .temperature, .high, .low, .wind, .gust: close = 1
        case .precipitation, .snow: close = 0.4
        case .probability, .humidity, .cloud: close = 10
        case .pressure: close = 2
        }
        let amount = Measure.number(mean, digits: 1)
        if mean < close {
            return String(localized: "\(metric.title)は、モデルのあいだで近いです。近いことは、当たるという意味ではありません。")
        }
        return String(localized: "\(metric.title)は、モデルのあいだで平均\(amount)\(metric.unit)開いています。開いていることは、当たらないという意味ではありません。")
    }
}

struct EvolutionSample: Equatable, Sendable, Identifiable {
    var valid: Date
    var leadDays: Int
    var value: Double?
    var id: String { "\(valid.timeIntervalSince1970)-\(leadDays)" }
}

struct EvolutionBundle: Equatable, Sendable, Identifiable {
    var modelID: String
    var samples: [EvolutionSample]
    var fetchedAt: Date
    var id: String { modelID }
}

enum EvolutionStory {
    static let leads = [0, 1, 2, 3, 5, 7]

    static func temperature(latest: Double?, earlier: Double?, leadDays: Int, when: String) -> String? {
        guard let latest, let earlier, leadDays > 0, latest.isFinite, earlier.isFinite else { return nil }
        let delta = latest - earlier
        if abs(delta) < 1 {
            return String(localized: "\(when)の気温は、\(leadDays)日前の予報から1℃未満です。")
        }
        let amount = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), abs(delta))
        if delta < 0 {
            return String(localized: "\(when)の気温は、\(leadDays)日前の予報より\(amount)℃低くなっています。")
        }
        return String(localized: "\(when)の気温は、\(leadDays)日前の予報より\(amount)℃高くなっています。")
    }

    static func target(dayOffset: Int, zone: TimeZone, samples: [EvolutionSample], now: Date = Date()) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let start = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now)),
              let afternoon = calendar.date(bySettingHour: 15, minute: 0, second: 0, of: start) else { return nil }
        let hours = Set(samples.filter { calendar.isDate($0.valid, inSameDayAs: start) }.map(\.valid))
        return hours.min { abs($0.timeIntervalSince(afternoon)) < abs($1.timeIntervalSince(afternoon)) }
    }
}

struct LeadScore: Equatable, Sendable, Identifiable {
    var leadDays: Int
    var stats: ErrorStats
    var id: Int { leadDays }
}

struct VerificationReport: Equatable, Sendable {
    var modelID: String
    var stationName: String
    var stationID: String
    var start: Date?
    var end: Date?
    var leads: [LeadScore]
}

struct ErrorStats: Equatable, Sendable {
    var sampleCount: Int
    var pairedCount: Int
    var mae: Double?
    var bias: Double?
    var missingRate: Double?
    var rmse: Double?
    var maxAbsolute: Double?
}

struct PairSample: Equatable, Sendable {
    var forecast: Double?
    var observed: Double?
}

struct TimedValue: Equatable, Sendable {
    var time: Date
    var value: Double?
}

struct AccuracyReport: Equatable, Sendable {
    var modelID: String
    var seriesName: String
    var stationName: String
    var stationID: String
    var start: Date?
    var end: Date?
    var stats: ErrorStats
}

struct Remote<Value: Sendable>: Sendable {
    var value: Value
    var stale: Bool
}

enum LoadPhase<Value: Sendable>: Sendable {
    case idle
    case loading
    case loaded(Value, fetchedAt: Date, stale: Bool)
    case failed(String, stale: Value?)

    var value: Value? {
        switch self {
        case .loaded(let value, _, _): return value
        case .failed(_, let stale): return stale
        default: return nil
        }
    }

    var isStale: Bool {
        if case .loaded(_, _, let stale) = self { return stale }
        if case .failed(_, let stale) = self { return stale != nil }
        return false
    }

    var failure: String? {
        if case .failed(let message, _) = self { return message }
        return nil
    }
}

enum Geo {
    static func decimalDegrees(degrees: Double, minutes: Double) -> Double? {
        guard degrees.isFinite, minutes.isFinite else { return nil }
        if degrees < 0 { return degrees - (minutes / 60) }
        return degrees + (minutes / 60)
    }

    static func haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let radius = 6_371_000.0
        let p1 = lat1 * .pi / 180
        let p2 = lat2 * .pi / 180
        let dp = (lat2 - lat1) * .pi / 180
        let dl = (lon2 - lon1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * radius * asin(min(1, sqrt(a)))
    }

    /// `elems` の桁位置は公開仕様ではない。2026-12-08 の全国表と実況の対応から、0 を気温、1 を降水、2 を風と読んでいる。
    static func stationKind(elements: String) -> StationKind {
        let chars = Array(elements)
        func observed(_ index: Int) -> Bool { index < chars.count && chars[index] != "0" }
        let temperature = observed(0)
        let precipitation = observed(1)
        let wind = observed(2)
        if precipitation && !temperature { return .rainOnly }
        if precipitation && wind && temperature { return .comprehensive }
        return .other
    }

    static func nearest(_ stations: [Station], latitude: Double, longitude: Double, kind: StationKind, limit: Int) -> [StationCandidate] {
        stations
            .filter { $0.kind == kind && $0.latitude.isFinite && $0.longitude.isFinite }
            .map { StationCandidate(station: $0, meters: haversineMeters(lat1: latitude, lon1: longitude, lat2: $0.latitude, lon2: $0.longitude)) }
            .sorted { lhs, rhs in
                if lhs.meters == rhs.meters { return lhs.station.id < rhs.station.id }
                return lhs.meters < rhs.meters
            }
            .prefix(limit)
            .map { $0 }
    }

    static func within(_ stations: [Station], latitude: Double, longitude: Double, kind: StationKind, limit: Int, meters maxMeters: Double) -> [StationCandidate] {
        stations
            .filter { $0.kind == kind && $0.latitude.isFinite && $0.longitude.isFinite }
            .map { StationCandidate(station: $0, meters: haversineMeters(lat1: latitude, lon1: longitude, lat2: $0.latitude, lon2: $0.longitude)) }
            .filter { $0.meters <= maxMeters }
            .sorted { lhs, rhs in
                if lhs.meters == rhs.meters { return lhs.station.id < rhs.station.id }
                return lhs.meters < rhs.meters
            }
            .prefix(limit)
            .map { $0 }
    }

    static func roundedCoordinate(_ value: Double) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}

enum WeatherCode {
    static func symbol(code: Int?, isDay: Bool?) -> String {
        let day = isDay ?? true
        switch code {
        case 0: return day ? "sun.max" : "moon.stars"
        case 1: return day ? "sun.min" : "moon.stars"
        case 2: return day ? "cloud.sun" : "cloud.moon"
        case 3: return "cloud"
        case 45, 48: return "cloud.fog"
        case 51, 53, 55: return "cloud.drizzle"
        case 56, 57, 66, 67: return "cloud.sleet"
        case 61, 63, 80, 81: return "cloud.rain"
        case 65, 82: return "cloud.heavyrain"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow"
        case 95: return "cloud.bolt"
        case 96, 99: return "cloud.bolt.rain"
        default: return "questionmark"
        }
    }

    static func label(code: Int?) -> String {
        switch code {
        case 0: return String(localized: "快晴")
        case 1: return String(localized: "晴れ")
        case 2: return String(localized: "一部曇り")
        case 3: return String(localized: "曇り")
        case 45, 48: return String(localized: "霧")
        case 51, 53, 55, 56, 57: return String(localized: "霧雨")
        case 61: return String(localized: "弱い雨")
        case 63: return String(localized: "雨")
        case 65: return String(localized: "強い雨")
        case 66, 67: return String(localized: "凍雨")
        case 71: return String(localized: "弱い雪")
        case 73: return String(localized: "雪")
        case 75: return String(localized: "強い雪")
        case 77: return String(localized: "霧雪")
        case 80: return String(localized: "弱いにわか雨")
        case 81: return String(localized: "にわか雨")
        case 82: return String(localized: "激しいにわか雨")
        case 85, 86: return String(localized: "にわか雪")
        case 95: return String(localized: "雷雨")
        case 96, 99: return String(localized: "ひょうを伴う雷雨")
        default: return String(localized: "不明")
        }
    }
}

enum JMAWind {
    static func label(code: Int?) -> String {
        switch code {
        case 0: return String(localized: "静穏")
        case 1: return String(localized: "北北東")
        case 2: return String(localized: "北東")
        case 3: return String(localized: "東北東")
        case 4: return String(localized: "東")
        case 5: return String(localized: "東南東")
        case 6: return String(localized: "南東")
        case 7: return String(localized: "南南東")
        case 8: return String(localized: "南")
        case 9: return String(localized: "南南西")
        case 10: return String(localized: "南西")
        case 11: return String(localized: "西南西")
        case 12: return String(localized: "西")
        case 13: return String(localized: "西北西")
        case 14: return String(localized: "北西")
        case 15: return String(localized: "北北西")
        case 16: return String(localized: "北")
        default: return String(localized: "不明")
        }
    }

    static func label(degrees: Double?) -> String {
        guard let degrees else { return String(localized: "不明") }
        let names = [
            String(localized: "北"), String(localized: "北北東"), String(localized: "北東"), String(localized: "東北東"),
            String(localized: "東"), String(localized: "東南東"), String(localized: "南東"), String(localized: "南南東"),
            String(localized: "南"), String(localized: "南南西"), String(localized: "南西"), String(localized: "西南西"),
            String(localized: "西"), String(localized: "西北西"), String(localized: "北西"), String(localized: "北北西")
        ]
        let index = Int((degrees.truncatingRemainder(dividingBy: 360) + 11.25) / 22.5) % 16
        return names[index]
    }
}

enum Stats {
    static func errors(_ pairs: [PairSample]) -> ErrorStats {
        let paired = pairs.compactMap { sample -> (Double, Double)? in
            guard let forecast = sample.forecast, let observed = sample.observed else { return nil }
            return (forecast, observed)
        }
        let samples = pairs.count
        let used = paired.count
        guard used > 0 else {
            return ErrorStats(sampleCount: samples, pairedCount: 0, mae: nil, bias: nil, missingRate: samples == 0 ? nil : 1, rmse: nil, maxAbsolute: nil)
        }
        let bias = paired.reduce(0) { $0 + ($1.0 - $1.1) } / Double(used)
        let mae = paired.reduce(0) { $0 + abs($1.0 - $1.1) } / Double(used)
        let square = paired.reduce(0) { $0 + pow($1.0 - $1.1, 2) } / Double(used)
        let maxAbsolute = paired.map { abs($0.0 - $0.1) }.max()
        return ErrorStats(
            sampleCount: samples,
            pairedCount: used,
            mae: mae,
            bias: bias,
            missingRate: Double(samples - used) / Double(samples),
            rmse: square.squareRoot(),
            maxAbsolute: maxAbsolute
        )
    }

    /// Pairs a forecast only with an observation close to the same valid time.
    /// An observation ten minutes away is left unpaired.
    static func pairObservations(forecasts: [TimedValue], readings: [ObservationReading], now: Date, tolerance: TimeInterval = 90) -> [PairSample] {
        let past = forecasts.filter { $0.time <= now }
        return past.map { forecast in
            let near = readings.filter { abs($0.time.timeIntervalSince(forecast.time)) <= tolerance }
            guard let best = near.min(by: {
                abs($0.time.timeIntervalSince(forecast.time)) < abs($1.time.timeIntervalSince(forecast.time))
            }) else {
                return PairSample(forecast: forecast.value, observed: nil)
            }
            let observed = best.temperature.quality == .normal ? best.temperature.value : nil
            return PairSample(forecast: forecast.value, observed: observed)
        }
    }

    static func pairExact(forecasts: [TimedValue], observations: [TimedValue], tolerance: TimeInterval = 90) -> [PairSample] {
        var unused = observations
        return forecasts.map { forecast in
            guard let index = unused.enumerated().min(by: {
                abs($0.element.time.timeIntervalSince(forecast.time)) < abs($1.element.time.timeIntervalSince(forecast.time))
            })?.offset else {
                return PairSample(forecast: forecast.value, observed: nil)
            }
            let delta = abs(unused[index].time.timeIntervalSince(forecast.time))
            guard delta <= tolerance else {
                return PairSample(forecast: forecast.value, observed: nil)
            }
            let observed = unused.remove(at: index).value
            return PairSample(forecast: forecast.value, observed: observed)
        }
    }

    static func meanDelta(reference: [ComparisonPoint], other: [ComparisonPoint]) -> (count: Int, mean: Double?) {
        var lookup: [Date: Double] = [:]
        for point in other {
            if let value = point.value { lookup[point.time] = value }
        }
        let deltas = reference.compactMap { point -> Double? in
            guard let base = point.value, let value = lookup[point.time] else { return nil }
            return value - base
        }
        guard !deltas.isEmpty else { return (0, nil) }
        return (deltas.count, deltas.reduce(0, +) / Double(deltas.count))
    }
}

enum JMATime {
    static let zone = TimeZone(identifier: "Asia/Tokyo")!

    static func parseISO(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: string)
    }

    static func parseKey(_ string: String) -> Date? {
        stamp(string, zone: zone)
    }

    static func parseUTCKey(_ string: String) -> Date? {
        stamp(string, zone: TimeZone(secondsFromGMT: 0)!)
    }

    private static func stamp(_ string: String, zone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyyMMddHHmmss"
        return formatter.date(from: string)
    }

    static func fileStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyyMMddHHmmss"
        return formatter.string(from: date)
    }

    static func blockIDs(from start: Date, through end: Date) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyyMMdd"
        var cursor = start
        var seen: [String] = []
        var guardrail = 0
        while cursor <= end.addingTimeInterval(1) && guardrail < 80 {
            let hour = calendar.component(.hour, from: cursor)
            let block = (hour / 3) * 3
            let day = formatter.string(from: cursor)
            let key = "\(day)_\(String(format: "%02d", block))"
            if seen.last != key { seen.append(key) }
            guard let next = calendar.date(byAdding: .hour, value: 3, to: calendar.date(bySettingHour: block, minute: 0, second: 0, of: cursor) ?? cursor) else { break }
            cursor = next
            guardrail += 1
        }
        return seen
    }
}

enum Measure {
    static let missing = "—"

    static func number(_ value: Double?, digits: Int) -> String {
        guard let value, value.isFinite else { return missing }
        return String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    static func temperature(_ celsius: Double?, unit: TemperatureUnit) -> String {
        guard let celsius, celsius.isFinite else { return missing }
        let converted = unit == .fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return number(converted, digits: 1) + "°"
    }

    static func wind(_ metersPerSecond: Double?, unit: WindUnit) -> String {
        guard let metersPerSecond, metersPerSecond.isFinite else { return missing }
        switch unit {
        case .metersPerSecond:
            return number(metersPerSecond, digits: 1) + " m/s"
        case .kilometersPerHour:
            return number(metersPerSecond * 3.6, digits: 1) + " km/h"
        }
    }

    static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return missing }
        return "\(Int(value.rounded()))%"
    }

    static func millimeters(_ value: Double?) -> String {
        guard let value else { return missing }
        return number(value, digits: 1) + " mm"
    }

    static func hectopascals(_ value: Double?) -> String {
        guard let value else { return missing }
        return number(value, digits: 1) + " hPa"
    }

    static func visibility(_ meters: Double?) -> String {
        guard let meters else { return missing }
        if meters >= 1000 { return number(meters / 1000, digits: 1) + " km" }
        return number(meters, digits: 0) + " m"
    }

    static func centimeters(_ value: Double?) -> String {
        guard let value else { return missing }
        return number(value, digits: 1) + " cm"
    }

    static func metersDepth(_ value: Double?) -> String {
        guard let value else { return missing }
        return number(value, digits: 2) + " m"
    }

    static func distance(_ meters: Double) -> String {
        if meters < 1000 { return String(format: "%.0f m", locale: Locale(identifier: "en_US_POSIX"), meters) }
        return String(format: "%.1f km", locale: Locale(identifier: "en_US_POSIX"), meters / 1000)
    }

    static func signed(_ value: Double?, digits: Int, suffix: String) -> String {
        guard let value, value.isFinite else { return missing }
        let body = number(abs(value), digits: digits)
        if value > 0 { return "+" + body + suffix }
        if value < 0 { return "-" + body + suffix }
        return body + suffix
    }
}

enum Freshness {
    static func phrase(from date: Date, now: Date = .now) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return String(localized: "たった今") }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return String(format: String(localized: "%lld分前"), minutes) }
        let hours = minutes / 60
        if hours < 48 { return String(format: String(localized: "%lld時間前"), hours) }
        let days = hours / 24
        return String(format: String(localized: "%lld日前"), days)
    }
}

enum USAirQuality {
    static func category(_ value: Double?) -> String? {
        guard let value else { return nil }
        switch value {
        case ..<51: return String(localized: "良い")
        case ..<101: return String(localized: "普通")
        case ..<151: return String(localized: "敏感な人は注意")
        case ..<201: return String(localized: "不健康")
        case ..<301: return String(localized: "非常に不健康")
        default: return String(localized: "危険")
        }
    }
}

enum ChartSeries {
    struct Segment: Identifiable {
        var id: Int
        var points: [(date: Date, value: Double)]
    }

    static func segments(times: [Date], values: [Double?]) -> [Segment] {
        var result: [Segment] = []
        var current: [(Date, Double)] = []
        var index = 0
        for (time, value) in zip(times, values) {
            if let value, value.isFinite {
                current.append((time, value))
            } else if !current.isEmpty {
                result.append(Segment(id: index, points: current))
                index += 1
                current = []
            }
        }
        if !current.isEmpty { result.append(Segment(id: index, points: current)) }
        return result
    }
}

enum ChanceMatch {
    static func probability(at time: Date, hours: [HourPoint], tolerance: TimeInterval = 90) -> Double? {
        guard let nearest = hours.min(by: { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }) else { return nil }
        guard abs(nearest.time.timeIntervalSince(time)) <= tolerance else { return nil }
        return nearest.precipitationProbability
    }

    static func dailyMaximum(on day: Date, zone: TimeZone, days: [DayPoint], hours: [HourPoint]) -> Double? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        if let listed = days.first(where: { calendar.isDate($0.time, inSameDayAs: day) })?.precipitationProbability {
            return listed
        }
        let values = hours.compactMap { hour -> Double? in
            guard calendar.isDate(hour.time, inSameDayAs: day) else { return nil }
            return hour.precipitationProbability
        }
        return values.max()
    }
}

enum OfficialLinks {
    static let nowcast = URL(string: "https://www.jma.go.jp/bosai/nowc/")!
    static let shortRain = URL(string: "https://www.jma.go.jp/bosai/kaikotan/")!
    static let linearRain = URL(string: "https://www.jma.go.jp/bosai/kaikotan/#elements:sjfcstmap")!
    static let snow = URL(string: "https://www.jma.go.jp/bosai/snow/")!
    static let distribution = URL(string: "https://www.jma.go.jp/bosai/wdist/")!
    static let estimate = URL(string: "https://www.jma.go.jp/bosai/suikei/")!
    static let risk = URL(string: "https://www.jma.go.jp/bosai/risk/")!
    static let warnings = URL(string: "https://www.jma.go.jp/bosai/warning/")!
    static let warningTimeline = URL(string: "https://www.jma.go.jp/bosai/warning_timeline/")!
    static let portal = URL(string: "https://www.jma.go.jp/bosai/")!
    static let weatherMap = URL(string: "https://www.jma.go.jp/bosai/weather_map/")!
    static let satelliteMap = URL(string: "https://www.jma.go.jp/bosai/map.html")!
    static let typhoon = URL(string: "https://www.jma.go.jp/bosai/typhoon/")!
    static let season = URL(string: "https://www.jma.go.jp/bosai/map.html#contents=season")!
    static let twoWeek = URL(string: "https://www.data.jma.go.jp/cpd/twoweek/")!
    static let dust = URL(string: "https://www.data.jma.go.jp/env/kosa/fcst/")!
    static let forecast = URL(string: "https://www.jma.go.jp/bosai/forecast/")!
    static let openMeteo = URL(string: "https://open-meteo.com/")!
    static let openMeteoTerms = URL(string: "https://open-meteo.com/en/terms")!
    static let jmaTerms = URL(string: "https://www.jma.go.jp/jma/kishou/info/coment.html")!
}
