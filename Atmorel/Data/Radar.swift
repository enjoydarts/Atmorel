import Foundation
import MapKit

struct RadarFrame: Identifiable, Equatable, Sendable {
    var basetime: String
    var validtime: String
    var valid: Date
    var id: String { validtime }
    var isForecast: Bool { validtime > basetime }
}

struct RadarSequence: Equatable, Sendable {
    var frames: [RadarFrame]
    var fetchedAt: Date

    var latestObservationIndex: Int {
        frames.lastIndex(where: { !$0.isForecast }) ?? max(frames.count - 1, 0)
    }
}

enum RadarTiles {
    static let root = URL(string: "https://www.jma.go.jp/bosai/jmatile/data/nowc")!

    static func times(_ name: String) -> URL? {
        URL(string: "\(root.absoluteString)/\(name)")
    }

    static func tile(basetime: String, validtime: String, z: Int, x: Int, y: Int) -> URL? {
        guard stamp(basetime), stamp(validtime), z >= 0, x >= 0, y >= 0 else { return nil }
        return URL(string: "\(root.absoluteString)/\(basetime)/none/\(validtime)/surf/hrpns/\(z)/\(x)/\(y).png")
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

enum RadarParser {
    static func frames(from data: Data) -> [RadarFrame] {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let basetime = row["basetime"] as? String,
                  let validtime = row["validtime"] as? String,
                  let elements = row["elements"] as? [String],
                  elements.contains("hrpns"),
                  let valid = JMATime.parseUTCKey(validtime) else { return nil }
            return RadarFrame(basetime: basetime, validtime: validtime, valid: valid)
        }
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
}

final class RainRadarOverlay: MKTileOverlay {
    let frameID: String

    init(frame: RadarFrame) {
        frameID = frame.id
        self.frame = frame
        super.init(urlTemplate: nil)
        canReplaceMapContent = false
        minimumZ = 4
        maximumZ = 10
        tileSize = CGSize(width: 256, height: 256)
    }

    private let frame: RadarFrame

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        RadarTiles.tile(basetime: frame.basetime, validtime: frame.validtime, z: path.z, x: path.x, y: path.y)
            ?? RadarTiles.root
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
