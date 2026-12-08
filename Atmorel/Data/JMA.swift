import Foundation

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
