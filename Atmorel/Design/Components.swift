import Charts
import SwiftUI

enum Palette {
    static let background = Color("Background")
    static let surface = Color("Surface")
    static let text = Color("TextPrimary")
    static let secondary = Color("TextSecondary")
    static let accent = Color("Accent")
    static let navy = Color("Navy")
    static let solar = Color("Solar")
    static let mist = Color("Mist")
    static let chart1 = Color("Chart1")
    static let chart2 = Color("Chart2")
    static let chart3 = Color("Chart3")
}

struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed && !reduce ? 0.72 : 1)
            .animation(reduce ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct Card<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    var content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Palette.secondary.opacity(scheme == .dark ? 0.35 : 0.22), lineWidth: 1)
            )
    }
}

struct SourceStamp: View {
    var source: String
    var moment: String

    var body: some View {
        Text(verbatim: "\(source) · \(moment)")
            .font(.caption)
            .foregroundStyle(Palette.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(String(localized: "出典 \(source)、\(moment)"))
    }
}

struct StaleNotice: View {
    var text: String
    var body: some View {
        Label(text, systemImage: "clock.arrow.circlepath")
            .font(.caption)
            .foregroundStyle(Palette.navy)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Palette.mist, in: Capsule())
            .accessibilityLabel(text)
    }
}

struct FailureNote: View {
    var message: String
    var retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.subheadline)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: retry) {
                Text("再試行")
                    .font(.body.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .buttonStyle(PressStyle())
            .accessibilityHint(String(localized: "もう一度データを取得します"))
        }
    }
}

struct EmptyState: View {
    var title: String
    var message: String
    var symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Palette.accent)
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.text)
            Text(message)
                .font(.body)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MetricTile: View {
    var title: String
    var value: String
    var caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
            Text(verbatim: value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(Palette.text)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            if !caption.isEmpty {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct SectionTitle: View {
    var title: String
    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(Palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Clock {
    static func dateTime(_ date: Date?, zone: TimeZone) -> String {
        guard let date else { return Measure.missing }
        return text(date, zone: zone, template: "yMMMd jm")
    }

    static func hour(_ date: Date, zone: TimeZone) -> String {
        text(date, zone: zone, template: "jm")
    }

    static func day(_ date: Date, zone: TimeZone) -> String {
        text(date, zone: zone, template: "EEEMMMd")
    }

    private static func text(_ date: Date, zone: TimeZone, template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}

struct LineChartCard: View {
    var title: String
    var unit: String
    var segments: [ChartSeries.Segment]
    var color: Color
    var zone: TimeZone
    @State private var selected: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: title)
            if let selected, let value = value(at: selected) {
                Text(verbatim: "\(Clock.hour(selected, zone: zone))  \(Measure.number(value, digits: 1)) \(unit)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Palette.text)
            } else {
                Text("グラフを触ると時刻と値を表示します")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
            Chart {
                ForEach(segments) { segment in
                    ForEach(Array(segment.points.enumerated()), id: \.offset) { _, point in
                        LineMark(
                            x: .value("時刻", point.date),
                            y: .value(unit, point.value)
                        )
                        .foregroundStyle(color)
                        .interpolationMethod(.linear)
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(Clock.hour(date, zone: zone)).font(.caption2)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading)
            }
            .chartXSelection(value: $selected)
            .frame(height: 180)
            .accessibilityLabel(title)
            .accessibilityValue(selectedText)
        }
    }

    private var selectedText: String {
        guard let selected, let value = value(at: selected) else { return unit }
        return "\(Clock.hour(selected, zone: zone)) \(Measure.number(value, digits: 1)) \(unit)"
    }

    private func value(at date: Date) -> Double? {
        segments.flatMap(\.points).min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.value
    }
}

struct ModelChart: View {
    var title: String
    var unit: String
    var series: [ComparisonSeries]
    var zone: TimeZone
    @State private var selected: Date?

    private let styles: [(Color, String, [CGFloat])] = [
        (Palette.chart1, "実線", []),
        (Palette.chart2, "破線", [5, 4]),
        (Palette.chart3, "点線", [1.5, 3])
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: title)
            Text(verbatim: selectedText)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Chart {
                ForEach(Array(series.enumerated()), id: \.element.id) { index, item in
                    let style = styles[index % styles.count]
                    ForEach(item.points) { point in
                        if let value = point.value {
                            LineMark(
                                x: .value("時刻", point.time),
                                y: .value(unit, value),
                                series: .value("モデル", item.id)
                            )
                            .foregroundStyle(style.0)
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: style.1.isEmpty ? [] : style.2))
                        }
                    }
                }
            }
            .chartXSelection(value: $selected)
            .chartLegend(.hidden)
            .frame(height: 200)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(series.enumerated()), id: \.element.id) { index, item in
                    let style = styles[index % styles.count]
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(style.0)
                            .frame(width: 22, height: 3)
                            .accessibilityHidden(true)
                        Text(verbatim: "\(label(item.id)) · \(style.1)")
                            .font(.caption)
                            .foregroundStyle(Palette.text)
                    }
                    .frame(minHeight: 28, alignment: .leading)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var selectedText: String {
        guard let selected else { return String(localized: "グラフを触ると同じ時刻の値を表示します") }
        let parts = series.map { item -> String in
            let value = item.points.min { abs($0.time.timeIntervalSince(selected)) < abs($1.time.timeIntervalSince(selected)) }?.value
            return "\(label(item.id)) \(Measure.number(value, digits: 1))"
        }
        return Clock.hour(selected, zone: zone) + "  " + parts.joined(separator: "  ")
    }

    private func label(_ id: String) -> String {
        switch id {
        case "jma_seamless": return "JMA"
        case "ecmwf_ifs025": return "ECMWF"
        case "gfs_seamless": return "GFS"
        default: return id
        }
    }
}
