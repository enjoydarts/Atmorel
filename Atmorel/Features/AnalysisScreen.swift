import Charts
import SwiftUI

enum ComparisonWindow: Int, CaseIterable, Identifiable {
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

@MainActor
@Observable
final class AnalysisModel {
    var metric: ComparisonMetric = .temperature
    var window: ComparisonWindow = .day
    var hiddenModels: Set<String> = []
    var evolutionDay = 1
    var placeDay = 0
    var placeMoment: PlaceMoment = .now
    var wantsPlaces = false
    var comparison: LoadPhase<ComparisonBundle> = .idle
    var evolution: LoadPhase<[EvolutionBundle]> = .idle
    var accuracy: LoadPhase<VerificationReport> = .idle
    var placeRows: LoadPhase<[PlaceSnapshot]> = .idle
    var placeGaps: [String] = []

    func load(place: Place?, services: AppServices, preferences: Preferences, reload: Bool) async {
        guard let place else { return }
        async let comparisonJob: Void = loadComparison(place: place, services: services, preferences: preferences, reload: reload)
        async let evolutionJob: Void = loadEvolution(place: place, services: services, preferences: preferences, reload: reload)
        _ = await (comparisonJob, evolutionJob)
    }

    private func loadComparison(place: Place, services: AppServices, preferences: Preferences, reload: Bool) async {
        let policy = services.paths.policy(reload: reload, wifiOnly: preferences.wifiOnly)
        let previous = comparison.value
        if previous == nil { comparison = .loading }
        do {
            let remote = try await services.comparison.load(place: place, metric: metric, hours: window.rawValue, policy: policy)
            guard !Task.isCancelled else { return }
            comparison = .loaded(remote.value, fetchedAt: remote.value.fetchedAt, stale: remote.stale)
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { comparison = .failed(message, stale: previous) }
        }
    }

    private func loadEvolution(place: Place, services: AppServices, preferences: Preferences, reload: Bool) async {
        let policy = services.paths.policy(reload: reload, wifiOnly: preferences.wifiOnly)
        let previous = evolution.value
        if previous == nil { evolution = .loading }
        do {
            let remote = try await services.comparison.evolution(place: place, policy: policy)
            guard !Task.isCancelled else { return }
            evolution = .loaded(remote.value, fetchedAt: Date(), stale: remote.stale)
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { evolution = .failed(message, stale: previous) }
        }
    }

    func verify(place: Place?, services: AppServices, preferences: Preferences) async {
        guard let place else { return }
        guard place.isJapan else {
            accuracy = .failed(String(localized: "アメダスのある日本の地点でだけ比べられます。"), stale: nil)
            return
        }
        accuracy = .loading
        let policy = services.paths.policy(reload: true, wifiOnly: preferences.wifiOnly)
        do {
            let report = try await services.accuracy.load(place: place, policy: policy)
            guard !Task.isCancelled else { return }
            accuracy = .loaded(report, fetchedAt: Date(), stale: false)
        } catch {
            let message = UserMessage.describe(error)
            accuracy = .failed(message.isEmpty ? String(localized: "同じ時刻で結べた実測がありません。数値は出していません。") : message, stale: nil)
        }
    }

    func comparePlaces(selected: Place?, favorites: [Place], services: AppServices, preferences: Preferences) async {
        guard let selected else { return }
        var targets = [selected]
        for place in favorites where place.id != selected.id {
            targets.append(place)
            if targets.count == 4 { break }
        }
        let previous = placeRows.value
        if previous == nil { placeRows = .loading }
        let policy = services.paths.policy(reload: false, wifiOnly: preferences.wifiOnly)
        var rows: [PlaceSnapshot] = []
        var gaps: [String] = []
        for place in targets {
            guard !Task.isCancelled else { return }
            do {
                let remote = try await services.forecasts.load(place: place, model: preferences.forecastModel(for: place), policy: policy)
                let air = placeMoment == .now ? try? await services.air.load(place: place, policy: policy).value : nil
                rows.append(PlaceContrast.snapshot(place: place, bundle: remote.value, air: air, dayOffset: placeDay, moment: placeMoment))
            } catch {
                gaps.append(place.name)
            }
        }
        guard !Task.isCancelled else { return }
        placeGaps = gaps
        if rows.isEmpty {
            placeRows = .failed(String(localized: "地点の予報を取れませんでした。"), stale: previous)
        } else {
            placeRows = .loaded(rows, fetchedAt: Date(), stale: false)
        }
    }
}

struct AnalysisScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(PlaceStore.self) private var places
    @Environment(Preferences.self) private var preferences
    @State private var model = AnalysisModel()
    var reloadToken: Int

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("予報の、その先。")
                    .font(.title2)
                    .foregroundStyle(Palette.text)
                comparison
                evolution
                accuracy
                placeComparison
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
        }
        .background(SkyBackground(code: nil, isDay: nil))
        .toolbarBackground(.hidden, for: .navigationBar)
        .refreshable { await reload(true) }
        .task(id: taskKey) {
            await model.load(place: places.selected, services: services, preferences: preferences, reload: false)
        }
        .onChange(of: model.placeDay) { _, _ in Task { await reloadPlaces(start: false) } }
        .onChange(of: model.placeMoment) { _, _ in Task { await reloadPlaces(start: false) } }
    }

    private var taskKey: String {
        "\(places.selected?.id.uuidString ?? "")-\(model.metric.rawValue)-\(model.window.rawValue)-\(reloadToken)"
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("モデルを重ねる")
                .font(.title3.weight(.medium))
            Text(model.metric.isDaily
                ? "日ごとの最高または最低です。時刻の気温とは別です。空の日は補いません。"
                : "同じ時刻の予報だけを重ねます。欠けた値は補いません。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ComparisonMetric.allCases) { metric in
                        Button(metric.title) { model.metric = metric }
                            .buttonStyle(.bordered)
                            .tint(model.metric == metric ? Palette.accent : Palette.secondary)
                            .frame(minHeight: 44)
                    }
                }
            }
            Picker("期間", selection: $model.window) {
                ForEach(ComparisonWindow.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            if let bundle = model.comparison.value {
                let shown = visible(bundle)
                if let sentence = ForecastSpread.sentence(ForecastSpread.summarize(shown.series), metric: bundle.metric) {
                    Text(sentence)
                        .font(.body)
                        .foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                modelToggles(bundle)
                if shown.series.isEmpty {
                    Text("表示できるモデルがありません。")
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondary)
                } else {
                    ModelChart(title: bundle.metric.title, unit: bundle.metric.unit, series: shown.series, zone: places.selected?.timeZone ?? .current, byDay: bundle.metric.isDaily)
                }
                if !bundle.missing.isEmpty {
                    Text(verbatim: "値が無いモデル: \(bundle.missing.map(ForecastModelName.short).joined(separator: "、"))")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                }
                if let deltas = modelDeltas(shown) {
                    Text(verbatim: deltas)
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                SourceStamp(source: "Open-Meteo · 予報値", moment: Freshness.phrase(from: bundle.fetchedAt))
                Text("帯は同じ時刻の最小と最大、破線は中央値です。モデルの初期時刻は、この応答に含まれません。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if case .loading = model.comparison {
                ProgressView("モデルを重ねています")
            }
            if let message = model.comparison.failure {
                FailureNote(message: message) { Task { await reload(true) } }
            }
        }
    }

    private var evolution: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("予報の動き")
                .font(.title3.weight(.medium))
            Text("同じ時刻に対する予報が、何日前の計算からどう動いたかです。初期時刻は応答に含まれません。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("対象日", selection: $model.evolutionDay) {
                Text("明日").tag(1)
                Text("あさって").tag(2)
            }
            .pickerStyle(.segmented)
            switch model.evolution {
            case .idle, .loading:
                ProgressView("過去の予報をたどっています")
            case .failed(let message, let stale):
                Text(message).font(.subheadline)
                if let stale { evolutionBody(stale) }
            case .loaded(let bundles, _, _):
                evolutionBody(bundles)
            }
        }
    }

    @ViewBuilder
    private func evolutionBody(_ bundles: [EvolutionBundle]) -> some View {
        let zone = places.selected?.timeZone ?? .current
        let samples = bundles.flatMap(\.samples)
        if let valid = EvolutionStory.target(dayOffset: model.evolutionDay, zone: zone, samples: samples) {
            let when = "\(model.evolutionDay == 1 ? String(localized: "明日") : String(localized: "あさって"))\(Clock.hour(valid, zone: zone))"
            if let story = story(bundles, valid: valid, when: when) {
                Text(story)
                    .font(.body)
                    .foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Chart {
                ForEach(bundles) { bundle in
                    let points = bundle.samples.filter { $0.valid == valid && $0.value != nil }
                    ForEach(points) { sample in
                        if let value = sample.value {
                            LineMark(
                                x: .value("順", 7 - sample.leadDays),
                                y: .value("°C", value),
                                series: .value("モデル", bundle.modelID)
                            )
                            .foregroundStyle(bundle.modelID == "jma_seamless" ? Palette.chart1 : Palette.chart2)
                            .symbol(.circle)
                        }
                    }
                }
            }
            .chartXScale(domain: -0.6...7.6)
            .chartXAxis {
                AxisMarks(values: [0, 2, 4, 5, 6, 7]) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let position = value.as(Int.self) {
                            let lead = 7 - position
                            Text(lead == 0 ? "最新" : "\(lead)日前").font(.caption2)
                        }
                    }
                }
            }
            .frame(height: 180)
            .accessibilityLabel(String(localized: "予報の動き"))
            HStack(spacing: 16) {
                evolutionKey("JMA", Palette.chart1)
                evolutionKey("ECMWF", Palette.chart2)
            }
            Text("左が、対象時刻からより前の予報です。降水確率の前日ランは、JMA では空でした。")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("この日の15時ごろの予報は、応答にありません。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
        }
    }

    private func evolutionKey(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(verbatim: name).font(.caption).foregroundStyle(Palette.secondary)
        }
    }

    private func story(_ bundles: [EvolutionBundle], valid: Date, when: String) -> String? {
        let preferred = bundles.first { $0.modelID == "jma_seamless" } ?? bundles.first
        guard let bundle = preferred else { return nil }
        let atValid = bundle.samples.filter { $0.valid == valid }
        let latest = atValid.first { $0.leadDays == 0 }?.value
        let earlier = EvolutionStory.leads.filter { $0 > 0 }.reversed().compactMap { lead -> (Int, Double)? in
            guard let value = atValid.first(where: { $0.leadDays == lead })?.value else { return nil }
            return (lead, value)
        }.first
        guard let earlier else { return nil }
        return EvolutionStory.temperature(latest: latest, earlier: earlier.1, leadDays: earlier.0, when: when)
    }

    private var accuracy: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("答え合わせ")
                .font(.title3.weight(.medium))
            Text("対象時刻の1〜7日前に出ていた気温と、最寄りのアメダスを同じ時刻で結びます。再解析は使いません。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("アメダスと答え合わせる") {
                Task { await model.verify(place: places.selected, services: services, preferences: preferences) }
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.accent)
            .frame(minHeight: 44)
            switch model.accuracy {
            case .idle:
                EmptyView()
            case .loading:
                ProgressView("観測と過去予報を揃えています")
            case .failed(let message, _):
                Text(message).font(.subheadline).foregroundStyle(Palette.text)
            case .loaded(let report, _, _):
                Text(verbatim: "\(report.stationName)（\(report.stationID)） · \(ForecastModelName.short(report.modelID))")
                    .font(.headline)
                Text(verbatim: "\(Clock.dateTime(report.start, zone: JMATime.zone)) – \(Clock.dateTime(report.end, zone: JMATime.zone))")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                ForEach(report.leads) { lead in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(lead.leadDays)日前の予報")
                            .font(.subheadline.weight(.medium))
                        Text(verbatim: "MAE \(Measure.number(lead.stats.mae, digits: 2))℃  RMSE \(Measure.number(lead.stats.rmse, digits: 2))℃  差 \(Measure.signed(lead.stats.bias, digits: 2, suffix: "℃"))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Palette.text)
                        Text(verbatim: "最大 \(Measure.number(lead.stats.maxAbsolute, digits: 2))℃ · \(lead.stats.pairedCount)件")
                            .font(.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
                Text("件数は直近およそ2日です。30日分やモデルの優劣は、この件数では出しません。初期時刻は応答にありません。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var placeComparison: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("地点を比べる")
                .font(.title3.weight(.medium))
            Text("いまの地点と、お気に入りを3つまで並べます。旅行や移動の前に、同じ日付の予報を見ます。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("日付", selection: $model.placeDay) {
                Text("今日").tag(0)
                Text("明日").tag(1)
                Text("あさって").tag(2)
            }
            .pickerStyle(.segmented)
            Picker("時間", selection: $model.placeMoment) {
                ForEach(PlaceMoment.allCases) { moment in
                    Text(moment.title).tag(moment)
                }
            }
            .pickerStyle(.segmented)
            Button("地点を並べる") { Task { await reloadPlaces(start: true) } }
                .buttonStyle(.bordered)
                .tint(Palette.accent)
                .frame(minHeight: 44)
            if let rows = model.placeRows.value {
                if let sentence = PlaceContrast.sentence(rows, moment: model.placeMoment) {
                    Text(sentence)
                        .font(.body)
                        .foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(rows) { row in
                    placeCard(row)
                }
                if !model.placeGaps.isEmpty {
                    Text(verbatim: "取れなかった地点: \(model.placeGaps.joined(separator: "、"))")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                }
                Text("予報値です。AQI は、いまを選んだときの推計だけです。降水確率が空なら — のままにします。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if case .loading = model.placeRows {
                ProgressView("地点の予報を揃えています")
            }
            if let message = model.placeRows.failure {
                Text(message).font(.subheadline)
            }
        }
    }

    private func placeCard(_ row: PlaceSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: row.name).font(.headline)
            Text(verbatim: "\(row.modelID.map(ForecastModelName.short) ?? "Open-Meteo") · \(Clock.dateTime(row.valid, zone: row.zone))")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
            Text(verbatim: "\(Measure.temperature(row.temperature, unit: preferences.temperature))  体感 \(Measure.temperature(row.apparent, unit: preferences.temperature))")
            Text(verbatim: "最高 \(Measure.temperature(row.maximum, unit: preferences.temperature))  最低 \(Measure.temperature(row.minimum, unit: preferences.temperature))")
            Text(verbatim: "降水確率 \(Measure.percent(row.probability))  この時間 \(Measure.millimeters(row.precipitation))  この日 \(Measure.millimeters(row.dayPrecipitation))")
            Text(verbatim: "風 \(Measure.wind(row.wind, unit: preferences.wind))  瞬間 \(Measure.wind(row.gust, unit: preferences.wind))")
            Text(verbatim: "積雪深 \(Measure.metersDepth(row.snowDepth))")
            if model.placeMoment == .now {
                Text(verbatim: "AQI \(Measure.number(row.aqi, digits: 0))")
            }
            Text(verbatim: "日の出 \(Clock.clock(row.sunrise, zone: row.zone))  日の入り \(Clock.clock(row.sunset, zone: row.zone))")
        }
        .font(.subheadline.monospacedDigit())
        .foregroundStyle(Palette.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private func modelDeltas(_ bundle: ComparisonBundle) -> String? {
        guard let reference = bundle.series.first(where: { $0.id == "jma_seamless" }) else { return nil }
        let parts = bundle.series.filter { $0.id != "jma_seamless" }.compactMap { other -> String? in
            let delta = Stats.meanDelta(reference: reference.points, other: other.points)
            guard let mean = delta.mean, delta.count >= 3 else { return nil }
            return "\(ForecastModelName.short(other.id)) \(Measure.signed(mean, digits: 1, suffix: bundle.metric.unit))"
        }
        guard !parts.isEmpty else { return nil }
        return "JMA より（同じ時刻の平均）: " + parts.joined(separator: "、")
    }

    private func visible(_ bundle: ComparisonBundle) -> ComparisonBundle {
        let now = Date()
        let end = now.addingTimeInterval(TimeInterval(model.window.rawValue * 3600))
        let start: Date
        if bundle.metric.isDaily {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = places.selected?.timeZone ?? .current
            start = calendar.startOfDay(for: now)
        } else {
            start = now.addingTimeInterval(-3600)
        }
        let series = bundle.series
            .filter { !model.hiddenModels.contains($0.id) }
            .map { item in
                ComparisonSeries(id: item.id, points: item.points.filter { $0.time >= start && $0.time <= end })
            }
        return ComparisonBundle(metric: bundle.metric, series: series, missing: bundle.missing, fetchedAt: bundle.fetchedAt)
    }

    private func modelToggles(_ bundle: ComparisonBundle) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(bundle.series) { item in
                    let hidden = model.hiddenModels.contains(item.id)
                    Button(ForecastModelName.short(item.id)) {
                        if hidden { model.hiddenModels.remove(item.id) } else { model.hiddenModels.insert(item.id) }
                    }
                    .buttonStyle(.bordered)
                    .tint(hidden ? Palette.secondary : Palette.accent)
                    .frame(minHeight: 44)
                }
            }
        }
    }

    private func reload(_ force: Bool) async {
        await model.load(place: places.selected, services: services, preferences: preferences, reload: force)
    }

    private func reloadPlaces(start: Bool) async {
        if start { model.wantsPlaces = true }
        guard model.wantsPlaces else { return }
        await model.comparePlaces(selected: places.selected, favorites: places.favorites, services: services, preferences: preferences)
    }
}
