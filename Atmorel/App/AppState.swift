import CoreLocation
import Foundation
import MapKit
import Network
import Observation
import SwiftData
import SwiftUI

@MainActor
@Observable
final class Preferences {
    var temperature: TemperatureUnit { didSet { save("unit.temperature", temperature.rawValue) } }
    var wind: WindUnit { didSet { save("unit.wind", wind.rawValue) } }
    var theme: ThemeChoice { didSet { save("theme", theme.rawValue) } }
    var model: ModelChoice { didSet { save("model", model.rawValue) } }
    var bikeMode: Bool { didSet { save("bike", bikeMode) } }
    var wifiOnly: Bool { didSet { save("wifi", wifiOnly) } }
    var saveSnapshots: Bool { didSet { save("snapshots", saveSnapshots) } }
    var favoriteStations: [String] { didSet { UserDefaults.standard.set(favoriteStations, forKey: "stations.favorites") } }
    var locationMode: LocationMode { didSet { save("location.mode", locationMode.rawValue) } }

    init() {
        let defaults = UserDefaults.standard
        temperature = TemperatureUnit(rawValue: defaults.string(forKey: "unit.temperature") ?? "") ?? .celsius
        wind = WindUnit(rawValue: defaults.string(forKey: "unit.wind") ?? "") ?? .metersPerSecond
        theme = ThemeChoice(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system
        model = ModelChoice(rawValue: defaults.string(forKey: "model") ?? "") ?? .automatic
        bikeMode = defaults.bool(forKey: "bike")
        wifiOnly = defaults.bool(forKey: "wifi")
        saveSnapshots = defaults.bool(forKey: "snapshots")
        favoriteStations = defaults.stringArray(forKey: "stations.favorites") ?? []
        if ProcessInfo.processInfo.arguments.contains("-uitest") {
            locationMode = .manual
        } else {
            locationMode = LocationMode(rawValue: defaults.string(forKey: "location.mode") ?? "") ?? .manual
        }
    }

    func forecastModel(for place: Place) -> String? {
        switch model {
        case .automatic: return place.isJapan ? "jma_seamless" : nil
        case .jma: return "jma_seamless"
        case .ecmwf: return "ecmwf_ifs025"
        case .gfs: return "gfs_seamless"
        }
    }

    var colorScheme: ColorScheme? {
        switch theme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func toggleStation(_ id: String) {
        if let index = favoriteStations.firstIndex(of: id) {
            favoriteStations.remove(at: index)
        } else {
            favoriteStations.append(id)
        }
    }

    private func save(_ key: String, _ value: String) { UserDefaults.standard.set(value, forKey: key) }
    private func save(_ key: String, _ value: Bool) { UserDefaults.standard.set(value, forKey: key) }
}

@MainActor
@Observable
final class PathObserver {
    var onWifi = true
    private let monitor = NWPathMonitor()

    func start() {
        monitor.pathUpdateHandler = { path in
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor in self.onWifi = wifi }
        }
        monitor.start(queue: .main)
    }

    func policy(reload: Bool, wifiOnly: Bool) -> NetworkPolicy {
        if wifiOnly && !onWifi { return .cacheOnly }
        return reload ? .reload : .cacheFirst
    }
}

@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var status: CLAuthorizationStatus
    var fix: CLLocation?
    var token = 0
    var waiting = false
    var message: String?
    private var lastAccepted: Date?
    private var manualRequest = false
    private(set) var requestEpoch = 0

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 2000
        manager.pausesLocationUpdatesAutomatically = true
    }

    func requestAccess() {
        message = nil
        waiting = true
        manualRequest = true
        requestEpoch += 1
        manager.stopUpdatingLocation()
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            fail(String(localized: "位置情報はオフです。地点を検索してください。"))
        default:
            break
        }
    }

    func startModestUpdates() {
        guard !waiting else { return }
        guard manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways else { return }
        manager.startUpdatingLocation()
    }

    func stop() { manager.stopUpdatingLocation() }

    func finishApply(token: Int, epoch: Int, gotCurrent: Bool) -> Bool {
        guard token == self.token, epoch == requestEpoch else { return false }
        waiting = false
        let dismiss = manualRequest && gotCurrent
        manualRequest = false
        return dismiss
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.status = status
            guard self.waiting else { return }
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                self.manager.stopUpdatingLocation()
                self.manager.requestLocation()
            case .denied, .restricted:
                self.fail(String(localized: "位置情報はオフです。地点を検索してください。"))
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in self.accept(location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.waiting else { return }
            self.fail(String(localized: "現在地を取得できませんでした。地点を検索してください。"))
        }
    }

    private func accept(_ location: CLLocation) {
        let duplicate = lastAccepted.map { Date().timeIntervalSince($0) < 600 } == true
            && fix.map { location.distance(from: $0) < 2000 } == true
        fix = location
        if duplicate && !manualRequest { return }
        if !duplicate { lastAccepted = Date() }
        token += 1
    }

    private func fail(_ text: String) {
        waiting = false
        manualRequest = false
        message = text
    }
}

@Model
final class SavedPlace {
    @Attribute(.unique) var id: UUID
    var name: String
    var detail: String
    var latitude: Double
    var longitude: Double
    var timeZoneID: String
    var countryCode: String
    var administrativeArea: String
    var locality: String
    var isCurrentLocation: Bool
    var isFavorite: Bool
    var isSelected: Bool
    var officeCode: String
    var altitudeMeters: Double?
    var altitudeAccuracy: Double?
    var updatedAt: Date

    init(_ place: Place, favorite: Bool, selected: Bool) {
        id = place.id
        name = place.name
        detail = place.detail
        latitude = place.latitude
        longitude = place.longitude
        timeZoneID = place.timeZoneID
        countryCode = place.countryCode
        administrativeArea = place.administrativeArea
        locality = place.locality
        isCurrentLocation = place.isCurrentLocation
        isFavorite = favorite
        isSelected = selected
        officeCode = place.officeCode
        altitudeMeters = place.altitudeMeters
        altitudeAccuracy = place.altitudeAccuracy
        updatedAt = Date()
    }

    func fill(from place: Place) {
        name = place.name
        detail = place.detail
        latitude = place.latitude
        longitude = place.longitude
        timeZoneID = place.timeZoneID
        countryCode = place.countryCode
        administrativeArea = place.administrativeArea
        locality = place.locality
        isCurrentLocation = place.isCurrentLocation
        officeCode = place.officeCode
        altitudeMeters = place.altitudeMeters
        altitudeAccuracy = place.altitudeAccuracy
        updatedAt = Date()
    }

    var place: Place {
        Place(
            id: id, name: name, detail: detail, latitude: latitude, longitude: longitude,
            timeZoneID: timeZoneID, countryCode: countryCode, administrativeArea: administrativeArea,
            locality: locality, isCurrentLocation: isCurrentLocation, officeCode: officeCode,
            altitudeMeters: altitudeMeters, altitudeAccuracy: altitudeAccuracy
        )
    }
}

@Model
final class SavedOverview {
    var id: UUID
    var officeCode: String
    var publishingOffice: String
    var targetArea: String
    var headline: String
    var text: String
    var issuedAt: Date?
    var fetchedAt: Date

    init(_ article: OverviewArticle) {
        id = UUID()
        officeCode = article.officeCode
        publishingOffice = article.publishingOffice
        targetArea = article.targetArea
        headline = article.headline ?? ""
        text = article.text
        issuedAt = article.issuedAt
        fetchedAt = article.fetchedAt
    }
}

@Model
final class SavedSnapshot {
    var id: UUID
    var placeID: UUID
    var placeName: String
    var savedAt: Date
    var json: Data

    init(place: Place, json: Data) {
        id = UUID()
        placeID = place.id
        placeName = place.name
        savedAt = Date()
        self.json = json
    }
}

@MainActor
@Observable
final class PlaceStore {
    var selected: Place?
    var favorites: [Place] = []
    var snapshots: [SavedSnapshot] = []
    var overviewHistory: [SavedOverview] = []
    private let context: ModelContext

    init(container: ModelContainer) {
        context = container.mainContext
        reload()
        purgeSnapshots()
    }

    func select(_ place: Place) {
        let rows = fetchPlaces()
        for row in rows { row.isSelected = false }
        if let existing = rows.first(where: { $0.id == place.id }) {
            existing.fill(from: place)
            existing.isSelected = true
        } else {
            for row in rows where !row.isFavorite { context.delete(row) }
            context.insert(SavedPlace(place, favorite: false, selected: true))
        }
        persist()
    }

    func toggleFavorite(_ place: Place) {
        let rows = fetchPlaces()
        if let existing = rows.first(where: { $0.id == place.id }) {
            existing.isFavorite.toggle()
            if !existing.isFavorite && !existing.isSelected { context.delete(existing) }
        } else {
            for row in rows { row.isSelected = false }
            context.insert(SavedPlace(place, favorite: true, selected: true))
        }
        persist()
    }

    func delete(_ place: Place) {
        for row in fetchPlaces() where row.id == place.id { context.delete(row) }
        persist()
    }

    func setOffice(_ code: String) {
        guard var place = selected else { return }
        place.officeCode = code
        let rows = fetchPlaces()
        rows.first { $0.id == place.id }?.fill(from: place)
        rows.first { $0.id == place.id }?.isSelected = true
        persist()
    }

    func apply(location: CLLocation?, mode: LocationMode) async {
        guard mode == .current, let location else { return }
        let previous = fetchPlaces().first { $0.isCurrentLocation }
        let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first
        let area = mark?.administrativeArea ?? previous?.administrativeArea ?? ""
        let office = previous?.administrativeArea == area ? (previous?.officeCode ?? "") : ""
        let altitudeOK = location.verticalAccuracy >= 0 && location.verticalAccuracy <= 30
        let place = Place(
            id: previous?.id ?? UUID(),
            name: mark?.locality ?? mark?.name ?? String(localized: "現在地"),
            detail: [mark?.administrativeArea, mark?.country].compactMap { $0 }.joined(separator: " · "),
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            timeZoneID: mark?.timeZone?.identifier ?? previous?.timeZoneID ?? TimeZone.current.identifier,
            countryCode: mark?.isoCountryCode ?? previous?.countryCode ?? "",
            administrativeArea: area,
            locality: mark?.locality ?? "",
            isCurrentLocation: true,
            officeCode: office,
            altitudeMeters: altitudeOK ? location.altitude : nil,
            altitudeAccuracy: altitudeOK ? location.verticalAccuracy : nil
        )
        let rows = fetchPlaces()
        for row in rows { row.isSelected = false }
        if let previous {
            previous.fill(from: place)
            previous.isSelected = true
            previous.isCurrentLocation = true
        } else {
            context.insert(SavedPlace(place, favorite: false, selected: true))
        }
        persist()
    }

    func remember(bundle: ForecastBundle, place: Place, enabled: Bool) {
        guard enabled, let data = try? JSONEncoder().encode(bundle) else { return }
        let rows = (try? context.fetch(FetchDescriptor<SavedSnapshot>())) ?? []
        if let recent = rows.first(where: { $0.placeID == place.id && Date().timeIntervalSince($0.savedAt) < 6 * 3600 }) {
            recent.json = data
            recent.savedAt = Date()
        } else {
            context.insert(SavedSnapshot(place: place, json: data))
        }
        purgeSnapshots()
        try? context.save()
        snapshots = (try? context.fetch(FetchDescriptor<SavedSnapshot>(sortBy: [SortDescriptor(\.savedAt, order: .reverse)]))) ?? []
    }

    func remember(article: OverviewArticle) {
        let existing = overviewHistory.filter { $0.officeCode == article.officeCode }
        if let latest = existing.max(by: { ($0.issuedAt ?? $0.fetchedAt) < ($1.issuedAt ?? $1.fetchedAt) }),
           latest.text == article.text,
           latest.headline == (article.headline ?? ""),
           latest.issuedAt == article.issuedAt {
            return
        }
        context.insert(SavedOverview(article))
        purgeOverviews()
        try? context.save()
        reloadOverviews()
    }

    func overviews(officeCode: String) -> [SavedOverview] {
        overviewHistory
            .filter { $0.officeCode == officeCode }
            .sorted { ($0.issuedAt ?? $0.fetchedAt) > ($1.issuedAt ?? $1.fetchedAt) }
    }

    func deleteSnapshots() {
        let rows = (try? context.fetch(FetchDescriptor<SavedSnapshot>())) ?? []
        rows.forEach { context.delete($0) }
        try? context.save()
        snapshots = []
    }

    private func reload() {
        let rows = fetchPlaces()
        selected = rows.first { $0.isSelected }?.place ?? rows.first?.place
        favorites = rows.filter(\.isFavorite).map(\.place)
        snapshots = (try? context.fetch(FetchDescriptor<SavedSnapshot>(sortBy: [SortDescriptor(\.savedAt, order: .reverse)]))) ?? []
        reloadOverviews()
    }

    private func reloadOverviews() {
        overviewHistory = (try? context.fetch(FetchDescriptor<SavedOverview>())) ?? []
    }

    private func purgeOverviews() {
        let cutoff = Date().addingTimeInterval(-90 * 24 * 3600)
        let rows = (try? context.fetch(FetchDescriptor<SavedOverview>())) ?? []
        for row in rows where row.fetchedAt < cutoff {
            context.delete(row)
        }
        let remaining = (try? context.fetch(FetchDescriptor<SavedOverview>())) ?? []
        for items in Dictionary(grouping: remaining, by: \.officeCode).values {
            let sorted = items.sorted { ($0.issuedAt ?? $0.fetchedAt) > ($1.issuedAt ?? $1.fetchedAt) }
            for extra in sorted.dropFirst(30) { context.delete(extra) }
        }
    }

    private func persist() {
        try? context.save()
        reload()
    }

    private func fetchPlaces() -> [SavedPlace] {
        (try? context.fetch(FetchDescriptor<SavedPlace>())) ?? []
    }

    private func purgeSnapshots() {
        let rows = (try? context.fetch(FetchDescriptor<SavedSnapshot>())) ?? []
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        for row in rows where row.savedAt < cutoff { context.delete(row) }
        try? context.save()
    }
}

@MainActor
@Observable
final class AppServices {
    let http: HTTPClient
    let cache: DiskCache
    let forecasts: ForecastRepository
    let air: AirRepository
    let observations: ObservationRepository
    let overviews: OverviewRepository
    let warnings: WarningRepository
    let radar: RadarRepository
    let comparison: ComparisonRepository
    let accuracy: AccuracyRepository
    let location: LocationService
    let paths: PathObserver

    init(cache: DiskCache, location: LocationService, paths: PathObserver) {
        let http = HTTPClient(cache: cache)
        self.http = http
        self.cache = cache
        forecasts = ForecastRepository(http: http)
        air = AirRepository(http: http)
        observations = ObservationRepository(http: http)
        overviews = OverviewRepository(http: http)
        warnings = WarningRepository(http: http)
        radar = RadarRepository(http: http)
        comparison = ComparisonRepository(http: http)
        accuracy = AccuracyRepository(http: http, observations: observations)
        self.location = location
        self.paths = paths
    }
}

enum PlaceSearch {
    static func query(_ text: String) async throws -> [Place] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        let response = try await MKLocalSearch(request: request).start()
        return response.mapItems.prefix(8).map { item in
            let mark = item.placemark
            return Place(
                id: UUID(),
                name: item.name ?? mark.locality ?? String(localized: "地点"),
                detail: [mark.administrativeArea, mark.country].compactMap { $0 }.joined(separator: " · "),
                latitude: mark.coordinate.latitude,
                longitude: mark.coordinate.longitude,
                timeZoneID: mark.timeZone?.identifier ?? TimeZone.current.identifier,
                countryCode: mark.isoCountryCode ?? "",
                administrativeArea: mark.administrativeArea ?? "",
                locality: mark.locality ?? "",
                isCurrentLocation: false,
                officeCode: "",
                altitudeMeters: nil,
                altitudeAccuracy: nil
            )
        }
    }
}
