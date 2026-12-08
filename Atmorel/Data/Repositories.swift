import Foundation

enum TTL {
    static let forecast: TimeInterval = 30 * 60
    static let air: TimeInterval = 60 * 60
    static let amedas: TimeInterval = 10 * 60
    static let amedasHistory: TimeInterval = 6 * 60 * 60
    static let overview: TimeInterval = 15 * 60
    static let warning: TimeInterval = 5 * 60
    static let catalog: TimeInterval = 7 * 24 * 60 * 60
}

enum UserMessage {
    static func describe(_ error: Error) -> String {
        if error is CancellationError { return "" }
        guard let failure = error as? HTTPFailure else {
            return String(localized: "データを取得できませんでした。")
        }
        switch failure {
        case .offline:
            return String(localized: "通信できないため、保存済みがあればそれを表示します。")
        case .status(404):
            return String(localized: "データが見つかりませんでした。")
        case .status(429):
            return String(localized: "アクセスが集中しています。しばらくしてから更新してください。")
        case .status:
            return String(localized: "データを取得できませんでした。")
        case .tooLarge:
            return String(localized: "応答が大きすぎたため読み込めませんでした。")
        case .invalidResponse:
            return String(localized: "応答の形式を確認できませんでした。")
        }
    }
}

struct ForecastRepository: Sendable {
    let http: HTTPClient

    func load(place: Place, model: String?, policy: NetworkPolicy) async throws -> Remote<ForecastBundle> {
        guard let url = OpenMeteo.forecastURL(latitude: place.latitude, longitude: place.longitude, model: model, days: 15) else {
            throw HTTPFailure.invalidResponse
        }
        do {
            return try await fetch(url: url, model: model, policy: policy, note: nil)
        } catch HTTPFailure.status(400) {
            guard let basic = OpenMeteo.basicForecastURL(latitude: place.latitude, longitude: place.longitude, model: model, days: 15) else {
                throw HTTPFailure.status(400)
            }
            return try await fetch(url: basic, model: model, policy: policy, note: "basic-variables")
        }
    }

    private func fetch(url: URL, model: String?, policy: NetworkPolicy, note: String?) async throws -> Remote<ForecastBundle> {
        let payload = try await http.get(url: url, ttl: TTL.forecast, policy: policy)
        guard var bundle = OpenMeteo.parseForecast(payload.data, fetchedAt: payload.fetchedAt, modelID: model) else {
            throw HTTPFailure.invalidResponse
        }
        if let note { bundle.notes.append(note) }
        return Remote(value: bundle, stale: payload.stale)
    }
}

struct AirRepository: Sendable {
    let http: HTTPClient

    func load(place: Place, policy: NetworkPolicy) async throws -> Remote<AirReading> {
        guard let url = OpenMeteo.airURL(latitude: place.latitude, longitude: place.longitude, includePollen: true) else {
            throw HTTPFailure.invalidResponse
        }
        do {
            return try await read(url, policy)
        } catch HTTPFailure.status(400) {
            guard let plain = OpenMeteo.airURL(latitude: place.latitude, longitude: place.longitude, includePollen: false) else {
                throw HTTPFailure.status(400)
            }
            return try await read(plain, policy)
        }
    }

    private func read(_ url: URL, _ policy: NetworkPolicy) async throws -> Remote<AirReading> {
        let payload = try await http.get(url: url, ttl: TTL.air, policy: policy)
        guard let reading = OpenMeteo.parseAir(payload.data, fetchedAt: payload.fetchedAt) else {
            throw HTTPFailure.invalidResponse
        }
        return Remote(value: reading, stale: payload.stale)
    }
}

struct ObservationRepository: Sendable {
    let http: HTTPClient

    func stations(policy: NetworkPolicy) async throws -> [Station] {
        let url = URL(string: "https://www.jma.go.jp/bosai/amedas/const/amedastable.json")!
        let payload = try await http.get(url: url, ttl: TTL.catalog, policy: policy)
        let stations = JMAParser.stations(payload.data)
        if stations.isEmpty { throw HTTPFailure.invalidResponse }
        return stations
    }

    func latest(policy: NetworkPolicy) async throws -> (time: Date, readings: [String: ObservationReading], stale: Bool) {
        let url = URL(string: "https://www.jma.go.jp/bosai/amedas/data/latest_time.txt")!
        let payload = try await http.get(url: url, ttl: TTL.amedas, policy: policy)
        let text = String(decoding: payload.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let time = JMATime.parseISO(text) else { throw HTTPFailure.invalidResponse }
        do {
            return try await map(time: time, stale: payload.stale, policy: policy)
        } catch HTTPFailure.status(404) {
            return try await map(time: time.addingTimeInterval(-600), stale: true, policy: policy)
        }
    }

    func series(stationID: String, hours: Int, policy: NetworkPolicy) async throws -> [ObservationReading] {
        let end = Date()
        let start = end.addingTimeInterval(TimeInterval(-hours * 3600))
        let blocks = JMATime.blockIDs(from: start, through: end)
        var readings: [ObservationReading] = []
        for block in blocks {
            let url = URL(string: "https://www.jma.go.jp/bosai/amedas/data/point/\(stationID)/\(block).json")!
            let ttl = blockHasClosed(block) ? TTL.amedasHistory : TTL.amedas
            do {
                let payload = try await http.get(url: url, ttl: ttl, policy: policy)
                readings.append(contentsOf: JMAParser.pointSeries(payload.data))
            } catch HTTPFailure.status(404) {
                continue
            }
        }
        let cutoff = start.addingTimeInterval(-600)
        return readings.filter { $0.time >= cutoff && $0.time <= end.addingTimeInterval(600) }
            .sorted { $0.time < $1.time }
    }

    private func map(time: Date, stale: Bool, policy: NetworkPolicy) async throws -> (Date, [String: ObservationReading], Bool) {
        let stamp = JMATime.fileStamp(time)
        let url = URL(string: "https://www.jma.go.jp/bosai/amedas/data/map/\(stamp).json")!
        let payload = try await http.get(url: url, ttl: TTL.amedas, policy: policy)
        let readings = JMAParser.observations(payload.data, time: time)
        if readings.isEmpty { throw HTTPFailure.invalidResponse }
        return (time, readings, stale || payload.stale)
    }

    private func blockHasClosed(_ block: String) -> Bool {
        let parts = block.split(separator: "_")
        guard parts.count == 2, let day = Int(parts[0]), let hour = Int(parts[1]) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = JMATime.zone
        let text = String(day)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = JMATime.zone
        formatter.dateFormat = "yyyyMMdd"
        guard let date = formatter.date(from: text),
              let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date),
              let end = calendar.date(byAdding: .hour, value: 3, to: start) else { return false }
        return end < Date().addingTimeInterval(-30 * 60)
    }
}

struct OverviewRepository: Sendable {
    let http: HTTPClient

    func article(officeCode: String, policy: NetworkPolicy) async throws -> Remote<OverviewArticle> {
        let url = URL(string: "https://www.jma.go.jp/bosai/forecast/data/overview_forecast/\(officeCode).json")!
        let payload = try await http.get(url: url, ttl: TTL.overview, policy: policy)
        guard let article = JMAParser.overview(payload.data, officeCode: officeCode, fetchedAt: payload.fetchedAt) else {
            throw HTTPFailure.invalidResponse
        }
        return Remote(value: article, stale: payload.stale)
    }

    func table(officeCode: String, policy: NetworkPolicy) async throws -> Remote<OfficeForecast> {
        let url = URL(string: "https://www.jma.go.jp/bosai/forecast/data/forecast/\(officeCode).json")!
        let payload = try await http.get(url: url, ttl: TTL.overview, policy: policy)
        guard let table = JMAParser.officeForecast(payload.data) else { throw HTTPFailure.invalidResponse }
        return Remote(value: table, stale: payload.stale)
    }
}

struct WarningRepository: Sendable {
    let http: HTTPClient

    func bulletin(officeCode: String, policy: NetworkPolicy) async throws -> Remote<WarningBulletin> {
        async let namesPayload = http.get(url: URL(string: "https://www.jma.go.jp/bosai/common/const/area.json")!, ttl: TTL.catalog, policy: policy)
        let warningURL = URL(string: "https://www.jma.go.jp/bosai/warning/data/warning/\(officeCode).json")!
        let warning = try await http.get(url: warningURL, ttl: TTL.warning, policy: policy)
        let names = (try? await namesPayload).map { JMAParser.areaNames($0.data) } ?? [:]
        guard let bulletin = JMAParser.warnings(warning.data, names: names), bulletin.parsed else {
            throw HTTPFailure.invalidResponse
        }
        return Remote(value: bulletin, stale: warning.stale)
    }
}

struct ComparisonRepository: Sendable {
    let http: HTTPClient

    func load(place: Place, metric: ComparisonMetric, hours: Int, policy: NetworkPolicy) async throws -> Remote<ComparisonBundle> {
        let days = max(1, min(16, Int(ceil(Double(hours) / 24)) + 1))
        guard let url = OpenMeteo.comparisonURL(latitude: place.latitude, longitude: place.longitude, metric: metric, days: days) else {
            throw HTTPFailure.invalidResponse
        }
        let payload = try await http.get(url: url, ttl: TTL.forecast, policy: policy)
        guard let bundle = OpenMeteo.parseComparison(payload.data, metric: metric, fetchedAt: payload.fetchedAt) else {
            throw HTTPFailure.invalidResponse
        }
        return Remote(value: bundle, stale: payload.stale)
    }
}

struct AccuracyRepository: Sendable {
    let http: HTTPClient
    let observations: ObservationRepository

    func load(place: Place, policy: NetworkPolicy) async throws -> AccuracyReport {
        let stations = try await observations.stations(policy: policy)
        guard let station = Geo.nearest(stations, latitude: place.latitude, longitude: place.longitude, kind: .comprehensive, limit: 1).first else {
            throw HTTPFailure.invalidResponse
        }
        guard let url = OpenMeteo.previousURL(latitude: station.station.latitude, longitude: station.station.longitude, model: "jma_seamless") else {
            throw HTTPFailure.invalidResponse
        }
        let payload = try await http.get(url: url, ttl: TTL.forecast, policy: policy)
        guard let forecasts = OpenMeteo.parsePrevious(payload.data) else {
            throw HTTPFailure.invalidResponse
        }
        let readings = try await observations.series(stationID: station.station.id, hours: 48, policy: policy)
        let latest = readings.map(\.time).max() ?? Date()
        let pairs = Stats.pairObservations(forecasts: forecasts, readings: readings, now: latest)
        let stats = Stats.errors(pairs)
        let usedTimes = forecasts.filter { $0.time <= latest }.map(\.time)
        return AccuracyReport(
            modelID: "jma_seamless",
            seriesName: "temperature_2m_previous_day1",
            stationName: station.station.name,
            stationID: station.station.id,
            start: usedTimes.min(),
            end: usedTimes.max(),
            stats: stats
        )
    }
}
