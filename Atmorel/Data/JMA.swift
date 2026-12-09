import Foundation

struct TyphoonStatus: Equatable, Sendable {
    var numbers: [String]
    var unreadCount: Int
    var isEmptyList: Bool
}

enum TyphoonParser {
    /// `[]` means the typhoon page has no current target. A failed download is not this value.
    static func status(from data: Data) -> TyphoonStatus? {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
        var numbers: [String] = []
        var unread = 0
        for row in rows {
            guard let object = row as? [String: Any] else {
                unread += 1
                continue
            }
            if let number = numberText(object["typhoonNumber"]) {
                numbers.append(number)
            } else {
                unread += 1
            }
        }
        return TyphoonStatus(numbers: numbers, unreadCount: unread, isEmptyList: rows.isEmpty)
    }

    private static func numberText(_ value: Any?) -> String? {
        if let text = value as? String, !text.isEmpty { return text }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return number.stringValue
        }
        return nil
    }

    /// Past positions from `pastTracks.json`. `count` is how many `trackN` objects to read.
    /// `preTyphoon` is the track before it was named a typhoon. Points have no time or intensity.
    static func routes(from data: Data) -> TyphoonRoutes? {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
        var routes: [TyphoonRoute] = []
        var unread = 0
        for row in rows {
            guard let object = row as? [String: Any],
                  let cyclone = JSONValue.text(object["tropicalCyclone"]), !cyclone.isEmpty,
                  let count = JSONValue.integer(object["count"]), count > 0 else {
                unread += 1
                continue
            }
            var lines: [TyphoonLine] = []
            var missingTrack = false
            for index in 1...count {
                guard let track = object["track\(index)"] as? [String: Any] else {
                    missingTrack = true
                    continue
                }
                lines.append(contentsOf: segments(in: track, index: index))
            }
            if missingTrack { unread += 1 }
            guard !lines.isEmpty else {
                if !missingTrack { unread += 1 }
                continue
            }
            routes.append(TyphoonRoute(cyclone: cyclone, number: numberText(object["typhoonNumber"]), lines: lines))
        }
        routes.sort { lhs, rhs in
            switch (lhs.number, rhs.number) {
            case let (left?, right?): left < right
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): lhs.cyclone < rhs.cyclone
            }
        }
        return TyphoonRoutes(routes: routes, unreadCount: unread, isEmptyList: rows.isEmpty)
    }

    private static func segments(in track: [String: Any], index: Int) -> [TyphoonLine] {
        var lines: [TyphoonLine] = []
        for stage in TyphoonStage.allCases {
            let points = (track[stage.rawValue] as? [Any] ?? []).compactMap(point)
            guard points.count >= 2 else { continue }
            lines.append(TyphoonLine(track: index, stage: stage, points: points))
        }
        return lines
    }

    private static func point(_ value: Any) -> TyphoonPoint? {
        guard let pair = value as? [Any], pair.count == 2,
              let latitude = JSONValue.number(pair[0]), let longitude = JSONValue.number(pair[1]),
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        return TyphoonPoint(latitude: latitude, longitude: longitude)
    }
}

struct TyphoonPoint: Equatable, Sendable {
    var latitude: Double
    var longitude: Double
}

enum TyphoonStage: String, CaseIterable, Equatable, Sendable {
    case preTyphoon
    case typhoon
}

struct TyphoonLine: Equatable, Sendable {
    var track: Int
    var stage: TyphoonStage
    var points: [TyphoonPoint]
    var id: String { "\(track)-\(stage.rawValue)" }
}

struct TyphoonRoute: Equatable, Sendable, Identifiable {
    var cyclone: String
    var number: String?
    var lines: [TyphoonLine]
    var id: String { cyclone }
}

struct TyphoonRoutes: Equatable, Sendable {
    var routes: [TyphoonRoute]
    var unreadCount: Int
    var isEmptyList: Bool
}

struct WarningProbabilityLine: Equatable, Sendable, Identifiable {
    var area: String
    var kind: String
    var time: Date
    var value: String
    var id: String
}

struct WarningProbabilityBulletin: Equatable, Sendable {
    var officeName: String
    var issuedAt: Date?
    var notable: [WarningProbabilityLine]
    var noneCount: Int
    var isStale: Bool
    var unreadCount: Int
}

enum WarningProbabilityParser {
    /// Keeps the original words such as なし. An empty string is a blank cell, not なし. A non-array is a failure.
    static func bulletin(_ data: Data, names: [String: String], now: Date) -> WarningProbabilityBulletin? {
        guard let reports = JSONValue.array(data) else { return nil }
        var office = ""
        var issued: Date?
        var notable: [WarningProbabilityLine] = []
        var noneCount = 0
        var unread = 0
        for report in reports {
            guard let item = report as? [String: Any] else {
                unread += 1
                continue
            }
            if office.isEmpty { office = JSONValue.text(item["publishingOffice"]) ?? "" }
            if let moment = JSONValue.text(item["reportDatetime"]).flatMap(JMATime.parseISO) {
                if issued == nil || moment > issued! { issued = moment }
            }
            for series in item["timeSeries"] as? [Any] ?? [] {
                guard let row = series as? [String: Any] else {
                    unread += 1
                    continue
                }
                let rawTimes = row["timeDefines"] as? [Any] ?? []
                let times = rawTimes.map { JSONValue.text($0).flatMap(JMATime.parseISO) }
                for area in row["areas"] as? [Any] ?? [] {
                    guard let place = area as? [String: Any] else {
                        unread += 1
                        continue
                    }
                    let code = JSONValue.text(place["code"]) ?? ""
                    let areaName = names[code] ?? code
                    for property in place["properties"] as? [Any] ?? [] {
                        guard let field = property as? [String: Any],
                              let kind = JSONValue.text(field["type"]),
                              kind.contains("警報級") else { continue }
                        guard let values = field["probabilities"] as? [Any], values.count == times.count else {
                            unread += 1
                            continue
                        }
                        for (index, value) in values.enumerated() {
                            if value is NSNull { continue }
                            guard let text = value as? String else {
                                unread += 1
                                continue
                            }
                            if text.isEmpty { continue }
                            if text == "なし" {
                                noneCount += 1
                                continue
                            }
                            guard let time = times[index] else {
                                unread += 1
                                continue
                            }
                            notable.append(WarningProbabilityLine(
                                area: areaName,
                                kind: kind,
                                time: time,
                                value: text,
                                id: "\(code)|\(kind)|\(time.timeIntervalSince1970)|\(text)"
                            ))
                        }
                    }
                }
            }
        }
        let stale = issued.map { now.timeIntervalSince($0) > 24 * 60 * 60 } ?? true
        return WarningProbabilityBulletin(
            officeName: office,
            issuedAt: issued,
            notable: notable,
            noneCount: noneCount,
            isStale: stale,
            unreadCount: unread
        )
    }
}

enum SurfaceChartKind: String, Equatable, Hashable, Sendable, CaseIterable {
    case analysis = "実況"
    case forecast24 = "24時間"
    case forecast48 = "48時間"

    var slot: String {
        switch self {
        case .analysis: "now"
        case .forecast24: "ft24"
        case .forecast48: "ft48"
        }
    }

    /// Hours the weather-map page adds to the UTC stamp before `_MET`.
    var hoursAhead: Int {
        switch self {
        case .analysis: 0
        case .forecast24: 24
        case .forecast48: 48
        }
    }
}

struct SurfaceChartPick: Equatable, Sendable {
    var filename: String
    var reference: Date?
    var kind: SurfaceChartKind
}

struct SurfaceChart: Equatable, Sendable {
    var image: Data
    var reference: Date?
    var filename: String
    var kind: SurfaceChartKind

    /// Analysis uses the UTC stamp. A forecast adds 24 or 48 hours, matching the weather-map page.
    var valid: Date? {
        reference?.addingTimeInterval(TimeInterval(kind.hoursAhead * 3600))
    }
}

struct SurfaceCharts: Equatable, Sendable {
    var charts: [SurfaceChart]
    var missing: Int
}

enum WeatherChartParser {
    /// The last color chart in `near.now`. The reference time is the UTC stamp immediately before `_MET`.
    static func latestJapanColor(from data: Data) -> (filename: String, reference: Date?)? {
        guard let pick = japanColor(from: data).first(where: { $0.kind == .analysis }) else { return nil }
        return (pick.filename, pick.reference)
    }

    /// Last safe color file in `near.now`, `near.ft24`, and `near.ft48`. An unsafe last name drops that slot.
    static func japanColor(from data: Data) -> [SurfaceChartPick] {
        guard let root = JSONValue.object(data),
              let near = root["near"] as? [String: Any] else { return [] }
        return SurfaceChartKind.allCases.compactMap { kind in
            guard let names = near[kind.slot] as? [String],
                  let filename = names.last,
                  isSafePNG(filename) else { return nil }
            return SurfaceChartPick(filename: filename, reference: reference(in: filename), kind: kind)
        }
    }

    private static func isSafePNG(_ filename: String) -> Bool {
        filename.hasSuffix(".png") && !filename.contains("/") && !filename.contains("..")
    }

    static func reference(in filename: String) -> Date? {
        guard let range = filename.range(of: "_MET") else { return nil }
        let digits = filename[..<range.lowerBound].suffix(14)
        guard digits.count == 14, digits.allSatisfy(\.isNumber) else { return nil }
        return JMATime.parseUTCKey(String(digits))
    }
}

struct SeasonLine: Equatable, Sendable, Identifiable {
    var kind: String
    var text: String
    var id: String
}

struct SeasonBulletin: Equatable, Sendable, Identifiable {
    var id: String
    var term: String
    var office: String
    var issuedAt: Date?
    var headline: String
    var situation: String
    var lines: [SeasonLine]
    var nextNote: String
}

struct SeasonReport: Equatable, Sendable {
    var bulletins: [SeasonBulletin]
    var unreadable: Int
}

enum SeasonParser {
    /// National text only. The three-number class probabilities are omitted because their order is not named in this file.
    static func bulletin(_ data: Data) -> SeasonBulletin? {
        guard let root = JSONValue.object(data) else { return nil }
        let duration = JSONValue.text(root["targetDuration"]) ?? ""
        guard ["P1M", "P3M", "P6M"].contains(duration) else { return nil }
        let headline = JSONValue.text(root["headlineText"]) ?? ""
        let situation = nationalSituation(root)
        let lines = nationalLines(root)
        if headline.isEmpty && situation.isEmpty && lines.isEmpty { return nil }
        return SeasonBulletin(
            id: duration,
            term: termName(root, duration: duration),
            office: JSONValue.text(root["publishingOffice"]) ?? "",
            issuedAt: JSONValue.text(root["reportDatetime"]).flatMap(JMATime.parseISO),
            headline: headline,
            situation: situation,
            lines: lines,
            nextNote: nextNote(root, duration: duration)
        )
    }

    private static func termName(_ root: [String: Any], duration: String) -> String {
        for info in root["metInfos"] as? [Any] ?? [] {
            guard let row = info as? [String: Any],
                  JSONValue.text(row["duration"]) == duration,
                  let name = JSONValue.text(row["termName"]), !name.isEmpty else { continue }
            return name
        }
        return ""
    }

    private static func nationalSituation(_ root: [String: Any]) -> String {
        for info in root["metInfos"] as? [Any] ?? [] {
            guard let row = info as? [String: Any] else { continue }
            for item in row["items"] as? [Any] ?? [] {
                guard let area = item as? [String: Any], isNational(area) else { continue }
                let feature = area["feature"] as? [String: Any] ?? [:]
                if let text = JSONValue.text(feature["situation"]), !text.isEmpty { return text }
            }
        }
        return ""
    }

    private static func nationalLines(_ root: [String: Any]) -> [SeasonLine] {
        var lines: [SeasonLine] = []
        for info in root["timeInfos"] as? [Any] ?? [] {
            guard let area = info as? [String: Any], isNational(area) else { continue }
            let feature = area["feature"] as? [String: Any] ?? [:]
            for element in feature["elements"] as? [Any] ?? [] {
                guard let row = element as? [String: Any] else { continue }
                let kind = JSONValue.text(row["kind"]) ?? ""
                for entry in row["texts"] as? [Any] ?? [] {
                    guard let textRow = entry as? [String: Any],
                          let text = JSONValue.text(textRow["text"]), !text.isEmpty else { continue }
                    lines.append(SeasonLine(kind: kind, text: text, id: "\(lines.count)"))
                }
            }
        }
        return lines
    }

    private static func nextNote(_ root: [String: Any], duration: String) -> String {
        let needle: String
        switch duration {
        case "P1M": needle = "１か月"
        case "P3M": needle = "３か月"
        default: return ""
        }
        for item in root["additionalInfos"] as? [Any] ?? [] {
            guard let row = item as? [String: Any],
                  let target = JSONValue.text(row["target"]), target.contains(needle),
                  let text = JSONValue.text(row["text"]), !text.isEmpty else { continue }
            return text
        }
        return ""
    }

    private static func isNational(_ area: [String: Any]) -> Bool {
        JSONValue.text(area["areaCode"]) == "010000" || JSONValue.text(area["areaName"]) == "全国"
    }
}

enum DustKind: String, Equatable, Sendable {
    case analysis = "解析"
    case forecast = "予測"
}

struct DustSelection: Equatable, Sendable {
    var stamp: String
    var valid: Date
    var kind: DustKind
}

struct DustChart: Equatable, Sendable {
    var image: Data
    var valid: Date
    var kind: DustKind
}

enum DustChartParser {
    /// Stamps in the list script are the digits the dust page prints as Japan local time.
    static func selection(from script: String, now: Date) -> DustSelection? {
        let analyses = dated(stamps(named: "imgAnly", in: script))
        if let latest = analyses.filter({ $0.date <= now }).max(by: { $0.date < $1.date }) {
            return DustSelection(stamp: latest.stamp, valid: latest.date, kind: .analysis)
        }
        let forecasts = dated(stamps(named: "imgFcst", in: script))
        if let soon = forecasts.filter({ $0.date >= now }).min(by: { $0.date < $1.date }) {
            return DustSelection(stamp: soon.stamp, valid: soon.date, kind: .forecast)
        }
        if let latest = forecasts.max(by: { $0.date < $1.date }) {
            return DustSelection(stamp: latest.stamp, valid: latest.date, kind: .forecast)
        }
        return nil
    }

    static func imageURL(stamp: String) -> URL? {
        guard stamp.count == 12, stamp.allSatisfy(\.isNumber) else { return nil }
        return URL(string: "https://www.data.jma.go.jp/env/kosa/fcst/img/surf/jp/\(stamp)_kosafcst-s_jp_jp.png")
    }

    private static func stamps(named name: String, in script: String) -> [String] {
        guard let start = script.range(of: name) else { return [] }
        let rest = script[start.upperBound...]
        let end = rest.range(of: "var ")?.lowerBound ?? rest.endIndex
        let body = String(rest[..<end])
        guard let regex = try? NSRegularExpression(pattern: "\"(\\d{12})\"") else { return [] }
        let range = NSRange(body.startIndex..., in: body)
        return regex.matches(in: body, range: range).compactMap { match in
            guard let slice = Range(match.range(at: 1), in: body) else { return nil }
            return String(body[slice])
        }
    }

    private static func dated(_ stamps: [String]) -> [(stamp: String, date: Date)] {
        stamps.compactMap { stamp in
            guard let date = JMATime.parseKey(stamp + "00") else { return nil }
            return (stamp, date)
        }
    }
}

enum JMAParser {
    static func stations(_ data: Data) -> [Station] {
        guard let root = JSONValue.object(data) else { return [] }
        return root.compactMap { key, value -> Station? in
            guard let row = value as? [String: Any] else { return nil }
            guard let name = JSONValue.text(row["kjName"]), !name.isEmpty else { return nil }
            guard let lat = row["lat"] as? [Any], lat.count >= 2,
                  let degrees = JSONValue.number(lat[0]), let minutes = JSONValue.number(lat[1]),
                  let latitude = Geo.decimalDegrees(degrees: degrees, minutes: minutes) else { return nil }
            guard let lon = row["lon"] as? [Any], lon.count >= 2,
                  let lonDegrees = JSONValue.number(lon[0]), let lonMinutes = JSONValue.number(lon[1]),
                  let longitude = Geo.decimalDegrees(degrees: lonDegrees, minutes: lonMinutes) else { return nil }
            let elements = JSONValue.text(row["elems"]) ?? ""
            return Station(
                id: key,
                name: name,
                kana: JSONValue.text(row["knName"]) ?? "",
                englishName: JSONValue.text(row["enName"]),
                latitude: latitude,
                longitude: longitude,
                elevationMeters: JSONValue.number(row["alt"]),
                kind: Geo.stationKind(elements: elements),
                elements: elements
            )
        }
    }

    static func observations(_ data: Data, time: Date) -> [String: ObservationReading] {
        guard let root = JSONValue.object(data) else { return [:] }
        var result: [String: ObservationReading] = [:]
        for (key, value) in root {
            guard key.count < 12, let row = value as? [String: Any] else { continue }
            result[key] = reading(row, time: time)
        }
        return result
    }

    static func pointSeries(_ data: Data) -> [ObservationReading] {
        guard let root = JSONValue.object(data) else { return [] }
        return root.compactMap { key, value -> ObservationReading? in
            guard key.count == 14, let time = JMATime.parseKey(key), let row = value as? [String: Any] else { return nil }
            return reading(row, time: time)
        }
        .sorted { $0.time < $1.time }
    }

    static func overview(_ data: Data, officeCode: String, fetchedAt: Date) -> OverviewArticle? {
        guard let root = JSONValue.object(data) else { return nil }
        guard let text = JSONValue.text(root["text"]) else { return nil }
        let headline = JSONValue.text(root["headlineText"]).flatMap { $0.isEmpty ? nil : $0 }
        let issued = JSONValue.text(root["reportDatetime"]).flatMap(JMATime.parseISO)
        return OverviewArticle(
            officeCode: officeCode,
            publishingOffice: JSONValue.text(root["publishingOffice"]) ?? "",
            targetArea: JSONValue.text(root["targetArea"]) ?? "",
            headline: headline,
            text: text,
            issuedAt: issued,
            fetchedAt: fetchedAt
        )
    }

    static func officeForecast(_ data: Data) -> OfficeForecast? {
        guard let root = JSONValue.array(data), !root.isEmpty else { return nil }
        let first = root[0] as? [String: Any]
        let second = root.count > 1 ? root[1] as? [String: Any] : nil
        let office = JSONValue.text(first?["publishingOffice"]) ?? ""
        let issued = JSONValue.text(first?["reportDatetime"]).flatMap(JMATime.parseISO)
        return OfficeForecast(
            publishingOffice: office,
            issuedAt: issued,
            shortRange: slots(first, weatherKey: "weathers", popKey: "pops", tempMin: nil, tempMax: nil),
            week: weekSlots(second)
        )
    }

    static func areaNames(_ data: Data) -> [String: String] {
        guard let root = JSONValue.object(data) else { return [:] }
        var names: [String: String] = [:]
        func walk(_ key: String?, _ value: Any) {
            if let row = value as? [String: Any] {
                if let key, let name = JSONValue.text(row["name"]), !name.isEmpty {
                    names[key] = name
                }
                for (childKey, child) in row where childKey != "name" && childKey != "enName" && childKey != "kana" && childKey != "officeName" {
                    walk(childKey, child)
                }
            } else if let row = value as? [Any] {
                for child in row { walk(key, child) }
            }
        }
        for (key, value) in root { walk(key, value) }
        return names
    }

    static func warnings(_ data: Data, names: [String: String]) -> WarningBulletin? {
        guard let root = JSONValue.object(data) else { return nil }
        guard let groups = root["areaTypes"] as? [Any] else {
            return WarningBulletin(officeName: JSONValue.text(root["publishingOffice"]) ?? "", issuedAt: nil, headline: "", lines: [], officialNoneCount: 0, parsed: false)
        }
        var lines: [WarningLine] = []
        var noneCount = 0
        for group in groups {
            guard let group = group as? [String: Any], let areas = group["areas"] as? [Any] else { continue }
            for area in areas {
                guard let area = area as? [String: Any], let code = JSONValue.text(area["code"]) else { continue }
                let warnings = area["warnings"] as? [Any] ?? []
                for warning in warnings {
                    guard let warning = warning as? [String: Any], let status = JSONValue.text(warning["status"]) else { continue }
                    if status.contains("なし") {
                        noneCount += 1
                        continue
                    }
                    let warningCode = JSONValue.text(warning["code"])
                    lines.append(WarningLine(
                        areaCode: code,
                        areaName: names[code] ?? code,
                        code: warningCode,
                        name: warningCode.flatMap { warningNames[$0] },
                        status: status
                    ))
                }
            }
        }
        return WarningBulletin(
            officeName: JSONValue.text(root["publishingOffice"]) ?? "",
            issuedAt: JSONValue.text(root["reportDatetime"]).flatMap(JMATime.parseISO),
            headline: JSONValue.text(root["headlineText"]) ?? "",
            lines: lines,
            officialNoneCount: noneCount,
            parsed: true
        )
    }

    static let warningNames = [
        "02": "暴風雪警報", "03": "大雨警報", "04": "洪水警報", "05": "暴風警報",
        "06": "大雪警報", "07": "波浪警報", "08": "高潮警報", "10": "大雨注意報",
        "12": "大雪注意報", "13": "風雪注意報", "14": "雷注意報", "15": "強風注意報",
        "16": "波浪注意報", "17": "融雪注意報", "18": "洪水注意報", "19": "高潮注意報",
        "20": "濃霧注意報", "21": "乾燥注意報", "22": "なだれ注意報", "23": "低温注意報",
        "24": "霜注意報", "25": "着氷注意報", "26": "着雪注意報", "27": "その他の注意報",
        "32": "暴風雪特別警報", "33": "大雨特別警報", "35": "暴風特別警報",
        "36": "大雪特別警報", "37": "波浪特別警報", "38": "高潮特別警報"
    ]

    private static func reading(_ row: [String: Any], time: Date) -> ObservationReading {
        ObservationReading(
            time: time,
            temperature: pair(row["temp"]),
            humidity: pair(row["humidity"]),
            windSpeed: pair(row["wind"]),
            windDirection: pairInt(row["windDirection"]),
            precipitation10m: pair(row["precipitation10m"]),
            precipitation1h: pair(row["precipitation1h"]),
            precipitation3h: pair(row["precipitation3h"]),
            precipitation24h: pair(row["precipitation24h"]),
            stationPressure: pair(row["pressure"]),
            seaLevelPressure: pair(row["normalPressure"]),
            visibility: pair(row["visibility"]),
            snow: row["snow"] == nil ? .missing : pair(row["snow"]),
            sunshine1h: pair(row["sun1h"]),
            dailyGust: pair(row["gust"])
        )
    }

    static func pair(_ value: Any?) -> Qualified<Double> {
        guard let value else { return .missing }
        guard let array = value as? [Any] else {
            if let number = JSONValue.number(value) {
                return Qualified(value: number, quality: .unverified, flag: nil)
            }
            return .missing
        }
        let reading = array.isEmpty ? nil : JSONValue.number(array[0])
        let flag = array.count >= 2 ? JSONValue.integer(array[1]) : nil
        if reading == nil { return Qualified(value: nil, quality: .missing, flag: flag) }
        if flag == 0 { return Qualified(value: reading, quality: .normal, flag: flag) }
        return Qualified(value: reading, quality: .unverified, flag: flag)
    }

    static func pairInt(_ value: Any?) -> Qualified<Int> {
        let numeric = pair(value)
        return Qualified(value: numeric.value.map { Int($0.rounded()) }, quality: numeric.quality, flag: numeric.flag)
    }

    private static func slots(_ report: [String: Any]?, weatherKey: String?, popKey: String?, tempMin: String?, tempMax: String?) -> [ForecastSlot] {
        guard let series = report?["timeSeries"] as? [Any] else { return [] }
        var weather: [String: (Date, String?)] = [:]
        var pops: [Date: String] = [:]
        var winds: [Date: String] = [:]
        var mins: [Date: String] = [:]
        var maxs: [Date: String] = [:]
        for item in series {
            guard let item = item as? [String: Any] else { continue }
            let times = (JSONValue.textArray(item["timeDefines"]) ?? []).compactMap(JMATime.parseISO)
            guard let area = (item["areas"] as? [Any])?.first as? [String: Any] else { continue }
            func texts(_ key: String) -> [String?] {
                (area[key] as? [Any] ?? []).map { JSONValue.text($0) }
            }
            if let weatherKey, area[weatherKey] != nil {
                for (index, time) in times.enumerated() {
                    let values = texts(weatherKey)
                    weather[stamp(time)] = (time, index < values.count ? blank(values[index]) : nil)
                    let windValues = texts("winds")
                    if index < windValues.count, let wind = blank(windValues[index]) { winds[time] = wind }
                }
            }
            if let popKey, area[popKey] != nil {
                let values = texts(popKey)
                for (index, time) in times.enumerated() where index < values.count {
                    if let pop = blank(values[index]) { pops[time] = pop }
                }
            }
            if let tempMin, let tempMax {
                let minValues = texts(tempMin)
                let maxValues = texts(tempMax)
                for (index, time) in times.enumerated() {
                    if index < minValues.count, let value = blank(minValues[index]) { mins[time] = value }
                    if index < maxValues.count, let value = blank(maxValues[index]) { maxs[time] = value }
                }
            }
        }
        let dates = Set(weather.values.map(\.0) + Array(pops.keys) + Array(mins.keys) + Array(winds.keys)).sorted()
        return dates.map { time in
            ForecastSlot(
                time: time,
                weather: weather[stamp(time)]?.1,
                wind: winds[time],
                pop: pops[time],
                reliability: nil,
                minimum: mins[time],
                maximum: maxs[time]
            )
        }
    }

    private static func weekSlots(_ report: [String: Any]?) -> [ForecastSlot] {
        guard let series = report?["timeSeries"] as? [Any] else { return [] }
        var pops: [Date: String] = [:]
        var reliability: [Date: String] = [:]
        var mins: [Date: String] = [:]
        var maxs: [Date: String] = [:]
        var times: [Date] = []
        for item in series {
            guard let item = item as? [String: Any], let area = (item["areas"] as? [Any])?.first as? [String: Any] else { continue }
            let defined = (JSONValue.textArray(item["timeDefines"]) ?? []).compactMap(JMATime.parseISO)
            if times.isEmpty { times = defined }
            func column(_ key: String) -> [String?] {
                (area[key] as? [Any] ?? []).map { blank(JSONValue.text($0)) }
            }
            if area["pops"] != nil {
                for (index, time) in defined.enumerated() {
                    let values = column("pops")
                    let marks = column("reliabilities")
                    if index < values.count, let pop = values[index] { pops[time] = pop }
                    if index < marks.count, let mark = marks[index] { reliability[time] = mark }
                }
            }
            if area["tempsMin"] != nil {
                let minValues = column("tempsMin")
                let maxValues = column("tempsMax")
                for (index, time) in defined.enumerated() {
                    if index < minValues.count, let value = minValues[index] { mins[time] = value }
                    if index < maxValues.count, let value = maxValues[index] { maxs[time] = value }
                }
            }
        }
        let all = Array(Set(times + pops.keys + mins.keys)).sorted()
        return all.map { time in
            ForecastSlot(time: time, weather: nil, wind: nil, pop: pops[time], reliability: reliability[time], minimum: mins[time], maximum: maxs[time])
        }
    }

    private static func blank(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    private static func stamp(_ date: Date) -> String { String(date.timeIntervalSince1970) }
}
