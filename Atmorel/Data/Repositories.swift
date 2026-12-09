import Foundation

enum TTL {
    static let forecast: TimeInterval = 30 * 60
    static let air: TimeInterval = 60 * 60
    static let amedas: TimeInterval = 10 * 60
    static let amedasHistory: TimeInterval = 6 * 60 * 60
    static let overview: TimeInterval = 15 * 60
    static let warning: TimeInterval = 5 * 60
    static let radar: TimeInterval = 5 * 60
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

    func precipitationProbability(place: Place, policy: NetworkPolicy) async throws -> Remote<ForecastBundle> {
        guard let url = OpenMeteo.probabilityURL(latitude: place.latitude, longitude: place.longitude, days: 15) else {
            throw HTTPFailure.invalidResponse
        }
        let payload = try await http.get(url: url, ttl: TTL.forecast, policy: policy)
        guard let bundle = OpenMeteo.parseForecast(payload.data, fetchedAt: payload.fetchedAt, modelID: "ecmwf_ifs025"),
              bundle.hourly.contains(where: { $0.precipitationProbability != nil }) else {
            throw HTTPFailure.invalidResponse
        }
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

    func typhoons(policy: NetworkPolicy) async throws -> Remote<TyphoonStatus> {
        let url = URL(string: "https://www.jma.go.jp/bosai/typhoon/data/targetTc.json")!
        let payload = try await http.get(url: url, ttl: TTL.warning, policy: policy)
        guard let status = TyphoonParser.status(from: payload.data) else { throw HTTPFailure.invalidResponse }
        return Remote(value: status, stale: payload.stale)
    }

    func typhoonRoutes(policy: NetworkPolicy) async throws -> Remote<TyphoonRoutes> {
        let url = URL(string: "https://www.jma.go.jp/bosai/typhoon/data/pastTracks.json")!
        let payload = try await http.get(url: url, ttl: TTL.overview, policy: policy)
        guard let routes = TyphoonParser.routes(from: payload.data) else { throw HTTPFailure.invalidResponse }
        return Remote(value: routes, stale: payload.stale)
    }

    func warningChances(officeCode: String, policy: NetworkPolicy, now: Date = Date()) async throws -> Remote<WarningProbabilityBulletin> {
        async let namesPayload = http.get(url: URL(string: "https://www.jma.go.jp/bosai/common/const/area.json")!, ttl: TTL.catalog, policy: policy)
        let url = URL(string: "https://www.jma.go.jp/bosai/probability/data/probability/\(officeCode).json")!
        let payload = try await http.get(url: url, ttl: TTL.warning, policy: policy)
        let names = (try? await namesPayload).map { JMAParser.areaNames($0.data) } ?? [:]
        guard let bulletin = WarningProbabilityParser.bulletin(payload.data, names: names, now: now) else {
            throw HTTPFailure.invalidResponse
        }
        return Remote(value: bulletin, stale: payload.stale)
    }

    func surfaceChart(policy: NetworkPolicy) async throws -> Remote<SurfaceCharts> {
        let listURL = URL(string: "https://www.jma.go.jp/bosai/weather_map/data/list.json")!
        let list = try await http.get(url: listURL, ttl: TTL.overview, policy: policy)
        let picks = WeatherChartParser.japanColor(from: list.data)
        guard !picks.isEmpty else { throw HTTPFailure.invalidResponse }
        var charts: [SurfaceChart] = []
        var stale = list.stale
        var missing = 0
        for pick in picks {
            guard let imageURL = URL(string: "https://www.jma.go.jp/bosai/weather_map/data/png/\(pick.filename)") else {
                missing += 1
                continue
            }
            do {
                let image = try await http.get(url: imageURL, ttl: TTL.overview, policy: policy)
                guard image.data.starts(with: Data([0x89, 0x50, 0x4E, 0x47])) else {
                    missing += 1
                    continue
                }
                charts.append(SurfaceChart(
                    image: image.data,
                    reference: pick.reference,
                    filename: pick.filename,
                    kind: pick.kind
                ))
                stale = stale || image.stale
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                missing += 1
            }
        }
        guard !charts.isEmpty else { throw HTTPFailure.invalidResponse }
        return Remote(value: SurfaceCharts(charts: charts, missing: missing), stale: stale)
    }

    func twoWeek(officeCode: String, policy: NetworkPolicy) async throws -> Remote<TwoWeekOutlook> {
        var notes: [TwoWeekNote] = []
        var overviewMissing = true
        var stale = false
        do {
            let payload = try await http.get(url: TwoWeekTemperature.overviewURL, ttl: TTL.overview, policy: policy)
            stale = payload.stale
            if let parsed = TwoWeekTemperature.overview(payload.data), !parsed.isEmpty {
                notes = parsed
                overviewMissing = false
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            overviewMissing = true
        }
        guard let numbers = TwoWeekTemperature.regionNumbers(officeCode: officeCode) else {
            if notes.isEmpty {
                throw HTTPFailure.invalidResponse
            }
            let outlook = TwoWeekOutlook(
                notes: notes, regions: [], unreadableRegions: 0, overviewMissing: overviewMissing, mapped: false
            )
            return Remote(value: outlook, stale: stale)
        }
        var regions: [TwoWeekRegion] = []
        var unreadable = 0
        for number in numbers {
            guard let name = TwoWeekTemperature.regionName(number),
                  let url = TwoWeekTemperature.regionURL(number: String(number)) else {
                unreadable += 1
                continue
            }
            do {
                let payload = try await http.get(url: url, ttl: TTL.overview, policy: policy)
                stale = stale || payload.stale
                if let region = TwoWeekTemperature.region(payload.data, number: number, name: name) {
                    regions.append(region)
                } else {
                    unreadable += 1
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                unreadable += 1
            }
        }
        if notes.isEmpty && regions.isEmpty {
            throw HTTPFailure.invalidResponse
        }
        let outlook = TwoWeekOutlook(
            notes: notes, regions: regions, unreadableRegions: unreadable,
            overviewMissing: overviewMissing, mapped: true
        )
        return Remote(value: outlook, stale: stale)
    }

    func seasons(policy: NetworkPolicy) async throws -> Remote<SeasonReport> {
        async let month = seasonBulletin("P1M", policy: policy)
        async let quarter = seasonBulletin("P3M", policy: policy)
        async let half = seasonBulletin("P6M", policy: policy)
        let results = await [month, quarter, half]
        let bulletins = results.compactMap(\.bulletin)
        guard !bulletins.isEmpty else { throw HTTPFailure.invalidResponse }
        let report = SeasonReport(bulletins: bulletins, unreadable: results.filter(\.failed).count)
        return Remote(value: report, stale: results.contains { $0.stale })
    }

    func dust(policy: NetworkPolicy, now: Date = Date()) async throws -> Remote<DustChart> {
        let listURL = URL(string: "https://www.data.jma.go.jp/env/kosa/fcst/list_js/s_jpjp_list.js")!
        let list = try await http.get(url: listURL, ttl: TTL.overview, policy: policy)
        guard let script = String(data: list.data, encoding: .utf8),
              let picked = DustChartParser.selection(from: script, now: now),
              let imageURL = DustChartParser.imageURL(stamp: picked.stamp) else {
            throw HTTPFailure.invalidResponse
        }
        let image = try await http.get(url: imageURL, ttl: TTL.overview, policy: policy)
        guard image.data.starts(with: Data([0x89, 0x50, 0x4E, 0x47])) else { throw HTTPFailure.invalidResponse }
        let chart = DustChart(image: image.data, valid: picked.valid, kind: picked.kind)
        return Remote(value: chart, stale: list.stale || image.stale)
    }

    private func seasonBulletin(_ term: String, policy: NetworkPolicy) async -> (bulletin: SeasonBulletin?, stale: Bool, failed: Bool) {
        guard let url = URL(string: "https://www.jma.go.jp/bosai/season/data/\(term)/010000.json") else {
            return (nil, false, true)
        }
        do {
            let payload = try await http.get(url: url, ttl: TTL.overview, policy: policy)
            guard let bulletin = SeasonParser.bulletin(payload.data) else { return (nil, payload.stale, true) }
            return (bulletin, payload.stale, false)
        } catch {
            return (nil, false, true)
        }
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

    func outlook(place: Place, policy: NetworkPolicy) async throws -> Remote<WarningOutlook> {
        let relmURL = URL(string: "https://www.jma.go.jp/bosai/common/const/class20relm.json")!
        let relm = try await http.get(url: relmURL, ttl: TTL.catalog, policy: policy)
        let boxes = WarningTimeline.boxes(relm.data)
        let candidates = boxes.filter { $0.contains(latitude: place.latitude, longitude: place.longitude) }
        guard !candidates.isEmpty, candidates.count <= 8 else {
            return Remote(value: .unidentified, stale: relm.stale)
        }
        var polygons: [String: Data] = [:]
        var stale = relm.stale
        for box in candidates {
            guard let url = WarningTimeline.geojsonURL(code: box.code) else {
                throw HTTPFailure.invalidResponse
            }
            let payload = try await http.get(url: url, ttl: TTL.catalog, policy: policy)
            polygons[box.code] = payload.data
            stale = stale || payload.stale
        }
        let chosen: (code: String, name: String)
        switch WarningTimeline.pick(latitude: place.latitude, longitude: place.longitude, boxes: candidates, polygons: polygons) {
        case .one(let code, let name):
            chosen = (code, name)
        case .none, .ambiguous:
            return Remote(value: .unidentified, stale: stale)
        case .incomplete:
            throw HTTPFailure.invalidResponse
        }
        let areaURL = URL(string: "https://www.jma.go.jp/bosai/common/const/area.json")!
        let catalog = try await http.get(url: areaURL, ttl: TTL.catalog, policy: policy)
        stale = stale || catalog.stale
        guard let office = WarningTimeline.officeCode(class20: chosen.code, areaCatalog: catalog.data),
              let timelineURL = WarningTimeline.timelineURL(office: office) else {
            throw HTTPFailure.invalidResponse
        }
        let timeline = try await http.get(url: timelineURL, ttl: TTL.warning, policy: policy)
        guard var outlook = WarningTimeline.outlook(timeline.data, areaCode: chosen.code) else {
            throw HTTPFailure.invalidResponse
        }
        outlook.areaName = chosen.name
        outlook.identified = true
        return Remote(value: outlook, stale: stale || timeline.stale)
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

    func evolution(place: Place, policy: NetworkPolicy) async throws -> Remote<[EvolutionBundle]> {
        async let first = oneEvolution(place: place, model: "jma_seamless", policy: policy)
        async let second = oneEvolution(place: place, model: "ecmwf_ifs025", policy: policy)
        let bundles = await [first, second].compactMap { $0 }
        guard !bundles.isEmpty else { throw HTTPFailure.invalidResponse }
        return Remote(value: bundles.map(\.bundle), stale: bundles.contains { $0.stale })
    }

    private func oneEvolution(place: Place, model: String, policy: NetworkPolicy) async -> (bundle: EvolutionBundle, stale: Bool)? {
        guard let url = OpenMeteo.evolutionURL(latitude: place.latitude, longitude: place.longitude, model: model) else { return nil }
        guard let payload = try? await http.get(url: url, ttl: TTL.forecast, policy: policy),
              let bundle = OpenMeteo.parseEvolution(payload.data, modelID: model, fetchedAt: payload.fetchedAt) else { return nil }
        return (bundle, payload.stale)
    }
}

struct AccuracyRepository: Sendable {
    let http: HTTPClient
    let observations: ObservationRepository

    func load(place: Place, policy: NetworkPolicy) async throws -> VerificationReport {
        let stations = try await observations.stations(policy: policy)
        guard let station = Geo.nearest(stations, latitude: place.latitude, longitude: place.longitude, kind: .comprehensive, limit: 1).first else {
            throw HTTPFailure.invalidResponse
        }
        guard let url = OpenMeteo.verificationURL(latitude: station.station.latitude, longitude: station.station.longitude, model: "jma_seamless") else {
            throw HTTPFailure.invalidResponse
        }
        let payload = try await http.get(url: url, ttl: TTL.forecast, policy: policy)
        guard let columns = OpenMeteo.parseLeadColumns(payload.data) else {
            throw HTTPFailure.invalidResponse
        }
        let readings = try await observations.series(stationID: station.station.id, hours: 48, policy: policy)
        let latest = readings.map(\.time).max() ?? Date()
        let leads = columns.keys.sorted().map { lead in
            let forecasts = columns[lead] ?? []
            let pairs = Stats.pairObservations(forecasts: forecasts, readings: readings, now: latest)
            return LeadScore(leadDays: lead, stats: Stats.errors(pairs))
        }.filter { $0.stats.pairedCount > 0 }
        guard !leads.isEmpty else { throw HTTPFailure.invalidResponse }
        let used = columns.values.flatMap { $0.filter { $0.time <= latest }.map(\.time) }
        return VerificationReport(
            modelID: "jma_seamless",
            stationName: station.station.name,
            stationID: station.station.id,
            start: used.min(),
            end: used.max(),
            leads: leads
        )
    }
}
