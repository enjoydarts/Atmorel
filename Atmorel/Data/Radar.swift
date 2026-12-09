import Foundation
import MapKit
import UIKit

struct RadarFrame: Identifiable, Equatable, Sendable {
    var basetime: String
    var validtime: String
    var valid: Date
    /// Path segment from the time list. Rain products omit it and stay `none`.
    var member: String = "none"
    var id: String { validtime }
    var isForecast: Bool { validtime > basetime }
}

struct RadarSequence: Equatable, Sendable {
    var frames: [RadarFrame]
    var fetchedAt: Date

    var latestObservationIndex: Int {
        frames.lastIndex(where: { !$0.isForecast }) ?? max(frames.count - 1, 0)
    }

    /// Latest observation, or the earliest frame when the list is forecast only.
    var openingIndex: Int {
        frames.lastIndex(where: { !$0.isForecast }) ?? 0
    }
}

/// Names come from the nowc page's own `nowc.properties` table, read 2026-12-09.
/// `thns` is 雷活動度 and `trns` is 竜巻発生確度. Tiles use the same path as rain.
enum NowcastKind: String, Sendable {
    case rain = "hrpns"
    case thunder = "thns"
    case tornado = "trns"

    /// Rain tiles exist through zoom 10. Thunder and tornado are published through zoom 9.
    var maximumZoom: Int { self == .rain ? 10 : 9 }

    var title: String {
        switch self {
        case .rain: String(localized: "雨雲")
        case .thunder: String(localized: "雷")
        case .tornado: String(localized: "竜巻")
        }
    }

    var caption: String {
        switch self {
        case .rain: String(localized: "高解像度降水ナウキャストです。")
        case .thunder: String(localized: "雷活動度です。4が最も強い区分です。雨の強さではありません。")
        case .tornado: String(localized: "竜巻などの激しい突風の発生確度です。雨の強さではありません。")
        }
    }

    var source: String {
        switch self {
        case .rain: "気象庁 高解像度降水ナウキャスト"
        case .thunder: "気象庁 雷ナウキャスト"
        case .tornado: "気象庁 竜巻ナウキャスト"
        }
    }
}

/// JMA image tiles use `zoomUse="even"`. Real PNGs exist only at even zooms.
/// An odd zoom, or a zoom above the native maximum, is a piece of that parent tile.
enum RadarZoom {
    struct Native: Equatable {
        var z: Int
        var x: Int
        var y: Int
        /// Requested tiles across one native tile. 1 means the native tile is used whole.
        var span: Int
    }

    static func native(z: Int, x: Int, y: Int, maxNativeZoom: Int) -> Native? {
        guard z >= 4, x >= 0, y >= 0, maxNativeZoom >= 4 else { return nil }
        let capped = min(z, maxNativeZoom)
        let sourceZ = capped.isMultiple(of: 2) ? capped : capped - 1
        guard sourceZ >= 4, z >= sourceZ else { return nil }
        let span = 1 << (z - sourceZ)
        return Native(z: sourceZ, x: x / span, y: y / span, span: span)
    }

    /// Pixel rectangle inside the published PNG for one MapKit tile.
    /// `doubled` is the 512px grid used by 推計気象分布: URL x/y are half the 256-grid.
    static func slice(z: Int, x: Int, y: Int, maxNativeZoom: Int, doubled: Bool) -> Slice? {
        guard let native = native(z: z, x: x, y: y, maxNativeZoom: maxNativeZoom) else { return nil }
        if doubled {
            let cover = native.span * 2
            let length = 512 / cover
            return Slice(
                z: native.z,
                x: x / cover,
                y: y / cover,
                originX: (x % cover) * length,
                originY: (y % cover) * length,
                length: length
            )
        }
        let length = 256 / native.span
        return Slice(
            z: native.z,
            x: native.x,
            y: native.y,
            originX: (x % native.span) * length,
            originY: (y % native.span) * length,
            length: length
        )
    }

    struct Slice: Equatable {
        var z: Int
        var x: Int
        var y: Int
        var originX: Int
        var originY: Int
        var length: Int
    }
}

enum RadarTileImage {
    /// Crops the native tile down to the requested slippy-map tile and re-encodes it.
    /// Source files are often indexed PNGs. MapKit paints the re-encoded image.
    static func png(from data: Data, native: RadarZoom.Native, x: Int, y: Int) -> Data? {
        let length = 256 / max(native.span, 1)
        return png(from: data, slice: RadarZoom.Slice(
            z: native.z,
            x: native.x,
            y: native.y,
            originX: (x % native.span) * length,
            originY: (y % native.span) * length,
            length: length
        ))
    }

    static func png(from data: Data, slice: RadarZoom.Slice) -> Data? {
        guard slice.length > 0, let image = UIImage(data: data), image.size.width > 0 else { return nil }
        let tile: CGFloat = 256
        let scale = tile / CGFloat(slice.length)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: tile, height: tile), format: format)
        let drawn = renderer.image { _ in
            image.draw(in: CGRect(
                x: -CGFloat(slice.originX) * scale,
                y: -CGFloat(slice.originY) * scale,
                width: image.size.width * scale,
                height: image.size.height * scale
            ))
        }
        return drawn.pngData()
    }
}

enum RadarTiles {
    static let root = URL(string: "https://www.jma.go.jp/bosai/jmatile/data/nowc")!

    static func times(_ name: String) -> URL? {
        URL(string: "\(root.absoluteString)/\(name)")
    }

    static func tile(basetime: String, validtime: String, z: Int, x: Int, y: Int, kind: NowcastKind = .rain) -> URL? {
        guard stamp(basetime), stamp(validtime), (4...kind.maximumZoom).contains(z), x >= 0, y >= 0 else { return nil }
        return URL(string: "\(root.absoluteString)/\(basetime)/none/\(validtime)/surf/\(kind.rawValue)/\(z)/\(x)/\(y).png")
    }

    private static func stamp(_ value: String) -> Bool {
        value.count == 14 && value.allSatisfy(\.isNumber)
    }

    static let session: URLSession = {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AtmorelRadar", isDirectory: true)
        let cache = URLCache(memoryCapacity: 20 * 1024 * 1024, diskCapacity: 80 * 1024 * 1024, directory: directory)
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = cache
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 20
        configuration.httpAdditionalHeaders = ["User-Agent": "Atmorel/0.1 (iOS)"]
        return URLSession(configuration: configuration)
    }()
}

struct SatelliteFrame: Identifiable, Equatable, Sendable {
    var basetime: String
    var valid: Date
    var id: String { basetime }
}

enum SatelliteBand: String, CaseIterable, Identifiable, Sendable {
    case infrared, visible, color
    var id: String { rawValue }

    /// Path segments verified 2026-12-09 for the same Japan zoom-6 tile.
    var path: String {
        switch self {
        case .infrared: "B13/TBB"
        case .visible: "B03/ALBD"
        case .color: "REP/ETC"
        }
    }

    var title: String {
        switch self {
        case .infrared: String(localized: "赤外")
        case .visible: String(localized: "可視")
        case .color: String(localized: "カラー")
        }
    }

    var caption: String {
        switch self {
        case .infrared: String(localized: "赤外画像です。雨の強さではありません。拡大すると粗くなります。")
        case .visible: String(localized: "可視画像です。夜は暗くなります。雨の強さではありません。")
        case .color: String(localized: "カラー合成です。雨の強さではありません。拡大すると粗くなります。")
        }
    }

    var source: String {
        switch self {
        case .infrared: "気象庁 ひまわり 赤外 B13"
        case .visible: "気象庁 ひまわり 可視 B03"
        case .color: "気象庁 ひまわり カラー REP"
        }
    }
}

enum HimawariTiles {
    /// Japan-area tiles are published only at zoom 6. Infrared, visible, and color were JPEG on 2026-12-09.
    static func tile(time: String, band: SatelliteBand, z: Int, x: Int, y: Int) -> URL? {
        guard z == 6, time.count == 14, time.allSatisfy(\.isNumber), x >= 0, y >= 0 else { return nil }
        return URL(string: "https://www.jma.go.jp/bosai/himawari/data/satimg/\(time)/jp/\(time)/\(band.path)/\(z)/\(x)/\(y).jpg")
    }
}

enum HimawariParser {
    /// Keeps Japan-area times on a 10-minute mark. The list is UTC.
    static func frames(from data: Data, limit: Int = 6) -> [SatelliteFrame] {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let frames = rows.compactMap { row -> SatelliteFrame? in
            guard let time = row["basetime"] as? String,
                  time.count == 14,
                  row["validtime"] as? String == time,
                  let valid = JMATime.parseUTCKey(time),
                  let minutes = Int(time.dropFirst(10).prefix(2)),
                  minutes.isMultiple(of: 10),
                  time.hasSuffix("00") else { return nil }
            return SatelliteFrame(basetime: time, valid: valid)
        }.sorted { $0.basetime < $1.basetime }
        return Array(frames.suffix(max(limit, 1)))
    }
}

/// Precipitation short-term forecast, the linear-rainband forecast map, and snow depth.
/// Roots and elements were read from the kaikotan and snow property tables on 2026-12-09.
enum ExtraMap: String, Sendable {
    case shortRain
    case linearRain
    case snowDepth

    var times: URL {
        switch self {
        case .shortRain, .linearRain: URL(string: "https://www.jma.go.jp/bosai/jmatile/data/rasrf/targetTimes.json")!
        case .snowDepth: URL(string: "https://www.jma.go.jp/bosai/jmatile/data/snow/targetTimes.json")!
        }
    }

    var root: URL {
        switch self {
        case .shortRain, .linearRain: URL(string: "https://www.jma.go.jp/bosai/jmatile/data/rasrf")!
        case .snowDepth: URL(string: "https://www.jma.go.jp/bosai/jmatile/data/snow")!
        }
    }

    var element: String {
        switch self {
        case .shortRain: "rasrf"
        case .linearRain: "sjfcstmap"
        case .snowDepth: "snowd"
        }
    }

    var maximumZoom: Int { 10 }

    var title: String {
        switch self {
        case .shortRain: String(localized: "短時間")
        case .linearRain: String(localized: "線状降水帯")
        case .snowDepth: String(localized: "積雪")
        }
    }

    var caption: String {
        switch self {
        case .shortRain: String(localized: "降水短時間予報の1時間降水量です。雨雲ナウキャストとは別の予報です。")
        case .linearRain: String(localized: "線状降水帯予測マップです。気象防災速報（線状降水帯直前予測）の補足で、赤は今後3時間以内に線状降水帯による大雨のおそれのある大まかな領域です。色の無いところは、その時刻の領域がありません。")
        case .snowDepth: String(localized: "積雪の深さです。色の数値はセンチメートルです。")
        }
    }

    var source: String {
        switch self {
        case .shortRain: "気象庁 降水短時間予報"
        case .linearRain: "気象庁 線状降水帯予測マップ"
        case .snowDepth: "気象庁 積雪"
        }
    }

    func tile(basetime: String, validtime: String, z: Int, x: Int, y: Int) -> URL? {
        guard basetime.count == 14, validtime.count == 14,
              basetime.allSatisfy(\.isNumber), validtime.allSatisfy(\.isNumber),
              (4...maximumZoom).contains(z), x >= 0, y >= 0 else { return nil }
        return URL(string: "\(root.absoluteString)/\(basetime)/none/\(validtime)/surf/\(element)/\(z)/\(x)/\(y).png")
    }
}

/// Weather-distribution forecast. Element names and legend colors were read from
/// `wdist.properties` and the normal legend SVGs on 2026-12-09. Tile palettes matched those colors.
/// `*_nd` masks and `*_point` value labels stay unwired.
enum DistributionLayer: String, CaseIterable, Identifiable, Sendable {
    case weather
    case temperature
    case rain
    case snow
    case high
    case low

    var id: String { rawValue }
    static let times = URL(string: "https://www.jma.go.jp/bosai/jmatile/data/wdist/targetTimes.json")!
    static let root = URL(string: "https://www.jma.go.jp/bosai/jmatile/data/wdist")!
    static let maximumZoom = 10

    var element: String {
        switch self {
        case .weather: "wm"
        case .temperature: "temp"
        case .rain: "r3"
        case .snow: "s3"
        case .high: "max_temp"
        case .low: "min_temp"
        }
    }

    var title: String {
        switch self {
        case .weather: String(localized: "天気")
        case .temperature: String(localized: "気温")
        case .rain: String(localized: "3時間雨")
        case .snow: String(localized: "3時間雪")
        case .high: String(localized: "最高")
        case .low: String(localized: "最低")
        }
    }

    var unit: String {
        switch self {
        case .weather: ""
        case .temperature, .high, .low: "°C"
        case .rain: "mm/3h"
        case .snow: "cm/3h"
        }
    }

    var caption: String {
        switch self {
        case .weather: String(localized: "5km四方の代表的な天気の予報です。実況ではありません。色の無いところは、発表がないか、タイルがありません。")
        case .temperature: String(localized: "天気分布予報の気温です。実況ではありません。一番濃い色は40℃以上、一番薄い色は−25℃未満です。")
        case .rain: String(localized: "天気分布予報の3時間降水量です。雨雲ナウキャストとは別の予報です。")
        case .snow: String(localized: "天気分布予報の3時間降雪量です。")
        case .high: String(localized: "天気分布予報の日中の最高気温です。実況ではありません。")
        case .low: String(localized: "天気分布予報の朝の最低気温です。実況ではありません。")
        }
    }

    var source: String { "気象庁 天気分布予報" }

    func tile(basetime: String, validtime: String, z: Int, x: Int, y: Int) -> URL? {
        guard basetime.count == 14, validtime.count == 14,
              basetime.allSatisfy(\.isNumber), validtime.allSatisfy(\.isNumber),
              (4...Self.maximumZoom).contains(z), x >= 0, y >= 0 else { return nil }
        return URL(string: "\(Self.root.absoluteString)/\(basetime)/none/\(validtime)/surf/\(element)/\(z)/\(x)/\(y).png")
    }
}

/// Estimated weather, temperature, and sunshine. Tiles are 512px on an even zoom,
/// and the URL x/y are half of the 256px slippy-map grid. Read from `suikei.properties` on 2026-12-09.
enum SuikeiLayer: String, CaseIterable, Identifiable, Sendable {
    case weather
    case temperature
    case sunshine

    var id: String { rawValue }
    static let times = URL(string: "https://www.jma.go.jp/bosai/jmatile/data/suikeikishou/targetTimes.json")!
    static let root = URL(string: "https://www.jma.go.jp/bosai/jmatile/data/suikeikishou")!
    static let maximumZoom = 10

    var element: String {
        switch self {
        case .weather: "wthr"
        case .temperature: "temp"
        case .sunshine: "suns1h"
        }
    }

    var title: String {
        switch self {
        case .weather: String(localized: "推計天気")
        case .temperature: String(localized: "推計気温")
        case .sunshine: String(localized: "日照")
        }
    }

    var unit: String {
        switch self {
        case .weather: ""
        case .temperature: "°C"
        case .sunshine: "h"
        }
    }

    var caption: String {
        switch self {
        case .weather:
            String(localized: "推計気象分布の天気です。約1km四方の代表値で、晴れ、くもり、雨、雨または雪、雪です。アメダスの観測そのものではありません。")
        case .temperature:
            String(localized: "推計気象分布の気温です。色は5℃刻みで、一番濃い色は40℃以上、一番薄い色には凡例の数値がありません。約1km四方の代表値で、アメダスの観測値とは一致しないことがあります。")
        case .sunshine:
            String(localized: "推計気象分布の日照時間です。色の単位は時間です。一番下の色には凡例の数値がありません。約1km四方の代表値です。")
        }
    }

    var source: String { "気象庁 推計気象分布" }

    func tile(basetime: String, validtime: String, z: Int, x: Int, y: Int) -> URL? {
        guard basetime.count == 14, validtime.count == 14,
              basetime.allSatisfy(\.isNumber), validtime.allSatisfy(\.isNumber),
              (4...Self.maximumZoom).contains(z), z.isMultiple(of: 2), x >= 0, y >= 0 else { return nil }
        return URL(string: "\(Self.root.absoluteString)/\(basetime)/none/\(validtime)/surf/\(element)/\(z)/\(x)/\(y).png")
    }
}

/// Land, heavy-rain, and inundation risk. Tile names and the five legend colors were read from
/// `risk.properties` and the normal legend SVGs on 2026-12-09. The time list's `member` is the URL segment.
/// Flood is a vector tile, and the hazard-area rasters come from another site, so neither is drawn here.
enum RiskLayer: String, CaseIterable, Identifiable, Sendable {
    case land
    case heavyRain
    case inundation

    var id: String { rawValue }
    static let times = URL(string: "https://www.jma.go.jp/bosai/jmatile/data/risk/targetTimes.json")!
    static let root = URL(string: "https://www.jma.go.jp/bosai/jmatile/data/risk")!
    static let maximumZoom = 11

    var element: String {
        switch self {
        case .land: "land"
        case .heavyRain: "rain_mesh"
        case .inundation: "inund"
        }
    }

    var title: String {
        switch self {
        case .land: String(localized: "土砂")
        case .heavyRain: String(localized: "大雨")
        case .inundation: String(localized: "浸水")
        }
    }

    var caption: String {
        switch self {
        case .land:
            String(localized: "土砂キキクルです。上から、災害切迫（警戒レベル5相当）、危険（4相当）、警戒（3相当）、注意（2相当）、今後の情報等に留意です。実況と予測で判定しています。色の無いところは、その区分がありません。")
        case .heavyRain:
            String(localized: "大雨キキクルです。低地の浸水や中小河川の氾濫のおそれです。上から、災害切迫（警戒レベル5相当）、危険（4相当）、警戒（3相当）、注意（2相当）、今後の情報等に留意です。実況と予測で判定しています。色の無いところは、その区分がありません。")
        case .inundation:
            String(localized: "浸水キキクルです。上から、災害切迫（警戒レベル5相当）、危険（4相当）、警戒（3相当）、注意（2相当）、今後の情報等に留意です。実況と予測で判定しています。色の無いところは、その区分がありません。")
        }
    }

    var source: String { "気象庁 キキクル" }

    func tile(basetime: String, validtime: String, member: String, z: Int, x: Int, y: Int) -> URL? {
        guard basetime.count == 14, validtime.count == 14,
              basetime.allSatisfy(\.isNumber), validtime.allSatisfy(\.isNumber),
              !member.isEmpty, member.allSatisfy({ $0.isLetter || $0.isNumber }),
              (4...Self.maximumZoom).contains(z), x >= 0, y >= 0 else { return nil }
        return URL(string: "\(Self.root.absoluteString)/\(basetime)/\(member)/\(validtime)/surf/\(element)/\(z)/\(x)/\(y).png")
    }
}

enum RadarParser {
    static func frames(from data: Data, kind: NowcastKind = .rain) -> [RadarFrame] {
        frames(from: data, element: kind.rawValue)
    }

    static func frames(from data: Data, element: String) -> [RadarFrame] {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let basetime = row["basetime"] as? String,
                  let validtime = row["validtime"] as? String,
                  let elements = row["elements"] as? [String],
                  elements.contains(element),
                  let valid = JMATime.parseUTCKey(validtime) else { return nil }
            return RadarFrame(
                basetime: basetime,
                validtime: validtime,
                valid: valid,
                member: row["member"] as? String ?? "none"
            )
        }
    }

    /// Kikikuru lists `immed0` and `none` as the path segment. A member with a slash is dropped.
    static func riskFrames(from data: Data, element: String) -> [RadarFrame] {
        var seen = Set<String>()
        return frames(from: data, element: element)
            .filter { frame in
                !frame.member.isEmpty && frame.member.allSatisfy { $0.isLetter || $0.isNumber }
            }
            .filter { seen.insert($0.validtime).inserted }
            .sorted { $0.validtime < $1.validtime }
    }

    /// `targetTimes.json` lists each `sjfcstmap` stamp twice, newest first.
    static func orderedUnique(from data: Data, element: String) -> [RadarFrame] {
        var seen = Set<String>()
        return frames(from: data, element: element)
            .filter { seen.insert($0.validtime).inserted }
            .sorted { $0.validtime < $1.validtime }
    }

    static func merge(observation: [RadarFrame], forecast: [RadarFrame]) -> [RadarFrame] {
        var byTime: [String: RadarFrame] = [:]
        for frame in forecast { byTime[frame.validtime] = frame }
        for frame in observation { byTime[frame.validtime] = frame }
        return byTime.values.sorted { $0.validtime < $1.validtime }
    }
}

struct RadarRepository: Sendable {
    let http: HTTPClient

    func load(policy: NetworkPolicy) async throws -> Remote<RadarSequence> {
        guard let past = RadarTiles.times("targetTimes_N1.json"),
              let ahead = RadarTiles.times("targetTimes_N2.json") else {
            throw HTTPFailure.invalidResponse
        }
        async let first = http.get(url: past, ttl: TTL.radar, policy: policy)
        async let second = http.get(url: ahead, ttl: TTL.radar, policy: policy)
        let (observed, predicted) = try await (first, second)
        let frames = RadarParser.merge(
            observation: RadarParser.frames(from: observed.data),
            forecast: RadarParser.frames(from: predicted.data)
        )
        guard !frames.isEmpty else { throw HTTPFailure.invalidResponse }
        return Remote(
            value: RadarSequence(frames: frames, fetchedAt: max(observed.fetchedAt, predicted.fetchedAt)),
            stale: observed.stale || predicted.stale
        )
    }

    func satellite(policy: NetworkPolicy) async throws -> Remote<[SatelliteFrame]> {
        let url = URL(string: "https://www.jma.go.jp/bosai/himawari/data/satimg/targetTimes_jp.json")!
        let payload = try await http.get(url: url, ttl: TTL.radar, policy: policy)
        let frames = HimawariParser.frames(from: payload.data)
        guard !frames.isEmpty else { throw HTTPFailure.invalidResponse }
        return Remote(value: frames, stale: payload.stale)
    }

    /// Thunder and tornado share `targetTimes_N3.json`. A row is kept only when it lists that element.
    func activity(kind: NowcastKind, policy: NetworkPolicy) async throws -> Remote<RadarSequence> {
        guard kind != .rain, let url = RadarTiles.times("targetTimes_N3.json") else {
            throw HTTPFailure.invalidResponse
        }
        let payload = try await http.get(url: url, ttl: TTL.radar, policy: policy)
        let frames = RadarParser.frames(from: payload.data, kind: kind)
        guard !frames.isEmpty else { throw HTTPFailure.invalidResponse }
        return Remote(value: RadarSequence(frames: frames, fetchedAt: payload.fetchedAt), stale: payload.stale)
    }

    func extra(_ map: ExtraMap, policy: NetworkPolicy) async throws -> Remote<RadarSequence> {
        let payload = try await http.get(url: map.times, ttl: TTL.radar, policy: policy)
        let frames = map == .linearRain
            ? RadarParser.orderedUnique(from: payload.data, element: map.element)
            : RadarParser.frames(from: payload.data, element: map.element)
        guard !frames.isEmpty else { throw HTTPFailure.invalidResponse }
        return Remote(value: RadarSequence(frames: frames, fetchedAt: payload.fetchedAt), stale: payload.stale)
    }

    func distribution(_ layer: DistributionLayer, policy: NetworkPolicy) async throws -> Remote<RadarSequence> {
        let payload = try await http.get(url: DistributionLayer.times, ttl: TTL.radar, policy: policy)
        let frames = RadarParser.frames(from: payload.data, element: layer.element)
            .sorted { $0.validtime < $1.validtime }
        guard !frames.isEmpty else { throw HTTPFailure.invalidResponse }
        return Remote(value: RadarSequence(frames: frames, fetchedAt: payload.fetchedAt), stale: payload.stale)
    }

    func risk(_ layer: RiskLayer, policy: NetworkPolicy) async throws -> Remote<RadarSequence> {
        let payload = try await http.get(url: RiskLayer.times, ttl: TTL.radar, policy: policy)
        let frames = RadarParser.riskFrames(from: payload.data, element: layer.element)
        guard !frames.isEmpty else { throw HTTPFailure.invalidResponse }
        return Remote(value: RadarSequence(frames: frames, fetchedAt: payload.fetchedAt), stale: payload.stale)
    }

    func estimate(_ layer: SuikeiLayer, policy: NetworkPolicy) async throws -> Remote<RadarSequence> {
        let payload = try await http.get(url: SuikeiLayer.times, ttl: TTL.radar, policy: policy)
        let frames = RadarParser.frames(from: payload.data, element: layer.element)
            .sorted { $0.validtime < $1.validtime }
        guard !frames.isEmpty else { throw HTTPFailure.invalidResponse }
        return Remote(value: RadarSequence(frames: frames, fetchedAt: payload.fetchedAt), stale: payload.stale)
    }
}

final class HimawariOverlay: MKTileOverlay {
    let frameID: String
    private let time: String
    private let band: SatelliteBand

    init(frame: SatelliteFrame, band: SatelliteBand) {
        frameID = "\(band.rawValue)-\(frame.id)"
        time = frame.basetime
        self.band = band
        super.init(urlTemplate: nil)
        canReplaceMapContent = false
        minimumZ = 6
        maximumZ = 6
        tileSize = CGSize(width: 256, height: 256)
    }

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        HimawariTiles.tile(time: time, band: band, z: path.z, x: path.x, y: path.y) ?? RadarTiles.root
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let url = url(forTilePath: path)
        guard url != RadarTiles.root else {
            result(nil, nil)
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Atmorel/0.1 (iOS)", forHTTPHeaderField: "User-Agent")
        RadarTiles.session.dataTask(with: request) { data, response, error in
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                result(nil, nil)
                return
            }
            result(data, error)
        }.resume()
    }
}

final class RainRadarOverlay: MKTileOverlay {
    let frameID: String

    convenience init(frame: RadarFrame, kind: NowcastKind = .rain) {
        self.init(frame: frame, root: RadarTiles.root, element: kind.rawValue, nativeZoom: kind.maximumZoom, displayZoom: 14, doubled: false)
    }

    init(frame: RadarFrame, root: URL, element: String, nativeZoom: Int, displayZoom: Int, doubled: Bool, member: String = "none") {
        frameID = "\(element)-\(member)-\(frame.id)"
        self.frame = frame
        self.root = root
        self.element = element
        self.nativeZoom = nativeZoom
        self.doubled = doubled
        self.member = member
        super.init(urlTemplate: nil)
        canReplaceMapContent = false
        minimumZ = 4
        maximumZ = displayZoom
        tileSize = CGSize(width: 256, height: 256)
    }

    private let frame: RadarFrame
    private let root: URL
    private let element: String
    private let nativeZoom: Int
    private let doubled: Bool
    private let member: String

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        guard frame.basetime.count == 14, frame.validtime.count == 14,
              !member.isEmpty, member.allSatisfy({ $0.isLetter || $0.isNumber }),
              let slice = RadarZoom.slice(z: path.z, x: path.x, y: path.y, maxNativeZoom: nativeZoom, doubled: doubled) else {
            return RadarTiles.root
        }
        return URL(string: "\(root.absoluteString)/\(frame.basetime)/\(member)/\(frame.validtime)/surf/\(element)/\(slice.z)/\(slice.x)/\(slice.y).png")
            ?? RadarTiles.root
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let url = url(forTilePath: path)
        guard url != RadarTiles.root,
              let slice = RadarZoom.slice(z: path.z, x: path.x, y: path.y, maxNativeZoom: nativeZoom, doubled: doubled) else {
            result(nil, nil)
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Atmorel/0.1 (iOS)", forHTTPHeaderField: "User-Agent")
        RadarTiles.session.dataTask(with: request) { data, response, error in
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                result(nil, nil)
                return
            }
            guard let data, data.starts(with: Data([0x89, 0x50, 0x4E, 0x47])) else {
                result(nil, error)
                return
            }
            result(RadarTileImage.png(from: data, slice: slice) ?? data, nil)
        }.resume()
    }
}
