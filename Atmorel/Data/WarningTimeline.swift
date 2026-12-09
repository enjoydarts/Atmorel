import Foundation

enum WarningTimeline {
    struct Box: Equatable, Sendable {
        var code: String
        var name: String
        var south: Double
        var west: Double
        var north: Double
        var east: Double

        func contains(latitude: Double, longitude: Double) -> Bool {
            latitude >= south && latitude <= north && longitude >= west && longitude <= east
        }
    }

    enum Pick: Equatable, Sendable {
        case one(code: String, name: String)
        case none
        case ambiguous
        case incomplete
    }

    static func boxes(_ data: Data) -> [Box] {
        guard let root = JSONValue.object(data) else { return [] }
        var boxes: [Box] = []
        for (code, value) in root {
            guard isClass20(code), let row = value as? [String: Any] else { continue }
            guard let name = JSONValue.text(row["name"]), !name.isEmpty else { continue }
            guard let north = pair(row["ne"]), let south = pair(row["sw"]) else { continue }
            guard north.latitude >= south.latitude, north.longitude >= south.longitude else { continue }
            boxes.append(Box(
                code: code, name: name,
                south: south.latitude, west: south.longitude,
                north: north.latitude, east: north.longitude
            ))
        }
        return boxes
    }

    static func pick(latitude: Double, longitude: Double, boxes: [Box], polygons: [String: Data]) -> Pick {
        var found: (code: String, name: String)?
        for box in boxes where box.contains(latitude: latitude, longitude: longitude) {
            guard let data = polygons[box.code] else { return .incomplete }
            guard contains(data, code: box.code, latitude: latitude, longitude: longitude) else { continue }
            if found != nil { return .ambiguous }
            found = (box.code, name(in: data) ?? box.name)
        }
        if let found { return .one(code: found.code, name: found.name) }
        return .none
    }

    static func officeCode(class20 code: String, areaCatalog: Data) -> String? {
        guard isClass20(code), let root = JSONValue.object(areaCatalog) else { return nil }
        let class20s = root["class20s"] as? [String: Any]
        let class15s = root["class15s"] as? [String: Any]
        let class10s = root["class10s"] as? [String: Any]
        let offices = root["offices"] as? [String: Any]
        guard let row = class20s?[code] as? [String: Any], let parent = JSONValue.text(row["parent"]) else { return nil }
        let class10: String
        if let finer = class15s?[parent] as? [String: Any], let next = JSONValue.text(finer["parent"]) {
            class10 = next
        } else if class10s?[parent] != nil {
            class10 = parent
        } else {
            return nil
        }
        guard let broad = class10s?[class10] as? [String: Any],
              let office = JSONValue.text(broad["parent"]),
              isOffice(office),
              offices?[office] != nil else { return nil }
        return office
    }

    static func timelineURL(office: String) -> URL? {
        guard isOffice(office) else { return nil }
        return URL(string: "https://www.jma.go.jp/bosai/warning_timeline/data/\(office).json")
    }

    static func geojsonURL(code: String) -> URL? {
        guard isClass20(code) else { return nil }
        return URL(string: "https://www.jma.go.jp/bosai/common/const/geojson/class20s/\(code).json")
    }

    static func pageURL(areaCode: String) -> URL {
        guard isClass20(areaCode) else { return OfficialLinks.warningTimeline }
        var parts = URLComponents(url: OfficialLinks.warningTimeline, resolvingAgainstBaseURL: false)
        parts?.fragment = "area_type=class20s&area_code=\(areaCode)"
        return parts?.url ?? OfficialLinks.warningTimeline
    }

    static func outlook(_ data: Data, areaCode: String) -> WarningOutlook? {
        guard isClass20(areaCode), let root = JSONValue.object(data) else { return nil }
        guard let seriesList = root["timeSeries"] as? [Any] else { return nil }
        let issued = JSONValue.text(root["reportDatetime"]).flatMap(JMATime.parseISO)
        let office = JSONValue.text(root["publishingOffice"]) ?? ""
        var slots: [RawSlot] = []
        var sawArea = false
        var sawComparable = false
        for series in seriesList {
            guard let series = series as? [String: Any] else { continue }
            let times = timeSlots(series["timeDefines"])
            guard let items = series["class20Items"] as? [Any] else { continue }
            for item in items {
                guard let item = item as? [String: Any], JSONValue.text(item["areaCode"]) == areaCode else { continue }
                sawArea = true
                guard let kinds = item["kinds"] as? [Any] else { continue }
                for kind in kinds {
                    guard let kind = kind as? [String: Any], let parts = kind["significancyParts"] as? [Any] else { continue }
                    for part in parts {
                        guard let part = part as? [String: Any], let type = JSONValue.text(part["type"]), !type.isEmpty else { continue }
                        guard let locals = part["locals"] as? [Any] else { continue }
                        for local in locals {
                            guard let local = local as? [String: Any], let codes = stringList(local["codes"]) else { continue }
                            let localName = JSONValue.text(local["areaName"]) ?? ""
                            for index in codes.indices {
                                guard index < times.count, let when = times[index] else { continue }
                                switch classified(codes[index]) {
                                case .missing, .unknown:
                                    continue
                                case .quiet:
                                    sawComparable = true
                                case .elevated(let level):
                                    sawComparable = true
                                    slots.append(RawSlot(
                                        type: type, localName: localName, level: level,
                                        start: when.start, end: when.end, order: slots.count
                                    ))
                                }
                            }
                        }
                    }
                }
            }
        }
        return WarningOutlook(
            areaCode: areaCode,
            areaName: "",
            issuedAt: issued,
            publishingOffice: office,
            bands: merge(slots),
            sawComparableCode: sawComparable,
            areaListed: sawArea,
            identified: true
        )
    }

    static func span(from start: Date, to end: Date, zone: TimeZone = JMATime.zone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let startParts = calendar.dateComponents([.day, .hour, .minute], from: start)
        let endParts = calendar.dateComponents([.day, .hour, .minute], from: end)
        guard let day = startParts.day, let startHour = startParts.hour, let startMinute = startParts.minute,
              let endHour = endParts.hour, let endMinute = endParts.minute else { return "" }
        let startDay = calendar.startOfDay(for: start)
        let nextMidnight = calendar.isDate(end, inSameDayAs: calendar.date(byAdding: .day, value: 1, to: startDay) ?? end)
            && endHour == 0 && endMinute == 0
        if startMinute == 0 && endMinute == 0 && (calendar.isDate(start, inSameDayAs: end) || nextMidnight) {
            return "\(day)日 \(startHour)–\(nextMidnight ? 24 : endHour)時"
        }
        let fullStart = calendar.dateComponents([.month, .day, .hour], from: start)
        let fullEnd = calendar.dateComponents([.month, .day, .hour], from: end)
        guard let startMonth = fullStart.month, let startDayNumber = fullStart.day, let startClock = fullStart.hour,
              let endMonth = fullEnd.month, let endDayNumber = fullEnd.day, let endClock = fullEnd.hour else { return "" }
        return "\(startMonth)月\(startDayNumber)日 \(startClock)時–\(endMonth)月\(endDayNumber)日 \(endClock)時"
    }

    private struct When {
        var start: Date
        var end: Date
    }

    private struct RawSlot {
        var type: String
        var localName: String
        var level: WarningOutlookLevel
        var start: Date
        var end: Date
        var order: Int
    }

    private enum CodeClass {
        case missing
        case quiet
        case elevated(WarningOutlookLevel)
        case unknown
    }

    private static func timeSlots(_ value: Any?) -> [When?] {
        guard let rows = value as? [Any] else { return [] }
        return rows.map { row in
            guard let row = row as? [String: Any],
                  let start = JSONValue.text(row["dateTime"]).flatMap(JMATime.parseISO),
                  let seconds = duration(JSONValue.text(row["duration"])) else { return nil }
            return When(start: start, end: start.addingTimeInterval(seconds))
        }
    }

    private static func duration(_ raw: String?) -> TimeInterval? {
        guard let raw else { return nil }
        if raw.hasPrefix("PT"), raw.hasSuffix("H"), let hours = Int(raw.dropFirst(2).dropLast()), hours > 0 {
            return TimeInterval(hours) * 3600
        }
        if raw.hasPrefix("P"), raw.hasSuffix("D"), !raw.contains("T"), let days = Int(raw.dropFirst().dropLast()), days > 0 {
            return TimeInterval(days) * 86400
        }
        return nil
    }

    private static func classified(_ code: String) -> CodeClass {
        switch code {
        case "51", "50": return .elevated(.imminent)
        case "41": return .elevated(.danger)
        case "31", "30": return .elevated(.warning)
        case "22", "21", "20": return .elevated(.advisory)
        case "00": return .missing
        default:
            guard code.count == 2, code.allSatisfy(\.isNumber) else { return .unknown }
            return .quiet
        }
    }

    private static func merge(_ slots: [RawSlot]) -> [WarningOutlookBand] {
        let sorted = slots.sorted { lhs, rhs in
            let left = rank(lhs.type)
            let right = rank(rhs.type)
            if left != right { return left < right }
            if lhs.type != rhs.type { return lhs.type < rhs.type }
            if lhs.localName != rhs.localName { return lhs.localName < rhs.localName }
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.order < rhs.order
        }
        var bands: [WarningOutlookBand] = []
        for slot in sorted {
            if let last = bands.indices.last,
               bands[last].type == slot.type,
               bands[last].localName == slot.localName,
               bands[last].level == slot.level,
               abs(bands[last].end.timeIntervalSince(slot.start)) < 1 {
                bands[last].end = slot.end
                continue
            }
            bands.append(WarningOutlookBand(
                type: slot.type,
                title: elementName(type: slot.type),
                localName: slot.localName,
                level: slot.level,
                start: slot.start,
                end: slot.end
            ))
        }
        return bands
    }

    private static func rank(_ type: String) -> Int {
        let order = [
            "大雨浸水危険度", "土砂災害危険度", "風危険度", "雪危険度", "波危険度", "高潮危険度",
            "雷危険度", "融雪危険度", "濃霧危険度", "着氷危険度", "着雪危険度", "乾燥危険度",
            "なだれ危険度", "低温危険度", "霜危険度"
        ]
        return order.firstIndex(of: type) ?? order.count
    }

    private static func elementName(type: String) -> String {
        switch type {
        case "大雨浸水危険度": return "大雨"
        case "土砂災害危険度": return "土砂災害"
        case "風危険度": return "風"
        case "雪危険度": return "大雪"
        case "波危険度": return "波浪"
        case "高潮危険度": return "高潮"
        case "雷危険度": return "雷"
        case "融雪危険度": return "融雪"
        case "濃霧危険度": return "濃霧"
        case "着氷危険度": return "着氷"
        case "着雪危険度": return "着雪"
        case "乾燥危険度": return "乾燥"
        case "なだれ危険度": return "なだれ"
        case "低温危険度": return "低温"
        case "霜危険度": return "霜"
        default: return type
        }
    }

    private static func contains(_ data: Data, code: String, latitude: Double, longitude: Double) -> Bool {
        guard let root = JSONValue.object(data) else { return false }
        let features = root["features"] as? [Any] ?? [root]
        for feature in features {
            guard let feature = feature as? [String: Any] else { continue }
            if let properties = feature["properties"] as? [String: Any],
               let listed = JSONValue.text(properties["code"]), listed != code {
                continue
            }
            guard let geometry = feature["geometry"] as? [String: Any],
                  let kind = JSONValue.text(geometry["type"]) else { continue }
            switch kind {
            case "Polygon":
                if polygonContains(geometry["coordinates"], latitude: latitude, longitude: longitude) { return true }
            case "MultiPolygon":
                guard let polygons = geometry["coordinates"] as? [Any] else { continue }
                if polygons.contains(where: { polygonContains($0, latitude: latitude, longitude: longitude) }) { return true }
            default:
                continue
            }
        }
        return false
    }

    private static func name(in data: Data) -> String? {
        guard let root = JSONValue.object(data), let features = root["features"] as? [Any] else { return nil }
        for feature in features {
            guard let feature = feature as? [String: Any],
                  let properties = feature["properties"] as? [String: Any],
                  let name = JSONValue.text(properties["name"]), !name.isEmpty else { continue }
            return name
        }
        return nil
    }

    private static func polygonContains(_ value: Any?, latitude: Double, longitude: Double) -> Bool {
        guard let rings = value as? [Any], let outer = rings.first else { return false }
        guard ringContains(outer, latitude: latitude, longitude: longitude) else { return false }
        for hole in rings.dropFirst() {
            if ringContains(hole, latitude: latitude, longitude: longitude) { return false }
        }
        return true
    }

    private static func ringContains(_ value: Any?, latitude: Double, longitude: Double) -> Bool {
        guard let points = value as? [Any], points.count >= 4 else { return false }
        var ring: [(longitude: Double, latitude: Double)] = []
        for point in points {
            guard let pair = coordinate(point) else { return false }
            ring.append(pair)
        }
        var inside = false
        var previous = ring.count - 1
        for index in ring.indices {
            let current = ring[index]
            let earlier = ring[previous]
            let crosses = (current.latitude > latitude) != (earlier.latitude > latitude)
            if crosses {
                let edge = (earlier.longitude - current.longitude) * (latitude - current.latitude)
                    / (earlier.latitude - current.latitude) + current.longitude
                if longitude < edge { inside.toggle() }
            }
            previous = index
        }
        return inside
    }

    private static func pair(_ value: Any?) -> (latitude: Double, longitude: Double)? {
        guard let numbers = value as? [Any], numbers.count >= 2,
              let latitude = JSONValue.number(numbers[0]),
              let longitude = JSONValue.number(numbers[1]) else { return nil }
        return (latitude, longitude)
    }

    private static func coordinate(_ value: Any?) -> (longitude: Double, latitude: Double)? {
        guard let numbers = value as? [Any], numbers.count >= 2,
              let longitude = JSONValue.number(numbers[0]),
              let latitude = JSONValue.number(numbers[1]) else { return nil }
        return (longitude, latitude)
    }

    private static func stringList(_ value: Any?) -> [String]? {
        guard let rows = value as? [Any] else { return nil }
        return rows.map { JSONValue.text($0) ?? "" }
    }

    private static func isClass20(_ code: String) -> Bool {
        code.count == 7 && code.allSatisfy(\.isNumber)
    }

    private static func isOffice(_ code: String) -> Bool {
        code.count == 6 && code.allSatisfy(\.isNumber)
    }
}
