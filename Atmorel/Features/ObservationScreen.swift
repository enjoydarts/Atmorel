import Charts
import MapKit
import SwiftUI

enum ObservationRange: Int, CaseIterable, Identifiable {
    case day = 24
    case twoDays = 48
    case threeDays = 72
    case week = 168
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .day: return String(localized: "24時間")
        case .twoDays: return String(localized: "48時間")
        case .threeDays: return String(localized: "72時間")
        case .week: return String(localized: "7日")
        }
    }
}

enum ObservationMapMode: String, CaseIterable, Identifiable {
    case temperature, precipitation, wind, snow
    var id: String { rawValue }
    var title: String {
        switch self {
        case .temperature: return String(localized: "気温")
        case .precipitation: return String(localized: "降水")
        case .wind: return String(localized: "風")
        case .snow: return String(localized: "積雪")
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
    var mapMode: ObservationMapMode = .temperature
    var nearbyTemperatures: LoadPhase<[ComparisonSeries]> = .idle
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

    func loadNearbyTemperatures(stations: [StationCandidate], services: AppServices, policy: NetworkPolicy) async {
        let ids = stations.prefix(3).map(\.id)
        guard !ids.isEmpty else { return }
        nearbyTemperatures = .loading
        var series: [ComparisonSeries] = []
        for id in ids {
            guard !Task.isCancelled else { return }
            guard let points = try? await services.observations.series(stationID: id, hours: 24, policy: policy) else { continue }
            let mapped = points.map { reading in
                let temperature = reading.temperature
                let value = temperature.quality == .normal ? temperature.value : nil
                return ComparisonPoint(time: reading.time, value: value)
            }
            if mapped.contains(where: { $0.value != nil }) {
                series.append(ComparisonSeries(id: id, points: mapped))
            }
        }
        guard !Task.isCancelled else { return }
        if series.isEmpty {
            nearbyTemperatures = .failed(String(localized: "24時間の正常な気温がありません。"), stale: nil)
        } else {
            nearbyTemperatures = .loaded(series, fetchedAt: Date(), stale: false)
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
                    let comprehensive = Geo.within(stations, latitude: place.latitude, longitude: place.longitude, kind: .comprehensive, limit: 8, meters: 80_000)
                    let rain = Geo.within(stations, latitude: place.latitude, longitude: place.longitude, kind: .rainOnly, limit: 6, meters: 80_000)
                    let saved = favorites(stations, place: place)
                    map(place: place, stations: comprehensive + rain)
                    if !saved.isEmpty {
                        stationGroup(title: "お気に入り", candidates: saved, place: place)
                    }
                    stationGroup(title: "総合観測", candidates: comprehensive, place: place)
                    stationGroup(title: "雨量観測", candidates: rain, place: place)
                    if let reading = selectedReading {
                        metrics(reading, place: place)
                    }
                    chart
                    nearbyTemperatures(comprehensive)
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
        VStack(alignment: .leading, spacing: 10) {
            Picker("地図", selection: $model.mapMode) {
                ForEach(ObservationMapMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Map(position: $camera) {
                Marker(place.name, coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude))
                    .tint(Palette.solar)
                ForEach(stations) { candidate in
                    Annotation(candidate.station.name, coordinate: CLLocationCoordinate2D(latitude: candidate.station.latitude, longitude: candidate.station.longitude)) {
                        Button {
                            model.selectedID = candidate.id
                        } label: {
                            markerLabel(candidate)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat))
            .frame(height: 280)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .accessibilityLabel(String(localized: "周辺の観測所"))
            .onAppear { frame(place, stations) }
            Text("色は同じ時刻の実測です。値が無い地点は灰色のままです。80 km 以内です。")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func markerLabel(_ candidate: StationCandidate) -> some View {
        let reading = model.readings[candidate.id]
        let selected = candidate.id == model.selectedID
        return Text(verbatim: markerText(reading))
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(scheme == .dark ? Palette.navy : Color.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(markerColor(reading), in: Capsule())
            .overlay {
                if selected {
                    Capsule().strokeBorder(Palette.solar, lineWidth: 2)
                }
            }
            .accessibilityLabel(Text(verbatim: "\(candidate.station.name) \(markerText(reading))"))
    }

    private func markerText(_ reading: ObservationReading?) -> String {
        guard let reading else { return Measure.missing }
        let qualified = mapValue(reading)
        guard qualified.quality == .normal else { return Measure.missing }
        return Measure.number(qualified.value, digits: 1)
    }

    private func markerColor(_ reading: ObservationReading?) -> Color {
        guard let reading else { return Palette.secondary }
        let qualified = mapValue(reading)
        guard qualified.quality == .normal, let value = qualified.value, value.isFinite else { return Palette.secondary }
        switch model.mapMode {
        case .temperature:
            return TemperatureInk.color(value, scheme: scheme)
        case .precipitation, .wind:
            let scale = model.mapMode == .precipitation ? 5.0 : 15.0
            let weight = min(max(value / scale, 0), 1)
            return RainInk.color(probability: weight * 100, scheme: scheme)
        case .snow:
            return TemperatureInk.color(value > 0 ? -6 : 6, scheme: scheme)
        }
    }

    private func mapValue(_ reading: ObservationReading) -> Qualified<Double> {
        switch model.mapMode {
        case .temperature: return reading.temperature
        case .precipitation: return reading.precipitation1h
        case .wind: return reading.windSpeed
        case .snow: return reading.snow
        }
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
                    HStack(alignment: .center, spacing: 8) {
                        Button {
                            model.selectedID = candidate.id
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: candidate.station.name).font(.body.weight(.semibold))
                                Text(verbatim: "\(Measure.distance(candidate.meters)) · \(elevation(candidate.station, place: place))")
                                    .font(.caption)
                                    .foregroundStyle(Palette.secondary)
                                Text(verbatim: liveLine(model.readings[candidate.id]))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Palette.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(verbatim: StationElements.caption(candidate.station.elements))
                                    .font(.caption2)
                                    .foregroundStyle(Palette.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .foregroundStyle(Palette.text)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityAddTraits(model.selectedID == candidate.id ? .isSelected : [])
                        Button {
                            preferences.toggleStation(candidate.id)
                        } label: {
                            Image(systemName: preferences.favoriteStations.contains(candidate.id) ? "star.fill" : "star")
                                .foregroundStyle(Palette.accent)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(preferences.favoriteStations.contains(candidate.id) ? "お気に入りから外す" : "お気に入りに入れる"))
                    }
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
                        spanLine(ObservationMath.span(points))
                    }
                    Text("品質未確認の値は線でつなぎません。積算は10分降水量の正常値だけです。1時間降水量は時間が重なるので足しません。30日分の10分値は、点ファイルが多いので取りにいきません。")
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

    private func favorites(_ stations: [Station], place: Place) -> [StationCandidate] {
        preferences.favoriteStations.compactMap { id in
            guard let station = stations.first(where: { $0.id == id }) else { return nil }
            let meters = Geo.haversineMeters(lat1: place.latitude, lon1: place.longitude, lat2: station.latitude, lon2: station.longitude)
            return StationCandidate(station: station, meters: meters)
        }
    }

    private func liveLine(_ reading: ObservationReading?) -> String {
        guard let reading else { return String(localized: "この時刻の実況なし") }
        func part(_ title: String, _ qualified: Qualified<Double>, _ suffix: String) -> String {
            guard qualified.quality == .normal else { return "\(title) —" }
            return "\(title) \(Measure.number(qualified.value, digits: 1))\(suffix)"
        }
        return [
            part(String(localized: "気温"), reading.temperature, "℃"),
            part(String(localized: "湿度"), reading.humidity, "%"),
            part(String(localized: "風"), reading.windSpeed, "m/s"),
            part(String(localized: "降水"), reading.precipitation1h, "mm"),
            part(String(localized: "積雪"), reading.snow, "cm")
        ].joined(separator: "  ")
    }

    private func spanLine(_ span: ObservationSpan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let high = span.high, let low = span.low {
                Text(verbatim: "この期間の最高 \(Measure.number(high, digits: 1))℃、最低 \(Measure.number(low, digits: 1))℃（正常値 \(span.temperatureCount) 件）")
                    .font(.subheadline)
                    .foregroundStyle(Palette.text)
            }
            if let sum = span.tenMinutePrecipitation {
                Text(verbatim: "10分降水量の積算 \(Measure.number(sum, digits: 1)) mm（\(span.precipitationCount) 件）")
                    .font(.subheadline)
                    .foregroundStyle(Palette.text)
            }
        }
    }

    private func nearbyTemperatures(_ stations: [StationCandidate]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("近くの気温")
                .font(.title3.weight(.medium))
            Text("選んだときだけ、近い総合観測所を3つまで、直近24時間の気温で重ねます。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("24時間を重ねる") {
                let policy = services.paths.policy(reload: true, wifiOnly: preferences.wifiOnly)
                Task { await model.loadNearbyTemperatures(stations: stations, services: services, policy: policy) }
            }
            .buttonStyle(.bordered)
            .tint(Palette.accent)
            .frame(minHeight: 44)
            switch model.nearbyTemperatures {
            case .idle:
                EmptyView()
            case .loading:
                ProgressView("観測を重ねています")
            case .failed(let message, _):
                Text(message).font(.subheadline)
            case .loaded(let series, _, _):
                nearbyChart(series, stations: stations)
            }
        }
    }

    private func nearbyChart(_ series: [ComparisonSeries], stations: [StationCandidate]) -> some View {
        let colors = [Palette.chart1, Palette.chart2, Palette.accent]
        return VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(Array(series.enumerated()), id: \.element.id) { index, item in
                    ForEach(item.points) { point in
                        if let value = point.value {
                            LineMark(
                                x: .value("時刻", point.time),
                                y: .value("°C", value),
                                series: .value("観測所", item.id)
                            )
                            .foregroundStyle(colors[index % colors.count])
                        }
                    }
                }
            }
            .frame(height: 180)
            .accessibilityLabel(String(localized: "近くの気温"))
            ForEach(Array(series.enumerated()), id: \.element.id) { index, item in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(colors[index % colors.count])
                        .frame(width: 22, height: 3)
                    Text(verbatim: stations.first { $0.id == item.id }?.station.name ?? item.id)
                        .font(.caption)
                }
            }
            Text("欠測の時刻は線にしません。")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
        }
    }

    private func reload(_ force: Bool) async {
        await model.load(place: places.selected, services: services, preferences: preferences, reload: force)
    }
}
