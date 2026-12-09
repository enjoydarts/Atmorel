import SwiftUI

@MainActor
@Observable
final class WeatherModel {
    var forecast: LoadPhase<ForecastBundle> = .idle
    var air: LoadPhase<AirReading> = .idle
    var warnings: LoadPhase<WarningBulletin> = .idle
    var outlook: LoadPhase<WarningOutlook> = .idle
    var chance: LoadPhase<ForecastBundle> = .idle
    var selectedHour: Date?

    func load(place: Place?, services: AppServices, preferences: Preferences, places: PlaceStore, reload: Bool) async {
        guard let place else {
            forecast = .idle
            air = .idle
            warnings = .idle
            outlook = .idle
            chance = .idle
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
        async let outlookJob: Void = loadOutlookIfNeeded(place: place, placeID: placeID, services: services, places: places, policy: policy)
        async let chanceJob: Void = loadChanceIfNeeded(place: place, placeID: placeID, services: services, places: places, policy: policy, model: modelID)
        _ = await (forecastJob, airJob, warningJob, outlookJob, chanceJob)
    }

    private func loadChanceIfNeeded(place: Place, placeID: UUID, services: AppServices, places: PlaceStore, policy: NetworkPolicy, model: String?) async {
        guard model == "jma_seamless" else {
            chance = .idle
            return
        }
        let previous = chance.value
        if previous == nil { chance = .loading }
        do {
            let remote = try await services.forecasts.precipitationProbability(place: place, policy: policy)
            guard !Task.isCancelled, places.selected?.id == placeID else { return }
            chance = .loaded(remote.value, fetchedAt: remote.value.fetchedAt, stale: remote.stale)
        } catch {
            guard !Task.isCancelled, places.selected?.id == placeID else { return }
            let message = UserMessage.describe(error)
            if !message.isEmpty { chance = .failed(message, stale: previous) }
        }
    }

    private func loadWarningsIfNeeded(place: Place, placeID: UUID, services: AppServices, places: PlaceStore, policy: NetworkPolicy) async {
        if place.isJapan {
            await loadWarnings(place: place, placeID: placeID, services: services, places: places, policy: policy)
        } else {
            warnings = .idle
        }
    }

    private func loadOutlookIfNeeded(place: Place, placeID: UUID, services: AppServices, places: PlaceStore, policy: NetworkPolicy) async {
        guard place.isJapan else {
            outlook = .idle
            return
        }
        let previous = outlook.value
        if previous == nil { outlook = .loading }
        do {
            let remote = try await services.warnings.outlook(place: place, policy: policy)
            guard !Task.isCancelled, places.selected?.id == placeID else { return }
            let fetched = remote.value.issuedAt ?? Date()
            outlook = .loaded(remote.value, fetchedAt: fetched, stale: remote.stale)
        } catch {
            guard !Task.isCancelled, places.selected?.id == placeID else { return }
            let message = UserMessage.describe(error)
            if !message.isEmpty { outlook = .failed(message, stale: previous) }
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
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize = 84
    @ScaledMetric(relativeTo: .title2) private var medallion = 92
    @State private var model = WeatherModel()
    var reloadToken: Int

    var body: some View {
        let bundle = model.forecast.value
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                if let place = places.selected {
                    if let bundle {
                        content(bundle, place: place)
                    } else if case .loading = model.forecast {
                        ProgressView("空の様子を見ています")
                            .font(.body)
                            .frame(maxWidth: .infinity, minHeight: 180)
                    }
                    if let message = model.forecast.failure {
                        FailureNote(message: message) { Task { await reload(true) } }
                            .padding(.top, 8)
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .frame(maxWidth: 880)
            .frame(maxWidth: .infinity)
        }
        .background(SkyBackground(code: bundle?.code, isDay: bundle?.isDay))
        .toolbarBackground(.hidden, for: .navigationBar)
        .refreshable { await reload(true) }
        .task(id: taskKey) { await reload(false) }
    }

    private var taskKey: String {
        "\(places.selected?.id.uuidString ?? "")-\(preferences.model.rawValue)-\(reloadToken)"
    }

    private var bikeBanner: some View {
        Text("止まってから見てください。")
            .font(.subheadline)
            .foregroundStyle(Palette.navy)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.solar.opacity(0.85), in: Capsule())
    }

    @ViewBuilder
    private func content(_ bundle: ForecastBundle, place: Place) -> some View {
        hero(bundle, place: place)
        if preferences.bikeMode { bikeBanner }
        if preferences.bikeMode { bikeMetrics(bundle) }
        if model.forecast.isStale {
            Text("少し前に保存した予報です。\(Freshness.phrase(from: bundle.fetchedAt))")
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
        }
        hourly(bundle, place: place)
        daily(bundle, place: place)
        warningCard(place)
        details(bundle, place: place)
        airCard
        charts(bundle, place: place)
        Text(verbatim: "\(modelName(bundle.modelID))の推計です。観測値とは分けています。緊急時は公式情報を確認してください。")
            .font(.footnote)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func hero(_ bundle: ForecastBundle, place: Place) -> some View {
        let today = bundle.daily.first
        let insight = WeatherInsight.sentence(
            code: bundle.code,
            temperature: bundle.temperature,
            apparent: bundle.apparent,
            wind: bundle.windSpeed,
            overnightLow: today?.minimum,
            rainLater: WeatherInsight.rainLater(bundle.hourly)
        )
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(WeatherCode.label(code: bundle.code))
                        .font(.title2.weight(.medium))
                        .foregroundStyle(Palette.text)
                    Text(verbatim: Measure.temperature(bundle.temperature, unit: preferences.temperature))
                        .font(.system(size: heroSize, weight: .light, design: .rounded).monospacedDigit())
                        .foregroundStyle(TemperatureInk.color(bundle.temperature, scheme: scheme))
                        .minimumScaleFactor(0.4)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                WeatherMedallion(code: bundle.code, isDay: bundle.isDay, diameter: medallion)
            }
            if today?.minimum != nil || today?.maximum != nil {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        labeled("最低", Measure.temperature(today?.minimum, unit: preferences.temperature), celsius: today?.minimum)
                        Spacer(minLength: 8)
                        labeled("体感", Measure.temperature(bundle.apparent, unit: preferences.temperature), celsius: bundle.apparent, alignment: .center)
                        Spacer(minLength: 8)
                        labeled("最高", Measure.temperature(today?.maximum, unit: preferences.temperature), celsius: today?.maximum, alignment: .trailing)
                    }
                    TemperatureScale(low: today?.minimum, high: today?.maximum, marker: bundle.apparent)
                        .frame(height: 16)
                }
            } else {
                labeled("体感", Measure.temperature(bundle.apparent, unit: preferences.temperature), celsius: bundle.apparent)
            }
            if let insight {
                Text(insight)
                    .font(.title3)
                    .foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let shift = outlook(bundle) {
                Text(shift)
                    .font(.body)
                    .foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(heroCaption(bundle, place: place))
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func labeled(_ title: String, _ value: String, celsius: Double?, alignment: HorizontalAlignment = .leading) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Palette.secondary)
            Text(verbatim: value)
                .font(.title3.weight(.medium).monospacedDigit())
                .foregroundStyle(TemperatureInk.color(celsius, scheme: scheme))
        }
    }

    @ViewBuilder
    private func warningCard(_ place: Place) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.warnings {
            case .idle, .loading:
                Text("警報・注意報は、取得できるまで「なし」とは書きません。")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
            case .failed(let message, let stale):
                Text(message).font(.subheadline).foregroundStyle(Palette.text)
                if let stale { warningBody(stale) }
            case .loaded(let bulletin, _, _):
                warningBody(bulletin)
            }
            Link(destination: OfficialLinks.warnings) {
                Text("気象庁の発表を開く")
                    .font(.subheadline)
                    .frame(minHeight: 44, alignment: .leading)
            }
            outlookSection
        }
    }

    @ViewBuilder
    private var outlookSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("明日までの見通し")
                .font(.title3.weight(.medium))
                .foregroundStyle(Palette.text)
                .padding(.top, 12)
            switch model.outlook {
            case .idle, .loading:
                Text("見通しは、取得できるまで「なし」とは書きません。")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
            case .failed(let message, let stale):
                Text(message).font(.subheadline).foregroundStyle(Palette.text)
                if let stale { outlookBody(stale) }
            case .loaded(let outlook, _, _):
                outlookBody(outlook)
            }
            Link(destination: outlookLink) {
                Text("気象庁の時系列情報を開く")
                    .font(.subheadline)
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
    }

    private var outlookLink: URL {
        if case .loaded(let outlook, _, _) = model.outlook, outlook.identified {
            return WarningTimeline.pageURL(areaCode: outlook.areaCode)
        }
        return OfficialLinks.warningTimeline
    }

    @ViewBuilder
    private func outlookBody(_ outlook: WarningOutlook) -> some View {
        if let issued = outlook.issuedAt, Date().timeIntervalSince(issued) > 24 * 3600 {
            StaleNotice(text: "この見通しは24時間より前のものです。現在の状況は公式ページで確認してください。")
        }
        if outlook.identified, let issued = outlook.issuedAt {
            let office = outlook.publishingOffice.isEmpty ? "" : "\(outlook.publishingOffice) · "
            let area = outlook.areaName.isEmpty ? "" : " · \(outlook.areaName)"
            Text(verbatim: "\(office)\(Clock.dateTime(issued, zone: JMATime.zone))\(area)")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
        }
        Text("警報・注意報の発表があってもなくても出る予測です。発表中の内容と違うことがあります。")
            .font(.footnote)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if !outlook.identified {
            Text("この地点の二次細分を一つに定められなかったため、見通しは出していません。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if !outlook.areaListed || !outlook.sawComparableCode {
            Text("参照できる見通しがありません。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
        } else if outlook.bands.isEmpty {
            Text("注意報級以上の見通しはありません。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
        } else {
            ForEach(outlook.bands) { band in
                outlookChip(band)
            }
        }
    }

    private func outlookChip(_ band: WarningOutlookBand) -> some View {
        let tint = outlookTint(band.level)
        let ink = band.level >= .danger ? Color.white : Color.black
        return HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(tint)
                .frame(width: 5, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: band.label)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.text)
                Text(verbatim: WarningTimeline.span(from: band.start, to: band.end))
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
            Spacer(minLength: 8)
            Text(verbatim: band.level.word)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(tint, in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func outlookTint(_ level: WarningOutlookLevel) -> Color {
        switch level {
        case .imminent: return Color(red: 12.0 / 255, green: 0, blue: 12.0 / 255)
        case .danger: return Color(red: 170.0 / 255, green: 0, blue: 170.0 / 255)
        case .warning: return Color(red: 255.0 / 255, green: 40.0 / 255, blue: 0)
        case .advisory: return Color(red: 242.0 / 255, green: 231.0 / 255, blue: 0)
        }
    }

    @ViewBuilder
    private func warningBody(_ bulletin: WarningBulletin) -> some View {
        if let issued = bulletin.issuedAt, Date().timeIntervalSince(issued) > 24 * 3600 {
            StaleNotice(text: "この発表は24時間より前のものです。現在の状況は公式ページで確認してください。")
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
            warningChip(line)
        }
        if !lifted.isEmpty {
            Text(String(format: String(localized: "解除 %lld件"), lifted.count))
                .font(.caption)
                .foregroundStyle(Palette.secondary)
        }
    }

    private func warningChip(_ line: WarningLine) -> some View {
        let tint = warningTint(line.name ?? line.code ?? "")
        return HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(tint)
                .frame(width: 5, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: line.name ?? line.code ?? line.status)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.text)
                Text(verbatim: line.areaName)
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func warningTint(_ name: String) -> Color {
        if name.contains("特別警報") { return Color(red: 0.48, green: 0.22, blue: 0.58) }
        if name.contains("警報") { return Color(red: 0.74, green: 0.22, blue: 0.22) }
        if name.contains("注意報") { return Color(red: 0.78, green: 0.56, blue: 0.10) }
        return Palette.accent
    }

    private func hourly(_ bundle: ForecastBundle, place: Place) -> some View {
        let hours = Array(bundle.hourly.prefix(48))
        let today = bundle.daily
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("これからの時間")
                    .font(.title3.weight(.medium))
                Spacer()
                Label(usesOtherChance(bundle) ? "降水確率" : "雨", systemImage: "drop.fill")
                    .font(.caption)
                    .foregroundStyle(RainInk.color(probability: 70, scheme: scheme))
                    .accessibilityHidden(true)
            }
            RainRibbon(hours: hours.map { hour in
                var copy = hour
                if let chance = shownChance(hour, bundle: bundle) {
                    copy.precipitationProbability = chance
                }
                return copy
            })
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(hours) { hour in
                        let selected = model.selectedHour == hour.time
                        Button {
                            model.selectedHour = hour.time
                        } label: {
                            VStack(spacing: 8) {
                                Text(Clock.hour(hour.time, zone: place.timeZone))
                                    .font(.caption2)
                                    .foregroundStyle(Palette.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                WeatherMedallion(code: hour.code, isDay: daylight(hour.time, days: today, zone: place.timeZone), diameter: 36)
                                Text(verbatim: Measure.temperature(hour.temperature, unit: preferences.temperature))
                                    .font(.callout.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(TemperatureInk.color(hour.temperature, scheme: scheme))
                                if selected {
                                    let chance = shownChance(hour, bundle: bundle)
                                    Text(verbatim: Measure.percent(chance))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(chance == nil ? Palette.secondary : RainInk.color(probability: chance ?? 0, scheme: scheme))
                                }
                            }
                            .frame(width: 58, height: selected ? 132 : 112, alignment: .top)
                            .padding(.top, 8)
                            .background(alignment: .bottom) {
                                let chance = shownChance(hour, bundle: bundle)
                                if let weight = RainSignal.weight(probability: chance, amount: chance == nil ? hour.precipitation : nil), weight > 0 {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(RainInk.color(probability: weight * 100, scheme: scheme).opacity(0.22 + 0.5 * weight))
                                        .frame(height: 34 + 78 * weight)
                                }
                            }
                            .background(selected ? Palette.surface.opacity(0.55) : Color.clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel(Text(verbatim: "\(Clock.hour(hour.time, zone: place.timeZone)) \(WeatherCode.label(code: hour.code)) \(Measure.temperature(hour.temperature, unit: preferences.temperature)) \(Measure.percent(shownChance(hour, bundle: bundle)))"))
                    }
                }
            }
        }
    }

    private func daylight(_ time: Date, days: [DayPoint], zone: TimeZone) -> Bool? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let day = days.first(where: { calendar.isDate($0.time, inSameDayAs: time) }),
              let sunrise = day.sunrise, let sunset = day.sunset else { return nil }
        return time >= sunrise && time < sunset
    }

    private func charts(_ bundle: ForecastBundle, place: Place) -> some View {
        let hours = Array(bundle.hourly.prefix(48))
        let temperature = ChartSeries.segments(times: hours.map(\.time), values: hours.map(\.temperature))
        let rain = rainChart(bundle)
        return VStack(alignment: .leading, spacing: 22) {
            Text("気温と雨の流れ")
                .font(.title3.weight(.medium))
            if !temperature.isEmpty {
                LineChartCard(title: "気温", unit: "°C", segments: temperature, color: Palette.chart1, zone: place.timeZone)
            }
            switch rain {
            case .ready(let segments, let note):
                LineChartCard(title: "降水確率", unit: "%", segments: segments, color: RainInk.color(probability: 80, scheme: scheme), zone: place.timeZone, yDomain: 0...100, filled: true)
                if let note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .waiting:
                VStack(alignment: .leading, spacing: 8) {
                    Text("降水確率")
                        .font(.title3.weight(.medium))
                    ProgressView("降水確率を取得しています")
                }
            case .unavailable(let message, let amount):
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !amount.isEmpty {
                    LineChartCard(title: "降水量", unit: "mm", segments: amount, color: RainInk.color(probability: 80, scheme: scheme), zone: place.timeZone, filled: true)
                }
            }
        }
    }

    private enum RainChart {
        case ready([ChartSeries.Segment], String?)
        case waiting
        case unavailable(String, [ChartSeries.Segment])
    }

    private func rainChart(_ bundle: ForecastBundle) -> RainChart {
        let ownHours = Array(bundle.hourly.prefix(48))
        let own = ChartSeries.segments(times: ownHours.map(\.time), values: ownHours.map(\.precipitationProbability))
        if !own.isEmpty { return .ready(own, nil) }
        if let extra = model.chance.value {
            let extraHours = Array(extra.hourly.prefix(48))
            let segments = ChartSeries.segments(times: extraHours.map(\.time), values: extraHours.map(\.precipitationProbability))
            if !segments.isEmpty {
                return .ready(segments, String(localized: "\(modelName(extra.modelID)) の降水確率です。いまの予報モデルには、時間別の降水確率が含まれていません。"))
            }
        }
        if case .loading = model.chance { return .waiting }
        let amount = ChartSeries.segments(times: ownHours.map(\.time), values: ownHours.map(\.precipitation))
        return .unavailable(String(localized: "この予報モデルには、時間別の降水確率が含まれていません。"), amount)
    }

    private func usesOtherChance(_ bundle: ForecastBundle) -> Bool {
        !bundle.hourly.contains { $0.precipitationProbability != nil } && model.chance.value != nil
    }

    private func shownChance(_ hour: HourPoint, bundle: ForecastBundle) -> Double? {
        if let own = hour.precipitationProbability { return own }
        guard usesOtherChance(bundle), let extra = model.chance.value else { return nil }
        return ChanceMatch.probability(at: hour.time, hours: extra.hourly)
    }

    private func shownDailyChance(_ day: DayPoint, place: Place, bundle: ForecastBundle) -> Double? {
        if let own = day.precipitationProbability { return own }
        guard usesOtherChance(bundle), let extra = model.chance.value else { return nil }
        return ChanceMatch.dailyMaximum(on: day.time, zone: place.timeZone, days: extra.daily, hours: extra.hourly)
    }

    private func daily(_ bundle: ForecastBundle, place: Place) -> some View {
        let lows = bundle.daily.compactMap(\.minimum)
        let highs = bundle.daily.compactMap(\.maximum)
        let domain: ClosedRange<Double>? = {
            guard let lo = lows.min(), let hi = highs.max() else { return nil }
            let pad = max((hi - lo) * 0.06, 0.6)
            return (lo - pad)...(hi + pad)
        }()
        return VStack(alignment: .leading, spacing: 4) {
            Text("この先")
                .font(.title3.weight(.medium))
                .padding(.bottom, 8)
            ForEach(bundle.daily) { day in
                dayRow(day, place: place, domain: domain, bundle: bundle)
            }
        }
    }

    private func dayRow(_ day: DayPoint, place: Place, domain: ClosedRange<Double>?, bundle: ForecastBundle) -> some View {
        let zone = place.timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let title = calendar.isDateInToday(day.time) ? String(localized: "今日") : Clock.weekday(day.time, zone: zone)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.text)
                Text(Clock.monthDay(day.time, zone: zone))
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
            .frame(width: 52, alignment: .leading)
            WeatherMedallion(code: day.code, isDay: true, diameter: 34)
            VStack(alignment: .leading, spacing: 4) {
                if day.minimum != nil, day.maximum != nil {
                    TemperatureScale(low: day.minimum, high: day.maximum, domain: domain)
                        .frame(height: 12)
                }
                HStack(spacing: 8) {
                    Text(verbatim: Measure.temperature(day.minimum, unit: preferences.temperature))
                        .foregroundStyle(TemperatureInk.color(day.minimum, scheme: scheme))
                    Spacer(minLength: 4)
                    if let probability = shownDailyChance(day, place: place, bundle: bundle) {
                        Label(Measure.percent(probability), systemImage: "drop.fill")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(RainInk.color(probability: probability, scheme: scheme))
                    }
                    Spacer(minLength: 4)
                    Text(verbatim: Measure.temperature(day.maximum, unit: preferences.temperature))
                        .foregroundStyle(TemperatureInk.color(day.maximum, scheme: scheme))
                }
                .font(.caption.weight(.medium).monospacedDigit())
            }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }

    private func details(_ bundle: ForecastBundle, place: Place) -> some View {
        let today = bundle.daily.first
        return VStack(alignment: .leading, spacing: 18) {
            Text("もう少し詳しく")
                .font(.title3.weight(.medium))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], alignment: .leading, spacing: 16) {
                quiet("湿度", Measure.percent(bundle.humidity), symbol: "humidity", tint: RainInk.color(probability: bundle.humidity ?? 0, scheme: scheme), fraction: bundle.humidity.map { $0 / 100 })
                quiet("露点", Measure.temperature(bundle.dewPointNow, unit: preferences.temperature), symbol: "thermometer.medium", tint: TemperatureInk.color(bundle.dewPointNow, scheme: scheme))
                windQuiet(bundle)
                quiet("突風", Measure.wind(bundle.gust, unit: preferences.wind), symbol: "wind", tint: Palette.accent)
                quiet("海面気圧", Measure.hectopascals(bundle.pressureMSL), symbol: "gauge.with.dots.needle.67percent", tint: Palette.navy)
                quiet("地上気圧", Measure.hectopascals(bundle.surfacePressure), symbol: "barometer", tint: Palette.navy)
                quiet("視程", Measure.visibility(bundle.visibilityNow), symbol: "eye", tint: Palette.accent)
                quiet("UV", Measure.number(bundle.uvNow, digits: 1), symbol: "sun.max", tint: UVInk.color(bundle.uvNow) ?? Palette.solar, fraction: bundle.uvNow.map { min($0 / 11, 1) })
                quiet("日の出", Clock.dateTime(today?.sunrise, zone: place.timeZone), symbol: "sunrise", tint: Color(red: 0.86, green: 0.55, blue: 0.28))
                quiet("日の入", Clock.dateTime(today?.sunset, zone: place.timeZone), symbol: "sunset", tint: Color(red: 0.55, green: 0.40, blue: 0.62))
                quiet("降水量", Measure.millimeters(bundle.precipitation), symbol: "drop.fill", tint: RainInk.color(probability: 60, scheme: scheme))
                quiet("積雪深", Measure.metersDepth(bundle.snowDepthNow), symbol: "snowflake", tint: ConditionInk.color(code: 73, scheme: scheme))
            }
        }
    }

    private func quiet(_ title: String, _ value: String, symbol: String? = nil, tint: Color = Palette.accent, fraction: Double? = nil) -> some View {
        HStack(alignment: .center, spacing: 10) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.subheadline)
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(tint.opacity(scheme == .dark ? 0.22 : 0.14), in: Circle())
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                Text(verbatim: value)
                    .font(.body.monospacedDigit())
                    .foregroundStyle(Palette.text)
                    .minimumScaleFactor(0.7)
                    .lineLimit(2)
                if let fraction, fraction.isFinite {
                    let amount = min(max(fraction, 0), 1)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.secondary.opacity(0.16))
                            Capsule().fill(tint).frame(width: geo.size.width * amount)
                        }
                    }
                    .frame(height: 4)
                    .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func windQuiet(_ bundle: ForecastBundle) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: bundle.windDirection == nil ? "wind" : "location.north.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .rotationEffect(.degrees(bundle.windDirection ?? 0))
                .frame(width: 32, height: 32)
                .background(Palette.accent.opacity(scheme == .dark ? 0.22 : 0.14), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("風")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                Text(verbatim: "\(JMAWind.label(degrees: bundle.windDirection)) \(Measure.wind(bundle.windSpeed, unit: preferences.wind))")
                    .font(.body.monospacedDigit())
                    .foregroundStyle(Palette.text)
                    .minimumScaleFactor(0.7)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func bikeMetrics(_ bundle: ForecastBundle) -> some View {
        HStack(spacing: 16) {
            quiet("降水", Measure.percent(bundle.hourly.first?.precipitationProbability))
            quiet("突風", Measure.wind(bundle.gust, unit: preferences.wind))
            quiet("体感", Measure.temperature(bundle.apparent, unit: preferences.temperature))
            quiet("視程", Measure.visibility(bundle.visibilityNow))
        }
    }

    @ViewBuilder
    private var airCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("空気")
                .font(.title3.weight(.medium))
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

    private func airBody(_ reading: AirReading) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let tint = AirInk.us(reading.usAQI), let name = USAirQuality.category(reading.usAQI) {
                HStack(spacing: 8) {
                    Circle().fill(tint).frame(width: 12, height: 12)
                    Text(verbatim: "\(Measure.number(reading.usAQI, digits: 0))  \(name)")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(Palette.text)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(tint.opacity(0.16), in: Capsule())
                .accessibilityElement(children: .combine)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 16) {
                quiet("PM2.5", Measure.number(reading.pm25, digits: 1), symbol: "aqi.medium", tint: Palette.accent)
                quiet("PM10", Measure.number(reading.pm10, digits: 1), symbol: "aqi.low", tint: Palette.accent)
                quiet("European AQI", Measure.number(reading.europeanAQI, digits: 0), symbol: "leaf", tint: Palette.accent)
            }
            if reading.pollen.isEmpty {
                Text("花粉の値はこの地点の応答に含まれていません。数値は作りません。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
            SourceStamp(source: "Open-Meteo Air Quality", moment: Freshness.phrase(from: reading.fetchedAt))
        }
    }

    private func outlook(_ bundle: ForecastBundle) -> String? {
        let tomorrow = bundle.daily.dropFirst().first?.maximum
        if let shift = WeatherInsight.shift(todayHigh: bundle.daily.first?.maximum, tomorrowHigh: tomorrow) {
            return shift
        }
        return WeatherInsight.windLater(current: bundle.windSpeed, upcoming: bundle.hourly.prefix(12).map(\.windSpeed))
    }

    private func heroCaption(_ bundle: ForecastBundle, place: Place) -> String {
        let moment = Clock.clock(bundle.currentTime, zone: place.timeZone)
        if moment == Measure.missing { return String(localized: "モデル推計") }
        return String(localized: "\(moment) の推計")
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
