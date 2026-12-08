import SwiftUI

@MainActor
@Observable
final class OverviewModel {
    var article: LoadPhase<OverviewArticle> = .idle
    var table: LoadPhase<OfficeForecast> = .idle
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
        _ = await (articleJob, tableJob)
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
