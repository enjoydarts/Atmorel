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
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface.opacity(scheme == .dark ? 0.55 : 0.72), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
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
    var valueColor: Color = Palette.text

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
            Text(verbatim: value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(valueColor)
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
            .font(.title3.weight(.medium))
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

    static func clock(_ date: Date?, zone: TimeZone) -> String {
        guard let date else { return Measure.missing }
        return hour(date, zone: zone)
    }

    static func weekday(_ date: Date, zone: TimeZone) -> String {
        text(date, zone: zone, template: "EEE")
    }

    static func monthDay(_ date: Date, zone: TimeZone) -> String {
        text(date, zone: zone, template: "Md")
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
    var yDomain: ClosedRange<Double>? = nil
    var filled: Bool = false
    @State private var selected: Date?

    private var chart: some View {
        Chart {
            ForEach(segments) { segment in
                ForEach(Array(segment.points.enumerated()), id: \.offset) { _, point in
                    if filled {
                        AreaMark(
                            x: .value("時刻", point.date),
                            y: .value(unit, point.value),
                            series: .value("区間", segment.id)
                        )
                        .foregroundStyle(color.opacity(0.28))
                        .interpolationMethod(.linear)
                    }
                    LineMark(
                        x: .value("時刻", point.date),
                        y: .value(unit, point.value),
                        series: .value("区間", segment.id)
                    )
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                    .interpolationMethod(.linear)
                }
            }
        }
    }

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
            chart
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
            .modifier(ChartYDomain(domain: yDomain))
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

private struct ChartYDomain: ViewModifier {
    var domain: ClosedRange<Double>?

    func body(content: Content) -> some View {
        if let domain {
            content.chartYScale(domain: domain)
        } else {
            content
        }
    }
}

struct ModelChart: View {
    var title: String
    var unit: String
    var series: [ComparisonSeries]
    var zone: TimeZone
    var byDay = false
    @State private var selected: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: title)
            Text(verbatim: selectedText)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Chart {
                ForEach(envelope, id: \.time) { point in
                    AreaMark(
                        x: .value("時刻", point.time),
                        yStart: .value("下限", point.low),
                        yEnd: .value("上限", point.high)
                    )
                    .foregroundStyle(Palette.accent.opacity(0.16))
                }
                ForEach(envelope, id: \.time) { point in
                    LineMark(
                        x: .value("時刻", point.time),
                        y: .value("中央値", point.middle),
                        series: .value("モデル", "median")
                    )
                    .foregroundStyle(Palette.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
                ForEach(series) { item in
                    ForEach(item.points) { point in
                        if let value = point.value {
                            LineMark(
                                x: .value("時刻", point.time),
                                y: .value(unit, value),
                                series: .value("モデル", item.id)
                            )
                            .foregroundStyle(modelColor(item.id))
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                    }
                }
            }
            .chartXSelection(value: $selected)
            .chartLegend(.hidden)
            .frame(height: 200)
            VStack(alignment: .leading, spacing: 6) {
                if !envelope.isEmpty {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Palette.secondary)
                            .frame(width: 22, height: 3)
                            .accessibilityHidden(true)
                        Text("中央値")
                            .font(.caption)
                            .foregroundStyle(Palette.secondary)
                    }
                    .frame(minHeight: 28, alignment: .leading)
                }
                ForEach(series) { item in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(modelColor(item.id))
                            .frame(width: 22, height: 3)
                            .accessibilityHidden(true)
                        Text(verbatim: ForecastModelName.short(item.id))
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
        guard let selected else {
            return byDay
                ? String(localized: "グラフを触ると同じ日の値を表示します")
                : String(localized: "グラフを触ると同じ時刻の値を表示します")
        }
        let parts = series.map { item -> String in
            let value = item.points.min { abs($0.time.timeIntervalSince(selected)) < abs($1.time.timeIntervalSince(selected)) }?.value
            return "\(ForecastModelName.short(item.id)) \(Measure.number(value, digits: 1))"
        }
        let label = byDay ? Clock.day(selected, zone: zone) : Clock.hour(selected, zone: zone)
        return label + "  " + parts.joined(separator: "  ")
    }

    private var envelope: [(time: Date, low: Double, high: Double, middle: Double)] {
        let times = Set(series.flatMap { $0.points.map(\.time) })
        return times.compactMap { time in
            let values = series.compactMap { item in item.points.first { $0.time == time }?.value }.filter(\.isFinite).sorted()
            guard values.count >= 2, let low = values.min(), let high = values.max() else { return nil }
            let middle = values.count.isMultiple(of: 2)
                ? (values[values.count / 2 - 1] + values[values.count / 2]) / 2
                : values[values.count / 2]
            return (time, low, high, middle)
        }.sorted { $0.time < $1.time }
    }

    private func modelColor(_ id: String) -> Color {
        switch id {
        case "jma_msm": return Palette.accent
        case "jma_gsm": return Palette.navy
        case "jma_seamless": return Palette.chart1
        case "ecmwf_ifs025": return Palette.chart2
        case "gfs_seamless": return Color(red: 0.72, green: 0.46, blue: 0.12)
        case "icon_global": return Color(red: 0.45, green: 0.28, blue: 0.58)
        default: return Palette.secondary
        }
    }
}
