import SwiftData
import UIKit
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

    func testHimawariKeepsTenMinuteJapanTimes() throws {
        let json = """
        [{"basetime":"20261208154500","validtime":"20261208154500"},{"basetime":"20261208154730","validtime":"20261208154730"},{"basetime":"20261208155000","validtime":"20261208155000"}]
        """.data(using: .utf8)!
        let frames = HimawariParser.frames(from: json)
        XCTAssertEqual(frames.map(\.basetime), ["20261208155000"])
        let tile = try XCTUnwrap(HimawariTiles.tile(time: "20261208155000", band: .infrared, z: 6, x: 56, y: 25))
        XCTAssertEqual(tile.absoluteString, "https://www.jma.go.jp/bosai/himawari/data/satimg/20261208155000/jp/20261208155000/B13/TBB/6/56/25.jpg")
        let visible = try XCTUnwrap(HimawariTiles.tile(time: "20261208155000", band: .visible, z: 6, x: 56, y: 25))
        XCTAssertTrue(visible.absoluteString.hasSuffix("/B03/ALBD/6/56/25.jpg"))
        let color = try XCTUnwrap(HimawariTiles.tile(time: "20261208155000", band: .color, z: 6, x: 56, y: 25))
        XCTAssertTrue(color.absoluteString.contains("/REP/ETC/6/56/25.jpg"))
        XCTAssertNil(HimawariTiles.tile(time: "20261208155000", band: .visible, z: 5, x: 1, y: 1))
    }

    func testDailyComparisonKeepsNullDays() throws {
        let json = """
        {"utc_offset_seconds":32400,"daily_units":{"temperature_2m_max":"°C"},"daily":{"time":["2026-12-09","2026-12-10","2026-12-11"],"temperature_2m_max_jma_msm":[12.6,8.3,null],"temperature_2m_max_jma_gsm":[13.9,10.9,13.0],"temperature_2m_max_icon_global":[null,null,null]}}
        """.data(using: .utf8)!
        let bundle = try XCTUnwrap(OpenMeteo.parseComparison(json, metric: .high, fetchedAt: Date()))
        let msm = try XCTUnwrap(bundle.series.first { $0.id == "jma_msm" })
        XCTAssertEqual(msm.points.map(\.value), [12.6, 8.3, nil])
        XCTAssertEqual(bundle.series.first { $0.id == "jma_gsm" }?.points.map(\.value), [13.9, 10.9, 13.0])
        XCTAssertTrue(bundle.missing.contains("icon_global"))
        XCTAssertTrue(bundle.missing.contains("ecmwf_ifs025"))
        let url = try XCTUnwrap(OpenMeteo.comparisonURL(latitude: 35.681, longitude: 139.767, metric: .low, days: 3))
        XCTAssertTrue(url.query?.contains("daily=temperature_2m_min") == true)
        XCTAssertFalse(url.query?.contains("hourly=") == true)
        let fahrenheit = """
        {"utc_offset_seconds":0,"daily_units":{"temperature_2m_max":"°F"},"daily":{"time":["2026-12-09"],"temperature_2m_max_jma_msm":[55]}}
        """.data(using: .utf8)!
        XCTAssertNil(OpenMeteo.parseComparison(fahrenheit, metric: .high, fetchedAt: Date()))
    }

    func testWarningProbabilityKeepsOriginalWords() throws {
        let json = """
        [{"reportDatetime":"2026-05-28T11:00:00+09:00","publishingOffice":"気象庁","timeSeries":[{"timeDefines":["2026-05-29T00:00:00+09:00"],"areas":[{"code":"130010","properties":[{"type":"雨の警報級の可能性","probabilities":["高"]},{"type":"雪の警報級の可能性","probabilities":["なし"]},{"type":"風（風雪）の警報級の可能性","probabilities":[""]},{"type":"２４時間最大雨量","probabilities":["50"]}]}]}]}]
        """.data(using: .utf8)!
        let now = try XCTUnwrap(JMATime.parseISO("2026-12-09T01:00:00+09:00"))
        let bulletin = try XCTUnwrap(WarningProbabilityParser.bulletin(json, names: ["130010": "東京"], now: now))
        XCTAssertTrue(bulletin.isStale)
        XCTAssertEqual(bulletin.officeName, "気象庁")
        XCTAssertEqual(bulletin.notable.map(\.value), ["高"])
        XCTAssertEqual(bulletin.notable.first?.area, "東京")
        XCTAssertEqual(bulletin.notable.first?.kind, "雨の警報級の可能性")
        XCTAssertEqual(bulletin.noneCount, 1)
        XCTAssertEqual(bulletin.unreadCount, 0)
        XCTAssertNil(WarningProbabilityParser.bulletin(Data("{}".utf8), names: [:], now: now))
        let empty = try XCTUnwrap(WarningProbabilityParser.bulletin(Data("[]".utf8), names: [:], now: now))
        XCTAssertTrue(empty.notable.isEmpty)
        XCTAssertEqual(empty.noneCount, 0)
    }

    func testWeatherChartUsesTheLatestColorFile() throws {
        let json = """
        {"near":{"now":["older.png","20261208140430_0_Z__C_010000_20261208120000_MET_CHT.png"]}}
        """.data(using: .utf8)!
        let picked = try XCTUnwrap(WeatherChartParser.latestJapanColor(from: json))
        XCTAssertEqual(picked.filename, "20261208140430_0_Z__C_010000_20261208120000_MET_CHT.png")
        XCTAssertEqual(picked.reference, JMATime.parseUTCKey("20261208120000"))
        XCTAssertNil(WeatherChartParser.latestJapanColor(from: Data("[]".utf8)))
        XCTAssertNil(WeatherChartParser.latestJapanColor(from: Data("{\"near\":{\"now\":[\"../secret.png\"]}}".utf8)))
    }

    func testForecastChartsAddADayOrTwoToTheReference() throws {
        let json = """
        {"near":{"now":["older.png","20261209051030_0_Z__C_010000_20261209030000_MET_x.png"],"ft24":["old.png","20261208190300_0_Z__C_010000_20261208120000_MET_JCIfsas24.png"],"ft48":["20261208192200_0_Z__C_010000_20261208120000_MET_JCIfsas48.png"]}}
        """.data(using: .utf8)!
        let picks = WeatherChartParser.japanColor(from: json)
        XCTAssertEqual(picks.map(\.kind), [.analysis, .forecast24, .forecast48])
        XCTAssertEqual(picks.map(\.filename), [
            "20261209051030_0_Z__C_010000_20261209030000_MET_x.png",
            "20261208190300_0_Z__C_010000_20261208120000_MET_JCIfsas24.png",
            "20261208192200_0_Z__C_010000_20261208120000_MET_JCIfsas48.png"
        ])
        let reference = try XCTUnwrap(JMATime.parseUTCKey("20261208120000"))
        let day = SurfaceChart(image: Data(), reference: reference, filename: picks[1].filename, kind: .forecast24)
        let two = SurfaceChart(image: Data(), reference: reference, filename: picks[2].filename, kind: .forecast48)
        XCTAssertEqual(day.valid, JMATime.parseUTCKey("20261209120000"))
        XCTAssertEqual(two.valid, JMATime.parseUTCKey("20261210120000"))
        let analysis = SurfaceChart(image: Data(), reference: reference, filename: "a.png", kind: .analysis)
        XCTAssertEqual(analysis.valid, reference)
        let unsafe = """
        {"near":{"now":["kept.png"],"ft24":["also.png","../secret.png"],"ft48":["nested/hidden.png"]}}
        """.data(using: .utf8)!
        XCTAssertEqual(WeatherChartParser.japanColor(from: unsafe).map(\.kind), [.analysis])
        XCTAssertTrue(WeatherChartParser.japanColor(from: Data("[]".utf8)).isEmpty)
    }

    func testSeasonBulletinKeepsNationalText() throws {
        let json = """
        {"publishingOffice":"気象庁","reportDatetime":"2026-12-03T14:30:00+09:00","headlineText":"　見出し","targetDuration":"P1M","metInfos":[{"duration":"P1M","termName":"向こう１か月","items":[{"areaCode":"010000","areaName":"全国","feature":{"situation":"　本文"}},{"areaCode":"020200","areaName":"東日本","feature":{"situation":"地方は出さない"}}]}],"timeInfos":[{"areaCode":"010000","areaName":"全国","feature":{"elements":[{"kind":"気温","texts":[{"text":"１週目は高い確率８０％です。"}]}]}}],"additionalInfos":[{"target":"１か月予報","text":"次回は１２月１０日"},{"target":"３か月予報","text":"別の予告"}]}
        """.data(using: .utf8)!
        let bulletin = try XCTUnwrap(SeasonParser.bulletin(json))
        XCTAssertEqual(bulletin.term, "向こう１か月")
        XCTAssertEqual(bulletin.headline, "　見出し")
        XCTAssertEqual(bulletin.situation, "　本文")
        XCTAssertEqual(bulletin.lines.map(\.text), ["１週目は高い確率８０％です。"])
        XCTAssertEqual(bulletin.nextNote, "次回は１２月１０日")
        XCTAssertNil(SeasonParser.bulletin(Data("{}".utf8)))
        XCTAssertNil(SeasonParser.bulletin(Data("{\"targetDuration\":\"P1M\"}".utf8)))
    }

    func testDustChartPrefersTheLatestAnalysis() throws {
        let script = """
        var imgFcst = new Array();
        imgFcst[i++] = "202612090600";
        imgFcst[i++] = "202612090300";
        var imgAnly = new Array();
        imgAnly[n++] = "202612082100";
        imgAnly[n++] = "202612081800";
        """
        let now = try XCTUnwrap(JMATime.parseKey("20261209064500"))
        let picked = try XCTUnwrap(DustChartParser.selection(from: script, now: now))
        XCTAssertEqual(picked.kind, .analysis)
        XCTAssertEqual(picked.stamp, "202612082100")
        let url = try XCTUnwrap(DustChartParser.imageURL(stamp: picked.stamp))
        XCTAssertEqual(url.absoluteString, "https://www.data.jma.go.jp/env/kosa/fcst/img/surf/jp/202612082100_kosafcst-s_jp_jp.png")
        let early = try XCTUnwrap(JMATime.parseKey("20261208000000"))
        let forecastOnly = """
        var imgFcst = new Array();
        imgFcst[i++] = "202612090600";
        var imgAnly = new Array();
        """
        let forecast = try XCTUnwrap(DustChartParser.selection(from: forecastOnly, now: early))
        XCTAssertEqual(forecast.kind, .forecast)
        XCTAssertEqual(forecast.stamp, "202612090600")
        XCTAssertNil(DustChartParser.imageURL(stamp: "../secret"))
    }

    func testTyphoonEmptyListIsNotAFailure() throws {
        let empty = try XCTUnwrap(TyphoonParser.status(from: Data("[]".utf8)))
        XCTAssertTrue(empty.isEmptyList)
        XCTAssertTrue(empty.numbers.isEmpty)
        let named = try XCTUnwrap(TyphoonParser.status(from: Data("[{\"typhoonNumber\":\"2412\"},{}]".utf8)))
        XCTAssertEqual(named.numbers, ["2412"])
        XCTAssertEqual(named.unreadCount, 1)
        XCTAssertFalse(named.isEmptyList)
        XCTAssertNil(TyphoonParser.status(from: Data("{}".utf8)))
    }

    func testPastTyphoonTracksKeepBothStages() throws {
        let json = """
        [{"tropicalCyclone":"TC2601","typhoonNumber":"2601","count":1,"track1":{"preTyphoon":[[8.8,131.7],[9.2,131.5]],"typhoon":[[9.9,128.9]]}},
         {"tropicalCyclone":"TC2614","typhoonNumber":2614,"count":2,"track1":{"preTyphoon":[[1,120]],"typhoon":[]},"track2":{"typhoon":[[2,121],[3,122]]}},
         {"tropicalCyclone":"TC2613","typhoonNumber":null,"count":1,"track1":{"preTyphoon":[[10,140],[11,141]],"typhoon":[]}},
         {"tropicalCyclone":"","count":1},
         {"tropicalCyclone":"TC9999","count":1,"track1":{"typhoon":[[91,10],[10,10]]}}]
        """.data(using: .utf8)!
        let routes = try XCTUnwrap(TyphoonParser.routes(from: json))
        XCTAssertEqual(routes.routes.map(\.cyclone), ["TC2601", "TC2614", "TC2613"])
        XCTAssertEqual(routes.routes.map(\.number), ["2601", "2614", nil])
        let named = routes.routes[0]
        XCTAssertEqual(named.lines.map(\.stage), [.preTyphoon])
        XCTAssertEqual(named.lines[0].points.count, 2)
        let split = routes.routes[1]
        XCTAssertEqual(split.lines.map(\.track), [2])
        XCTAssertEqual(split.lines[0].stage, .typhoon)
        XCTAssertEqual(routes.unreadCount, 2)
        XCTAssertFalse(routes.isEmptyList)
        let empty = try XCTUnwrap(TyphoonParser.routes(from: Data("[]".utf8)))
        XCTAssertTrue(empty.isEmptyList)
        XCTAssertNil(TyphoonParser.routes(from: Data("{}".utf8)))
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

    func testWarningTimelineKeepsOfficialLevels() throws {
        let json = """
        {"publishingOffice":"気象庁","reportDatetime":"2026-12-09T17:00:00+09:00","timeSeries":[{
          "timeDefines":[
            {"dateTime":"2026-12-09T18:00:00+09:00","duration":"PT3H"},
            {"dateTime":"2026-12-09T21:00:00+09:00","duration":"PX"},
            {"dateTime":"2026-12-10T00:00:00+09:00","duration":"PT3H"},
            {"dateTime":"2026-12-10T03:00:00+09:00","duration":"PT3H"}
          ],
          "class20Items":[
            {"areaCode":"1310100","kinds":[
              {"significancyParts":[{"type":"大雨浸水危険度","locals":[{"codes":["11","41","20","20"]}]}]},
              {"significancyParts":[{"type":"雪危険度","locals":[{"codes":["30","01","01","00"]}]}]},
              {"significancyParts":[{"type":"波危険度","locals":[
                {"areaName":"陸上","codes":["20","01","01","01"]},
                {"areaName":"海上","codes":["01","01","01","01"]}
              ]}]},
              {"significancyParts":[{"type":"霜危険度","locals":[{"codes":["51","00","00","00"]}]}]}
            ]},
            {"areaCode":"1310200","kinds":[
              {"significancyParts":[{"type":"雷危険度","locals":[{"codes":["41","41","41","41"]}]}]}
            ]}
          ]
        }]}
        """.data(using: .utf8)!
        let outlook = try XCTUnwrap(WarningTimeline.outlook(json, areaCode: "1310100"))
        XCTAssertTrue(outlook.areaListed)
        XCTAssertTrue(outlook.sawComparableCode)
        XCTAssertEqual(outlook.publishingOffice, "気象庁")
        XCTAssertEqual(outlook.bands.map(\.label), ["大雨", "大雪", "波浪・陸上", "霜"])
        XCTAssertEqual(outlook.bands.map(\.level), [.advisory, .warning, .advisory, .imminent])
        let rain = outlook.bands[0]
        XCTAssertEqual(WarningTimeline.span(from: rain.start, to: rain.end), "10日 0–6時")
        XCTAssertEqual(WarningTimeline.span(from: outlook.bands[1].start, to: outlook.bands[1].end), "9日 18–21時")
        XCTAssertEqual(outlook.bands.map(\.label).contains("波浪・海上"), false)
        XCTAssertEqual(outlook.bands.map(\.label).contains("雷"), false)
        let quiet = """
        {"timeSeries":[{"timeDefines":[{"dateTime":"2026-12-09T18:00:00+09:00","duration":"PT3H"}],
          "class20Items":[{"areaCode":"1310100","kinds":[
            {"significancyParts":[{"type":"大雨浸水危険度","locals":[{"codes":["11"]}]}]}
          ]}]}]}
        """.data(using: .utf8)!
        let calm = try XCTUnwrap(WarningTimeline.outlook(quiet, areaCode: "1310100"))
        XCTAssertTrue(calm.sawComparableCode)
        XCTAssertTrue(calm.bands.isEmpty)
        let missing = """
        {"timeSeries":[{"timeDefines":[{"dateTime":"2026-12-09T18:00:00+09:00","duration":"PT3H"}],
          "class20Items":[{"areaCode":"1310100","kinds":[
            {"significancyParts":[{"type":"風危険度","locals":[{"codes":["00"]}]}]}
          ]}]}]}
        """.data(using: .utf8)!
        let blank = try XCTUnwrap(WarningTimeline.outlook(missing, areaCode: "1310100"))
        XCTAssertTrue(blank.areaListed)
        XCTAssertFalse(blank.sawComparableCode)
        XCTAssertTrue(blank.bands.isEmpty)
        let absent = try XCTUnwrap(WarningTimeline.outlook(json, areaCode: "1310300"))
        XCTAssertFalse(absent.areaListed)
        XCTAssertNil(WarningTimeline.outlook(Data("[]".utf8), areaCode: "1310100"))
        XCTAssertNil(WarningTimeline.timelineURL(office: "../130000"))
        XCTAssertEqual(
            WarningTimeline.timelineURL(office: "130000")?.absoluteString,
            "https://www.jma.go.jp/bosai/warning_timeline/data/130000.json"
        )
        XCTAssertTrue(WarningTimeline.pageURL(areaCode: "1310100").absoluteString.contains("area_type=class20s"))
        XCTAssertTrue(WarningTimeline.pageURL(areaCode: "1310100").absoluteString.contains("area_code=1310100"))
        XCTAssertFalse(WarningTimeline.pageURL(areaCode: "../1310100").absoluteString.contains("area_code"))
        let catalog = """
        {"offices":{"130000":{"name":"東京都"}},
         "class10s":{"130010":{"parent":"130000"},"130040":{"parent":"130000"}},
         "class15s":{"130011":{"parent":"130010"}},
         "class20s":{"1310100":{"parent":"130011"},"1342100":{"parent":"130040"},"9999999":{"parent":"../130000"}}}
        """.data(using: .utf8)!
        XCTAssertEqual(WarningTimeline.officeCode(class20: "1310100", areaCatalog: catalog), "130000")
        XCTAssertEqual(WarningTimeline.officeCode(class20: "1342100", areaCatalog: catalog), "130000")
        XCTAssertNil(WarningTimeline.officeCode(class20: "9999999", areaCatalog: catalog))
        let bounds = """
        {"1310100":{"name":"千代田区","ne":[2,2],"sw":[0,0]},
         "../1310100":{"name":"抜け道","ne":[2,2],"sw":[0,0]},
         "1310200":{"name":"逆","ne":[0,0],"sw":[2,2]}}
        """.data(using: .utf8)!
        let boxes = WarningTimeline.boxes(bounds)
        XCTAssertEqual(boxes.map(\.code), ["1310100"])
        let squareText = """
        {"type":"FeatureCollection","features":[{"type":"Feature","properties":{"code":"1310100","name":"千代田区"},
          "geometry":{"type":"Polygon","coordinates":[[[0,0],[2,0],[2,2],[0,2],[0,0]],[[0.4,0.4],[0.6,0.4],[0.6,0.6],[0.4,0.6],[0.4,0.4]]]}}]}
        """
        let square = Data(squareText.utf8)
        XCTAssertEqual(
            WarningTimeline.pick(latitude: 1, longitude: 1, boxes: boxes, polygons: ["1310100": square]),
            .one(code: "1310100", name: "千代田区")
        )
        XCTAssertEqual(
            WarningTimeline.pick(latitude: 0.5, longitude: 0.5, boxes: boxes, polygons: ["1310100": square]),
            .none
        )
        XCTAssertEqual(
            WarningTimeline.pick(latitude: 1, longitude: 1, boxes: boxes, polygons: [:]),
            .incomplete
        )
        let other = Data(squareText.replacingOccurrences(of: "1310100", with: "1310200").utf8)
        let two = boxes + [WarningTimeline.Box(code: "1310200", name: "中央区", south: 0, west: 0, north: 2, east: 2)]
        XCTAssertEqual(
            WarningTimeline.pick(latitude: 1, longitude: 1, boxes: two, polygons: ["1310100": square, "1310200": other]),
            .ambiguous
        )
        let evening = try XCTUnwrap(JMATime.parseISO("2026-12-09T21:00:00+09:00"))
        let midnight = try XCTUnwrap(JMATime.parseISO("2026-12-10T00:00:00+09:00"))
        XCTAssertEqual(WarningTimeline.span(from: evening, to: midnight), "9日 21–24時")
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
        XCTAssertEqual(
            RadarZoom.native(z: 7, x: 113, y: 50, maxNativeZoom: 10),
            RadarZoom.Native(z: 6, x: 56, y: 25, span: 2)
        )
        XCTAssertEqual(
            RadarZoom.native(z: 8, x: 227, y: 100, maxNativeZoom: 10),
            RadarZoom.Native(z: 8, x: 227, y: 100, span: 1)
        )
        XCTAssertEqual(
            RadarZoom.native(z: 12, x: 3636, y: 1612, maxNativeZoom: 10),
            RadarZoom.Native(z: 10, x: 909, y: 403, span: 4)
        )
        XCTAssertEqual(
            RadarZoom.native(z: 9, x: 455, y: 201, maxNativeZoom: 9),
            RadarZoom.Native(z: 8, x: 227, y: 100, span: 2)
        )
        XCTAssertNil(RadarZoom.native(z: 3, x: 1, y: 1, maxNativeZoom: 10))
        let half = try XCTUnwrap(RadarZoom.slice(z: 6, x: 56, y: 25, maxNativeZoom: 10, doubled: true))
        XCTAssertEqual(half, RadarZoom.Slice(z: 6, x: 28, y: 12, originX: 0, originY: 256, length: 256))
        let odd = try XCTUnwrap(RadarZoom.slice(z: 7, x: 113, y: 50, maxNativeZoom: 10, doubled: true))
        XCTAssertEqual(odd, RadarZoom.Slice(z: 6, x: 28, y: 12, originX: 128, originY: 256, length: 128))
        let estimateURL = try XCTUnwrap(SuikeiLayer.weather.tile(basetime: "20261209060000", validtime: "20261209060000", z: half.z, x: half.x, y: half.y))
        XCTAssertEqual(
            estimateURL.absoluteString,
            "https://www.jma.go.jp/bosai/jmatile/data/suikeikishou/20261209060000/none/20261209060000/surf/wthr/6/28/12.png"
        )
        XCTAssertNil(SuikeiLayer.weather.tile(basetime: "20261209060000", validtime: "20261209060000", z: 7, x: 28, y: 12))
        let right = try XCTUnwrap(RadarTileImage.png(from: Self.wideImage().pngData()!, slice: half))
        let leftColor = try XCTUnwrap(Self.pixel(in: right, atX: 128, y: 128))
        XCTAssertGreaterThan(leftColor.red, 0.8)
        XCTAssertLessThan(leftColor.blue, 0.2)
        let cropped = try XCTUnwrap(RadarTileImage.png(
            from: Self.halfImage().pngData()!,
            native: RadarZoom.Native(z: 6, x: 0, y: 0, span: 2),
            x: 1,
            y: 0
        ))
        let color = try XCTUnwrap(Self.pixel(in: cropped, atX: 128, y: 128))
        XCTAssertGreaterThan(color.blue, 0.8)
        XCTAssertLessThan(color.red, 0.2)
    }

    private static func wideImage() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format)
        return renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 512))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 256, y: 0, width: 256, height: 512))
        }
    }

    private static func halfImage() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format)
        return renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 128, height: 256))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 128, y: 0, width: 128, height: 256))
        }
    }

    private static func pixel(in data: Data, atX x: Int, y: Int) -> (red: CGFloat, blue: CGFloat)? {
        guard let image = UIImage(data: data)?.cgImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.translateBy(x: -CGFloat(x), y: -CGFloat(y))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (CGFloat(pixel[0]) / 255, CGFloat(pixel[2]) / 255)
    }

    func testThunderAndTornadoUseTheNamedNowcastTiles() throws {
        let list = """
        [{"basetime":"20261208224000","validtime":"20261208224000","elements":["thns","trns","liden"]},
         {"basetime":"20261209014000","validtime":"20261209024000","elements":["thns","trns"]},
         {"basetime":"20261209014000","validtime":"20261209015000","elements":["liden"]}]
        """.data(using: .utf8)!
        let thunder = RadarParser.frames(from: list, kind: .thunder)
        XCTAssertEqual(thunder.map(\.validtime), ["20261208224000", "20261209024000"])
        XCTAssertFalse(thunder[0].isForecast)
        XCTAssertTrue(thunder[1].isForecast)
        XCTAssertEqual(RadarParser.frames(from: list, kind: .tornado).count, 2)
        XCTAssertTrue(RadarParser.frames(from: list, kind: .rain).isEmpty)
        let tile = try XCTUnwrap(RadarTiles.tile(basetime: "20261208224000", validtime: "20261208224000", z: 9, x: 454, y: 201, kind: .thunder))
        XCTAssertEqual(
            tile.absoluteString,
            "https://www.jma.go.jp/bosai/jmatile/data/nowc/20261208224000/none/20261208224000/surf/thns/9/454/201.png"
        )
        XCTAssertNil(RadarTiles.tile(basetime: "20261208224000", validtime: "20261208224000", z: 10, x: 1, y: 1, kind: .thunder))
        XCTAssertNil(RadarTiles.tile(basetime: "20261208224000", validtime: "20261208224000", z: 10, x: 1, y: 1, kind: .tornado))
        let rain = try XCTUnwrap(RadarTiles.tile(basetime: "20261208224000", validtime: "20261208224000", z: 10, x: 1, y: 1))
        XCTAssertTrue(rain.absoluteString.hasSuffix("/hrpns/10/1/1.png"))
    }

    func testShortRainAndSnowUseTheirOwnTileRoots() throws {
        let list = """
        [{"basetime":"20261208133000","validtime":"20261208133000","elements":["rasrf"]},
         {"basetime":"20261209010000","validtime":"20261209160000","elements":["rasrf","snowf03h"]},
         {"basetime":"20261208010000","validtime":"20261208010000","elements":["snowd"]}]
        """.data(using: .utf8)!
        let rain = RadarParser.frames(from: list, element: ExtraMap.shortRain.element)
        XCTAssertEqual(rain.map(\.validtime), ["20261208133000", "20261209160000"])
        XCTAssertFalse(rain[0].isForecast)
        XCTAssertTrue(rain[1].isForecast)
        XCTAssertEqual(RadarParser.frames(from: list, element: ExtraMap.snowDepth.element).map(\.validtime), ["20261208010000"])
        let shortTile = try XCTUnwrap(ExtraMap.shortRain.tile(basetime: "20261208133000", validtime: "20261208133000", z: 6, x: 56, y: 25))
        XCTAssertEqual(
            shortTile.absoluteString,
            "https://www.jma.go.jp/bosai/jmatile/data/rasrf/20261208133000/none/20261208133000/surf/rasrf/6/56/25.png"
        )
        let snowTile = try XCTUnwrap(ExtraMap.snowDepth.tile(basetime: "20261208010000", validtime: "20261208010000", z: 8, x: 227, y: 100))
        XCTAssertEqual(
            snowTile.absoluteString,
            "https://www.jma.go.jp/bosai/jmatile/data/snow/20261208010000/none/20261208010000/surf/snowd/8/227/100.png"
        )
        XCTAssertNil(ExtraMap.shortRain.tile(basetime: "20261208133000", validtime: "20261208133000", z: 3, x: 1, y: 1))
        XCTAssertNil(ExtraMap.shortRain.tile(basetime: "20261208133000", validtime: "20261208133000", z: 11, x: 1, y: 1))
        XCTAssertNil(ExtraMap.snowDepth.tile(basetime: "bad", validtime: "20261208010000", z: 6, x: 1, y: 1))
    }

    func testLinearRainbandKeepsEachStampOnce() throws {
        let list = """
        [{"basetime":"20261209060000","validtime":"20261209060000","elements":["sjfcstmap"]},
         {"basetime":"20261209055000","validtime":"20261209055000","elements":["sjfcstmap"]},
         {"basetime":"20261209060000","validtime":"20261209060000","elements":["sjfcstmap"]},
         {"basetime":"20261209060000","validtime":"20261209210000","elements":["rasrf"]}]
        """.data(using: .utf8)!
        let frames = RadarParser.orderedUnique(from: list, element: ExtraMap.linearRain.element)
        XCTAssertEqual(frames.map(\.validtime), ["20261209055000", "20261209060000"])
        XCTAssertFalse(frames[0].isForecast)
        XCTAssertFalse(frames[1].isForecast)
        XCTAssertTrue(RadarParser.frames(from: list, element: ExtraMap.shortRain.element).allSatisfy(\.isForecast))
        let tile = try XCTUnwrap(ExtraMap.linearRain.tile(basetime: "20261209060000", validtime: "20261209060000", z: 6, x: 56, y: 25))
        XCTAssertEqual(
            tile.absoluteString,
            "https://www.jma.go.jp/bosai/jmatile/data/rasrf/20261209060000/none/20261209060000/surf/sjfcstmap/6/56/25.png"
        )
        XCTAssertNil(ExtraMap.linearRain.tile(basetime: "20261209060000", validtime: "20261209060000", z: 3, x: 1, y: 1))
        XCTAssertNil(ExtraMap.linearRain.tile(basetime: "20261209060000", validtime: "20261209060000", z: 11, x: 1, y: 1))
    }

    func testRiskMapsKeepTheMemberInTheTileURL() throws {
        let list = """
        [{"basetime":"20261209070000","validtime":"20261209070000","member":"immed0","elements":["land","inund","rain_mesh","flood"]},
         {"basetime":"20261209065000","validtime":"20261209065000","member":"immed1","elements":["land","rain_mesh"]},
         {"basetime":"20261209064000","validtime":"20261209064000","member":"../none","elements":["land"]},
         {"basetime":"20261209063000","validtime":"20261209063000","member":"none","elements":["land","inund"]}]
        """.data(using: .utf8)!
        let land = RadarParser.riskFrames(from: list, element: RiskLayer.land.element)
        XCTAssertEqual(land.map(\.validtime), ["20261209063000", "20261209065000", "20261209070000"])
        XCTAssertEqual(land.map(\.member), ["none", "immed1", "immed0"])
        XCTAssertFalse(land[2].isForecast)
        XCTAssertEqual(
            RadarParser.riskFrames(from: list, element: RiskLayer.inundation.element).map(\.validtime),
            ["20261209063000", "20261209070000"]
        )
        let tile = try XCTUnwrap(RiskLayer.land.tile(basetime: "20261209070000", validtime: "20261209070000", member: "immed0", z: 6, x: 56, y: 25))
        XCTAssertEqual(
            tile.absoluteString,
            "https://www.jma.go.jp/bosai/jmatile/data/risk/20261209070000/immed0/20261209070000/surf/land/6/56/25.png"
        )
        let rain = try XCTUnwrap(RiskLayer.heavyRain.tile(basetime: "20261209065000", validtime: "20261209065000", member: "immed1", z: 4, x: 14, y: 6))
        XCTAssertTrue(rain.absoluteString.hasSuffix("/rain_mesh/4/14/6.png"))
        XCTAssertNil(RiskLayer.inundation.tile(basetime: "20261209070000", validtime: "20261209070000", member: "../none", z: 6, x: 1, y: 1))
        XCTAssertNil(RiskLayer.land.tile(basetime: "20261209070000", validtime: "20261209070000", member: "immed0", z: 12, x: 1, y: 1))
        XCTAssertNil(RiskLayer.land.tile(basetime: "20261209070000", validtime: "20261209070000", member: "immed0", z: 3, x: 1, y: 1))
    }

    func testDistributionForecastKeepsNamedElements() throws {
        let list = """
        [{"basetime":"20261209020000","validtime":"20261210150000","elements":["wm","temp","r3","s3","wm_nd"]},
         {"basetime":"20261209020000","validtime":"20261209090000","elements":["max_temp","temp"]},
         {"basetime":"20261209020000","validtime":"20261210000000","elements":["min_temp","temp_nd"]},
         {"basetime":"20261209020000","validtime":"20261209030000","elements":["temp"]}]
        """.data(using: .utf8)!
        XCTAssertEqual(RadarParser.frames(from: list, element: DistributionLayer.weather.element).map(\.validtime), ["20261210150000"])
        let temperatures = RadarParser.frames(from: list, element: DistributionLayer.temperature.element)
        XCTAssertEqual(temperatures.map(\.validtime), ["20261210150000", "20261209090000", "20261209030000"])
        XCTAssertTrue(temperatures.allSatisfy(\.isForecast))
        XCTAssertEqual(RadarParser.frames(from: list, element: DistributionLayer.high.element).map(\.validtime), ["20261209090000"])
        XCTAssertEqual(RadarParser.frames(from: list, element: DistributionLayer.low.element).map(\.validtime), ["20261210000000"])
        XCTAssertEqual(RadarParser.frames(from: list, element: "temp_nd").map(\.validtime), ["20261210000000"])
        let tile = try XCTUnwrap(DistributionLayer.weather.tile(basetime: "20261209020000", validtime: "20261210150000", z: 6, x: 56, y: 25))
        XCTAssertEqual(
            tile.absoluteString,
            "https://www.jma.go.jp/bosai/jmatile/data/wdist/20261209020000/none/20261210150000/surf/wm/6/56/25.png"
        )
        let high = try XCTUnwrap(DistributionLayer.high.tile(basetime: "20261209020000", validtime: "20261209090000", z: 10, x: 909, y: 402))
        XCTAssertTrue(high.absoluteString.hasSuffix("/max_temp/10/909/402.png"))
        XCTAssertNil(DistributionLayer.rain.tile(basetime: "20261209020000", validtime: "20261210150000", z: 11, x: 1, y: 1))
        XCTAssertNil(DistributionLayer.snow.tile(basetime: "bad", validtime: "20261210150000", z: 6, x: 1, y: 1))
        let sorted = temperatures.sorted { $0.validtime < $1.validtime }
        XCTAssertEqual(RadarSequence(frames: sorted, fetchedAt: Date()).openingIndex, 0)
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

    func testDuoPostureFollowsTheHingeAndTheWindow() {
        XCTAssertEqual(ScreenPosture.choose(width: 466, regular: false, hinge: .closed), .tabs)
        XCTAssertEqual(ScreenPosture.choose(width: 402, regular: false, hinge: .none), .tabs)
        XCTAssertEqual(ScreenPosture.choose(width: 440, regular: false, hinge: .open), .tabs)
        XCTAssertEqual(ScreenPosture.choose(width: 1024, regular: true, hinge: .none), .sidebar)
        XCTAssertEqual(ScreenPosture.choose(width: 951, regular: true, hinge: .open), .book)
        XCTAssertEqual(ScreenPosture.choose(width: 669, regular: true, hinge: .open), .book)
        XCTAssertEqual(ScreenPosture.choose(width: 951, regular: true, hinge: .partial), .tent)
        XCTAssertEqual(ScreenPosture.choose(width: 951, regular: true, hinge: .closed), .sidebar)
    }

    func testTwoWeekKeepsTheLegendClassAndTheOriginalText() throws {
        let overview = """
        [{"reportDateTime":"令和8年12月9日14時30分","publishingOffice":"気象庁","text":"　そのまま。"}]
        """.data(using: .utf8)!
        let notes = try XCTUnwrap(TwoWeekTemperature.overview(overview))
        XCTAssertEqual(notes.map(\.text), ["　そのまま。"])
        XCTAssertEqual(notes.first?.issuedText, "令和8年12月9日14時30分")
        XCTAssertEqual(notes.first?.office, "気象庁")
        XCTAssertEqual(TwoWeekTemperature.overview(Data("[]".utf8))?.isEmpty, true)
        XCTAssertNil(TwoWeekTemperature.overview(Data("{}".utf8)))

        let regionJSON = """
        {"No":"20","reportDate":{"yy":2026,"mm":12,"dd":9,"hh":17},
         "obs":[{"yy":2026,"mm":12,"dd":8,"elem":1,"nrm":-9999,"obs":7.6,"rank":2}],
         "wk1":[{"yy":2026,"mm":12,"dd":16,"elem":1,"fcst":-0.8,"rank":0},{"yy":2026,"mm":12,"dd":15,"elem":2,"fcst":9,"rank":3}],
         "wk2":[{"yy":2026,"mm":12,"dd":19,"elem":1,"nrm":-9999,"rank":4},{"yy":2026,"mm":12,"dd":18,"elem":1,"rank":-2}]}
        """.data(using: .utf8)!
        let region = try XCTUnwrap(TwoWeekTemperature.region(regionJSON, number: 20, name: "関東甲信地方"))
        XCTAssertEqual(region.issuedAt, JMATime.parseKey("20261209170000"))
        XCTAssertNotEqual(region.issuedAt, JMATime.parseKey("20261209143000"))
        XCTAssertEqual(region.past.map(\.level), [.veryHigh])
        XCTAssertNil(region.past.first?.window)
        XCTAssertEqual(region.firstWeek.map(\.level), [.normal])
        XCTAssertEqual(region.secondWeek.map(\.level), [.veryLow])
        XCTAssertEqual(region.secondWeek.first?.window, "（16～20日）")
        XCTAssertEqual(TwoWeekLevel.from(rank: -3), .veryLow)
        XCTAssertEqual(TwoWeekLevel.from(rank: -1), .low)
        XCTAssertEqual(TwoWeekLevel.from(rank: 1), .high)
        XCTAssertEqual(TwoWeekLevel.from(rank: 3), .veryHigh)
        XCTAssertNil(TwoWeekLevel.from(rank: 4))
        XCTAssertEqual(TwoWeekLevel.veryLow.word, "かなり低い")
        XCTAssertEqual(TwoWeekLevel.low.word, "低い")
        let yearEnd = try XCTUnwrap(JMATime.parseKey("20261231120000"))
        XCTAssertEqual(TwoWeekTemperature.windowLabel(around: yearEnd), "（12月29日～1月2日）")
        XCTAssertNil(TwoWeekTemperature.region(regionJSON, number: 12, name: "北海道日本海側"))
        XCTAssertNil(TwoWeekTemperature.region(Data("[]".utf8), number: 20, name: "関東甲信地方"))
        let bare = try XCTUnwrap(TwoWeekTemperature.region(Data("{\"No\":\"20\"}".utf8), number: 20, name: "関東甲信地方"))
        XCTAssertFalse(bare.hasClass)

        XCTAssertEqual(
            TwoWeekTemperature.regionURL(number: "20")?.absoluteString,
            "https://www.data.jma.go.jp/cpd/twoweek/data/Latest/data_20.json"
        )
        XCTAssertNil(TwoWeekTemperature.regionURL(number: "../20"))
        XCTAssertNil(TwoWeekTemperature.regionURL(number: "020"))
        XCTAssertEqual(TwoWeekTemperature.regionNumbers(officeCode: "130000"), [20])
        XCTAssertEqual(TwoWeekTemperature.regionNumbers(officeCode: "011000"), [12, 13])
        XCTAssertEqual(TwoWeekTemperature.regionNumbers(officeCode: "017000"), [12, 14])
        XCTAssertEqual(TwoWeekTemperature.regionNumbers(officeCode: "460100"), [32])
        XCTAssertEqual(TwoWeekTemperature.regionNumbers(officeCode: "460040"), [33])
        XCTAssertEqual(TwoWeekTemperature.regionNumbers(officeCode: "250000"), [24, 25])
        XCTAssertEqual(TwoWeekTemperature.regionNumbers(officeCode: "350000"), [30])
        XCTAssertNil(TwoWeekTemperature.regionNumbers(officeCode: "999999"))
        for office in RegionCatalog.offices {
            XCTAssertNotNil(TwoWeekTemperature.regionNumbers(officeCode: office.code), office.code)
        }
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
