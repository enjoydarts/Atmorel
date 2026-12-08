import SwiftUI

@MainActor
@Observable
final class WeatherModel {
    var forecast: LoadPhase<ForecastBundle> = .idle
    var air: LoadPhase<AirReading> = .idle
    var warnings: LoadPhase<WarningBulletin> = .idle
    var selectedHour: Date?

    func load(place: Place?, services: AppServices, preferences: Preferences, places: PlaceStore, reload: Bool) async {
        guard let place else {
            forecast = .idle
            air = .idle
            warnings = .idle
            return
        }
        let placeID = place.id
        if forecast.value == nil { forecast = .loading }
        if air.value == nil { air = .loading }
        let policy = services.paths.policy(reload: reload, wifiOnly: preferences.wifiOnly)
        let modelID = preferences.forecastModel(for: place)
        async let forecastJob: Void = loadForecast(place: place, placeID: placeID, services: services, preferences: preferences, places: places, policy: policy, model: modelID)
        async let airJob: Void = loadAir(place: place, placeID: placeID, services: services, places: places, policy: policy)
        async let warningJob: Void = loadWarningsIfNeeded(place: place, placeID: placeID, services: services, places: places, policy: policy)
        _ = await (forecastJob, airJob, warningJob)
    }

    private func loadWarningsIfNeeded(place: Place, placeID: UUID, services: AppServices, places: PlaceStore, policy: NetworkPolicy) async {
        if place.isJapan {
            await loadWarnings(place: place, placeID: placeID, services: services, places: places, policy: policy)
        } else {
            warnings = .idle
        }
    }

    private func loadForecast(place: Place, placeID: UUID, services: AppServices, preferences: Preferences, places: PlaceStore, policy: NetworkPolicy, model: String?) async {
        let previous = forecast.value
        do {
            let remote = try await services.forecasts.load(place: place, model: model, policy: policy)
            guard !Task.isCancelled, places.selected?.id == placeID else { return }
            forecast = .loaded(remote.value, fetchedAt: remote.value.fetchedAt, stale: remote.stale)
            places.remember(bundle: remote.value, place: place, enabled: preferences.saveSnapshots)
        } catch {
            guard !Task.isCancelled, places.selected?.id == placeID else { return }
            let message = UserMessage.describe(error)
            if !message.isEmpty { forecast = .failed(message, stale: previous) }
        }
    }

    private func loadAir(place: Place, placeID: UUID, services: AppServices, places: PlaceStore, policy: NetworkPolicy) async {
        let previous = air.value
        do {
            let remote = try await services.air.load(place: place, policy: policy)
            guard !Task.isCancelled, places.selected?.id == placeID else { return }
            air = .loaded(remote.value, fetchedAt: remote.value.fetchedAt, stale: remote.stale)
        } catch {
            guard !Task.isCancelled else { return }
            let message = UserMessage.describe(error)
            if !message.isEmpty { air = .failed(message, stale: previous) }
        }
    }

    private func loadWarnings(place: Place, placeID: UUID, services: AppServices, places: PlaceStore, policy: NetworkPolicy) async {
        let office = resolvedOffice(place)
        guard let code = office else {
            warnings = .failed(String(localized: "府県を選ぶと警報・注意報の発表を表示します。"), stale: nil)
            return
        }
        let previous = warnings.value
        do {
            let remote = try await services.warnings.bulletin(officeCode: code, policy: policy)
            guard !Task.isCancelled, places.selected?.id == placeID else { return }
            warnings = .loaded(remote.value, fetchedAt: remote.value.issuedAt ?? Date(), stale: remote.stale)
        } catch {
            guard !Task.isCancelled else { return }
            let message = UserMessage.describe(error)
            if !message.isEmpty { warnings = .failed(message, stale: previous) }
        }
    }

    func resolvedOffice(_ place: Place) -> String? {
        if let office = RegionCatalog.office(code: place.officeCode) { return office.code }
        if case .unique(let office) = RegionCatalog.resolve(
            administrativeArea: place.administrativeArea,
            locality: place.locality,
            subLocality: "",
            countryCode: place.countryCode
        ) {
            return office.code
        }
        return nil
    }
}

struct WeatherScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(PlaceStore.self) private var places
    @Environment(Preferences.self) private var preferences
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var model = WeatherModel()
    var reloadToken: Int

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let place = places.selected {
                    if preferences.bikeMode { bikeBanner }
                    if let bundle = model.forecast.value {
                        content(bundle, place: place)
                    } else if case .loading = model.forecast {
                        ProgressView("予報を取得しています")
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                    if let message = model.forecast.failure {
                        Card { FailureNote(message: message) { Task { await reload(true) } } }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background)
        .refreshable { await reload(true) }
        .task(id: taskKey) { await reload(false) }
    }

    private var taskKey: String {
        "\(places.selected?.id.uuidString ?? "")-\(preferences.model.rawValue)-\(reloadToken)"
    }

    private var bikeBanner: some View {
        Label("止まってから確認してください。運転中の操作は想定していません。", systemImage: "bicycle")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.navy)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.solar, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private func content(_ bundle: ForecastBundle, place: Place) -> some View {
        if model.forecast.isStale {
            StaleNotice(text: String(localized: "保存済みの予報です。") + Freshness.phrase(from: bundle.fetchedAt))
        }
        if preferences.bikeMode {
            bikeMetrics(bundle)
        }
        hero(bundle, place: place)
        warningCard(place)
        hourly(bundle, place: place)
        charts(bundle, place: place)
        daily(bundle, place: place)
        details(bundle, place: place)
        airCard
        Text("緊急時は気象庁など公式情報を確認してください。このアプリだけで安全の判断をしないでください。")
            .font(.footnote)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func hero(_ bundle: ForecastBundle, place: Place) -> some View {
        let zone = place.timeZone
        let today = bundle.daily.first
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("モデル推計")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Palette.mist, in: Capsule())
                    Spacer()
                    Image(systemName: WeatherCode.symbol(code: bundle.code, isDay: bundle.isDay))
                        .font(.title2)
                        .foregroundStyle(Palette.accent)
                        .accessibilityHidden(true)
                }
                Text(verbatim: Measure.temperature(bundle.temperature, unit: preferences.temperature))
                    .font(.system(size: 52, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(Palette.text)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(WeatherCode.label(code: bundle.code))
                    .font(.title3)
                    .foregroundStyle(Palette.text)
                Text(String(localized: "体感 \(Measure.temperature(bundle.apparent, unit: preferences.temperature))"))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                Text(verbatim: "\(Measure.temperature(today?.minimum, unit: preferences.temperature))  /  \(Measure.temperature(today?.maximum, unit: preferences.temperature))")
                    .font(.body.monospacedDigit())
                    .foregroundStyle(Palette.text)
                    .accessibilityLabel(String(localized: "最低 \(Measure.temperature(today?.minimum, unit: preferences.temperature))、最高 \(Measure.temperature(today?.maximum, unit: preferences.temperature))"))
                SourceStamp(
                    source: modelName(bundle.modelID),
                    moment: Clock.dateTime(bundle.currentTime, zone: zone)
                )
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func warningCard(_ place: Place) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "警報・注意報")
                switch model.warnings {
                case .idle, .loading:
                    Text("発表の取得前です。未取得を「警報なし」とは扱いません。")
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondary)
                case .failed(let message, let stale):
                    Text(message).font(.subheadline).foregroundStyle(Palette.text)
                    if let stale { warningBody(stale) }
                case .loaded(let bulletin, _, _):
                    warningBody(bulletin)
                }
                Link(destination: OfficialLinks.warnings) {
                    Label("気象庁の警報・注意報を開く", systemImage: "arrow.up.right.square")
                        .frame(minHeight: 44)
                }
            }
        }
    }

    @ViewBuilder
    private func warningBody(_ bulletin: WarningBulletin) -> some View {
        if let issued = bulletin.issuedAt, Date().timeIntervalSince(issued) > 24 * 3600 {
            Text("この発表は24時間より前のものです。現在の状況は公式ページで確認してください。")
                .font(.subheadline)
                .foregroundStyle(Palette.navy)
        }
        if let issued = bulletin.issuedAt {
            Text(verbatim: "\(bulletin.officeName) · \(Clock.dateTime(issued, zone: JMATime.zone))")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
        }
        if !bulletin.headline.isEmpty {
            Text(verbatim: bulletin.headline)
                .font(.body)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        let active = bulletin.lines.filter(\.isActive)
        let lifted = bulletin.lines.filter(\.isLifted)
        if active.isEmpty && lifted.isEmpty {
            Text("この発表の取得結果に、継続・発表中の項目は含まれていません。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
        }
        ForEach(active.prefix(12)) { line in
            Text(verbatim: "\(line.areaName)  \(line.name ?? line.code ?? "")  \(line.status)")
                .font(.subheadline)
                .foregroundStyle(Palette.text)
        }
        if !lifted.isEmpty {
            Text(String(format: String(localized: "解除 %lld件"), lifted.count))
                .font(.caption)
                .foregroundStyle(Palette.secondary)
        }
    }

    private func hourly(_ bundle: ForecastBundle, place: Place) -> some View {
        let hours = Array(bundle.hourly.prefix(48))
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "48時間")
                if let selected = model.selectedHour, let hour = hours.first(where: { $0.time == selected }) {
                    Text(verbatim: "\(Clock.hour(hour.time, zone: place.timeZone))  \(Measure.temperature(hour.temperature, unit: preferences.temperature))  \(Measure.percent(hour.precipitationProbability))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Palette.text)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(hours) { hour in
                            Button {
                                model.selectedHour = hour.time
                            } label: {
                                VStack(spacing: 6) {
                                    Text(Clock.hour(hour.time, zone: place.timeZone))
                                        .font(.caption)
                                    Image(systemName: WeatherCode.symbol(code: hour.code, isDay: nil))
                                        .accessibilityHidden(true)
                                    Text(verbatim: Measure.temperature(hour.temperature, unit: preferences.temperature))
                                        .font(.subheadline.monospacedDigit())
                                    Text(verbatim: Measure.percent(hour.precipitationProbability))
                                        .font(.caption.monospacedDigit())
                                    Image(systemName: "drop")
                                        .font(.caption2)
                                        .accessibilityHidden(true)
                                }
                                .foregroundStyle(Palette.text)
                                .frame(width: 72, height: 128)
                                .background(model.selectedHour == hour.time ? Palette.mist : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(PressStyle())
                            .accessibilityLabel(Text(verbatim: "\(Clock.hour(hour.time, zone: place.timeZone)) \(WeatherCode.label(code: hour.code)) \(Measure.temperature(hour.temperature, unit: preferences.temperature)) \(Measure.percent(hour.precipitationProbability))"))
                        }
                    }
                }
                SourceStamp(source: "Open-Meteo", moment: Freshness.phrase(from: bundle.fetchedAt))
            }
        }
    }

    private func charts(_ bundle: ForecastBundle, place: Place) -> some View {
        let hours = Array(bundle.hourly.prefix(48))
        let temperature = ChartSeries.segments(times: hours.map(\.time), values: hours.map(\.temperature))
        let probability = ChartSeries.segments(times: hours.map(\.time), values: hours.map(\.precipitationProbability))
        return VStack(spacing: 16) {
            Card {
                LineChartCard(title: "気温", unit: "°C", segments: temperature, color: Palette.chart1, zone: place.timeZone)
            }
            Card {
                LineChartCard(title: "降水確率", unit: "%", segments: probability, color: Palette.chart2, zone: place.timeZone)
            }
        }
    }

    private func daily(_ bundle: ForecastBundle, place: Place) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(title: String(format: String(localized: "%lld日先まで"), bundle.daily.count))
                ForEach(bundle.daily) { day in
                    HStack(spacing: 12) {
                        Text(Clock.day(day.time, zone: place.timeZone))
                            .frame(width: 108, alignment: .leading)
                        Image(systemName: WeatherCode.symbol(code: day.code, isDay: true))
                            .frame(width: 24)
                            .accessibilityHidden(true)
                        Text(verbatim: Measure.percent(day.precipitationProbability))
                            .frame(width: 48, alignment: .trailing)
                            .monospacedDigit()
                        Text(verbatim: Measure.temperature(day.minimum, unit: preferences.temperature))
                            .frame(width: 64, alignment: .trailing)
                            .monospacedDigit()
                        Text(verbatim: Measure.temperature(day.maximum, unit: preferences.temperature))
                            .frame(width: 64, alignment: .trailing)
                            .monospacedDigit()
                    }
                    .font(.subheadline)
                    .foregroundStyle(Palette.text)
                    .frame(minHeight: 44)
                    .accessibilityElement(children: .combine)
                }
                SourceStamp(source: modelName(bundle.modelID), moment: Freshness.phrase(from: bundle.fetchedAt))
            }
        }
    }

    private func details(_ bundle: ForecastBundle, place: Place) -> some View {
        let today = bundle.daily.first
        let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "要素")
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    MetricTile(title: "湿度", value: Measure.percent(bundle.humidity), caption: "モデル推計")
                    MetricTile(title: "露点", value: Measure.temperature(bundle.dewPointNow, unit: preferences.temperature), caption: "直近の時別")
                    MetricTile(title: "海面気圧", value: Measure.hectopascals(bundle.pressureMSL), caption: "hPa")
                    MetricTile(title: "地上気圧", value: Measure.hectopascals(bundle.surfacePressure), caption: "hPa")
                    MetricTile(title: "風", value: "\(JMAWind.label(degrees: bundle.windDirection)) \(Measure.wind(bundle.windSpeed, unit: preferences.wind))", caption: "10 m")
                    MetricTile(title: "突風", value: Measure.wind(bundle.gust, unit: preferences.wind), caption: "モデル推計")
                    MetricTile(title: "視程", value: Measure.visibility(bundle.visibilityNow), caption: "直近の時別")
                    MetricTile(title: "UV", value: Measure.number(bundle.uvNow, digits: 1), caption: "指数")
                    MetricTile(title: "日の出", value: Clock.dateTime(today?.sunrise, zone: place.timeZone), caption: "")
                    MetricTile(title: "日の入", value: Clock.dateTime(today?.sunset, zone: place.timeZone), caption: "")
                    MetricTile(title: "積雪深", value: Measure.metersDepth(bundle.snowDepthNow), caption: "Open-Meteoはm")
                    MetricTile(title: "降水量", value: Measure.millimeters(bundle.precipitation), caption: "現在値")
                }
                SourceStamp(source: "Open-Meteo", moment: Freshness.phrase(from: bundle.fetchedAt))
            }
        }
    }

    private func bikeMetrics(_ bundle: ForecastBundle) -> some View {
        Card {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                MetricTile(title: "降水確率", value: Measure.percent(bundle.hourly.first?.precipitationProbability), caption: "直近")
                MetricTile(title: "突風", value: Measure.wind(bundle.gust, unit: preferences.wind), caption: "モデル推計")
                MetricTile(title: "体感", value: Measure.temperature(bundle.apparent, unit: preferences.temperature), caption: "モデル推計")
                MetricTile(title: "視程", value: Measure.visibility(bundle.visibilityNow), caption: "直近の時別")
            }
        }
    }

    @ViewBuilder
    private var airCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "空気質")
                switch model.air {
                case .idle, .loading:
                    Text("取得しています").font(.subheadline).foregroundStyle(Palette.secondary)
                case .failed(let message, let stale):
                    Text(message).font(.subheadline)
                    if let stale { airBody(stale) }
                case .loaded(let reading, _, _):
                    airBody(reading)
                }
            }
        }
    }

    private func airBody(_ reading: AirReading) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                MetricTile(title: "PM2.5", value: Measure.number(reading.pm25, digits: 1) + " µg/m³", caption: "")
                MetricTile(title: "PM10", value: Measure.number(reading.pm10, digits: 1) + " µg/m³", caption: "")
                MetricTile(title: "US AQI", value: Measure.number(reading.usAQI, digits: 0), caption: USAirQuality.category(reading.usAQI) ?? "")
                MetricTile(title: "European AQI", value: Measure.number(reading.europeanAQI, digits: 0), caption: "ヨーロッパ指標")
            }
            if reading.pollen.isEmpty {
                Text("花粉の値はこの地点の応答に含まれていません。数値は作りません。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
            SourceStamp(source: "Open-Meteo Air Quality", moment: Freshness.phrase(from: reading.fetchedAt))
        }
    }

    private func modelName(_ id: String?) -> String {
        switch id {
        case "jma_seamless": return "Open-Meteo · JMA"
        case "ecmwf_ifs025": return "Open-Meteo · ECMWF"
        case "gfs_seamless": return "Open-Meteo · GFS"
        case nil: return "Open-Meteo"
        default: return "Open-Meteo · \(id ?? "")"
        }
    }

    private func reload(_ force: Bool) async {
        await model.load(place: places.selected, services: services, preferences: preferences, places: places, reload: force)
    }
}
