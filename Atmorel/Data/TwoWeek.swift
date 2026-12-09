import Foundation

enum TwoWeekLevel: Equatable, Sendable {
    case veryLow
    case low
    case normal
    case high
    case veryHigh

    var word: String {
        switch self {
        case .veryLow: "かなり低い"
        case .low: "低い"
        case .normal: "平年並"
        case .high: "高い"
        case .veryHigh: "かなり高い"
        }
    }

    var lightInk: Bool {
        self == .veryLow || self == .veryHigh
    }

    /// Legend class for `rank + 3`. The page's `rankStr` is a different, shorter list and is not used.
    static func from(rank: Int) -> TwoWeekLevel? {
        switch rank {
        case -3, -2: .veryLow
        case -1: .low
        case 0: .normal
        case 1: .high
        case 2, 3: .veryHigh
        default: nil
        }
    }
}

struct TwoWeekDay: Equatable, Sendable, Identifiable {
    var date: Date
    var level: TwoWeekLevel
    var window: String?
    var id: String
}

struct TwoWeekRegion: Equatable, Sendable, Identifiable {
    var number: Int
    var name: String
    var issuedAt: Date?
    var past: [TwoWeekDay]
    var firstWeek: [TwoWeekDay]
    var secondWeek: [TwoWeekDay]
    var id: Int { number }

    var hasClass: Bool {
        !past.isEmpty || !firstWeek.isEmpty || !secondWeek.isEmpty
    }
}

struct TwoWeekNote: Equatable, Sendable, Identifiable {
    var text: String
    var office: String
    var issuedText: String
    var id: String { issuedText + "\n" + text }
}

struct TwoWeekOutlook: Equatable, Sendable {
    var notes: [TwoWeekNote]
    var regions: [TwoWeekRegion]
    var unreadableRegions: Int
    var overviewMissing: Bool
    var mapped: Bool
}

enum TwoWeekTemperature {
    static let overviewURL = URL(string: "https://www.data.jma.go.jp/cpd/twoweek/data/Latest/overview.json")!

    static func regionURL(number: String) -> URL? {
        guard !number.isEmpty, number.allSatisfy(\.isNumber),
              let value = Int(number), regionName(value) != nil, String(value) == number else { return nil }
        return URL(string: "https://www.data.jma.go.jp/cpd/twoweek/data/Latest/data_\(number).json")
    }

    static func regionNumbers(officeCode: String) -> [Int]? {
        switch officeCode {
        case "011000": [12, 13]
        case "012000", "016000": [12]
        case "013000": [13]
        case "014030", "014100", "015000": [14]
        case "017000": [12, 14]
        case "020000", "070000": [16, 17]
        case "050000", "060000": [16]
        case "030000", "040000": [17]
        case "080000", "090000", "100000", "110000", "120000", "130000", "140000", "190000", "200000": [20]
        case "150000", "160000", "170000", "180000": [21]
        case "210000", "220000", "230000", "240000": [22]
        case "250000", "260000", "280000": [24, 25]
        case "270000", "290000", "300000": [25]
        case "310000", "320000", "330000", "340000": [26]
        case "360000", "370000", "380000", "390000": [29]
        case "350000", "400000", "410000", "420000", "430000", "440000": [30]
        case "450000", "460100": [32]
        case "460040": [33]
        case "471000", "472000", "473000", "474000": [34]
        default: nil
        }
    }

    static func regionName(_ number: Int) -> String? {
        switch number {
        case 12: "北海道日本海側"
        case 13: "北海道オホーツク海側"
        case 14: "北海道太平洋側"
        case 16: "東北日本海側"
        case 17: "東北太平洋側"
        case 20: "関東甲信地方"
        case 21: "北陸地方"
        case 22: "東海地方"
        case 24: "近畿日本海側"
        case 25: "近畿太平洋側"
        case 26: "中国地方"
        case 29: "四国地方"
        case 30: "九州北部地方（山口県を含む）"
        case 32: "九州南部"
        case 33: "奄美地方"
        case 34: "沖縄地方"
        default: nil
        }
    }

    /// National prose. The `reportDateTime` string is kept as published.
    static func overview(_ data: Data) -> [TwoWeekNote]? {
        guard let rows = JSONValue.array(data) else { return nil }
        var notes: [TwoWeekNote] = []
        for row in rows {
            guard let item = row as? [String: Any],
                  let text = JSONValue.text(item["text"]), !text.isEmpty else { continue }
            notes.append(TwoWeekNote(
                text: text,
                office: JSONValue.text(item["publishingOffice"]) ?? "",
                issuedText: JSONValue.text(item["reportDateTime"]) ?? ""
            ))
        }
        return notes
    }

    /// Average temperature (`elem` 1) class only. Anomaly numbers and normals are ignored.
    static func region(_ data: Data, number: Int, name: String) -> TwoWeekRegion? {
        guard let root = JSONValue.object(data), fileNumber(root["No"]) == number else { return nil }
        return TwoWeekRegion(
            number: number,
            name: name,
            issuedAt: issued(root["reportDate"]),
            past: days(root["obs"], window: false, section: "obs"),
            firstWeek: days(root["wk1"], window: false, section: "wk1"),
            secondWeek: days(root["wk2"], window: true, section: "wk2")
        )
    }

    /// Official week-2 label: the center day, with the two days before and after.
    static func windowLabel(around center: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = JMATime.zone
        guard let start = calendar.date(byAdding: .day, value: -2, to: center),
              let end = calendar.date(byAdding: .day, value: 2, to: center) else { return "" }
        let startMonth = calendar.component(.month, from: start)
        let endMonth = calendar.component(.month, from: end)
        let startDay = calendar.component(.day, from: start)
        let endDay = calendar.component(.day, from: end)
        if startMonth == endMonth {
            return "（\(startDay)～\(endDay)日）"
        }
        return "（\(startMonth)月\(startDay)日～\(endMonth)月\(endDay)日）"
    }

    private static func fileNumber(_ value: Any?) -> Int? {
        if let text = JSONValue.text(value) { return Int(text) }
        return JSONValue.integer(value)
    }

    private static func issued(_ value: Any?) -> Date? {
        guard let row = value as? [String: Any],
              let year = JSONValue.integer(row["yy"]),
              let month = JSONValue.integer(row["mm"]),
              let day = JSONValue.integer(row["dd"]),
              let hour = JSONValue.integer(row["hh"]) else { return nil }
        return civilDate(year: year, month: month, day: day, hour: hour)
    }

    private static func days(_ value: Any?, window: Bool, section: String) -> [TwoWeekDay] {
        guard let rows = value as? [Any] else { return [] }
        var result: [TwoWeekDay] = []
        for row in rows {
            guard let item = row as? [String: Any],
                  JSONValue.integer(item["elem"]) == 1,
                  let rank = JSONValue.integer(item["rank"]),
                  let level = TwoWeekLevel.from(rank: rank),
                  let year = JSONValue.integer(item["yy"]),
                  let month = JSONValue.integer(item["mm"]),
                  let day = JSONValue.integer(item["dd"]),
                  let date = civilDate(year: year, month: month, day: day, hour: 12) else { continue }
            result.append(TwoWeekDay(
                date: date,
                level: level,
                window: window ? windowLabel(around: date) : nil,
                id: "\(section)-\(year)-\(month)-\(day)-\(result.count)"
            ))
        }
        return result
    }

    private static func civilDate(year: Int, month: Int, day: Int, hour: Int) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = JMATime.zone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))
    }
}
