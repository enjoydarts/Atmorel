import SwiftUI

enum TemperatureInk {
    static func color(_ celsius: Double?, scheme: ColorScheme) -> Color {
        guard let celsius, celsius.isFinite else { return Palette.secondary }
        let light: [(Double, (Double, Double, Double))] = [
            (-8, (0.20, 0.38, 0.66)),
            (0, (0.14, 0.40, 0.62)),
            (10, (0.10, 0.40, 0.44)),
            (18, (0.22, 0.46, 0.28)),
            (26, (0.72, 0.46, 0.10)),
            (34, (0.74, 0.26, 0.18))
        ]
        let dark: [(Double, (Double, Double, Double))] = [
            (-8, (0.66, 0.80, 0.98)),
            (0, (0.55, 0.78, 0.94)),
            (10, (0.52, 0.84, 0.78)),
            (18, (0.72, 0.88, 0.55)),
            (26, (0.99, 0.78, 0.42)),
            (34, (1.00, 0.58, 0.46))
        ]
        return blend(celsius, stops: scheme == .dark ? dark : light)
    }

    private static func blend(_ value: Double, stops: [(Double, (Double, Double, Double))]) -> Color {
        if value <= stops[0].0 { return color(stops[0].1) }
        if value >= stops[stops.count - 1].0 { return color(stops[stops.count - 1].1) }
        for index in 1..<stops.count where value <= stops[index].0 {
            let previous = stops[index - 1]
            let next = stops[index]
            let span = next.0 - previous.0
            let t = span == 0 ? 0 : (value - previous.0) / span
            let mixed = (
                previous.1.0 + (next.1.0 - previous.1.0) * t,
                previous.1.1 + (next.1.1 - previous.1.1) * t,
                previous.1.2 + (next.1.2 - previous.1.2) * t
            )
            return color(mixed)
        }
        return color(stops[stops.count - 1].1)
    }

    private static func color(_ rgb: (Double, Double, Double)) -> Color {
        Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }
}

enum ConditionInk {
    static func color(code: Int?, scheme: ColorScheme) -> Color {
        let dark = scheme == .dark
        switch code {
        case 0, 1:
            return dark ? Color(red: 0.98, green: 0.82, blue: 0.46) : Color(red: 0.76, green: 0.52, blue: 0.12)
        case 2, 3, 45, 48:
            return dark ? Color(red: 0.72, green: 0.84, blue: 0.86) : Color(red: 0.28, green: 0.46, blue: 0.52)
        case 95, 96, 99:
            return dark ? Color(red: 0.80, green: 0.68, blue: 0.96) : Color(red: 0.40, green: 0.26, blue: 0.60)
        default:
            break
        }
        guard let code else { return Palette.secondary }
        if (51...67).contains(code) || (80...82).contains(code) {
            return RainInk.color(probability: 80, scheme: scheme)
        }
        if (71...77).contains(code) || code == 85 || code == 86 {
            return dark ? Color(red: 0.78, green: 0.88, blue: 0.98) : Color(red: 0.32, green: 0.48, blue: 0.66)
        }
        return Palette.secondary
    }
}

enum RainSignal {
    /// Visual weight from 0 to 1. A missing probability is not treated as zero when an amount is also missing.
    static func weight(probability: Double?, amount: Double?) -> Double? {
        if let probability, probability.isFinite {
            return min(max(probability / 100, 0), 1)
        }
        if let amount, amount.isFinite {
            if amount <= 0 { return 0 }
            return min(amount / 5, 1)
        }
        return nil
    }
}

enum RainInk {
    static func color(probability: Double, scheme: ColorScheme) -> Color {
        let t = min(max(probability / 100, 0), 1)
        let pale = scheme == .dark ? (0.55, 0.75, 0.92) : (0.45, 0.68, 0.86)
        let deep = scheme == .dark ? (0.35, 0.62, 0.98) : (0.10, 0.36, 0.68)
        return Color(
            red: pale.0 + (deep.0 - pale.0) * t,
            green: pale.1 + (deep.1 - pale.1) * t,
            blue: pale.2 + (deep.2 - pale.2) * t
        )
    }
}

enum UVInk {
    static func color(_ index: Double?) -> Color? {
        guard let index, index.isFinite else { return nil }
        switch index {
        case ..<3: return Color(red: 0.20, green: 0.55, blue: 0.28)
        case ..<6: return Color(red: 0.78, green: 0.64, blue: 0.12)
        case ..<8: return Color(red: 0.86, green: 0.48, blue: 0.14)
        case ..<11: return Color(red: 0.75, green: 0.22, blue: 0.20)
        default: return Color(red: 0.48, green: 0.24, blue: 0.58)
        }
    }
}

enum AirInk {
    static func us(_ value: Double?) -> Color? {
        guard let value, value.isFinite else { return nil }
        switch value {
        case ..<51: return Color(red: 0.20, green: 0.55, blue: 0.28)
        case ..<101: return Color(red: 0.78, green: 0.64, blue: 0.12)
        case ..<151: return Color(red: 0.86, green: 0.48, blue: 0.14)
        case ..<201: return Color(red: 0.75, green: 0.22, blue: 0.20)
        case ..<301: return Color(red: 0.48, green: 0.24, blue: 0.58)
        default: return Color(red: 0.50, green: 0.12, blue: 0.18)
        }
    }
}

struct WeatherMedallion: View {
    var code: Int?
    var isDay: Bool?
    var diameter: CGFloat = 88
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tint = ConditionInk.color(code: code, scheme: scheme)
        ZStack {
            Circle().fill(tint.opacity(scheme == .dark ? 0.28 : 0.18))
            Image(systemName: WeatherCode.symbol(code: code, isDay: isDay))
                .font(.system(size: diameter * 0.42, weight: .medium))
                .foregroundStyle(tint)
                .symbolRenderingMode(.hierarchical)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

struct RainRibbon: View {
    var hours: [HourPoint]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let upcoming = Array(hours.prefix(24))
        let weights = upcoming.map { RainSignal.weight(probability: $0.precipitationProbability, amount: $0.precipitation) }
        if weights.contains(where: { ($0 ?? 0) > 0 }) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(upcoming) { hour in
                    let weight = RainSignal.weight(probability: hour.precipitationProbability, amount: hour.precipitation) ?? 0
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(weight == 0
                              ? RainInk.color(probability: 8, scheme: scheme).opacity(0.28)
                              : RainInk.color(probability: weight * 100, scheme: scheme))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(4, 26 * weight))
                }
            }
            .frame(height: 28, alignment: .bottom)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "これからの雨の強さ"))
        }
    }
}

struct RainStem: View {
    var probability: Double?
    var maxHeight: CGFloat = 32
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let probability, probability.isFinite {
                let fraction = min(max(probability / 100, 0), 1)
                let tint = RainInk.color(probability: probability, scheme: scheme)
                ZStack(alignment: .bottom) {
                    Capsule().stroke(tint.opacity(0.55), lineWidth: 1)
                    if fraction > 0 {
                        Capsule()
                            .fill(tint)
                            .frame(height: max(4, (maxHeight - 3) * fraction))
                            .padding(1.5)
                    }
                }
                .frame(width: 8, height: maxHeight)
            } else {
                Color.clear.frame(width: 8, height: maxHeight)
            }
        }
        .accessibilityHidden(true)
    }
}

struct TemperatureScale: View {
    var low: Double?
    var high: Double?
    var marker: Double?
    var domain: ClosedRange<Double>?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.secondary.opacity(scheme == .dark ? 0.28 : 0.16))
                if let low, let high, low.isFinite, high.isFinite {
                    let start = unit(min(low, high))
                    let end = unit(max(low, high))
                    let barWidth = max(8, (end - start) * width)
                    let origin = min(start * width, max(0, width - barWidth))
                    Capsule()
                        .fill(LinearGradient(
                            colors: [
                                TemperatureInk.color(min(low, high), scheme: scheme),
                                TemperatureInk.color(max(low, high), scheme: scheme)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                        .frame(width: barWidth)
                        .offset(x: origin)
                }
                if let marker, marker.isFinite {
                    let knob: CGFloat = 14
                    Circle()
                        .fill(TemperatureInk.color(marker, scheme: scheme))
                        .overlay(Circle().stroke(scheme == .dark ? Color.black.opacity(0.35) : Color.white, lineWidth: 2))
                        .frame(width: knob, height: knob)
                        .offset(x: unit(marker) * max(0, width - knob))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func unit(_ value: Double) -> CGFloat {
        let bounds = resolvedDomain
        let span = max(bounds.upperBound - bounds.lowerBound, 0.8)
        return CGFloat(min(max((value - bounds.lowerBound) / span, 0), 1))
    }

    private var resolvedDomain: ClosedRange<Double> {
        if let domain { return domain }
        let values = [low, high, marker].compactMap { $0 }.filter(\.isFinite)
        let lo = (values.min() ?? 0) - 0.4
        let hi = (values.max() ?? 1) + 0.4
        return lo...max(hi, lo + 0.8)
    }
}
