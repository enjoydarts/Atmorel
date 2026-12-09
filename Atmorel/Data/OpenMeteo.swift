import Foundation

enum OpenMeteo {
    static let forecastRoot = "https://api.open-meteo.com/v1/forecast"
    static let airRoot = "https://air-quality-api.open-meteo.com/v1/air-quality"
    static let previousRoot = "https://previous-runs-api.open-meteo.com/v1/forecast"

    static let currentFields = [
        "temperature_2m", "relative_humidity_2m", "apparent_temperature", "weather_code", "is_day",
        "precipitation", "rain", "showers", "snowfall", "pressure_msl", "surface_pressure",
        "wind_speed_10m", "wind_direction_10m", "wind_gusts_10m", "cloud_cover"
    ]
    static let hourlyFields = currentFields + [
        "dew_point_2m", "precipitation_probability", "visibility", "uv_index", "snow_depth"
    ]
    static let dailyFields = [
        "weather_code", "temperature_2m_max", "temperature_2m_min", "precipitation_sum",
        "precipitation_probability_max", "wind_speed_10m_max", "wind_gusts_10m_max",
        "sunrise", "sunset", "uv_index_max"
    ]
    /// Models that returned hourly data for Tokyo on 2026-12-08. ICON EU and ICON D2 do not cover Japan.
    static let comparisonModels = ["jma_msm", "jma_gsm", "jma_seamless", "ecmwf_ifs025", "gfs_seamless", "icon_global"]
    static let evolutionModels = ["jma_seamless", "ecmwf_ifs025"]

    static func forecastURL(latitude: Double, longitude: Double, model: String?, days: Int) -> URL? {
        var items = baseItems(latitude: latitude, longitude: longitude)
        items.append(URLQueryItem(name: "forecast_days", value: String(max(1, min(days, 16)))))
        items.append(URLQueryItem(name: "current", value: currentFields.joined(separator: ",")))
        items.append(URLQueryItem(name: "hourly", value: hourlyFields.joined(separator: ",")))
        items.append(URLQueryItem(name: "daily", value: dailyFields.joined(separator: ",")))
        if let model { items.append(URLQueryItem(name: "models", value: model)) }
        return url(forecastRoot, items)
    }

    /// JMA seamless returns precipitation probability as null. ECMWF is a separate series and must stay labeled as ECMWF.
    static func probabilityURL(latitude: Double, longitude: Double, days: Int) -> URL? {
        var items = baseItems(latitude: latitude, longitude: longitude)
        items.append(URLQueryItem(name: "forecast_days", value: String(max(1, min(days, 16)))))
        items.append(URLQueryItem(name: "hourly", value: "precipitation_probability"))
        items.append(URLQueryItem(name: "daily", value: "precipitation_probability_max"))
        items.append(URLQueryItem(name: "models", value: "ecmwf_ifs025"))
        return url(forecastRoot, items)
    }

    static func basicForecastURL(latitude: Double, longitude: Double, model: String?, days: Int) -> URL? {
        var items = baseItems(latitude: latitude, longitude: longitude)
        items.append(URLQueryItem(name: "forecast_days", value: String(max(1, min(days, 16)))))
        items.append(URLQueryItem(name: "current", value: "temperature_2m,weather_code,wind_speed_10m,wind_gusts_10m"))
        items.append(URLQueryItem(name: "hourly", value: "temperature_2m,precipitation_probability,precipitation,wind_speed_10m"))
        items.append(URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"))
        if let model { items.append(URLQueryItem(name: "models", value: model)) }
        return url(forecastRoot, items)
    }

    static func airURL(latitude: Double, longitude: Double, includePollen: Bool) -> URL? {
        var current = ["pm2_5", "pm10", "us_aqi", "european_aqi"]
        if includePollen {
            current += ["alder_pollen", "birch_pollen", "grass_pollen", "mugwort_pollen", "olive_pollen", "ragweed_pollen"]
        }
        var items = [
            URLQueryItem(name: "latitude", value: Geo.roundedCoordinate(latitude)),
            URLQueryItem(name: "longitude", value: Geo.roundedCoordinate(longitude)),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "current", value: current.joined(separator: ",")),
            URLQueryItem(name: "hourly", value: "pm2_5,pm10,us_aqi,european_aqi"),
            URLQueryItem(name: "forecast_days", value: "2")
        ]
        _ = items
        return url(airRoot, items)
    }

    static func comparisonURL(latitude: Double, longitude: Double, metric: ComparisonMetric, days: Int) -> URL? {
        var items = baseItems(latitude: latitude, longitude: longitude)
        items.append(URLQueryItem(name: "forecast_days", value: String(max(1, min(days, 16)))))
        if metric.isDaily {
            items.append(URLQueryItem(name: "daily", value: metric.hourlyKey))
        } else {
            items.append(URLQueryItem(name: "hourly", value: metric.hourlyKey))
        }
        items.append(URLQueryItem(name: "models", value: comparisonModels.joined(separator: ",")))
        return url(forecastRoot, items)
    }

    static func evolutionURL(latitude: Double, longitude: Double, model: String) -> URL? {
        let keys = EvolutionStory.leads.map { lead in
            lead == 0 ? "temperature_2m" : "temperature_2m_previous_day\(lead)"
        }
        var items = baseItems(latitude: latitude, longitude: longitude)
        items.append(URLQueryItem(name: "forecast_days", value: "3"))
        items.append(URLQueryItem(name: "hourly", value: keys.joined(separator: ",")))
        items.append(URLQueryItem(name: "models", value: model))
        return url(previousRoot, items)
    }

    static func verificationURL(latitude: Double, longitude: Double, model: String) -> URL? {
        let keys = [1, 2, 3, 5, 7].map { "temperature_2m_previous_day\($0)" }
        var items = baseItems(latitude: latitude, longitude: longitude)
        items.append(URLQueryItem(name: "forecast_days", value: "1"))
        items.append(URLQueryItem(name: "past_days", value: "2"))
        items.append(URLQueryItem(name: "hourly", value: keys.joined(separator: ",")))
        items.append(URLQueryItem(name: "models", value: model))
        return url(previousRoot, items)
    }

    static func previousURL(latitude: Double, longitude: Double, model: String) -> URL? {
        var items = baseItems(latitude: latitude, longitude: longitude)
        items.append(URLQueryItem(name: "forecast_days", value: "1"))
        items.append(URLQueryItem(name: "past_days", value: "2"))
        items.append(URLQueryItem(name: "hourly", value: "temperature_2m_previous_day1"))
        items.append(URLQueryItem(name: "models", value: model))
        return url(previousRoot, items)
    }

    static func parseForecast(_ data: Data, fetchedAt: Date, modelID: String?) -> ForecastBundle? {
        guard let root = JSONValue.object(data), root["reason"] == nil else { return nil }
        let offset = JSONValue.integer(root["utc_offset_seconds"]) ?? 0
        let zone = JSONValue.text(root["timezone"]) ?? "UTC"
        var notes: [String] = []
        let current = root["current"] as? [String: Any] ?? [:]
        let currentUnits = root["current_units"] as? [String: Any] ?? [:]
        if let unit = JSONValue.text(currentUnits["temperature_2m"]), !unit.contains("C") {
            notes.append("temperature-unit")
        }
        let hourly = align(root["hourly"] as? [String: Any], offset: offset)
        let daily = align(root["daily"] as? [String: Any], offset: offset)
        if hourly.mismatch || daily.mismatch { notes.append("array-length") }
        let hours: [HourPoint] = hourly.times.enumerated().map { index, time in
            HourPoint(
                time: time,
                temperature: hourly.value("temperature_2m", index),
                apparent: hourly.value("apparent_temperature", index),
                humidity: hourly.value("relative_humidity_2m", index),
                dewPoint: hourly.value("dew_point_2m", index),
                code: hourly.int("weather_code", index),
                precipitationProbability: hourly.value("precipitation_probability", index),
                precipitation: hourly.value("precipitation", index),
                windSpeed: hourly.value("wind_speed_10m", index),
                windDirection: hourly.value("wind_direction_10m", index),
                gust: hourly.value("wind_gusts_10m", index),
                pressureMSL: hourly.value("pressure_msl", index),
                surfacePressure: hourly.value("surface_pressure", index),
                visibility: hourly.value("visibility", index),
                uvIndex: hourly.value("uv_index", index),
                snowDepth: hourly.value("snow_depth", index),
                cloudCover: hourly.value("cloud_cover", index)
            )
        }
        let days: [DayPoint] = daily.times.enumerated().map { index, time in
            DayPoint(
                time: time,
                code: daily.int("weather_code", index),
                maximum: daily.value("temperature_2m_max", index),
                minimum: daily.value("temperature_2m_min", index),
                precipitationSum: daily.value("precipitation_sum", index),
                precipitationProbability: daily.value("precipitation_probability_max", index),
                windMax: daily.value("wind_speed_10m_max", index),
                gustMax: daily.value("wind_gusts_10m_max", index),
                sunrise: daily.date("sunrise", index, offset: offset),
                sunset: daily.date("sunset", index, offset: offset),
                uvMax: daily.value("uv_index_max", index)
            )
        }
        let suppressTemperature = notes.contains("temperature-unit")
        return ForecastBundle(
            timeZoneID: zone,
            utcOffsetSeconds: offset,
            modelID: modelID,
            fetchedAt: fetchedAt,
            currentTime: date(JSONValue.text(current["time"]), offset: offset),
            temperature: suppressTemperature ? nil : JSONValue.number(current["temperature_2m"]),
            apparent: suppressTemperature ? nil : JSONValue.number(current["apparent_temperature"]),
            humidity: JSONValue.number(current["relative_humidity_2m"]),
            code: JSONValue.integer(current["weather_code"]),
            isDay: JSONValue.integer(current["is_day"]).map { $0 == 1 },
            precipitation: JSONValue.number(current["precipitation"]),
            rain: JSONValue.number(current["rain"]),
            showers: JSONValue.number(current["showers"]),
            snowfall: JSONValue.number(current["snowfall"]),
            pressureMSL: JSONValue.number(current["pressure_msl"]),
            surfacePressure: JSONValue.number(current["surface_pressure"]),
            windSpeed: JSONValue.number(current["wind_speed_10m"]),
            windDirection: JSONValue.number(current["wind_direction_10m"]),
            gust: JSONValue.number(current["wind_gusts_10m"]),
            cloudCover: JSONValue.number(current["cloud_cover"]),
            hourly: hours,
            daily: days,
            notes: notes
        )
    }

    static func parseAir(_ data: Data, fetchedAt: Date) -> AirReading? {
        guard let root = JSONValue.object(data), root["reason"] == nil else { return nil }
        let offset = JSONValue.integer(root["utc_offset_seconds"]) ?? 0
        let current = root["current"] as? [String: Any] ?? [:]
        let pollenKeys = ["alder_pollen", "birch_pollen", "grass_pollen", "mugwort_pollen", "olive_pollen", "ragweed_pollen"]
        var pollen: [String: Double] = [:]
        for key in pollenKeys {
            if let value = JSONValue.number(current[key]) { pollen[key] = value }
        }
        return AirReading(
            fetchedAt: fetchedAt,
            validAt: date(JSONValue.text(current["time"]), offset: offset),
            pm25: JSONValue.number(current["pm2_5"]),
            pm10: JSONValue.number(current["pm10"]),
            usAQI: JSONValue.number(current["us_aqi"]),
            europeanAQI: JSONValue.number(current["european_aqi"]),
            pollen: pollen
        )
    }

    static func parseComparison(_ data: Data, metric: ComparisonMetric, fetchedAt: Date) -> ComparisonBundle? {
        guard let root = JSONValue.object(data), root["reason"] == nil else { return nil }
        let offset = JSONValue.integer(root["utc_offset_seconds"]) ?? 0
        let tableName = metric.isDaily ? "daily" : "hourly"
        guard let table = root[tableName] as? [String: Any] else { return nil }
        let units = root["\(tableName)_units"] as? [String: Any]
        if metric == .temperature || metric == .high || metric == .low,
           let unit = JSONValue.text(units?[metric.hourlyKey]), !unit.contains("C") {
            return nil
        }
        let times = (JSONValue.textArray(table["time"]) ?? []).compactMap { date($0, offset: offset) }
        var series: [ComparisonSeries] = []
        var missing: [String] = []
        for model in comparisonModels {
            let key = "\(metric.hourlyKey)_\(model)"
            guard let column = JSONValue.numbers(table[key]) else {
                missing.append(model)
                continue
            }
            let points = times.enumerated().map { index, time in
                ComparisonPoint(time: time, value: index < column.count ? column[index] : nil)
            }
            if points.contains(where: { $0.value != nil }) {
                series.append(ComparisonSeries(id: model, points: points))
            } else {
                missing.append(model)
            }
        }
        guard !series.isEmpty else { return nil }
        return ComparisonBundle(metric: metric, series: series, missing: missing, fetchedAt: fetchedAt)
    }

    static func parseEvolution(_ data: Data, modelID: String, fetchedAt: Date) -> EvolutionBundle? {
        guard let root = JSONValue.object(data), root["reason"] == nil else { return nil }
        let offset = JSONValue.integer(root["utc_offset_seconds"]) ?? 0
        guard let hourly = root["hourly"] as? [String: Any] else { return nil }
        let times = (JSONValue.textArray(hourly["time"]) ?? []).compactMap { date($0, offset: offset) }
        var samples: [EvolutionSample] = []
        for lead in EvolutionStory.leads {
            let key = lead == 0 ? "temperature_2m" : "temperature_2m_previous_day\(lead)"
            guard let column = JSONValue.numbers(hourly[key]) else { continue }
            for (index, time) in times.enumerated() where index < column.count {
                samples.append(EvolutionSample(valid: time, leadDays: lead, value: column[index]))
            }
        }
        guard samples.contains(where: { $0.value != nil }) else { return nil }
        return EvolutionBundle(modelID: modelID, samples: samples, fetchedAt: fetchedAt)
    }

    static func parseLeadColumns(_ data: Data) -> [Int: [TimedValue]]? {
        guard let root = JSONValue.object(data), root["reason"] == nil else { return nil }
        let offset = JSONValue.integer(root["utc_offset_seconds"]) ?? 0
        guard let hourly = root["hourly"] as? [String: Any] else { return nil }
        let times = JSONValue.textArray(hourly["time"]) ?? []
        var columns: [Int: [TimedValue]] = [:]
        for lead in [1, 2, 3, 5, 7] {
            guard let column = JSONValue.numbers(hourly["temperature_2m_previous_day\(lead)"]) else { continue }
            let count = min(times.count, column.count)
            let values = (0..<count).compactMap { index -> TimedValue? in
                guard let time = date(times[index], offset: offset) else { return nil }
                return TimedValue(time: time, value: column[index])
            }
            if values.contains(where: { $0.value != nil }) { columns[lead] = values }
        }
        return columns.isEmpty ? nil : columns
    }

    static func parsePrevious(_ data: Data) -> [TimedValue]? {
        guard let root = JSONValue.object(data), root["reason"] == nil else { return nil }
        let offset = JSONValue.integer(root["utc_offset_seconds"]) ?? 0
        guard let hourly = root["hourly"] as? [String: Any] else { return nil }
        guard let column = JSONValue.numbers(hourly["temperature_2m_previous_day1"]) else { return nil }
        let times = JSONValue.textArray(hourly["time"]) ?? []
        let count = min(times.count, column.count)
        return (0..<count).compactMap { index in
            guard let time = date(times[index], offset: offset) else { return nil }
            return TimedValue(time: time, value: column[index])
        }
    }

    private static func baseItems(latitude: Double, longitude: Double) -> [URLQueryItem] {
        [
            URLQueryItem(name: "latitude", value: Geo.roundedCoordinate(latitude)),
            URLQueryItem(name: "longitude", value: Geo.roundedCoordinate(longitude)),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "wind_speed_unit", value: "ms"),
            URLQueryItem(name: "temperature_unit", value: "celsius"),
            URLQueryItem(name: "precipitation_unit", value: "mm")
        ]
    }

    private static func url(_ root: String, _ items: [URLQueryItem]) -> URL? {
        var components = URLComponents(string: root)
        components?.queryItems = items
        return components?.url
    }

    static func date(_ string: String?, offset: Int) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        if string.contains("+") || string.hasSuffix("Z") {
            return JMATime.parseISO(string)
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: offset)
        if string.count == 10 { formatter.dateFormat = "yyyy-MM-dd" }
        else if string.count == 16 { formatter.dateFormat = "yyyy-MM-dd'T'HH:mm" }
        else { formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss" }
        return formatter.date(from: string)
    }

    private struct Table {
        var times: [Date]
        var columns: [String: [Double?]]
        var texts: [String: [String?]]
        var mismatch: Bool

        func value(_ key: String, _ index: Int) -> Double? {
            guard let column = columns[key], index < column.count else { return nil }
            return column[index]
        }

        func int(_ key: String, _ index: Int) -> Int? {
            guard let value = value(key, index) else { return nil }
            return Int(value.rounded())
        }

        func date(_ key: String, _ index: Int, offset: Int) -> Date? {
            guard let column = texts[key], index < column.count else { return nil }
            return OpenMeteo.date(column[index], offset: offset)
        }
    }

    private static func align(_ raw: [String: Any]?, offset: Int) -> Table {
        guard let raw else { return Table(times: [], columns: [:], texts: [:], mismatch: false) }
        let timeText = JSONValue.textArray(raw["time"]) ?? []
        let times = timeText.compactMap { date($0, offset: offset) }
        var columns: [String: [Double?]] = [:]
        var texts: [String: [String?]] = [:]
        var mismatch = timeText.count != times.count
        for (key, value) in raw where key != "time" {
            if let numbers = JSONValue.numbers(value) {
                if numbers.count != timeText.count { mismatch = true }
                var padded = numbers
                if padded.count < times.count { padded.append(contentsOf: Array(repeating: nil, count: times.count - padded.count)) }
                columns[key] = Array(padded.prefix(times.count))
            } else if let strings = value as? [Any] {
                let converted = strings.map { JSONValue.text($0) }
                if converted.count != timeText.count { mismatch = true }
                var padded = converted
                if padded.count < times.count { padded.append(contentsOf: Array(repeating: nil, count: times.count - padded.count)) }
                texts[key] = Array(padded.prefix(times.count))
            }
        }
        return Table(times: times, columns: columns, texts: texts, mismatch: mismatch)
    }
}

extension JSONValue {
    static func textArray(_ value: Any?) -> [String]? {
        guard let array = value as? [Any] else { return nil }
        return array.compactMap { text($0) }
    }
}
