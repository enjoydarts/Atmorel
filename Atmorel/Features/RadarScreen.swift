import MapKit
import SwiftUI

struct RadarScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(PlaceStore.self) private var places
    @Environment(Preferences.self) private var preferences
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var sequence: RadarSequence?
    @State private var index = 0
    @State private var playing = false
    @State private var failure: String?
    @State private var loading = false
    @State private var stale = false
    @State private var trackUser = false
    @State private var safari: WebLink?

    var body: some View {
        ZStack(alignment: .bottom) {
            RadarMap(frame: current, place: places.selected, trackUser: trackUser)
                .ignoresSafeArea(edges: .bottom)
            legend
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 12)
                .padding(.top, 8)
            controls
        }
        .background(Palette.background)
        .sheet(item: $safari) { link in
            SafariSheet(url: link.url).ignoresSafeArea()
        }
        .task { await reload(false) }
        .task(id: playing) { await play() }
    }

    private var current: RadarFrame? {
        guard let frames = sequence?.frames, frames.indices.contains(index) else { return nil }
        return frames[index]
    }

    private var legend: some View {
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
        .accessibilityLabel(String(localized: "降水強度。濃い紫が80ミリ以上、一番薄い色が1ミリ未満。単位は1時間あたりミリメートル"))
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if loading && sequence == nil {
                ProgressView("雨雲を取得しています")
            }
            if let failure, sequence == nil {
                FailureNote(message: failure) { Task { await reload(true) } }
            }
            if let frame = current, let sequence {
                HStack(alignment: .firstTextBaseline) {
                    Text(Clock.dateTime(frame.valid, zone: JMATime.zone))
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                    Text(frame.isForecast ? "予測" : "実況")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(frame.isForecast ? Palette.navy : Palette.accent)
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
                .accessibilityLabel(String(localized: "雨雲の時刻"))
                if stale {
                    Text("保存済みの時刻一覧です。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                }
                SourceStamp(source: "気象庁 高解像度降水ナウキャスト", moment: Freshness.phrase(from: sequence.fetchedAt))
                Button {
                    safari = WebLink(url: OfficialLinks.nowcast)
                } label: {
                    Label("気象庁の雨雲ページ", systemImage: "arrow.up.right.square")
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

    private func play() async {
        guard playing else { return }
        while playing, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(reduce ? 1200 : 700))
            guard playing, !Task.isCancelled, let count = sequence?.frames.count, count > 1 else { return }
            if index + 1 < count {
                index += 1
            } else {
                playing = false
            }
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
    var frame: RadarFrame?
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
        if context.coordinator.frameID != frame?.id {
            map.overlays.compactMap { $0 as? RainRadarOverlay }.forEach(map.removeOverlay)
            if let frame {
                map.addOverlay(RainRadarOverlay(frame: frame), level: .aboveRoads)
            }
            context.coordinator.frameID = frame?.id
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
