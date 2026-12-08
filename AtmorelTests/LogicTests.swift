import SwiftData
import XCTest
@testable import Atmorel

final class LogicTests: XCTestCase {
    func testDegreeMinutes() {
        XCTAssertEqual(Geo.decimalDegrees(degrees: 35, minutes: 41.5)!, 35 + 41.5 / 60, accuracy: 0.000001)
        XCTAssertEqual(Geo.decimalDegrees(degrees: -10, minutes: 30)!, -10.5, accuracy: 0.000001)
        XCTAssertNil(Geo.decimalDegrees(degrees: .nan, minutes: 1))
    }

    func testHaversine() {
        let meters = Geo.haversineMeters(lat1: 0, lon1: 0, lat2: 0, lon2: 1)
        XCTAssertEqual(meters, 111_194.9, accuracy: 50)
    }

    func testStationKinds() {
        XCTAssertEqual(Geo.stationKind(elements: "01000000"), .rainOnly)
        XCTAssertEqual(Geo.stationKind(elements: "11111111"), .comprehensive)
        XCTAssertEqual(Geo.stationKind(elements: "11112010"), .comprehensive)
        XCTAssertEqual(Geo.stationKind(elements: "00000000"), .other)
    }

    func testObservationSpanSumsTenMinuteRainOnly() {
        var warm = ObservationReading.empty(at: Date(timeIntervalSince1970: 1))
        warm.temperature = Qualified(value: 10, quality: .normal, flag: 0)
        warm.precipitation10m = Qualified(value: 0.5, quality: .normal, flag: 0)
        warm.precipitation1h = Qualified(value: 20, quality: .normal, flag: 0)
        var cold = ObservationReading.empty(at: Date(timeIntervalSince1970: 2))
        cold.temperature = Qualified(value: 4, quality: .normal, flag: 0)
        cold.precipitation10m = Qualified(value: 1, quality: .normal, flag: 0)
        var skipped = ObservationReading.empty(at: Date(timeIntervalSince1970: 3))
        skipped.temperature = Qualified(value: 99, quality: .unverified, flag: 4)
        skipped.precipitation10m = Qualified(value: nil, quality: .missing, flag: 5)
        let span = ObservationMath.span([warm, cold, skipped])
        XCTAssertEqual(span.high, 10)
        XCTAssertEqual(span.low, 4)
        XCTAssertEqual(span.tenMinutePrecipitation, 1.5)
        XCTAssertEqual(span.temperatureCount, 2)
        XCTAssertEqual(span.precipitationCount, 2)
        XCTAssertEqual(StationElements.caption("01000000"), "降水")
        XCTAssertTrue(StationElements.caption("11110000").contains("意味は未確認"))
        let far = Station(id: "far", name: "遠い", kana: "", englishName: nil, latitude: 34.0, longitude: 139.0, elevationMeters: 1, kind: .comprehensive, elements: "11100000")
        let near = Station(id: "near", name: "近い", kana: "", englishName: nil, latitude: 35.01, longitude: 139.01, elevationMeters: 1, kind: .comprehensive, elements: "11100000")
        let nearby = Geo.within([far, near], latitude: 35.0, longitude: 139.0, kind: .comprehensive, limit: 8, meters: 80_000)
        XCTAssertEqual(nearby.map(\.id), ["near"])
    }

    func testPlaceContrastKeepsMissingProbability() {
        let zone = TimeZone(identifier: "Asia/Tokyo")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9))!
        let afternoon = calendar.date(bySettingHour: 15, minute: 0, second: 0, of: day)!
        let morning = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day)!
        let tokyo = place("東京", zone: zone)
        let osaka = place("大阪", zone: zone)
        let bundle = forecastBundle(
            current: 11,
            hourly: [hour(afternoon, temperature: 10, probability: nil, gust: 4)],
            daily: [dayPoint(day, maximum: 16, minimum: 5)]
        )
        let row = PlaceContrast.snapshot(place: tokyo, bundle: bundle, air: air(42), dayOffset: 0, moment: .afternoon, now: morning)
        XCTAssertEqual(row.temperature, 10)
        XCTAssertNil(row.probability)
        XCTAssertNil(row.aqi)
        XCTAssertEqual(row.maximum, 16)
        let later = PlaceContrast.snapshot(place: osaka, bundle: forecastBundle(current: 20, hourly: [hour(afternoon, temperature: 14, probability: 40, gust: 4)], daily: []), air: nil, dayOffset: 0, moment: .afternoon, now: morning)
        XCTAssertEqual(PlaceContrast.sentence([row, later], moment: .afternoon), "大阪は東京より4.0℃高くなりそうです。")
        let nowRow = PlaceContrast.snapshot(place: tokyo, bundle: bundle, air: air(42), dayOffset: 1, moment: .now, now: morning)
        XCTAssertEqual(nowRow.aqi, 42)
        XCTAssertEqual(nowRow.temperature, 11)
        let distant = PlaceContrast.snapshot(place: tokyo, bundle: forecastBundle(current: nil, hourly: [hour(morning, temperature: 8, probability: nil, gust: nil)], daily: []), air: nil, dayOffset: 0, moment: .evening, now: morning)
        XCTAssertNil(distant.temperature)
        XCTAssertNil(PlaceContrast.sentence([row, PlaceSnapshot(id: UUID(), name: "欠測", zoneID: zone.identifier, valid: nil, temperature: nil, apparent: nil, maximum: nil, minimum: nil, probability: nil, precipitation: nil, dayPrecipitation: nil, wind: nil, gust: nil, snowDepth: nil, aqi: nil, sunrise: nil, sunset: nil, modelID: nil)], moment: .afternoon))
    }

    func testOverviewDiffKeepsTheOriginalLines() {
        let changes = TextDiff.changes(before: "そのまま\n雨", after: "そのまま\n晴れ")
        XCTAssertEqual(changes.map(\.line), ["雨", "晴れ"])
        XCTAssertEqual(changes.map(\.kind), [.removed, .added])
        XCTAssertTrue(TextDiff.changes(before: "同じ\n行", after: "同じ\n行").isEmpty)
    }

    @MainActor
    func testOverviewHistorySkipsTheSameText() throws {
        let schema = Schema([SavedPlace.self, SavedSnapshot.self, SavedOverview.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: configuration)
        let store = PlaceStore(container: container)
        let issued = Date(timeIntervalSince1970: 1_700_000_000)
        let article = OverviewArticle(
            officeCode: "130000", publishingOffice: "気象庁", targetArea: "東京都",
            headline: "見出し", text: "あ\nい", issuedAt: issued, fetchedAt: Date()
        )
        store.remember(article: article)
        store.remember(article: article)
        XCTAssertEqual(store.overviews(officeCode: "130000").count, 1)
        var next = article
        next.text = "あ\nう"
        next.issuedAt = issued.addingTimeInterval(3600)
        next.fetchedAt = Date().addingTimeInterval(60)
        store.remember(article: next)
        let saved = store.overviews(officeCode: "130000")
        XCTAssertEqual(saved.map(\.text), ["あ\nう", "あ\nい"])
        XCTAssertEqual(TextDiff.changes(before: saved[1].text, after: saved[0].text).map(\.line), ["い", "う"])
    }

    func testNearestDoesNotMixKinds() {
        let rain = Station(id: "1", name: "雨", kana: "", englishName: nil, latitude: 35.0, longitude: 139.0, elevationMeters: 1, kind: .rainOnly, elements: "01000000")
        let full = Station(id: "2", name: "総合", kana: "", englishName: nil, latitude: 35.2, longitude: 139.2, elevationMeters: 2, kind: .comprehensive, elements: "11111111")
        let nearestRain = Geo.nearest([rain, full], latitude: 35.0, longitude: 139.0, kind: .rainOnly, limit: 3)
        XCTAssertEqual(nearestRain.map(\.id), ["1"])
    }

    func testMissingIsNotZero() {
        XCTAssertEqual(Measure.temperature(nil, unit: .celsius), "—")
        XCTAssertEqual(Measure.temperature(0, unit: .celsius), "0.0°")
        XCTAssertEqual(Measure.millimeters(nil), "—")
        XCTAssertEqual(Measure.millimeters(0), "0.0 mm")
        XCTAssertEqual(Measure.temperature(0, unit: .fahrenheit), "32.0°")
    }

    func testUnknownWeatherCode() {
        XCTAssertEqual(WeatherCode.symbol(code: 999, isDay: true), "questionmark")
        XCTAssertEqual(WeatherCode.symbol(code: nil, isDay: true), "questionmark")
        XCTAssertEqual(WeatherCode.label(code: 12345), String(localized: "不明"))
    }

    func testQualityFlags() {
        let normal = JMAParser.pair([0.0, 0] as [Any])
        XCTAssertEqual(normal.quality, .normal)
        XCTAssertEqual(normal.value, 0)
        let missing = JMAParser.pair([NSNull(), 5] as [Any])
        XCTAssertEqual(missing.quality, .missing)
        XCTAssertNil(missing.value)
        let unverified = JMAParser.pair([1.5, 4] as [Any])
        XCTAssertEqual(unverified.quality, .unverified)
        XCTAssertEqual(unverified.value, 1.5)
        XCTAssertEqual(JMAParser.pair(nil).quality, .missing)
        let short: [Any] = [12.0]
        XCTAssertEqual(JMAParser.pair(short).quality, .unverified)
    }

    func testObservationDoesNotJoinTenMinutesAway() {
        let hour = Date(timeIntervalSince1970: 1_700_000_000)
        let forecasts = [TimedValue(time: hour, value: 10), TimedValue(time: hour.addingTimeInterval(3600), value: 11)]
        let onHour = ObservationReading.empty(at: hour)
        var exact = onHour
        exact.temperature = Qualified(value: 8, quality: .normal, flag: 0)
        var later = ObservationReading.empty(at: hour.addingTimeInterval(600))
        later.temperature = Qualified(value: 99, quality: .normal, flag: 0)
        var unverified = ObservationReading.empty(at: hour.addingTimeInterval(3600))
        unverified.temperature = Qualified(value: 99, quality: .unverified, flag: 4)
        let pairs = Stats.pairObservations(forecasts: forecasts, readings: [exact, later, unverified], now: hour.addingTimeInterval(7200))
        XCTAssertEqual(pairs[0].observed, 8)
        XCTAssertNil(pairs[1].observed)
        let future = Stats.pairObservations(forecasts: [TimedValue(time: hour.addingTimeInterval(10_000), value: 1)], readings: [exact], now: hour)
        XCTAssertTrue(future.isEmpty)
    }

    func testErrorStats() {
        let stats = Stats.errors([
            PairSample(forecast: 10, observed: 9),
            PairSample(forecast: 12, observed: 12),
            PairSample(forecast: 14, observed: 16),
            PairSample(forecast: 1, observed: nil)
        ])
        XCTAssertEqual(stats.pairedCount, 3)
        XCTAssertEqual(stats.sampleCount, 4)
        XCTAssertEqual(stats.mae!, 1, accuracy: 0.0001)
        XCTAssertEqual(stats.bias!, -1.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(stats.missingRate!, 0.25, accuracy: 0.0001)
        XCTAssertEqual(stats.rmse!, (5.0 / 3.0).squareRoot(), accuracy: 0.0001)
        XCTAssertEqual(stats.maxAbsolute!, 2, accuracy: 0.0001)
        let empty = Stats.errors([])
        XCTAssertNil(empty.mae)
        XCTAssertNil(empty.bias)
    }

    func testMeanDeltaSkipsGaps() {
        let reference = [
            ComparisonPoint(time: Date(timeIntervalSince1970: 1), value: 10),
            ComparisonPoint(time: Date(timeIntervalSince1970: 2), value: 10),
            ComparisonPoint(time: Date(timeIntervalSince1970: 3), value: nil)
        ]
        let other = [
            ComparisonPoint(time: Date(timeIntervalSince1970: 1), value: 12),
            ComparisonPoint(time: Date(timeIntervalSince1970: 2), value: nil),
            ComparisonPoint(time: Date(timeIntervalSince1970: 4), value: 99)
        ]
        let delta = Stats.meanDelta(reference: reference, other: other)
        XCTAssertEqual(delta.count, 1)
        XCTAssertEqual(delta.mean!, 2, accuracy: 0.0001)
    }

    func testAllPrefecturesResolve() {
        XCTAssertEqual(RegionCatalog.japanesePrefectures.count, 47)
        for name in RegionCatalog.japanesePrefectures {
            let resolution = RegionCatalog.resolve(administrativeArea: name, locality: "", subLocality: "", countryCode: "JP")
            switch name {
            case "北海道":
                if case .choose(let offices) = resolution { XCTAssertEqual(offices.count, 8) } else { XCTFail(name) }
            case "鹿児島県":
                if case .choose(let offices) = resolution { XCTAssertEqual(offices.count, 2) } else { XCTFail(name) }
            case "沖縄県":
                if case .choose(let offices) = resolution { XCTAssertEqual(offices.count, 4) } else { XCTFail(name) }
            default:
                if case .unique = resolution {} else { XCTFail(name) }
            }
        }
        if case .unique(let tokyo) = RegionCatalog.resolve(administrativeArea: "Tokyo", locality: "", subLocality: "", countryCode: "JP") {
            XCTAssertEqual(tokyo.code, "130000")
        } else {
            XCTFail("Tokyo")
        }
        if case .unique(let sapporo) = RegionCatalog.resolve(administrativeArea: "北海道", locality: "札幌市", subLocality: "", countryCode: "JP") {
            XCTAssertEqual(sapporo.code, "016000")
        } else { XCTFail("Sapporo") }
        if case .unique(let amami) = RegionCatalog.resolve(administrativeArea: "鹿児島県", locality: "奄美市", subLocality: "", countryCode: "JP") {
            XCTAssertEqual(amami.code, "460040")
        } else { XCTFail("Amami") }
        if case .unique(let naha) = RegionCatalog.resolve(administrativeArea: "沖縄県", locality: "那覇市", subLocality: "", countryCode: "JP") {
            XCTAssertEqual(naha.code, "471000")
        } else { XCTFail("Naha") }
        if case .unique(let ishigaki) = RegionCatalog.resolve(administrativeArea: "沖縄県", locality: "石垣市", subLocality: "", countryCode: "JP") {
            XCTAssertEqual(ishigaki.code, "474000")
        } else { XCTFail("Ishigaki") }
        XCTAssertEqual(RegionCatalog.resolve(administrativeArea: "Île-de-France", locality: "Paris", subLocality: "", countryCode: "FR"), .outsideJapan)
    }

    func testJSTBoundary() throws {
        let evening = try XCTUnwrap(JMATime.parseISO("2026-12-07T14:30:00Z"))
        XCTAssertEqual(JMATime.fileStamp(evening), "20261207233000")
        XCTAssertEqual(JMATime.blockIDs(from: evening, through: evening), ["20261207_21"])
        let midnight = try XCTUnwrap(JMATime.parseISO("2026-12-08T00:10:00+09:00"))
        XCTAssertEqual(JMATime.fileStamp(midnight), "20261208001000")
        XCTAssertEqual(JMATime.blockIDs(from: midnight, through: midnight), ["20261208_00"])
    }

    func testOverviewKeepsParagraphs() throws {
        let json = """
        {"publishingOffice":"テスト気象台","reportDatetime":"2026-01-01T05:00:00+09:00","targetArea":"テスト区域","headlineText":"","text":"これはテスト専用の架空の概況です。\\n\\n実際の気象情報ではありません。"}
        """.data(using: .utf8)!
        let article = try XCTUnwrap(JMAParser.overview(json, officeCode: "000000", fetchedAt: Date()))
        XCTAssertTrue(article.text.contains("\n\n"))
        XCTAssertNil(article.headline)
        XCTAssertEqual(article.publishingOffice, "テスト気象台")
        XCTAssertNotNil(article.issuedAt)
    }

    func testForecastNullsAndShortArrays() throws {
        let json = """
        {"utc_offset_seconds":32400,"timezone":"Asia/Tokyo","current_units":{"temperature_2m":"°C"},
         "current":{"time":"2026-12-08T20:00","temperature_2m":0,"weather_code":999},
         "hourly":{"time":["2026-12-08T20:00","2026-12-08T21:00"],"temperature_2m":[1.0,null],"precipitation":[null]},
         "daily":{"time":["2026-12-08"],"temperature_2m_max":[5]}}
        """.data(using: .utf8)!
        let bundle = try XCTUnwrap(OpenMeteo.parseForecast(json, fetchedAt: Date(), modelID: "jma_seamless"))
        XCTAssertEqual(bundle.temperature, 0)
        XCTAssertEqual(bundle.hourly.count, 2)
        XCTAssertEqual(bundle.hourly[1].temperature, nil)
        XCTAssertNil(bundle.hourly[0].precipitation)
        XCTAssertTrue(bundle.notes.contains("array-length"))
        XCTAssertEqual(bundle.daily.count, 1)
    }

    func testWrongTemperatureUnitIsDropped() throws {
        let json = """
        {"utc_offset_seconds":0,"timezone":"UTC","current_units":{"temperature_2m":"°F"},
         "current":{"temperature_2m":50},"hourly":{"time":[]},"daily":{"time":[]}}
        """.data(using: .utf8)!
        let bundle = try XCTUnwrap(OpenMeteo.parseForecast(json, fetchedAt: Date(), modelID: nil))
        XCTAssertNil(bundle.temperature)
        XCTAssertTrue(bundle.notes.contains("temperature-unit"))
    }

    func testWarningsDoNotInventAllClear() throws {
        let json = """
        {"publishingOffice":"気象庁","reportDatetime":"2026-05-28T10:16:00+09:00","headlineText":"注意してください。",
         "areaTypes":[{"areas":[
            {"code":"130010","warnings":[{"status":"発表警報・注意報はなし"}]},
            {"code":"130020","warnings":[{"code":"15","status":"継続"}]},
            {"code":"130040","warnings":[{"code":"20","status":"解除"}]}
         ]}]}
        """.data(using: .utf8)!
        let bulletin = try XCTUnwrap(JMAParser.warnings(json, names: ["130020": "伊豆諸島北部"]))
        XCTAssertTrue(bulletin.parsed)
        XCTAssertEqual(bulletin.officialNoneCount, 1)
        XCTAssertEqual(bulletin.lines.filter(\.isActive).count, 1)
        XCTAssertEqual(bulletin.lines.filter(\.isLifted).count, 1)
        XCTAssertEqual(bulletin.lines.first?.name, "強風注意報")
        XCTAssertFalse(UserMessage.describe(HTTPFailure.status(404)).contains("警報なし"))
        XCTAssertNil(JMAParser.warnings(Data("[]".utf8), names: [:]))
    }

    func testCoordinateRoundingAndPreviousSeries() throws {
        XCTAssertEqual(Geo.roundedCoordinate(35.681236), "35.681")
        let url = try XCTUnwrap(OpenMeteo.forecastURL(latitude: 35.681236, longitude: 139.76789, model: "jma_seamless", days: 15))
        XCTAssertTrue(url.absoluteString.contains("latitude=35.681"))
        XCTAssertTrue(url.absoluteString.contains("longitude=139.768"))
        XCTAssertFalse(url.absoluteString.contains("35.681236"))
        let previous = """
        {"utc_offset_seconds":32400,"hourly":{"time":["2026-12-08T12:00"],"temperature_2m":[20],"temperature_2m_previous_day1":[18.5]}}
        """.data(using: .utf8)!
        let values = try XCTUnwrap(OpenMeteo.parsePrevious(previous))
        XCTAssertEqual(values.first?.value, 18.5)
        XCTAssertNil(OpenMeteo.parsePrevious(Data(#"{"hourly":{"time":["2026-12-08T12:00"],"temperature_2m":[20]}}"#.utf8)))
    }

    func testBrokenCacheIndex() {
        XCTAssertNil(CacheIndex.decode(Data("not-json".utf8)))
        let index = CacheIndex(items: [CacheRecord(key: "abc", bytes: 3, savedAt: Date(timeIntervalSince1970: 10), expiresAt: Date(timeIntervalSince1970: 20))])
        let data = try? JSONEncoder().encode(index)
        XCTAssertEqual(CacheIndex.decode(data ?? Data())?.items.first?.key, "abc")
    }

    func testChartGaps() {
        let segments = ChartSeries.segments(
            times: [Date(timeIntervalSince1970: 1), Date(timeIntervalSince1970: 2), Date(timeIntervalSince1970: 3)],
            values: [1, nil, 3]
        )
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].points.count, 1)
        XCTAssertEqual(segments[1].points.count, 1)
    }

    func testRetryStopsOnClientError() async throws {
        let transport = ScriptTransport(codes: [400])
        let client = HTTPClient(transport: transport, cache: MemoryCache())
        let url = try XCTUnwrap(URL(string: "https://example.com/item"))
        do {
            _ = try await client.get(url: url, ttl: 60, policy: .reload)
            XCTFail("expected status")
        } catch let error as HTTPFailure {
            XCTAssertEqual(error, .status(400))
        }
        let calls = await transport.calls
        XCTAssertEqual(calls, 1)
    }

    func testJMAProbabilityStaysMissingUntilAnotherModelProvidesIt() throws {
        let json = """
        {"utc_offset_seconds":32400,"timezone":"Asia/Tokyo","hourly":{"time":["2026-12-08T21:00","2026-12-08T22:00"],"precipitation_probability":[null,null],"precipitation":[1.2,0]},"daily":{"time":["2026-12-08"],"precipitation_probability_max":[null]}}
        """.data(using: .utf8)!
        let bundle = try XCTUnwrap(OpenMeteo.parseForecast(json, fetchedAt: Date(), modelID: "jma_seamless"))
        XCTAssertNil(bundle.hourly[0].precipitationProbability)
        XCTAssertEqual(bundle.hourly[0].precipitation, 1.2)
        XCTAssertNil(bundle.daily[0].precipitationProbability)

        let other = """
        {"utc_offset_seconds":32400,"timezone":"Asia/Tokyo","hourly":{"time":["2026-12-08T21:00","2026-12-08T22:00"],"precipitation_probability":[80,0]},"daily":{"time":["2026-12-08"],"precipitation_probability_max":[80]}}
        """.data(using: .utf8)!
        let chance = try XCTUnwrap(OpenMeteo.parseForecast(other, fetchedAt: Date(), modelID: "ecmwf_ifs025"))
        XCTAssertEqual(ChanceMatch.probability(at: bundle.hourly[0].time, hours: chance.hourly), 80)
        XCTAssertEqual(ChanceMatch.dailyMaximum(on: bundle.daily[0].time, zone: TimeZone(secondsFromGMT: 9 * 3600)!, days: chance.daily, hours: chance.hourly), 80)
        let url = try XCTUnwrap(OpenMeteo.probabilityURL(latitude: 35.681, longitude: 139.767, days: 15))
        XCTAssertTrue(url.absoluteString.contains("models=ecmwf_ifs025"))
        XCTAssertTrue(url.absoluteString.contains("precipitation_probability"))
        XCTAssertFalse(url.absoluteString.contains("jma_seamless"))
    }

    func testSpreadDoesNotCallAgreementSkill() {
        let hour = Date(timeIntervalSince1970: 1_700_000_000)
        let tight = [
            ComparisonSeries(id: "a", points: [ComparisonPoint(time: hour, value: 10)]),
            ComparisonSeries(id: "b", points: [ComparisonPoint(time: hour, value: 10.2)])
        ]
        let wide = [
            ComparisonSeries(id: "a", points: [ComparisonPoint(time: hour, value: 10)]),
            ComparisonSeries(id: "b", points: [ComparisonPoint(time: hour, value: 14)])
        ]
        let close = ForecastSpread.sentence(ForecastSpread.summarize(tight), metric: .temperature)
        let open = ForecastSpread.sentence(ForecastSpread.summarize(wide), metric: .temperature)
        XCTAssertTrue(close?.contains("当たるという意味ではありません") == true)
        XCTAssertTrue(open?.contains("当たらないという意味ではありません") == true)
        XCTAssertNil(ForecastSpread.sentence(ForecastSpread.summarize([]), metric: .temperature))
        XCTAssertEqual(WeatherInsight.shift(todayHigh: 10, tomorrowHigh: 14), "明日の最高は、今日より4.0℃高くなりそうです。")
        XCTAssertNil(WeatherInsight.shift(todayHigh: nil, tomorrowHigh: 14))
        XCTAssertNil(WeatherInsight.windLater(current: 9, upcoming: [12, 12]))
    }

    func testEvolutionKeepsEarlierForecast() throws {
        let json = """
        {"utc_offset_seconds":32400,"hourly":{"time":["2026-12-09T15:00"],"temperature_2m":[10],"temperature_2m_previous_day1":[11],"temperature_2m_previous_day3":[14],"temperature_2m_previous_day7":[null]}}
        """.data(using: .utf8)!
        let bundle = try XCTUnwrap(OpenMeteo.parseEvolution(json, modelID: "jma_seamless", fetchedAt: Date()))
        let valid = try XCTUnwrap(bundle.samples.first { $0.leadDays == 0 }?.valid)
        XCTAssertEqual(bundle.samples.first { $0.leadDays == 3 }?.value, 14)
        XCTAssertNil(bundle.samples.first { $0.leadDays == 7 }?.value)
        XCTAssertEqual(EvolutionStory.temperature(latest: 10, earlier: 14, leadDays: 3, when: "明日15時"), "明日15時の気温は、3日前の予報より4.0℃低くなっています。")
        let zone = TimeZone(secondsFromGMT: 9 * 3600)!
        let now = valid.addingTimeInterval(-24 * 3600)
        XCTAssertEqual(EvolutionStory.target(dayOffset: 1, zone: zone, samples: bundle.samples, now: now), valid)
    }

    func testRainSignalDoesNotTreatMissingAsDry() {
        XCTAssertNil(RainSignal.weight(probability: nil, amount: nil))
        XCTAssertEqual(RainSignal.weight(probability: 0, amount: nil) ?? -1, 0)
        XCTAssertEqual(RainSignal.weight(probability: 40, amount: nil) ?? -1, 0.4, accuracy: 0.001)
        XCTAssertGreaterThan(RainSignal.weight(probability: nil, amount: 1) ?? 0, 0)
    }

    func testInsightUsesOnlyKnownWeather() {
        XCTAssertEqual(WeatherInsight.sentence(code: 63, temperature: 12, apparent: 11, wind: 3, overnightLow: 8, rainLater: false), "いまは雨です。")
        XCTAssertEqual(WeatherInsight.sentence(code: 1, temperature: 20, apparent: 19, wind: 3, overnightLow: 16, rainLater: false), "今日は過ごしやすい陽気です。")
        XCTAssertEqual(WeatherInsight.sentence(code: 1, temperature: 20, apparent: 19, wind: 3, overnightLow: 16, rainLater: true), "このあと、雨の可能性が高まっています。")
        XCTAssertNil(WeatherInsight.sentence(code: nil, temperature: nil, apparent: nil, wind: nil, overnightLow: nil, rainLater: false))
        XCTAssertFalse(WeatherInsight.rainLater([HourPoint(time: Date(), temperature: 10, apparent: nil, humidity: nil, dewPoint: nil, code: 1, precipitationProbability: 10, precipitation: 0, windSpeed: nil, windDirection: nil, gust: nil, pressureMSL: nil, surfacePressure: nil, visibility: nil, uvIndex: nil, snowDepth: nil, cloudCover: nil)]))
    }

    func testRadarFramesKeepObservationAndUseUTC() throws {
        let past = """
        [{"basetime":"20261208123500","validtime":"20261208123500","elements":["hrpns","hrpns_nd"]},
         {"basetime":"20261208123000","validtime":"20261208123000","elements":["liden"]}]
        """.data(using: .utf8)!
        let ahead = """
        [{"basetime":"20261208123500","validtime":"20261208124000","elements":["hrpns"]},
         {"basetime":"20261208123500","validtime":"20261208123500","elements":["hrpns"]}]
        """.data(using: .utf8)!
        let frames = RadarParser.merge(observation: RadarParser.frames(from: past), forecast: RadarParser.frames(from: ahead))
        XCTAssertEqual(frames.map(\.validtime), ["20261208123500", "20261208124000"])
        XCTAssertFalse(frames[0].isForecast)
        XCTAssertTrue(frames[1].isForecast)
        XCTAssertEqual(frames[0].basetime, "20261208123500")
        let utc = try XCTUnwrap(JMATime.parseUTCKey("20261208123500"))
        let tokyo = try XCTUnwrap(JMATime.parseKey("20261208213500"))
        XCTAssertEqual(utc, tokyo)
        let tile = try XCTUnwrap(RadarTiles.tile(basetime: "20261208123500", validtime: "20261208124000", z: 8, x: 227, y: 100))
        XCTAssertEqual(
            tile.absoluteString,
            "https://www.jma.go.jp/bosai/jmatile/data/nowc/20261208123500/none/20261208124000/surf/hrpns/8/227/100.png"
        )
        XCTAssertNil(RadarTiles.tile(basetime: "bad", validtime: "20261208124000", z: 8, x: 1, y: 1))
    }

    private func place(_ name: String, zone: TimeZone) -> Place {
        Place(
            id: UUID(), name: name, detail: "", latitude: 35, longitude: 139,
            timeZoneID: zone.identifier, countryCode: "JP", administrativeArea: "東京都",
            locality: name, isCurrentLocation: false, officeCode: "", altitudeMeters: nil, altitudeAccuracy: nil
        )
    }

    private func hour(_ time: Date, temperature: Double?, probability: Double?, gust: Double?) -> HourPoint {
        HourPoint(
            time: time, temperature: temperature, apparent: temperature, humidity: nil, dewPoint: nil,
            code: nil, precipitationProbability: probability, precipitation: 0.2, windSpeed: 3, windDirection: nil,
            gust: gust, pressureMSL: nil, surfacePressure: nil, visibility: nil, uvIndex: nil, snowDepth: nil, cloudCover: nil
        )
    }

    private func dayPoint(_ time: Date, maximum: Double, minimum: Double) -> DayPoint {
        DayPoint(
            time: time, code: nil, maximum: maximum, minimum: minimum, precipitationSum: 1,
            precipitationProbability: nil, windMax: nil, gustMax: nil, sunrise: time, sunset: time, uvMax: nil
        )
    }

    private func forecastBundle(current: Double?, hourly: [HourPoint], daily: [DayPoint]) -> ForecastBundle {
        ForecastBundle(
            timeZoneID: "Asia/Tokyo", utcOffsetSeconds: 32400, modelID: "jma_seamless", fetchedAt: Date(),
            currentTime: hourly.first?.time, temperature: current, apparent: current, humidity: nil, code: nil,
            isDay: true, precipitation: 0, rain: nil, showers: nil, snowfall: nil, pressureMSL: nil,
            surfacePressure: nil, windSpeed: 2, windDirection: nil, gust: 4, cloudCover: nil, hourly: hourly,
            daily: daily, notes: []
        )
    }

    private func air(_ aqi: Double) -> AirReading {
        AirReading(fetchedAt: Date(), validAt: Date(), pm25: nil, pm10: nil, usAQI: aqi, europeanAQI: nil, pollen: [:])
    }
}

actor ScriptTransport: HTTPTransport {
    var codes: [Int]
    private(set) var calls = 0

    init(codes: [Int]) { self.codes = codes }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        calls += 1
        let code = codes.isEmpty ? 500 : codes.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        return (Data("{}".utf8), response)
    }
}
