import MapKit
import SwiftUI

enum ObservationRange: Int, CaseIterable, Identifiable {
    case day = 24
    case threeDays = 72
    case week = 168
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .day: return String(localized: "24時間")
        case .threeDays: return String(localized: "72時間")
        case .week: return String(localized: "7日")
        }
    }
}

enum ObservationElement: String, CaseIterable, Identifiable {
    case temperature, precipitation, wind, humidity, pressure, visibility, snow
    var id: String { rawValue }
    var title: String {
        switch self {
        case .temperature: return String(localized: "気温")
        case .precipitation: return String(localized: "降水量")
        case .wind: return String(localized: "風")
        case .humidity: return String(localized: "湿度")
        case .pressure: return String(localized: "海面気圧")
        case .visibility: return String(localized: "視程")
        case .snow: return String(localized: "積雪")
        }
    }
}

@MainActor
@Observable
final class ObservationModel {
    var stations: LoadPhase<[Station]> = .idle
    var latestTime: Date?
    var readings: [String: ObservationReading] = [:]
    var series: LoadPhase<[ObservationReading]> = .idle
    var selectedID: String?
    var element: ObservationElement = .temperature
    var range: ObservationRange = .day
    var message: String?

    func load(place: Place?, services: AppServices, preferences: Preferences, reload: Bool) async {
        guard let place else { return }
        if place.isJapan == false {
            message = String(localized: "アメダスは日本国内の観測所です。")
            return
        }
        message = nil
        let policy = services.paths.policy(reload: reload, wifiOnly: preferences.wifiOnly)
        do {
            async let stationList = services.observations.stations(policy: policy)
            async let latest = services.observations.latest(policy: policy)
            let list = try await stationList
            let snapshot = try await latest
            guard !Task.isCancelled else { return }
            stations = .loaded(list, fetchedAt: Date(), stale: snapshot.stale)
            latestTime = snapshot.time
            readings = snapshot.readings
            if selectedID == nil {
                selectedID = Geo.nearest(list, latitude: place.latitude, longitude: place.longitude, kind: .comprehensive, limit: 1).first?.id
            }
            await loadSeries(services: services, policy: policy)
        } catch {
            guard !Task.isCancelled else { return }
            let text = UserMessage.describe(error)
            if !text.isEmpty {
                stations = .failed(text, stale: stations.value)
                message = text
            }
        }
    }

    func loadSeries(services: AppServices, policy: NetworkPolicy) async {
        guard let selectedID else { return }
        if series.value == nil { series = .loading }
        do {
            let points = try await services.observations.series(stationID: selectedID, hours: range.rawValue, policy: policy)
            guard !Task.isCancelled else { return }
            series = .loaded(points, fetchedAt: Date(), stale: false)
        } catch {
            guard !Task.isCancelled else { return }
            let text = UserMessage.describe(error)
            if !text.isEmpty { series = .failed(text, stale: series.value) }
        }
    }
}

struct ObservationScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(PlaceStore.self) private var places
    @Environment(Preferences.self) private var preferences
    @Environment(\.colorScheme) private var scheme
    @State private var model = ObservationModel()
    @State private var camera: MapCameraPosition = .automatic
    var reloadToken: Int

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("近くで測った値です。予報とは別です。")
                    .font(.title3)
                    .foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let message = model.message, model.stations.value == nil {
                    Card { EmptyState(title: "観測", message: message, symbol: "gauge.with.dots.needle.67percent") }
                }
                if let place = places.selected, let stations = model.stations.value {
                    let comprehensive = Geo.nearest(stations, latitude: place.latitude, longitude: place.longitude, kind: .comprehensive, limit: 3)
                    let rain = Geo.nearest(stations, latitude: place.latitude, longitude: place.longitude, kind: .rainOnly, limit: 3)
                    map(place: place, stations: comprehensive + rain)
                    stationGroup(title: "総合観測", candidates: comprehensive, place: place)
                    stationGroup(title: "雨量観測", candidates: rain, place: place)
                    if let reading = selectedReading {
                        metrics(reading, place: place)
                    }
                    chart
                } else if case .loading = model.stations {
                    ProgressView("観測所を探しています").frame(maxWidth: .infinity, minHeight: 80)
                }
                if let failure = model.stations.failure {
                    Card { FailureNote(message: failure) { Task { await reload(true) } } }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
        }
        .background(SkyBackground(code: nil, isDay: nil))
        .toolbarBackground(.hidden, for: .navigationBar)
        .refreshable { await reload(true) }
        .task(id: "\(places.selected?.id.uuidString ?? "")-\(reloadToken)") { await reload(false) }
        .task(id: "\(model.selectedID ?? "")-\(model.range.rawValue)") {
            let policy = services.paths.policy(reload: false, wifiOnly: preferences.wifiOnly)
            await model.loadSeries(services: services, policy: policy)
        }
    }

    private var selectedReading: ObservationReading? {
        guard let selectedID else { return nil }
        return model.readings[selectedID]
    }

    private var selectedID: String? { model.selectedID }

    private func map(place: Place, stations: [StationCandidate]) -> some View {
        Map(position: $camera) {
            Marker(place.name, coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude))
                .tint(Palette.solar)
            ForEach(stations) { candidate in
                Marker(candidate.station.name, coordinate: CLLocationCoordinate2D(latitude: candidate.station.latitude, longitude: candidate.station.longitude))
                    .tint(candidate.id == model.selectedID ? Palette.accent : Palette.navy)
            }
        }
        .mapStyle(.standard(elevation: .flat))
        .frame(height: 280)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityLabel(String(localized: "周辺の観測所"))
        .onAppear { frame(place, stations) }
    }

    private func frame(_ place: Place, _ stations: [StationCandidate]) {
        let coords = stations.map { CLLocationCoordinate2D(latitude: $0.station.latitude, longitude: $0.station.longitude) }
            + [CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)]
        guard let first = coords.first else { return }
        var region = MKCoordinateRegion(center: first, span: MKCoordinateSpan(latitudeDelta: 0.4, longitudeDelta: 0.4))
        var rect = MKMapRect.null
        for coordinate in coords {
            let point = MKMapPoint(coordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        region = MKCoordinateRegion(rect)
        camera = .region(region)
    }

    private func stationGroup(title: String, candidates: [StationCandidate], place: Place) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: title)
                if candidates.isEmpty {
                    Text("候補がありません").foregroundStyle(Palette.secondary)
                }
                ForEach(candidates) { candidate in
                    Button {
                        model.selectedID = candidate.id
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: candidate.station.name).font(.body.weight(.semibold))
                                Text(verbatim: "\(Measure.distance(candidate.meters)) · \(elevation(candidate.station, place: place))")
                                    .font(.caption)
                                    .foregroundStyle(Palette.secondary)
                            }
                            Spacer()
                            if model.selectedID == candidate.id {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.accent)
                            }
                        }
                        .frame(minHeight: 44)
                        .foregroundStyle(Palette.text)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(model.selectedID == candidate.id ? .isSelected : [])
                }
            }
        }
    }

    private func elevation(_ station: Station, place: Place) -> String {
        guard let elevation = station.elevationMeters else { return String(localized: "標高 —") }
        var text = String(localized: "標高 \(Measure.number(elevation, digits: 0)) m")
        if let altitude = place.altitudeMeters, let accuracy = place.altitudeAccuracy, accuracy <= 30 {
            text += " · " + String(localized: "測位高度との差 \(Measure.signed(elevation - altitude, digits: 0, suffix: " m"))")
        }
        return text
    }

    private func metrics(_ reading: ObservationReading, place: Place) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "最新の実測")
                Text(verbatim: Clock.dateTime(model.latestTime, zone: JMATime.zone))
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    valueTile("気温", reading.temperature, suffix: "°C")
                    valueTile("湿度", reading.humidity, suffix: "%")
                    valueTile("風速", reading.windSpeed, suffix: " m/s")
                    MetricTile(title: "風向", value: wind(reading.windDirection), caption: qualityCaption(reading.windDirection.quality))
                    valueTile("10分降水量", reading.precipitation10m, suffix: " mm")
                    valueTile("1時間降水量", reading.precipitation1h, suffix: " mm")
                    valueTile("24時間降水量", reading.precipitation24h, suffix: " mm")
                    valueTile("現地気圧", reading.stationPressure, suffix: " hPa")
                    valueTile("海面気圧", reading.seaLevelPressure, suffix: " hPa")
                    MetricTile(title: "視程", value: Measure.visibility(reading.visibility.quality == .missing ? nil : reading.visibility.value), caption: qualityCaption(reading.visibility.quality))
                    valueTile("積雪", reading.snow, suffix: " cm")
                    MetricTile(title: "日最大瞬間風速", value: Measure.number(shown(reading.dailyGust), digits: 1) + " m/s", caption: "日最大。現在の風とは別です")
                }
                SourceStamp(source: "気象庁アメダス", moment: Freshness.phrase(from: reading.time))
            }
        }
    }

    private func valueTile(_ title: String, _ qualified: Qualified<Double>, suffix: String) -> some View {
        MetricTile(title: title, value: Measure.number(shown(qualified), digits: 1) + suffix, caption: qualityCaption(qualified.quality), valueColor: tileColor(title, qualified))
    }

    private func tileColor(_ title: String, _ qualified: Qualified<Double>) -> Color {
        let value = shown(qualified)
        switch title {
        case "気温": return TemperatureInk.color(value, scheme: scheme)
        case "10分降水量", "1時間降水量", "24時間降水量":
            guard let value else { return Palette.text }
            return RainInk.color(probability: min(value * 10, 100), scheme: scheme)
        default: return Palette.text
        }
    }

    private func shown(_ qualified: Qualified<Double>) -> Double? {
        qualified.quality == .missing ? nil : qualified.value
    }

    private func qualityCaption(_ quality: Quality) -> String {
        switch quality {
        case .normal: return String(localized: "実測")
        case .missing: return String(localized: "データなし")
        case .unverified: return String(localized: "品質未確認。集計には使いません")
        }
    }

    private func wind(_ qualified: Qualified<Int>) -> String {
        guard qualified.quality != .missing, let code = qualified.value else { return Measure.missing }
        return "\(JMAWind.label(code: code)) (\(code))"
    }

    private var chart: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Picker("期間", selection: $model.range) {
                    ForEach(ObservationRange.allCases) { range in
                        Text(range.title).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(ObservationElement.allCases) { element in
                            Button(element.title) { model.element = element }
                                .buttonStyle(.bordered)
                                .tint(model.element == element ? Palette.accent : Palette.secondary)
                                .frame(minHeight: 44)
                        }
                    }
                }
                if let points = model.series.value {
                    let values = points.map { value($0) }
                    let segments = ChartSeries.segments(times: points.map(\.time), values: values)
                    if segments.isEmpty {
                        Text("この項目の正常値は、選んだ期間にありません。欠測はゼロにしていません。")
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondary)
                    } else {
                        LineChartCard(title: model.element.title, unit: unit, segments: segments, color: Palette.chart1, zone: JMATime.zone)
                    }
                    Text("品質未確認の値は線でつなぎません。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                } else if case .loading = model.series {
                    ProgressView()
                }
                if let failure = model.series.failure {
                    Text(failure).font(.subheadline)
                }
            }
        }
    }

    private var unit: String {
        switch model.element {
        case .temperature: return "°C"
        case .precipitation: return "mm"
        case .wind: return "m/s"
        case .humidity: return "%"
        case .pressure: return "hPa"
        case .visibility: return "m"
        case .snow: return "cm"
        }
    }

    private func value(_ reading: ObservationReading) -> Double? {
        let qualified: Qualified<Double>
        switch model.element {
        case .temperature: qualified = reading.temperature
        case .precipitation: qualified = reading.precipitation1h
        case .wind: qualified = reading.windSpeed
        case .humidity: qualified = reading.humidity
        case .pressure: qualified = reading.seaLevelPressure
        case .visibility: qualified = reading.visibility
        case .snow: qualified = reading.snow
        }
        return qualified.quality == .normal ? qualified.value : nil
    }

    private func reload(_ force: Bool) async {
        await model.load(place: places.selected, services: services, preferences: preferences, reload: force)
    }
}
