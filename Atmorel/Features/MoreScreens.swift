import SafariServices
import SwiftUI

struct WebLink: Identifiable {
    var url: URL
    var id: String { url.absoluteString }
}

struct SafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(Palette.accent)
        return controller
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct SettingsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(Preferences.self) private var preferences
    @Environment(PlaceStore.self) private var places
    @Environment(LocationService.self) private var location
    @Environment(\.dismiss) private var dismiss
    @State private var cleared = false

    var body: some View {
        NavigationStack {
            Form {
                Section("表示") {
                    Picker("テーマ", selection: Bindable(preferences).theme) {
                        Text("システム").tag(ThemeChoice.system)
                        Text("ライト").tag(ThemeChoice.light)
                        Text("ダーク").tag(ThemeChoice.dark)
                    }
                    Toggle("バイク表示", isOn: Bindable(preferences).bikeMode)
                    Text("言語はシステムの設定に従います。気象庁の原文は翻訳しません。")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                }
                Section("単位") {
                    Picker("気温", selection: Bindable(preferences).temperature) {
                        Text("°C").tag(TemperatureUnit.celsius)
                        Text("°F").tag(TemperatureUnit.fahrenheit)
                    }
                    Picker("風速", selection: Bindable(preferences).wind) {
                        Text("m/s").tag(WindUnit.metersPerSecond)
                        Text("km/h").tag(WindUnit.kilometersPerHour)
                    }
                    Text("降水量は mm、気圧は hPa です。")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                }
                Section("予報モデル") {
                    Picker("モデル", selection: Bindable(preferences).model) {
                        Text("地点に合わせる").tag(ModelChoice.automatic)
                        Text("JMA").tag(ModelChoice.jma)
                        Text("ECMWF").tag(ModelChoice.ecmwf)
                        Text("GFS").tag(ModelChoice.gfs)
                    }
                    Text("日本では初期値を JMA seamless にします。海外は Open-Meteo の標準です。")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                }
                Section("位置情報") {
                    Picker("モード", selection: Bindable(preferences).locationMode) {
                        Text("検索とお気に入り").tag(LocationMode.manual)
                        Text("現在地").tag(LocationMode.current)
                    }
                    Button("現在地の使用を確認") { location.requestAccess() }
                    Text("使用中だけ位置を使います。座標は気象データと地名の検索に必要な範囲だけ送り、3桁の小数に丸めてから気象APIへ出します。履歴は端末の外へ送りません。")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                    if let message = location.message {
                        Text(message).font(.footnote)
                    }
                }
                Section("通信と保存") {
                    Toggle("Wi-Fiのときだけ更新", isOn: Bindable(preferences).wifiOnly)
                    Toggle("予報を30日残す", isOn: Bindable(preferences).saveSnapshots)
                    Button("通信キャッシュを削除") {
                        Task {
                            await services.cache.removeAll()
                            cleared = true
                        }
                    }
                    if cleared {
                        Text("キャッシュを削除しました。お気に入りはそのままです。")
                            .font(.footnote)
                    }
                    if !places.snapshots.isEmpty {
                        ForEach(places.snapshots.prefix(12), id: \.id) { snapshot in
                            VStack(alignment: .leading) {
                                Text(verbatim: snapshot.placeName)
                                Text(snapshot.savedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(Palette.secondary)
                            }
                        }
                        Button("保存した予報を削除", role: .destructive) { places.deleteSnapshots() }
                    }
                }
                Section("出典") {
                    Link("Open-Meteo", destination: OfficialLinks.openMeteo)
                    Link("Open-Meteoの利用条件", destination: OfficialLinks.openMeteoTerms)
                    Link("気象庁", destination: OfficialLinks.portal)
                    Link("気象庁ホームページの利用条件", destination: OfficialLinks.jmaTerms)
                    Text("このアプリは気象庁の公式アプリではありません。予報と観測を混ぜて一つの数値にはしません。")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                }
                Section("Atmorel") {
                    Text("Beyond the forecast.")
                    Text("予報の、その先へ。")
                    Text("緊急時は公式情報を確認してください。このアプリだけで安全の判断をしないでください。")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }
}

struct PlaceSheet: View {
    @Environment(PlaceStore.self) private var places
    @Environment(Preferences.self) private var preferences
    @Environment(LocationService.self) private var location
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var searching = false
    @State private var searchError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        preferences.locationMode = .current
                        location.requestAccess()
                    } label: {
                        Label("現在地を使う", systemImage: "location")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("use-current-location")
                    if location.waiting {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("現在地を取得しています")
                                .font(.footnote)
                                .foregroundStyle(Palette.secondary)
                        }
                    }
                    if let message = location.message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(Palette.secondary)
                    }
                    Text("拒否しても、検索とお気に入りで使えます。")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                }
                Section("地点を検索") {
                    TextField("都市や地名", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if searching { ProgressView() }
                    if let searchError { Text(searchError).font(.footnote) }
                    ForEach(results) { place in
                        Button {
                            preferences.locationMode = .manual
                            places.select(place)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: place.name).foregroundStyle(Palette.text)
                                Text(verbatim: place.detail).font(.caption).foregroundStyle(Palette.secondary)
                            }
                            .frame(minHeight: 44, alignment: .leading)
                        }
                    }
                }
                if !places.favorites.isEmpty {
                    Section("お気に入り") {
                        ForEach(places.favorites) { place in
                            Button {
                                preferences.locationMode = .manual
                                places.select(place)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(verbatim: place.name)
                                    Text(verbatim: place.detail).font(.caption).foregroundStyle(Palette.secondary)
                                }
                                .frame(minHeight: 44, alignment: .leading)
                            }
                            .swipeActions {
                                Button("削除", role: .destructive) { places.delete(place) }
                            }
                        }
                    }
                }
                if let selected = places.selected {
                    Section {
                        Button(places.favorites.contains(where: { $0.id == selected.id }) ? "お気に入りから外す" : "この地点をお気に入りにする") {
                            places.toggleFavorite(selected)
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
            .navigationTitle("地点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .task(id: query) {
                guard query.trimmingCharacters(in: .whitespaces).count >= 2 else {
                    results = []
                    return
                }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                searching = true
                defer { searching = false }
                do {
                    results = try await PlaceSearch.query(query)
                    searchError = nil
                } catch {
                    searchError = String(localized: "検索できませんでした。")
                }
            }
        }
    }
}

enum AppTab: String, CaseIterable, Identifiable {
    case weather, observations, radar, overview, analysis
    var id: String { rawValue }
    var title: String {
        switch self {
        case .weather: return String(localized: "天気")
        case .observations: return String(localized: "観測")
        case .radar: return String(localized: "レーダー")
        case .overview: return String(localized: "概況")
        case .analysis: return String(localized: "分析")
        }
    }
    var symbol: String {
        switch self {
        case .weather: return "cloud.sun"
        case .observations: return "gauge.with.dots.needle.67percent"
        case .radar: return "map"
        case .overview: return "doc.text"
        case .analysis: return "chart.xyaxis.line"
        }
    }
}

struct RootView: View {
    @Environment(PlaceStore.self) private var places
    @Environment(Preferences.self) private var preferences
    @Environment(LocationService.self) private var location
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .weather
    @State private var specialist: AppTab = .observations
    @State private var showPlaces = false
    @State private var showSettings = false
    @State private var reloadToken = 0
    @State private var hinge = HingeReading.none
    @State private var windowWidth: CGFloat = 0

    var body: some View {
        shell
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { windowWidth = $0 }
            .modifier(HingeReader(hinge: $hinge))
            .onChange(of: hinge) { _, reading in
                if reading == .open || reading == .partial, tab != .weather {
                    specialist = tab
                }
            }
            .tint(Palette.accent)
        .preferredColorScheme(preferences.colorScheme)
        .sheet(isPresented: $showPlaces) { PlaceSheet() }
        .sheet(isPresented: $showSettings) { SettingsScreen() }
        .task(id: location.token) {
            let token = location.token
            let epoch = location.requestEpoch
            await places.apply(location: location.fix, mode: preferences.locationMode)
            if location.finishApply(token: token, epoch: epoch, gotCurrent: places.selected?.isCurrentLocation == true) {
                showPlaces = false
            }
            reloadToken += 1
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, preferences.locationMode == .current {
                location.startModestUpdates()
            } else if phase == .background {
                location.stop()
            }
        }
    }

    private var posture: ScreenPosture {
        ScreenPosture.choose(width: windowWidth, regular: sizeClass == .regular, hinge: hinge)
    }

    @ViewBuilder
    private var shell: some View {
        switch posture {
        case .book, .tent:
            if #available(iOS 27.1, *) {
                spread
            } else if sizeClass == .regular {
                split
            } else {
                tabs
            }
        case .sidebar:
            split
        case .tabs:
            tabs
        }
    }

    @available(iOS 27.1, *)
    private var spread: some View {
        let arranged = ArrangementView(primary: { weatherPane }, secondary: { specialistPane })
        return Group {
            if posture == .book {
                arranged
                    .arrangementViewStyle(.split.axes(.horizontal))
                    .splitArrangementLayoutRatio(0.44)
            } else {
                arranged.arrangementViewStyle(.automatic)
            }
        }
    }

    private var weatherPane: some View {
        screen(.weather, showsPlace: true) { WeatherScreen(reloadToken: reloadToken) }
    }

    private var specialistPane: some View {
        TabView(selection: $specialist) {
            screen(.observations, showsPlace: true) { ObservationScreen(reloadToken: reloadToken) }.tag(AppTab.observations)
            screen(.radar, showsPlace: true) { RadarScreen() }.tag(AppTab.radar)
            screen(.overview, showsPlace: true) { OverviewScreen(reloadToken: reloadToken) }.tag(AppTab.overview)
            screen(.analysis, showsPlace: true) { AnalysisScreen(reloadToken: reloadToken) }.tag(AppTab.analysis)
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            tabRoot(.weather) { WeatherScreen(reloadToken: reloadToken) }.tag(AppTab.weather)
            tabRoot(.observations) { ObservationScreen(reloadToken: reloadToken) }.tag(AppTab.observations)
            tabRoot(.radar) { RadarScreen() }.tag(AppTab.radar)
            tabRoot(.overview) { OverviewScreen(reloadToken: reloadToken) }.tag(AppTab.overview)
            tabRoot(.analysis) { AnalysisScreen(reloadToken: reloadToken) }.tag(AppTab.analysis)
        }
    }

    private var split: some View {
        NavigationSplitView {
            List {
                placeButton
                ForEach(AppTab.allCases) { item in
                    Button {
                        tab = item
                    } label: {
                        Label(item.title, systemImage: item.symbol)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(tab == item ? Palette.mist : Color.clear)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
            }
            .navigationTitle("Atmorel")
            .toolbar { settingsButton }
        } detail: {
            detail
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch tab {
        case .weather: tabRoot(.weather) { WeatherScreen(reloadToken: reloadToken) }
        case .observations: tabRoot(.observations) { ObservationScreen(reloadToken: reloadToken) }
        case .radar: tabRoot(.radar) { RadarScreen() }
        case .overview: tabRoot(.overview) { OverviewScreen(reloadToken: reloadToken) }
        case .analysis: tabRoot(.analysis) { AnalysisScreen(reloadToken: reloadToken) }
        }
    }

    private func tabRoot<Content: View>(_ tab: AppTab, @ViewBuilder content: () -> Content) -> some View {
        screen(tab, showsPlace: sizeClass != .regular, content: content)
            .tabItem { Label(tab.title, systemImage: tab.symbol) }
    }

    private func screen<Content: View>(_ tab: AppTab, showsPlace: Bool, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            Group {
                if places.selected == nil && tab != .radar {
                    welcome
                } else {
                    content()
                }
            }
            .navigationTitle(tab == .weather ? "" : tab.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { if showsPlace { placeButton } }
                ToolbarItem(placement: .topBarTrailing) { settingsButton }
            }
        }
    }

    private var placeButton: some View {
        Button { showPlaces = true } label: {
            HStack(spacing: 6) {
                Image(systemName: places.selected?.isCurrentLocation == true ? "location.fill" : "mappin")
                    .accessibilityHidden(true)
                Text(verbatim: places.selected?.name ?? String(localized: "地点を選ぶ"))
                    .lineLimit(1)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .accessibilityLabel(String(localized: "地点を変更"))
        .accessibilityValue(places.selected?.name ?? String(localized: "未選択"))
        .accessibilityIdentifier("place-button")
    }

    private var settingsButton: some View {
        Button { showSettings = true } label: {
            Image(systemName: "gearshape")
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(String(localized: "設定"))
        .accessibilityIdentifier("settings-button")
    }

    private var welcome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("Atmorel")
                    .font(.largeTitle.weight(.medium))
                    .foregroundStyle(Palette.text)
                Text("予報の、その先へ。")
                    .font(.title2.weight(.regular))
                    .foregroundStyle(Palette.secondary)
                Text("いまの空を、まず。観測や原文は、そのあとで。")
                    .font(.body)
                    .foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Button { showPlaces = true } label: {
                    Text("地点を選ぶ")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .accessibilityIdentifier("place-empty")
            }
            .padding(28)
            .frame(maxWidth: 640, alignment: .leading)
        }
        .background(SkyBackground(code: nil, isDay: true))
    }
}
