import MapKit
import SwiftUI
import UIKit

@MainActor
@Observable
final class OverviewModel {
    var article: LoadPhase<OverviewArticle> = .idle
    var table: LoadPhase<OfficeForecast> = .idle
    var typhoon: LoadPhase<TyphoonStatus> = .idle
    var routes: LoadPhase<TyphoonRoutes> = .idle
    var chances: LoadPhase<WarningProbabilityBulletin> = .idle
    var chart: LoadPhase<SurfaceCharts> = .idle
    var chartKind: SurfaceChartKind = .analysis
    var seasons: LoadPhase<SeasonReport> = .idle
    var twoWeek: LoadPhase<TwoWeekOutlook> = .idle
    var dust: LoadPhase<DustChart> = .idle
    var officeCode: String = ""

    func load(place: Place?, services: AppServices, preferences: Preferences, reload: Bool) async {
        guard let place else { return }
        guard place.isJapan else {
            article = .failed(String(localized: "気象庁の府県概況は日本国内が対象です。"), stale: nil)
            return
        }
        let resolution = RegionCatalog.resolve(
            administrativeArea: place.administrativeArea,
            locality: place.locality,
            subLocality: "",
            countryCode: place.countryCode
        )
        if officeCode.isEmpty {
            if !place.officeCode.isEmpty {
                officeCode = place.officeCode
            } else if case .unique(let office) = resolution {
                officeCode = office.code
            }
        }
        guard !officeCode.isEmpty else {
            article = .failed(String(localized: "地方を選ぶと原文を表示します。"), stale: nil)
            return
        }
        let policy = services.paths.policy(reload: reload, wifiOnly: preferences.wifiOnly)
        async let articleJob: Void = loadArticle(services: services, policy: policy)
        async let tableJob: Void = loadTable(services: services, policy: policy)
        async let typhoonJob: Void = loadTyphoon(services: services, policy: policy)
        async let routeJob: Void = loadRoutes(services: services, policy: policy)
        async let chanceJob: Void = loadChances(services: services, policy: policy)
        async let chartJob: Void = loadChart(services: services, policy: policy)
        async let seasonJob: Void = loadSeasons(services: services, policy: policy)
        async let twoWeekJob: Void = loadTwoWeek(services: services, policy: policy)
        async let dustJob: Void = loadDust(services: services, policy: policy)
        _ = await (articleJob, tableJob, typhoonJob, routeJob, chanceJob, chartJob, seasonJob, twoWeekJob, dustJob)
    }

    private func loadArticle(services: AppServices, policy: NetworkPolicy) async {
        let previous = article.value
        do {
            let remote = try await services.overviews.article(officeCode: officeCode, policy: policy)
            guard !Task.isCancelled else { return }
            article = .loaded(remote.value, fetchedAt: remote.value.fetchedAt, stale: remote.stale)
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { article = .failed(message, stale: previous) }
        }
    }

    private func loadTable(services: AppServices, policy: NetworkPolicy) async {
        let previous = table.value
        do {
            let remote = try await services.overviews.table(officeCode: officeCode, policy: policy)
            guard !Task.isCancelled else { return }
            table = .loaded(remote.value, fetchedAt: Date(), stale: remote.stale)
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { table = .failed(message, stale: previous) }
        }
    }

    private func loadChances(services: AppServices, policy: NetworkPolicy) async {
        let previous = chances.value
        do {
            let remote = try await services.overviews.warningChances(officeCode: officeCode, policy: policy)
            guard !Task.isCancelled else { return }
            chances = .loaded(remote.value, fetchedAt: Date(), stale: remote.stale)
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { chances = .failed(message, stale: previous) }
        }
    }

    private func loadSeasons(services: AppServices, policy: NetworkPolicy) async {
        let previous = seasons.value
        do {
            let remote = try await services.overviews.seasons(policy: policy)
            guard !Task.isCancelled else { return }
            seasons = .loaded(remote.value, fetchedAt: Date(), stale: remote.stale)
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { seasons = .failed(message, stale: previous) }
        }
    }

    private func loadTwoWeek(services: AppServices, policy: NetworkPolicy) async {
        let previous = twoWeek.value
        do {
            let remote = try await services.overviews.twoWeek(officeCode: officeCode, policy: policy)
            guard !Task.isCancelled else { return }
            twoWeek = .loaded(remote.value, fetchedAt: Date(), stale: remote.stale)
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { twoWeek = .failed(message, stale: previous) }
        }
    }

    private func loadDust(services: AppServices, policy: NetworkPolicy) async {
        let previous = dust.value
        do {
            let remote = try await services.overviews.dust(policy: policy)
            guard !Task.isCancelled else { return }
            dust = .loaded(remote.value, fetchedAt: Date(), stale: remote.stale)
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { dust = .failed(message, stale: previous) }
        }
    }

    private func loadChart(services: AppServices, policy: NetworkPolicy) async {
        let previous = chart.value
        do {
            let remote = try await services.overviews.surfaceChart(policy: policy)
            guard !Task.isCancelled else { return }
            chart = .loaded(remote.value, fetchedAt: Date(), stale: remote.stale)
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { chart = .failed(message, stale: previous) }
        }
    }

    private func loadTyphoon(services: AppServices, policy: NetworkPolicy) async {
        let previous = typhoon.value
        do {
            let remote = try await services.overviews.typhoons(policy: policy)
            guard !Task.isCancelled else { return }
            typhoon = .loaded(remote.value, fetchedAt: Date(), stale: remote.stale)
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { typhoon = .failed(message, stale: previous) }
        }
    }

    private func loadRoutes(services: AppServices, policy: NetworkPolicy) async {
        let previous = routes.value
        do {
            let remote = try await services.overviews.typhoonRoutes(policy: policy)
            guard !Task.isCancelled else { return }
            routes = .loaded(remote.value, fetchedAt: Date(), stale: remote.stale)
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { routes = .failed(message, stale: previous) }
        }
    }
}

struct OverviewScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(PlaceStore.self) private var places
    @Environment(Preferences.self) private var preferences
    @State private var model = OverviewModel()
    var reloadToken: Int

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                officePicker
                article
                if places.selected?.isJapan == true {
                    typhoonCard
                    if !model.officeCode.isEmpty {
                        chartCard
                        dustCard
                        chanceCard
                        twoWeekCard
                        seasonCard
                    }
                }
                history
                week
                links
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(SkyBackground(code: nil, isDay: nil))
        .toolbarBackground(.hidden, for: .navigationBar)
        .refreshable { await reload(true) }
        .task(id: "\(places.selected?.id.uuidString ?? "")-\(model.officeCode)-\(reloadToken)") {
            await model.load(place: places.selected, services: services, preferences: preferences, reload: false)
            if case .loaded(let article, _, _) = model.article {
                places.remember(article: article)
            }
        }
    }

    private var officePicker: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "発表区域")
                Picker("発表区域", selection: $model.officeCode) {
                    Text("選択してください").tag("")
                    ForEach(groupedOffices, id: \.0) { group, offices in
                        Section(group) {
                            ForEach(offices) { office in
                                Text(verbatim: office.name).tag(office.code)
                            }
                        }
                    }
                }
                .frame(minHeight: 44)
                .onChange(of: model.officeCode) { _, code in
                    guard !code.isEmpty else { return }
                    places.setOffice(code)
                }
            }
        }
    }

    private var groupedOffices: [(String, [ForecastOffice])] {
        var groups: [(String, [ForecastOffice])] = []
        for office in RegionCatalog.offices {
            if groups.last?.0 == office.group {
                groups[groups.count - 1].1.append(office)
            } else {
                groups.append((office.group, [office]))
            }
        }
        return groups
    }

    @ViewBuilder
    private var article: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "府県天気概況")
                switch model.article {
                case .idle, .loading:
                    ProgressView()
                case .failed(let message, let stale):
                    Text(message).foregroundStyle(Palette.text)
                    if let stale { articleBody(stale) }
                case .loaded(let article, _, _):
                    articleBody(article)
                }
            }
        }
    }

    private func articleBody(_ article: OverviewArticle) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: article.targetArea)
                .font(.title3.weight(.semibold))
            Text(verbatim: article.publishingOffice)
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
            if let issued = article.issuedAt {
                Text(verbatim: Clock.dateTime(issued, zone: JMATime.zone))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
            }
            if let headline = article.headline {
                Text(verbatim: headline)
                    .font(.body.weight(.semibold))
            }
            Text(verbatim: article.text)
                .font(.body)
                .lineSpacing(10)
                .foregroundStyle(Palette.text)
                .frame(maxWidth: 680, alignment: .leading)
                .textSelection(.enabled)
            Text("原文のまま表示しています。翻訳や要約はしていません。")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
            SourceStamp(source: "気象庁", moment: Freshness.phrase(from: article.fetchedAt))
        }
    }

    private var typhoonCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "台風")
                switch model.typhoon {
                case .idle, .loading:
                    ProgressView()
                case .failed(let message, _):
                    Text(message)
                    Text("取得できないことを、発表なしとは書いていません。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                case .loaded(let status, _, _):
                    if status.isEmptyList {
                        Text("いま、対象の台風はありません。")
                    } else {
                        ForEach(status.numbers, id: \.self) { number in
                            Text(verbatim: "台風番号 \(number)")
                                .font(.body.weight(.semibold))
                        }
                        if status.unreadCount > 0 {
                            Text(verbatim: "番号を読めない発表が \(status.unreadCount) 件あります。")
                                .font(.subheadline)
                        }
                        Text("対象一覧に、階級と予報円はありません。")
                            .font(.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                }
                routeMap
                Link(destination: OfficialLinks.typhoon) {
                    Label("気象庁の台風情報", systemImage: "arrow.up.right.square")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        }
    }

    private var routeMap: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.routes {
            case .idle, .loading:
                ProgressView("過去の経路を取得しています")
            case .failed(let message, _):
                Text(message)
                Text("取得できないことを、経路なしとは書いていません。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            case .loaded(let routes, _, _):
                if routes.isEmptyList {
                    Text("過去の経路はありません。")
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondary)
                } else if routes.routes.isEmpty {
                    Text("過去の経路を読めませんでした。")
                        .font(.subheadline)
                } else {
                    Map(initialPosition: .region(routeRegion(routes))) {
                        ForEach(routes.routes) { route in
                            ForEach(route.lines, id: \.id) { line in
                                MapPolyline(coordinates: line.points.map {
                                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                                })
                                .stroke(
                                    line.stage == .typhoon ? Palette.navy : Palette.secondary,
                                    style: StrokeStyle(lineWidth: line.stage == .typhoon ? 2.5 : 1.5, dash: line.stage == .preTyphoon ? [5, 4] : [])
                                )
                            }
                        }
                    }
                    .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(String(localized: "過去の台風の経路。実線は台風になってから、破線はそれより前の位置。"))
                    Text("過去の経路です。いまの対象とは別の配信です。実線は台風になってからの位置、破線はそれより前です。点の時刻と階級はありません。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if routes.unreadCount > 0 {
                        Text(verbatim: "読めなかった経路が \(routes.unreadCount) 件あります。")
                            .font(.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                }
            }
        }
    }

    private func routeRegion(_ routes: TyphoonRoutes) -> MKCoordinateRegion {
        let points = routes.routes.flatMap(\.lines).flatMap(\.points)
        guard let first = points.first else {
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 30, longitude: 140),
                span: MKCoordinateSpan(latitudeDelta: 30, longitudeDelta: 40)
            )
        }
        let latitudes = points.map(\.latitude)
        let longitudes = points.map(\.longitude)
        let minLat = latitudes.min() ?? first.latitude
        let maxLat = latitudes.max() ?? first.latitude
        let minLon = longitudes.min() ?? first.longitude
        let maxLon = longitudes.max() ?? first.longitude
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(
                latitudeDelta: max(maxLat - minLat, 4) + 4,
                longitudeDelta: max(maxLon - minLon, 4) + 4
            )
        )
    }

    private var chartCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "地上天気図")
                switch model.chart {
                case .idle, .loading:
                    ProgressView()
                case .failed(let message, _):
                    Text(message)
                    Text("取得できないことを、天気図なしとは書いていません。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                case .loaded(let set, _, _):
                    Picker("天気図", selection: $model.chartKind) {
                        ForEach(SurfaceChartKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    if let chart = set.charts.first(where: { $0.kind == model.chartKind }) {
                        chartImage(chart)
                    } else {
                        Text("この区分の図はありません。")
                            .foregroundStyle(Palette.secondary)
                    }
                    if set.missing > 0 {
                        Text("一部の図を取得できませんでした。")
                            .font(.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                }
                Link(destination: OfficialLinks.weatherMap) {
                    Label("気象庁の天気図", systemImage: "arrow.up.right.square")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        }
    }

    private func chartImage(_ chart: SurfaceChart) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image = UIImage(data: chart.image) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel(chartAccessibility(chart.kind))
            } else {
                Text("画像を表示できませんでした。")
            }
            Text(chartCaption(chart.kind))
                .font(.caption)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let valid = chart.valid {
                Text(verbatim: "\(chart.kind == .analysis ? "基準時刻" : "予想時刻") \(Clock.dateTime(valid, zone: JMATime.zone))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
            }
        }
    }

    private func chartCaption(_ kind: SurfaceChartKind) -> String {
        switch kind {
        case .analysis:
            String(localized: "気象庁の地上天気図です。色の意味は図の中の凡例に従います。")
        case .forecast24:
            String(localized: "気象庁の24時間予想天気図です。基準時刻のUTCに24時間を足した時刻を、日本時間で示します。色の意味は図の中の凡例に従います。")
        case .forecast48:
            String(localized: "気象庁の48時間予想天気図です。基準時刻のUTCに48時間を足した時刻を、日本時間で示します。色の意味は図の中の凡例に従います。")
        }
    }

    private func chartAccessibility(_ kind: SurfaceChartKind) -> String {
        switch kind {
        case .analysis: String(localized: "気象庁の地上天気図")
        case .forecast24: String(localized: "気象庁の24時間予想天気図")
        case .forecast48: String(localized: "気象庁の48時間予想天気図")
        }
    }

    private var chanceCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "警報級の可能性")
                switch model.chances {
                case .idle, .loading:
                    ProgressView()
                case .failed(let message, _):
                    Text(message)
                    Text("取得できないことを、発表なしとは書いていません。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                case .loaded(let bulletin, _, _):
                    chanceBody(bulletin)
                }
                Link(destination: OfficialLinks.warnings) {
                    Label("気象庁の警報・注意報", systemImage: "arrow.up.right.square")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        }
    }

    private func chanceBody(_ bulletin: WarningProbabilityBulletin) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let issued = bulletin.issuedAt {
                Text(verbatim: Clock.dateTime(issued, zone: JMATime.zone))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
            } else {
                Text("発表時刻を読めませんでした。")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            }
            if bulletin.isStale {
                Text("この発表は24時間より古いです。いまの状態とは限りません。")
                    .font(.subheadline)
                    .foregroundStyle(Palette.navy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if bulletin.notable.isEmpty && bulletin.noneCount == 0 {
                Text("警報級の可能性の記載が空です。")
                    .font(.body)
            } else if bulletin.notable.isEmpty {
                Text("記載のある区分は「なし」です。")
                    .font(.body)
            } else {
                ForEach(bulletin.notable.prefix(12)) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(line.area)  \(line.kind)")
                            .font(.subheadline.weight(.medium))
                        Text(verbatim: "\(Clock.dateTime(line.time, zone: JMATime.zone))  \(line.value)")
                            .font(.body)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if bulletin.notable.count > 12 {
                    Text(verbatim: "ほか \(bulletin.notable.count - 12) 件あります。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                }
                if bulletin.noneCount > 0 {
                    Text("「なし」の区分は省略しています。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                }
            }
            if bulletin.unreadCount > 0 {
                Text(verbatim: "読めない欄が \(bulletin.unreadCount) 件あります。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
            Text("文言は配信のままです。書き換えや要約はしていません。")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
        }
    }

    private var dustCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "黄砂")
                switch model.dust {
                case .idle, .loading:
                    ProgressView()
                case .failed(let message, _):
                    Text(message)
                    Text("取得できないことを、黄砂なしとは書いていません。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                case .loaded(let chart, _, _):
                    if let image = UIImage(data: chart.image) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .accessibilityLabel(String(localized: "気象庁の黄砂の図"))
                    } else {
                        Text("画像を表示できませんでした。")
                    }
                    Text(verbatim: "\(chart.kind.rawValue)  \(Clock.dateTime(chart.valid, zone: JMATime.zone))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                    Text("地表付近の黄砂の図です。時刻は、気象庁の一覧がそのまま書いている日本時間です。色の意味は図の凡例に従います。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Link(destination: OfficialLinks.dust) {
                    Label("気象庁の黄砂情報", systemImage: "arrow.up.right.square")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        }
    }

    private var twoWeekCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "２週間気温予報")
                Text("平均気温が平年と比べてどの区分かです。地方の表に℃は無いので、数値は出していません。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                switch model.twoWeek {
                case .idle, .loading:
                    ProgressView()
                case .failed(let message, _):
                    Text(message)
                    Text("取得できないことを、予報なしとは書いていません。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                case .loaded(let outlook, _, _):
                    twoWeekBody(outlook)
                }
                Text("2週目は、中心の日の前後2日を加えた5日間の平均です。かなり高い・かなり低いは、気象庁のページではその確率が30%以上のときです。1週目は随時更新され、2週目は毎日14時30分の発表で、ページの確認は14時45分以降と書かれています。全国の文章の時刻と、地方ファイルの時刻は別です。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: OfficialLinks.twoWeek) {
                    Label("気象庁の２週間気温予報", systemImage: "arrow.up.right.square")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private func twoWeekBody(_ outlook: TwoWeekOutlook) -> some View {
        if outlook.overviewMissing {
            Text("全国の文章は取得できませんでした。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
        }
        ForEach(outlook.notes) { note in
            VStack(alignment: .leading, spacing: 4) {
                if !note.office.isEmpty || !note.issuedText.isEmpty {
                    Text(verbatim: [note.office, note.issuedText].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                }
                Text(verbatim: note.text)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if !outlook.mapped {
            Text("この官署の地方区分は、確認した対応にありません。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(outlook.regions) { region in
            twoWeekRegion(region)
        }
        if outlook.unreadableRegions > 0 {
            Text(verbatim: "読めなかった地方が \(outlook.unreadableRegions) 件あります。")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
        }
    }

    private func twoWeekRegion(_ region: TwoWeekRegion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: region.name)
                .font(.headline)
            if let issued = region.issuedAt {
                Text(verbatim: Clock.dateTime(issued, zone: JMATime.zone))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
            }
            if region.hasClass {
                twoWeekStrip("過去の実況", region.past)
                twoWeekStrip("1週目の予報（日別）", region.firstWeek)
                twoWeekStrip("2週目の予報（5日間平均）", region.secondWeek)
            } else {
                Text("参照できる区分がありません。")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func twoWeekStrip(_ title: String, _ days: [TwoWeekDay]) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(Palette.secondary)
        if days.isEmpty {
            Text("この期間の区分はありません。")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(days) { day in
                        twoWeekChip(day)
                    }
                }
            }
        }
    }

    private func twoWeekChip(_ day: TwoWeekDay) -> some View {
        let tint = twoWeekTint(day.level)
        let ink = day.level.lightInk ? Color.white : Color.black
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "\(Clock.monthDay(day.date, zone: JMATime.zone)) \(Clock.weekday(day.date, zone: JMATime.zone))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Palette.text)
            Text(verbatim: day.level.word)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(tint, in: Capsule())
            if let window = day.window {
                Text(verbatim: window)
                    .font(.caption2)
                    .foregroundStyle(Palette.secondary)
            }
        }
        .frame(minWidth: 76, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func twoWeekTint(_ level: TwoWeekLevel) -> Color {
        switch level {
        case .veryLow: Color(red: 0 / 255, green: 126 / 255, blue: 255 / 255)
        case .low: Color(red: 70 / 255, green: 255 / 255, blue: 255 / 255)
        case .normal: Color(red: 255 / 255, green: 255 / 255, blue: 240 / 255)
        case .high: Color(red: 255 / 255, green: 153 / 255, blue: 0 / 255)
        case .veryHigh: Color(red: 255 / 255, green: 26 / 255, blue: 26 / 255)
        }
    }

    private var seasonCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "季節予報")
                Text("全国の原文です。確率の三つ組は、並びの意味がこの応答に無いので出していません。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                switch model.seasons {
                case .idle, .loading:
                    ProgressView()
                case .failed(let message, _):
                    Text(message)
                    Text("取得できないことを、予報なしとは書いていません。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                case .loaded(let report, _, _):
                    ForEach(report.bulletins) { bulletin in
                        seasonBody(bulletin)
                    }
                    if report.unreadable > 0 {
                        Text(verbatim: "読めなかった期間が \(report.unreadable) 件あります。")
                            .font(.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                }
                Link(destination: OfficialLinks.season) {
                    Label("気象庁の季節予報", systemImage: "arrow.up.right.square")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        }
    }

    private func seasonBody(_ bulletin: SeasonBulletin) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !bulletin.term.isEmpty {
                Text(verbatim: bulletin.term)
                    .font(.headline)
            }
            if !bulletin.office.isEmpty {
                Text(verbatim: bulletin.office)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            }
            if let issued = bulletin.issuedAt {
                Text(verbatim: Clock.dateTime(issued, zone: JMATime.zone))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
            }
            if !bulletin.headline.isEmpty {
                Text(verbatim: bulletin.headline)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !bulletin.situation.isEmpty {
                Text(verbatim: bulletin.situation)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(bulletin.lines.prefix(8))) { line in
                VStack(alignment: .leading, spacing: 2) {
                    if !line.kind.isEmpty {
                        Text(verbatim: line.kind)
                            .font(.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                    Text(verbatim: line.text)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if bulletin.lines.count > 8 {
                Text(verbatim: "ほか \(bulletin.lines.count - 8) 件あります。全文は気象庁のページです。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
            if !bulletin.nextNote.isEmpty {
                Text(verbatim: bulletin.nextNote)
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private var history: some View {
        let saved = places.overviews(officeCode: model.officeCode)
        return VStack(alignment: .leading, spacing: 12) {
            Text("これまでの発表")
                .font(.title3.weight(.medium))
            Text("この端末が取得した原文だけを残します。決まった時刻に取りにいくことはしません。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if saved.isEmpty {
                Text("まだ残っている発表はありません。")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            } else if saved.count == 1 {
                Text("残っている発表は、いまの1件です。")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            } else {
                difference(saved[1].text, saved[0].text)
                ForEach(saved) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.publishingOffice)
                            .font(.subheadline.weight(.medium))
                        Text(verbatim: "\(item.targetArea) · \(Clock.dateTime(item.issuedAt ?? item.fetchedAt, zone: JMATime.zone))")
                            .font(.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
                Text("上の本文が最新です。一覧は、この端末に残した発表時刻です。原文は改変していません。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func difference(_ before: String, _ after: String) -> some View {
        let changes = TextDiff.changes(before: before, after: after)
        return VStack(alignment: .leading, spacing: 8) {
            Text("前回との違い")
                .font(.headline)
            if changes.isEmpty {
                Text("前回の原文と同じです。")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            } else {
                Text("変わった行だけを、原文のまま並べます。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                ForEach(Array(changes.prefix(24).enumerated()), id: \.offset) { _, change in
                    Text(verbatim: "\(change.kind == .removed ? "前回" : "今回")  \(change.line.isEmpty ? "（空行）" : change.line)")
                        .font(.body)
                        .foregroundStyle(change.kind == .removed ? Palette.secondary : Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if changes.count > 24 {
                    Text(verbatim: "ほか \(changes.count - 24) 行あります。全文は上の原文です。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var week: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "週間予報の数値")
                Text("天気コードの名称表は未確認のため、文章があるものだけを示します。空欄は「—」です。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                if let table = model.table.value {
                    ForEach(table.shortRange.prefix(6)) { slot in
                        slotRow(slot)
                    }
                    ForEach(table.week) { slot in
                        HStack {
                            Text(Clock.day(slot.time, zone: JMATime.zone)).frame(width: 120, alignment: .leading)
                            Text(verbatim: slot.pop.map { $0 + "%" } ?? Measure.missing).frame(width: 48)
                            Text(verbatim: slot.minimum ?? Measure.missing)
                            Text(verbatim: slot.maximum ?? Measure.missing)
                            Text(verbatim: slot.reliability ?? "")
                        }
                        .font(.subheadline.monospacedDigit())
                        .frame(minHeight: 44)
                    }
                    SourceStamp(source: table.publishingOffice, moment: Clock.dateTime(table.issuedAt, zone: JMATime.zone))
                } else if case .failed(let message, _) = model.table {
                    Text(message)
                } else {
                    ProgressView()
                }
            }
        }
    }

    private func slotRow(_ slot: ForecastSlot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Clock.dateTime(slot.time, zone: JMATime.zone)).font(.caption).foregroundStyle(Palette.secondary)
            if let weather = slot.weather { Text(verbatim: weather).font(.body) }
            HStack {
                if let pop = slot.pop { Text(verbatim: "降水確率 \(pop)%") }
                if let wind = slot.wind { Text(verbatim: wind) }
            }
            .font(.subheadline)
            .foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private var links: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(title: "公式資料")
                link("地方週間の原文・全国概況", OfficialLinks.forecast)
                link("地上天気図", OfficialLinks.weatherMap)
                link("気象庁の防災情報", OfficialLinks.portal)
                Text("週間概況の原文エンドポイントは確認できていないため、リンクにとどめています。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
        }
    }

    private func link(_ title: String, _ url: URL) -> some View {
        Link(destination: url) {
            Label(title, systemImage: "arrow.up.right.square")
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }

    private func reload(_ force: Bool) async {
        await model.load(place: places.selected, services: services, preferences: preferences, reload: force)
    }
}
