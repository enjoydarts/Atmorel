import SwiftUI

/// How the window should be arranged. iPhone Duo reports a hinge; other phones do not.
enum HingeReading: Equatable {
    case none
    case closed
    case partial
    case open
}

enum ScreenPosture: Equatable {
    /// One column and a tab bar. Cover screen and ordinary iPhones.
    case tabs
    /// Sidebar plus one screen. iPad, and a wide window with no open hinge.
    case sidebar
    /// Weather beside the specialist screen, across a fully open hinge.
    case book
    /// System arrangement while the hinge is only partly open.
    case tent

    /// Wide enough for two columns. The Duo inner display is 669×951 pt; the cover is 466×678 pt.
    static let twoColumnWidth: CGFloat = 600

    static func choose(width: CGFloat, regular: Bool, hinge: HingeReading) -> ScreenPosture {
        if width >= twoColumnWidth {
            switch hinge {
            case .open: return .book
            case .partial: return .tent
            case .none, .closed: return regular ? .sidebar : .tabs
            }
        }
        return regular ? .sidebar : .tabs
    }
}

struct HingeReader: ViewModifier {
    @Binding var hinge: HingeReading

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, context in
                hinge = HingeReading(status: context.hinge?.status)
            }
        } else {
            content
        }
    }
}

@available(iOS 27.1, *)
extension HingeReading {
    init(status: DeviceHinge.Status?) {
        switch status {
        case .closed?: self = .closed
        case .partiallyOpen?: self = .partial
        case .fullyOpen?: self = .open
        default: self = .none
        }
    }
}
