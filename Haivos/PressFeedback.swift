import SwiftUI

// Keep touch-down fast and release quiet. Native glass already deforms, so
// it receives only the opacity response. A row never scales its text or
// expands the label's hit area into empty space.
enum PressSurface {
    case icon, row, card, glass

    var compression: CGFloat {
        switch self {
        case .icon: 0.90
        case .card: 0.98
        case .row, .glass: 1
        }
    }

    var highlighted: Double {
        switch self {
        case .icon, .row: 0.72
        case .card, .glass: 0.9
        }
    }
}

struct PressFeedback: ViewModifier {
    let surface: PressSurface
    let pressed: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.conservePower) private var lowPower

    func body(content: Content) -> some View {
        let active = enabled && pressed
        let still = reduced || lowPower
        let dim = contrast == .increased ? 0.65 : 0.48
        let opacity = active ? (still ? 0.74 : surface.highlighted) : 1
        Group {
            switch surface {
            case .row, .glass: content
            case .icon, .card:
                content.scaleEffect(active && !still ? surface.compression : 1)
            }
        }
            .opacity(enabled ? opacity : dim)
            .animation(still || active ? nil : .snappy(duration: 0.21),
                       value: active)
    }
}

struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(PressFeedback(surface: .row, pressed: configuration.isPressed))
    }
}

struct IconPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(PressFeedback(surface: .icon, pressed: configuration.isPressed))
            .contentShape(Rectangle())
    }
}

struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(PressFeedback(surface: .card, pressed: configuration.isPressed))
    }
}

// Match the desktop action pitch while keeping the full vertical tap area.
// Show touch-down immediately, even if the finger lifts within one frame.
struct TranscriptActionStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed && enabled
        configuration.label
            .scaleEffect(down && !reduce ? 0.84 : 1)
            .background {
                Circle().fill(Color.primary.opacity(down ? (contrast == .increased ? 0.24 : 0.14) : 0))
                    .frame(width: 30, height: 30)
            }
            .opacity(enabled ? 1 : 0.44)
            .contentShape(Rectangle())
            .animation(down || reduce ? nil : .easeOut(duration: 0.2), value: down)
    }
}
