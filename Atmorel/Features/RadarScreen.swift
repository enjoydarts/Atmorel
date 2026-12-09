import MapKit
import SwiftUI

struct RadarScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(PlaceStore.self) private var places
    @Environment(Preferences.self) private var preferences
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var sequence: RadarSequence?
    @State private var thunderSequence: RadarSequence?
    @State private var tornadoSequence: RadarSequence?
    @State private var shortRainSequence: RadarSequence?
    @State private var linearSequence: RadarSequence?
    @State private var snowSequence: RadarSequence?
    @State private var distributionSequences: [DistributionLayer: RadarSequence] = [:]
    @State private var estimateSequences: [SuikeiLayer: RadarSequence] = [:]
    @State private var riskSequences: [RiskLayer: RadarSequence] = [:]
    @State private var index = 0
    @State private var playing = false
    @State private var failure: String?
    @State private var loading = false
    @State private var stale = false
    @State private var trackUser = false
    @State private var layer = RadarLayer.rain
    @State private var band = SatelliteBand.infrared
    @State private var satelliteFrames: [SatelliteFrame] = []
    @State private var satelliteIndex = 0
    @State private var safari: WebLink?

    var body: some View {
        ZStack(alignment: .bottom) {
            RadarMap(
                nowcast: layer == .satellite ? nil : current,
                tileRoot: layer.tileRoot,
                tileElement: layer.tileElement,
                nativeZoom: layer.nativeZoom,
                displayZoom: layer.displayZoom,
                tileDoubled: layer.suikei != nil,
                tileMember: layer.risk == nil ? "none" : (current?.member ?? "none"),
                satellite: layer == .satellite ? satelliteFrame : nil,
                band: band,
                place: places.selected,
                trackUser: trackUser
            )
                .ignoresSafeArea(edges: .bottom)
            if layer == .rain || layer == .shortRain {
                legend(shortTerm: layer == .shortRain)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 12)
                    .padding(.top, 8)
            } else if layer == .thunder || layer == .tornado {
                activityLegend
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 12)
                    .padding(.top, 8)
            } else if layer == .linearRain {
                linearLegend
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 12)
                    .padding(.top, 8)
            } else if layer == .snow {
                snowLegend
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 12)
                    .padding(.top, 8)
            } else if let kind = layer.distribution {
                distributionLegend(kind)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 12)
                    .padding(.top, 8)
            } else if let kind = layer.suikei {
                estimateLegend(kind)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 12)
                    .padding(.top, 8)
            } else if let kind = layer.risk {
                riskLegend(kind)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 12)
                    .padding(.top, 8)
            } else {
                Text(band.caption)
                    .font(.caption)
                    .foregroundStyle(Palette.text)
                    .padding(8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 12)
                    .padding(.top, 8)
            }
            controls
        }
        .background(Palette.background)
        .sheet(item: $safari) { link in
            SafariSheet(url: link.url).ignoresSafeArea()
        }
        .task { await reload(false) }
        .task(id: playing) { await play() }
        .onChange(of: layer) { _, new in
            playing = false
            failure = nil
            switch new {
            case .satellite where satelliteFrames.isEmpty:
                Task { await loadSatellite(false) }
            case .thunder where thunderSequence == nil:
                Task { await loadActivity(.thunder, force: false) }
            case .tornado where tornadoSequence == nil:
                Task { await loadActivity(.tornado, force: false) }
            case .shortRain where shortRainSequence == nil:
                Task { await loadExtra(.shortRain, force: false) }
            case .linearRain where linearSequence == nil:
                Task { await loadExtra(.linearRain, force: false) }
            case .snow where snowSequence == nil:
                Task { await loadExtra(.snowDepth, force: false) }
            case .weather, .temperature, .rain3h, .snow3h, .high, .low:
                if let kind = new.distribution {
                    if distributionSequences[kind] == nil {
                        Task { await loadDistribution(kind, force: false) }
                    } else if let stored = distributionSequences[kind] {
                        index = stored.openingIndex
                    }
                }
            case .estimateWeather, .estimateTemperature, .sunshine:
                if let kind = new.suikei {
                    if estimateSequences[kind] == nil {
                        Task { await loadEstimate(kind, force: false) }
                    } else if let stored = estimateSequences[kind] {
                        index = stored.latestObservationIndex
                    }
                }
            case .land, .heavyRain, .inundation:
                if let kind = new.risk {
                    if riskSequences[kind] == nil {
                        Task { await loadRisk(kind, force: false) }
                    } else if let stored = riskSequences[kind] {
                        index = stored.latestObservationIndex
                    }
                }
            case .rain:
                if let sequence { index = min(index, max(sequence.frames.count - 1, 0)) }
            case .thunder:
                if let thunderSequence { index = thunderSequence.latestObservationIndex }
            case .tornado:
                if let tornadoSequence { index = tornadoSequence.latestObservationIndex }
            case .shortRain:
                if let shortRainSequence { index = shortRainSequence.latestObservationIndex }
            case .linearRain:
                if let linearSequence { index = linearSequence.latestObservationIndex }
            case .snow:
                if let snowSequence { index = snowSequence.latestObservationIndex }
            default:
                break
            }
        }
    }

    private var active: RadarSequence? {
        switch layer {
        case .rain: sequence
        case .thunder: thunderSequence
        case .tornado: tornadoSequence
        case .shortRain: shortRainSequence
        case .linearRain: linearSequence
        case .snow: snowSequence
        case .weather, .temperature, .rain3h, .snow3h, .high, .low:
            layer.distribution.flatMap { distributionSequences[$0] }
        case .estimateWeather, .estimateTemperature, .sunshine:
            layer.suikei.flatMap { estimateSequences[$0] }
        case .land, .heavyRain, .inundation:
            layer.risk.flatMap { riskSequences[$0] }
        case .satellite: nil
        }
    }

    private var satelliteFrame: SatelliteFrame? {
        guard satelliteFrames.indices.contains(satelliteIndex) else { return nil }
        return satelliteFrames[satelliteIndex]
    }

    private var current: RadarFrame? {
        guard let frames = active?.frames, frames.indices.contains(index) else { return nil }
        return frames[index]
    }

    /// `sjfcstmap` stamps have basetime equal to validtime, but the red area is a forecast for the next three hours.
    private func phaseLabel(_ frame: RadarFrame) -> String {
        if layer.suikei != nil { return "推計" }
        if layer.risk != nil { return "危険度" }
        if layer == .linearRain || frame.isForecast { return "予測" }
        return "実況"
    }

    private func predictedTone(_ frame: RadarFrame) -> Bool {
        layer.risk != nil || layer == .linearRain || (layer.suikei == nil && frame.isForecast)
    }

    private func legend(shortTerm: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("mm/h")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Palette.text)
            ForEach(RadarLegend.bands, id: \.label) { band in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(band.color)
                        .frame(width: 14, height: 10)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(Palette.secondary.opacity(0.4), lineWidth: 0.5))
                    Text(band.label)
                        .font(.caption2)
                        .foregroundStyle(Palette.text)
                }
            }
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shortTerm
            ? String(localized: "降水短時間予報の1時間降水量。濃い紫が80ミリ以上、一番薄い色が1ミリ未満。")
            : String(localized: "降水強度。濃い紫が80ミリ以上、一番薄い色が1ミリ未満。単位は1時間あたりミリメートル"))
    }

    private var linearLegend: some View {
        VStack(alignment: .leading, spacing: 2) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color(red: 1, green: 0, blue: 0))
                .frame(width: 14, height: 10)
            Text(ExtraMap.linearRain.caption)
                .font(.caption2)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 168, alignment: .leading)
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ExtraMap.linearRain.caption)
    }

    private var snowLegend: some View {
        let rows: [(String, Color)] = [
            ("200", Color(red: 180 / 255, green: 0, blue: 104 / 255)),
            ("150", Color(red: 1, green: 40 / 255, blue: 0)),
            ("100", Color(red: 1, green: 153 / 255, blue: 0)),
            ("50", Color(red: 1, green: 245 / 255, blue: 0)),
            ("20", Color(red: 0, green: 65 / 255, blue: 1)),
            ("5", Color(red: 33 / 255, green: 140 / 255, blue: 1)),
            ("", Color(red: 160 / 255, green: 210 / 255, blue: 1))
        ]
        return VStack(alignment: .leading, spacing: 2) {
            Text("cm")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Palette.text)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(row.1)
                        .frame(width: 14, height: 10)
                    if !row.0.isEmpty {
                        Text(row.0)
                            .font(.caption2)
                            .foregroundStyle(Palette.text)
                    }
                }
            }
            Text(ExtraMap.snowDepth.caption)
                .font(.caption2)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 160, alignment: .leading)
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "積雪の深さ。単位はセンチメートル。200、150、100、50、20、5。一番薄い色には印刷された数値がありません。"))
    }

    private var activityLegend: some View {
        let kind: NowcastKind = layer == .tornado ? .tornado : .thunder
        let rows: [(String, Color)] = kind == .tornado
            ? [("2", Color(red: 1, green: 40 / 255, blue: 0)), ("1", Color(red: 250 / 255, green: 245 / 255, blue: 0))]
            : [
                ("4", Color(red: 200 / 255, green: 0, blue: 1)),
                ("3", Color(red: 1, green: 40 / 255, blue: 0)),
                ("2", Color(red: 1, green: 170 / 255, blue: 0)),
                ("1", Color(red: 1, green: 245 / 255, blue: 0))
            ]
        return VStack(alignment: .leading, spacing: 2) {
            Text(kind == .tornado ? "確度" : "活動度")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Palette.text)
            ForEach(rows, id: \.0) { row in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(row.1)
                        .frame(width: 14, height: 10)
                    Text(row.0)
                        .font(.caption2)
                        .foregroundStyle(Palette.text)
                }
            }
            Text(kind.caption)
                .font(.caption2)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 160, alignment: .leading)
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RadarLayer.allCases) { item in
                        Button {
                            layer = item
                        } label: {
                            Text(item.title)
                                .font(.subheadline.weight(layer == item ? .semibold : .regular))
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(layer == item ? Palette.mist : Color.clear, in: Capsule())
                        }
                        .accessibilityAddTraits(layer == item ? .isSelected : [])
                    }
                }
            }
            .accessibilityLabel(String(localized: "地図"))
            if layer == .satellite {
                Picker("衛星", selection: $band) {
                    ForEach(SatelliteBand.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }
            if loading && sequence == nil && layer == .rain {
                ProgressView("雨雲を取得しています")
            }
            if loading && thunderSequence == nil && layer == .thunder {
                ProgressView("雷活動度を取得しています")
            }
            if loading && tornadoSequence == nil && layer == .tornado {
                ProgressView("竜巻発生確度を取得しています")
            }
            if loading && shortRainSequence == nil && layer == .shortRain {
                ProgressView("降水短時間予報を取得しています")
            }
            if loading && linearSequence == nil && layer == .linearRain {
                ProgressView("線状降水帯予測マップを取得しています")
            }
            if loading && snowSequence == nil && layer == .snow {
                ProgressView("積雪を取得しています")
            }
            if let kind = layer.distribution, loading, distributionSequences[kind] == nil {
                ProgressView("天気分布予報を取得しています")
            }
            if let kind = layer.suikei, loading, estimateSequences[kind] == nil {
                ProgressView("推計気象分布を取得しています")
            }
            if let kind = layer.risk, loading, riskSequences[kind] == nil {
                ProgressView("キキクルを取得しています")
            }
            if loading && satelliteFrames.isEmpty && layer == .satellite {
                ProgressView("ひまわりを取得しています")
            }
            if let failure, active == nil && (layer == .satellite ? satelliteFrames.isEmpty : true) {
                FailureNote(message: failure) {
                    Task {
                        switch layer {
                        case .rain: await reload(true)
                        case .thunder: await loadActivity(.thunder, force: true)
                        case .tornado: await loadActivity(.tornado, force: true)
                        case .shortRain: await loadExtra(.shortRain, force: true)
                        case .linearRain: await loadExtra(.linearRain, force: true)
                        case .snow: await loadExtra(.snowDepth, force: true)
                        case .weather, .temperature, .rain3h, .snow3h, .high, .low:
                            if let kind = layer.distribution { await loadDistribution(kind, force: true) }
                        case .estimateWeather, .estimateTemperature, .sunshine:
                            if let kind = layer.suikei { await loadEstimate(kind, force: true) }
                        case .land, .heavyRain, .inundation:
                            if let kind = layer.risk { await loadRisk(kind, force: true) }
                        case .satellite: await loadSatellite(true)
                        }
                    }
                }
            }
            if layer == .satellite, let frame = satelliteFrame {
                Text(Clock.dateTime(frame.valid, zone: JMATime.zone))
                    .font(.headline)
                    .foregroundStyle(Palette.text)
                if satelliteFrames.count > 1 {
                    Slider(
                        value: Binding(
                            get: { Double(satelliteIndex) },
                            set: { satelliteIndex = Int($0.rounded()) }
                        ),
                        in: 0...Double(satelliteFrames.count - 1),
                        step: 1
                    )
                    .accessibilityLabel(String(localized: "ひまわりの時刻"))
                }
                SourceStamp(source: band.source, moment: Freshness.phrase(from: frame.valid))
                Button {
                    safari = WebLink(url: OfficialLinks.satelliteMap)
                } label: {
                    Label("気象庁の地図", systemImage: "arrow.up.right.square")
                        .font(.footnote)
                        .frame(minHeight: 44, alignment: .leading)
                }
            } else if let frame = current, let sequence = active {
                HStack(alignment: .firstTextBaseline) {
                    Text(Clock.dateTime(frame.valid, zone: JMATime.zone))
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                    Text(phaseLabel(frame))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(predictedTone(frame) ? Palette.navy : Palette.accent)
                    Spacer()
                    Button {
                        trackUser = true
                    } label: {
                        Image(systemName: "location")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(String(localized: "現在地を地図の中心にする"))
                    Button {
                        playing.toggle()
                    } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(playing ? String(localized: "停止") : String(localized: "再生"))
                }
                Slider(
                    value: Binding(
                        get: { Double(index) },
                        set: {
                            playing = false
                            index = Int($0.rounded())
                        }
                    ),
                    in: 0...Double(max(sequence.frames.count - 1, 0)),
                    step: 1
                )
                .accessibilityLabel(layer.timeLabel)
                if stale {
                    Text("保存済みの時刻一覧です。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                }
                SourceStamp(source: layer.source, moment: Freshness.phrase(from: sequence.fetchedAt))
                Button {
                    safari = WebLink(url: layer.officialURL)
                } label: {
                    Label(layer.officialTitle, systemImage: "arrow.up.right.square")
                        .font(.footnote)
                        .frame(minHeight: 44, alignment: .leading)
                }
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(12)
    }

    private func reload(_ force: Bool) async {
        loading = true
        defer { loading = false }
        let policy = services.paths.policy(reload: force, wifiOnly: preferences.wifiOnly)
        do {
            let remote = try await services.radar.load(policy: policy)
            sequence = remote.value
            stale = remote.stale
            failure = nil
            if !force { index = remote.value.latestObservationIndex }
            index = min(index, max(remote.value.frames.count - 1, 0))
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { failure = message }
        }
    }

    private func loadActivity(_ kind: NowcastKind, force: Bool) async {
        loading = true
        defer { loading = false }
        let policy = services.paths.policy(reload: force, wifiOnly: preferences.wifiOnly)
        do {
            let remote = try await services.radar.activity(kind: kind, policy: policy)
            switch kind {
            case .thunder: thunderSequence = remote.value
            case .tornado: tornadoSequence = remote.value
            case .rain: break
            }
            stale = remote.stale
            failure = nil
            if layer.kind == kind { index = remote.value.latestObservationIndex }
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty, layer.kind == kind { failure = message }
        }
    }

    private func loadExtra(_ map: ExtraMap, force: Bool) async {
        loading = true
        defer { loading = false }
        let policy = services.paths.policy(reload: force, wifiOnly: preferences.wifiOnly)
        do {
            let remote = try await services.radar.extra(map, policy: policy)
            switch map {
            case .shortRain: shortRainSequence = remote.value
            case .linearRain: linearSequence = remote.value
            case .snowDepth: snowSequence = remote.value
            }
            stale = remote.stale
            failure = nil
            if layer.extra == map { index = remote.value.latestObservationIndex }
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty, layer.extra == map { failure = message }
        }
    }

    private func loadDistribution(_ kind: DistributionLayer, force: Bool) async {
        loading = true
        defer { loading = false }
        let policy = services.paths.policy(reload: force, wifiOnly: preferences.wifiOnly)
        do {
            let remote = try await services.radar.distribution(kind, policy: policy)
            distributionSequences[kind] = remote.value
            stale = remote.stale
            failure = nil
            if layer.distribution == kind { index = remote.value.openingIndex }
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty, layer.distribution == kind { failure = message }
        }
    }

    private func loadEstimate(_ kind: SuikeiLayer, force: Bool) async {
        loading = true
        defer { loading = false }
        let policy = services.paths.policy(reload: force, wifiOnly: preferences.wifiOnly)
        do {
            let remote = try await services.radar.estimate(kind, policy: policy)
            estimateSequences[kind] = remote.value
            stale = remote.stale
            failure = nil
            if layer.suikei == kind { index = remote.value.latestObservationIndex }
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty, layer.suikei == kind { failure = message }
        }
    }

    private func loadRisk(_ kind: RiskLayer, force: Bool) async {
        loading = true
        defer { loading = false }
        let policy = services.paths.policy(reload: force, wifiOnly: preferences.wifiOnly)
        do {
            let remote = try await services.radar.risk(kind, policy: policy)
            riskSequences[kind] = remote.value
            stale = remote.stale
            failure = nil
            if layer.risk == kind { index = remote.value.latestObservationIndex }
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty, layer.risk == kind { failure = message }
        }
    }

    private func riskLegend(_ kind: RiskLayer) -> some View {
        let rows: [(String, Color)] = [
            ("災害切迫", Color(red: 12 / 255, green: 0, blue: 12 / 255)),
            ("危険", Color(red: 170 / 255, green: 0, blue: 170 / 255)),
            ("警戒", Color(red: 1, green: 40 / 255, blue: 0)),
            ("注意", Color(red: 242 / 255, green: 231 / 255, blue: 0)),
            ("今後の情報等に留意", Color(red: 1, green: 1, blue: 1))
        ]
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(row.1)
                        .frame(width: 14, height: 10)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(Palette.secondary.opacity(0.45), lineWidth: 0.5))
                    Text(row.0)
                        .font(.caption2)
                        .foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 132, alignment: .leading)
                }
            }
            Text(kind.caption)
                .font(.caption2)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 168, alignment: .leading)
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.caption)
    }

    private func estimateLegend(_ kind: SuikeiLayer) -> some View {
        let rows: [(String, Color)] = switch kind {
        case .weather: DistributionSwatches.rows(.weather)
        case .temperature: DistributionSwatches.rows(.temperature)
        case .sunshine:
            [
                ("1.0", Color(red: 248 / 255, green: 0, blue: 0)),
                ("0.8", Color(red: 248 / 255, green: 176 / 255, blue: 0)),
                ("0.6", Color(red: 240 / 255, green: 230 / 255, blue: 136 / 255)),
                ("0.4", Color(red: 224 / 255, green: 224 / 255, blue: 224 / 255)),
                ("0.2", Color(red: 188 / 255, green: 188 / 255, blue: 188 / 255)),
                ("0.0", Color(red: 154 / 255, green: 154 / 255, blue: 154 / 255)),
                ("", Color(red: 120 / 255, green: 120 / 255, blue: 120 / 255))
            ]
        }
        return VStack(alignment: .leading, spacing: 2) {
            if !kind.unit.isEmpty {
                Text(kind.unit)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Palette.text)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(row.1)
                        .frame(width: 14, height: 8)
                    if !row.0.isEmpty {
                        Text(row.0)
                            .font(.caption2)
                            .foregroundStyle(Palette.text)
                    }
                }
            }
            Text(kind.caption)
                .font(.caption2)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 168, alignment: .leading)
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.caption)
    }

    private func distributionLegend(_ kind: DistributionLayer) -> some View {
        let rows = DistributionSwatches.rows(kind)
        return VStack(alignment: .leading, spacing: 2) {
            if !kind.unit.isEmpty {
                Text(kind.unit)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Palette.text)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(row.1)
                        .frame(width: 14, height: 8)
                    if !row.0.isEmpty {
                        Text(row.0)
                            .font(.caption2)
                            .foregroundStyle(Palette.text)
                    }
                }
            }
            Text(kind.caption)
                .font(.caption2)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 168, alignment: .leading)
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.caption)
    }

    private func loadSatellite(_ force: Bool) async {
        loading = true
        defer { loading = false }
        let policy = services.paths.policy(reload: force, wifiOnly: preferences.wifiOnly)
        do {
            let remote = try await services.radar.satellite(policy: policy)
            satelliteFrames = remote.value
            satelliteIndex = max(remote.value.count - 1, 0)
            failure = nil
        } catch {
            let message = UserMessage.describe(error)
            if !message.isEmpty { failure = message }
        }
    }

    private func play() async {
        guard playing, layer != .satellite else { return }
        while playing, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(reduce ? 1200 : 700))
            guard playing, !Task.isCancelled, let count = active?.frames.count, count > 1 else { return }
            if index + 1 < count {
                index += 1
            } else {
                playing = false
            }
        }
    }
}

private enum RadarLayer: String, CaseIterable, Identifiable {
    case rain, thunder, tornado, shortRain, linearRain, snow, satellite
    case weather, temperature, rain3h, snow3h, high, low
    case estimateWeather, estimateTemperature, sunshine
    case land, heavyRain, inundation
    var id: String { rawValue }

    var title: String {
        switch self {
        case .rain: NowcastKind.rain.title
        case .thunder: NowcastKind.thunder.title
        case .tornado: NowcastKind.tornado.title
        case .shortRain: ExtraMap.shortRain.title
        case .linearRain: ExtraMap.linearRain.title
        case .snow: ExtraMap.snowDepth.title
        case .satellite: String(localized: "衛星")
        case .weather, .temperature, .rain3h, .snow3h, .high, .low:
            distribution?.title ?? ""
        case .estimateWeather, .estimateTemperature, .sunshine:
            suikei?.title ?? ""
        case .land, .heavyRain, .inundation:
            risk?.title ?? ""
        }
    }

    var kind: NowcastKind {
        switch self {
        case .thunder: .thunder
        case .tornado: .tornado
        case .rain, .shortRain, .linearRain, .snow, .satellite, .weather, .temperature, .rain3h, .snow3h, .high, .low,
                .estimateWeather, .estimateTemperature, .sunshine, .land, .heavyRain, .inundation: .rain
        }
    }

    var extra: ExtraMap? {
        switch self {
        case .shortRain: .shortRain
        case .linearRain: .linearRain
        case .snow: .snowDepth
        default: nil
        }
    }

    var distribution: DistributionLayer? {
        switch self {
        case .weather: .weather
        case .temperature: .temperature
        case .rain3h: .rain
        case .snow3h: .snow
        case .high: .high
        case .low: .low
        default: nil
        }
    }

    var suikei: SuikeiLayer? {
        switch self {
        case .estimateWeather: .weather
        case .estimateTemperature: .temperature
        case .sunshine: .sunshine
        default: nil
        }
    }

    var risk: RiskLayer? {
        switch self {
        case .land: .land
        case .heavyRain: .heavyRain
        case .inundation: .inundation
        default: nil
        }
    }

    var tileRoot: URL {
        if let extra { return extra.root }
        if distribution != nil { return DistributionLayer.root }
        if suikei != nil { return SuikeiLayer.root }
        if risk != nil { return RiskLayer.root }
        return RadarTiles.root
    }

    var tileElement: String {
        if let extra { return extra.element }
        if let distribution { return distribution.element }
        if let suikei { return suikei.element }
        if let risk { return risk.element }
        return kind.rawValue
    }

    var nativeZoom: Int {
        if let extra { return extra.maximumZoom }
        if distribution != nil { return DistributionLayer.maximumZoom }
        if suikei != nil { return SuikeiLayer.maximumZoom }
        if risk != nil { return RiskLayer.maximumZoom }
        return kind.maximumZoom
    }

    /// The official page draws past the native even zoom by scaling the parent tile.
    var displayZoom: Int {
        if distribution != nil { return 11 }
        if suikei != nil { return 12 }
        return 14
    }

    var source: String {
        if let extra { return extra.source }
        if let distribution { return distribution.source }
        if let suikei { return suikei.source }
        if let risk { return risk.source }
        if self == .satellite { return SatelliteBand.infrared.source }
        return kind.source
    }

    var officialURL: URL {
        switch self {
        case .shortRain: OfficialLinks.shortRain
        case .linearRain: OfficialLinks.linearRain
        case .snow: OfficialLinks.snow
        case .weather, .temperature, .rain3h, .snow3h, .high, .low: OfficialLinks.distribution
        case .estimateWeather, .estimateTemperature, .sunshine: OfficialLinks.estimate
        case .land, .heavyRain, .inundation: OfficialLinks.risk
        default: OfficialLinks.nowcast
        }
    }

    var officialTitle: String {
        switch self {
        case .shortRain: String(localized: "気象庁の降水短時間予報")
        case .linearRain: String(localized: "気象庁の線状降水帯予測マップ")
        case .snow: String(localized: "気象庁の積雪")
        case .weather, .temperature, .rain3h, .snow3h, .high, .low: String(localized: "気象庁の天気分布予報")
        case .estimateWeather, .estimateTemperature, .sunshine: String(localized: "気象庁の推計気象分布")
        case .land, .heavyRain, .inundation: String(localized: "気象庁のキキクル")
        default: String(localized: "気象庁の雨雲ページ")
        }
    }

    var timeLabel: String {
        switch self {
        case .rain: String(localized: "雨雲の時刻")
        case .thunder, .tornado: String(localized: "ナウキャストの時刻")
        case .shortRain: String(localized: "降水短時間予報の時刻")
        case .linearRain: String(localized: "線状降水帯予測マップの時刻")
        case .snow: String(localized: "積雪の時刻")
        case .satellite: String(localized: "ひまわりの時刻")
        case .weather, .temperature, .rain3h, .snow3h, .high, .low: String(localized: "天気分布予報の時刻")
        case .estimateWeather, .estimateTemperature, .sunshine: String(localized: "推計気象分布の時刻")
        case .land, .heavyRain, .inundation: String(localized: "キキクルの時刻")
        }
    }
}

private enum DistributionSwatches {
    static func rows(_ kind: DistributionLayer) -> [(String, Color)] {
        switch kind {
        case .weather:
            [
                ("晴れ", Color(red: 1, green: 170 / 255, blue: 0)),
                ("くもり", Color(red: 170 / 255, green: 170 / 255, blue: 170 / 255)),
                ("雨", Color(red: 0, green: 65 / 255, blue: 1)),
                ("雨または雪", Color(red: 160 / 255, green: 210 / 255, blue: 1)),
                ("雪", Color(red: 242 / 255, green: 242 / 255, blue: 1))
            ]
        case .temperature, .high, .low:
            [
                ("40", Color(red: 80 / 255, green: 0, blue: 46 / 255)),
                ("35", Color(red: 180 / 255, green: 0, blue: 104 / 255)),
                ("30", Color(red: 1, green: 40 / 255, blue: 0)),
                ("25", Color(red: 1, green: 153 / 255, blue: 0)),
                ("20", Color(red: 250 / 255, green: 245 / 255, blue: 0)),
                ("15", Color(red: 1, green: 1, blue: 150 / 255)),
                ("10", Color(red: 1, green: 1, blue: 240 / 255)),
                ("5", Color(red: 185 / 255, green: 235 / 255, blue: 1)),
                ("0", Color(red: 0, green: 150 / 255, blue: 1)),
                ("-5", Color(red: 0, green: 65 / 255, blue: 1)),
                ("-10", Color(red: 0, green: 32 / 255, blue: 128 / 255)),
                ("-15", Color(red: 77 / 255, green: 68 / 255, blue: 113 / 255)),
                ("-20", Color(red: 119 / 255, green: 111 / 255, blue: 164 / 255)),
                ("-25", Color(red: 168 / 255, green: 163 / 255, blue: 197 / 255)),
                ("", Color(red: 216 / 255, green: 214 / 255, blue: 228 / 255))
            ]
        case .rain:
            [
                ("20", Color(red: 1, green: 153 / 255, blue: 0)),
                ("15", Color(red: 1, green: 245 / 255, blue: 0)),
                ("10", Color(red: 0, green: 65 / 255, blue: 1)),
                ("5", Color(red: 33 / 255, green: 140 / 255, blue: 1)),
                ("1", Color(red: 160 / 255, green: 210 / 255, blue: 1))
            ]
        case .snow:
            [
                ("6", Color(red: 0, green: 65 / 255, blue: 1)),
                ("3", Color(red: 33 / 255, green: 140 / 255, blue: 1)),
                ("1", Color(red: 160 / 255, green: 210 / 255, blue: 1))
            ]
        }
    }
}

private enum RadarLegend {
    static let bands: [(label: String, color: Color)] = [
        ("80以上", Color(red: 180 / 255, green: 0, blue: 104 / 255)),
        ("50", Color(red: 1, green: 40 / 255, blue: 0)),
        ("30", Color(red: 1, green: 153 / 255, blue: 0)),
        ("20", Color(red: 1, green: 245 / 255, blue: 0)),
        ("10", Color(red: 0, green: 65 / 255, blue: 1)),
        ("5", Color(red: 33 / 255, green: 140 / 255, blue: 1)),
        ("1", Color(red: 160 / 255, green: 210 / 255, blue: 1)),
        ("1未満", Color(red: 242 / 255, green: 242 / 255, blue: 1))
    ]
}

struct RadarMap: UIViewRepresentable {
    var nowcast: RadarFrame?
    var tileRoot: URL = RadarTiles.root
    var tileElement: String = NowcastKind.rain.rawValue
    var nativeZoom: Int = NowcastKind.rain.maximumZoom
    var displayZoom: Int = 14
    var tileDoubled = false
    var tileMember = "none"
    var satellite: SatelliteFrame?
    var band: SatelliteBand = .infrared
    var place: Place?
    var trackUser: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.pointOfInterestFilter = .excludingAll
        map.showsCompass = true
        map.setRegion(
            MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 36.2, longitude: 138.0),
                span: MKCoordinateSpan(latitudeDelta: 8, longitudeDelta: 8)
            ),
            animated: false
        )
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        if trackUser && !context.coordinator.wasTracking {
            context.coordinator.followUser = true
        }
        context.coordinator.wasTracking = trackUser
        map.showsUserLocation = trackUser
        if trackUser, context.coordinator.followUser, let location = map.userLocation.location {
            map.setCenter(location.coordinate, animated: true)
            context.coordinator.followUser = false
        }
        if let place, context.coordinator.placeID != place.id {
            context.coordinator.placeID = place.id
            map.setRegion(
                MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
                    span: MKCoordinateSpan(latitudeDelta: 1.4, longitudeDelta: 1.4)
                ),
                animated: false
            )
        }
        let nextID = nowcast.map { "\(tileElement)-\(tileMember)-\($0.id)" } ?? satellite.map { "sat-\(band.rawValue)-\($0.id)" }
        if context.coordinator.frameID != nextID {
            map.overlays.compactMap { $0 as? MKTileOverlay }.forEach(map.removeOverlay)
            if let nowcast {
                map.addOverlay(RainRadarOverlay(frame: nowcast, root: tileRoot, element: tileElement, nativeZoom: nativeZoom, displayZoom: displayZoom, doubled: tileDoubled, member: tileMember), level: .aboveRoads)
            } else if let satellite {
                map.addOverlay(HimawariOverlay(frame: satellite, band: band), level: .aboveRoads)
            }
            context.coordinator.frameID = nextID
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var frameID: String?
        var placeID: UUID?
        var followUser = true
        var wasTracking = false

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard followUser, mapView.showsUserLocation, let location = userLocation.location else { return }
            mapView.setCenter(location.coordinate, animated: true)
            followUser = false
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let tiles = overlay as? MKTileOverlay else { return MKOverlayRenderer(overlay: overlay) }
            return MKTileOverlayRenderer(tileOverlay: tiles)
        }
    }
}
