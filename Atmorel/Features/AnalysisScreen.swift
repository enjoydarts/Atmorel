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
    var comparison: LoadPhase<ComparisonBundle> = .idle
    var accuracy: LoadPhase<AccuracyReport> = .idle

    func load(place: Place?, services: AppServices, preferences: Preferences, reload: Bool) async {
        guard let place else { return }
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
            if report.stats.pairedCount == 0 {
                accuracy = .failed(String(localized: "同じ時刻で結べた実測がありません。数値は出していません。"), stale: nil)
            } else {
                accuracy = .loaded(report, fetchedAt: Date(), stale: false)
            }
        } catch {
            let message = UserMessage.describe(error)
            accuracy = .failed(message.isEmpty ? String(localized: "過去予報の系列を確認できませんでした。") : message, stale: nil)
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
            VStack(alignment: .leading, spacing: 16) {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle(title: "モデル比較")
                        Text("JMA、ECMWF、GFSを同じ時刻だけで比べます。欠けた時刻は補間しません。")
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondary)
                        Picker("指標", selection: $model.metric) {
                            Text("気温").tag(ComparisonMetric.temperature)
                            Text("降水").tag(ComparisonMetric.precipitation)
                            Text("風").tag(ComparisonMetric.wind)
                        }
                        .pickerStyle(.segmented)
                        Picker("期間", selection: $model.window) {
                            ForEach(ComparisonWindow.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        if let bundle = model.comparison.value {
                            let limited = limited(bundle)
                            ModelChart(title: model.metric.unit, unit: model.metric.unit, series: limited.series, zone: places.selected?.timeZone ?? .current)
                            deltas(limited)
                            SourceStamp(source: "Open-Meteo", moment: Freshness.phrase(from: bundle.fetchedAt))
                        } else if case .loading = model.comparison {
                            ProgressView()
                        }
                        if let message = model.comparison.failure {
                            FailureNote(message: message) { Task { await reload(true) } }
                        }
                    }
                }
                accuracy
            }
            .padding(16)
        }
        .background(Palette.background)
        .refreshable { await reload(true) }
        .task(id: "\(places.selected?.id.uuidString ?? "")-\(model.metric.rawValue)-\(model.window.rawValue)-\(reloadToken)") {
            await model.load(place: places.selected, services: services, preferences: preferences, reload: false)
        }
    }

    private func limited(_ bundle: ComparisonBundle) -> ComparisonBundle {
        let end = Date().addingTimeInterval(TimeInterval(model.window.rawValue * 3600))
        let start = Date().addingTimeInterval(-3600)
        let series = bundle.series.map { item in
            ComparisonSeries(id: item.id, points: item.points.filter { $0.time >= start && $0.time <= end })
        }
        return ComparisonBundle(metric: bundle.metric, series: series, fetchedAt: bundle.fetchedAt)
    }

    private func deltas(_ bundle: ComparisonBundle) -> some View {
        let reference = bundle.series.first { $0.id == "jma_seamless" }?.points ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text("JMAとの差（同じ時刻の平均）")
                .font(.subheadline.weight(.semibold))
            ForEach(bundle.series.filter { $0.id != "jma_seamless" }) { series in
                let delta = Stats.meanDelta(reference: reference, other: series.points)
                Text(verbatim: "\(seriesName(series.id))  \(delta.count)件  \(Measure.signed(delta.mean, digits: 2, suffix: " \(bundle.metric.unit)"))")
                    .font(.subheadline.monospacedDigit())
            }
            if reference.isEmpty {
                Text("JMAの系列がないため、差は計算していません。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
        }
    }

    private var accuracy: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "過去予報と実測")
                Text("Open-Meteoの previous_day1 と、最寄りの総合観測所の気温だけを同じ時刻で結びます。現在ランの過去時刻は使いません。")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("実測と比べる") {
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
                    Text(message).font(.subheadline)
                case .loaded(let report, _, _):
                    Text(verbatim: "\(report.stationName)（\(report.stationID)）")
                        .font(.headline)
                    Text(verbatim: "\(report.modelID) · \(report.seriesName)")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                    Text(verbatim: "\(Clock.dateTime(report.start, zone: JMATime.zone)) – \(Clock.dateTime(report.end, zone: JMATime.zone))")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                    MetricTile(title: "MAE", value: Measure.number(report.stats.mae, digits: 2) + " °C", caption: "平均絶対誤差")
                    MetricTile(title: "Bias", value: Measure.signed(report.stats.bias, digits: 2, suffix: " °C"), caption: "予報 − 実測")
                    Text(verbatim: "件数 \(report.stats.pairedCount) / \(report.stats.sampleCount) · 欠測率 \(Measure.percent((report.stats.missingRate ?? 0) * 100))")
                        .font(.subheadline.monospacedDigit())
                    Text("リードタイムは previous_day1 という系列名です。初期時刻が応答に無いので、時間数にはしていません。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                }
            }
        }
    }

    private func seriesName(_ id: String) -> String {
        switch id {
        case "ecmwf_ifs025": return "ECMWF"
        case "gfs_seamless": return "GFS"
        default: return id
        }
    }

    private func reload(_ force: Bool) async {
        await model.load(place: places.selected, services: services, preferences: preferences, reload: force)
    }
}
