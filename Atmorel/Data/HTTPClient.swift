import CryptoKit
import Foundation

struct NetworkPolicy: Sendable {
    var reload: Bool
    var cacheOnly: Bool

    static let cacheFirst = NetworkPolicy(reload: false, cacheOnly: false)
    static let reload = NetworkPolicy(reload: true, cacheOnly: false)
    static let cacheOnly = NetworkPolicy(reload: false, cacheOnly: true)
}

struct CachedPayload: Sendable {
    var data: Data
    var fetchedAt: Date
    var stale: Bool
}

enum HTTPFailure: Error, Equatable {
    case offline
    case status(Int)
    case tooLarge
    case invalidResponse
}

protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HTTPFailure.invalidResponse }
        return (data, http)
    }
}

protocol ResponseCaching: Sendable {
    func read(_ key: String) async -> (data: Data, savedAt: Date, expiresAt: Date)?
    func write(_ key: String, data: Data, savedAt: Date, expiresAt: Date) async
    func removeAll() async
}

struct CacheRecord: Codable, Equatable, Sendable {
    var key: String
    var bytes: Int
    var savedAt: Date
    var expiresAt: Date
}

struct CacheIndex: Codable, Equatable, Sendable {
    var items: [CacheRecord]

    static func decode(_ data: Data) -> CacheIndex? {
        try? JSONDecoder().decode(CacheIndex.self, from: data)
    }
}

actor MemoryCache: ResponseCaching {
    private var store: [String: (Data, Date, Date)] = [:]

    func read(_ key: String) -> (data: Data, savedAt: Date, expiresAt: Date)? {
        guard let item = store[key] else { return nil }
        return (item.0, item.1, item.2)
    }

    func write(_ key: String, data: Data, savedAt: Date, expiresAt: Date) {
        store[key] = (data, savedAt, expiresAt)
    }

    func removeAll() { store.removeAll() }
}

actor DiskCache: ResponseCaching {
    private let directory: URL
    private let limit = 100_000_000
    private var index = CacheIndex(items: [])

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let indexURL = directory.appendingPathComponent("index.json")
        if let data = try? Data(contentsOf: indexURL), let decoded = CacheIndex.decode(data) {
            index = decoded
        } else if FileManager.default.fileExists(atPath: indexURL.path) {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            index = CacheIndex(items: [])
        }
    }

    static func live() -> DiskCache {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return DiskCache(directory: base.appendingPathComponent("AtmorelHTTP", isDirectory: true))
    }

    func read(_ key: String) -> (data: Data, savedAt: Date, expiresAt: Date)? {
        guard let item = index.items.first(where: { $0.key == key }) else { return nil }
        let url = directory.appendingPathComponent(key)
        guard let data = try? Data(contentsOf: url) else {
            index.items.removeAll { $0.key == key }
            persistIndex()
            return nil
        }
        return (data, item.savedAt, item.expiresAt)
    }

    func write(_ key: String, data: Data, savedAt: Date, expiresAt: Date) {
        let url = directory.appendingPathComponent(key)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return
        }
        index.items.removeAll { $0.key == key }
        index.items.append(CacheRecord(key: key, bytes: data.count, savedAt: savedAt, expiresAt: expiresAt))
        evictIfNeeded()
        persistIndex()
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        index = CacheIndex(items: [])
    }

    private func evictIfNeeded() {
        var total = index.items.reduce(0) { $0 + $1.bytes }
        guard total > limit else { return }
        let ordered = index.items.sorted { $0.savedAt < $1.savedAt }
        var keep: [CacheRecord] = []
        var dropped: [CacheRecord] = []
        var running = total
        for item in ordered {
            if running > limit - 20_000_000 {
                dropped.append(item)
                running -= item.bytes
            } else {
                keep.append(item)
            }
        }
        for item in dropped {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(item.key))
        }
        index.items = keep
        total = running
    }

    private func persistIndex() {
        let url = directory.appendingPathComponent("index.json")
        guard let data = try? JSONEncoder().encode(index) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

actor HTTPClient {
    private let transport: any HTTPTransport
    private let cache: any ResponseCaching
    private var inflight: [String: Task<CachedPayload, Error>] = [:]
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let maxConcurrent = 3
    private let maxBytes: Int

    init(transport: any HTTPTransport = URLSessionTransport(), cache: any ResponseCaching, maxBytes: Int = 6_000_000) {
        self.transport = transport
        self.cache = cache
        self.maxBytes = maxBytes
    }

    func get(url: URL, ttl: TimeInterval, policy: NetworkPolicy) async throws -> CachedPayload {
        let key = Self.cacheKey(url.absoluteString)
        if !policy.reload, let cached = await cache.read(key), cached.expiresAt > .now {
            return CachedPayload(data: cached.data, fetchedAt: cached.savedAt, stale: false)
        }
        if policy.cacheOnly {
            if let cached = await cache.read(key) {
                return CachedPayload(data: cached.data, fetchedAt: cached.savedAt, stale: true)
            }
            throw HTTPFailure.offline
        }
        if let existing = inflight[key] {
            return try await existing.value
        }
        let task = Task<CachedPayload, Error> {
            try await self.perform(url: url, key: key, ttl: ttl)
        }
        inflight[key] = task
        do {
            let value = try await task.value
            inflight[key] = nil
            return value
        } catch is CancellationError {
            inflight[key] = nil
            throw CancellationError()
        } catch {
            inflight[key] = nil
            if let cached = await cache.read(key), shouldReuseCache(error) {
                return CachedPayload(data: cached.data, fetchedAt: cached.savedAt, stale: true)
            }
            throw error
        }
    }

    private func shouldReuseCache(_ error: Error) -> Bool {
        if let failure = error as? HTTPFailure {
            switch failure {
            case .status(let code): return code == 429 || (500...599).contains(code)
            case .offline, .invalidResponse, .tooLarge: return true
            }
        }
        return true
    }

    private func perform(url: URL, key: String, ttl: TimeInterval) async throws -> CachedPayload {
        try await acquire()
        defer { release() }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Atmorel/0.1 (iOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var attempt = 0
        while true {
            try Task.checkCancellation()
            do {
                let (data, response) = try await transport.send(request)
                if data.count > maxBytes { throw HTTPFailure.tooLarge }
                let code = response.statusCode
                if code == 200 {
                    let now = Date()
                    await cache.write(key, data: data, savedAt: now, expiresAt: now.addingTimeInterval(ttl))
                    return CachedPayload(data: data, fetchedAt: now, stale: false)
                }
                if (code == 429 || (500...599).contains(code)), attempt < 2 {
                    attempt += 1
                    try await Task.sleep(nanoseconds: Self.backoff(attempt: attempt, response: response))
                    continue
                }
                throw HTTPFailure.status(code)
            } catch let failure as HTTPFailure {
                throw failure
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if attempt < 2 {
                    attempt += 1
                    try await Task.sleep(nanoseconds: Self.backoff(attempt: attempt, response: nil))
                    continue
                }
                throw HTTPFailure.offline
            }
        }
    }

    private func acquire() async {
        if active < maxConcurrent {
            active += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
        active += 1
    }

    private func release() {
        active = max(0, active - 1)
        if !waiters.isEmpty {
            waiters.removeFirst().resume()
        }
    }

    private static func backoff(attempt: Int, response: HTTPURLResponse?) -> UInt64 {
        if let header = response?.value(forHTTPHeaderField: "Retry-After"), let seconds = Double(header) {
            return UInt64(min(seconds, 8) * 1_000_000_000)
        }
        let seconds = min(8.0, 0.4 * pow(2, Double(attempt)))
        return UInt64(seconds * 1_000_000_000)
    }

    static func cacheKey(_ string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

enum JSONValue {
    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func array(_ data: Data) -> [Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [Any]
    }

    static func number(_ value: Any?) -> Double? {
        if value == nil || value is NSNull { return nil }
        guard let number = value as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        return number.doubleValue
    }

    static func integer(_ value: Any?) -> Int? {
        guard let number = number(value) else { return nil }
        return Int(number.rounded())
    }

    static func text(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        return nil
    }

    static func numbers(_ value: Any?) -> [Double?]? {
        guard let array = value as? [Any] else { return nil }
        return array.map { number($0) }
    }
}
