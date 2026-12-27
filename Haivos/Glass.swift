import SwiftUI

extension Color {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(
            uiColor: UIColor { traits in
                let code = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(
                    red: CGFloat((code >> 16) & 255) / 255, green: CGFloat((code >> 8) & 255) / 255,
                    blue: CGFloat(code & 255) / 255, alpha: 1)
            })
    }
    static let ink = adaptive(0x17191f, 0xf6f7fa)
    static let subtext = adaptive(0x555f70, 0xb9c2d0)
    static let quiet = adaptive(0x626c7d, 0xa6afbf)
    static let ocean = adaptive(0x2259bc, 0x96baff)
    static let positive = adaptive(0x107461, 0x70d6b7)
    static let caution = adaptive(0x995316, 0xffbb80)
    static let issue = adaptive(0xb63446, 0xff949f)
    static let paper = adaptive(0xffffff, 0x101114)
    static let panel = adaptive(0xf5f6f9, 0x1e2026)
    static let mist = adaptive(0xf1f4f8, 0x21232a)
    static let inset = adaptive(0xebf1fb, 0x242e3f)
    static let line = adaptive(0xdfe4ec, 0x353943)
    static let canvas = adaptive(0xf2f4f8, 0x101114)
    static let sheetSurface = adaptive(0xffffff, 0x1b1d22)
    static let sky = adaptive(0xdbeafe, 0x18253b)
    static let apricot = adaptive(0xb74917, 0xffa073)
}

// Keep the system's material and interaction on iOS 26. Older devices get
// a translucent surface with the same geometry and a spring on release.
private struct GlassPanel: ViewModifier {
    var radius: CGFloat
    var interactive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if solid {
            content.background(Color.panel, in: shape)
                .overlay(shape.strokeBorder(Color.ink.opacity(0.13), lineWidth: 0.8).allowsHitTesting(false))
        } else if #available(iOS 26.0, *) {
            if interactive && !reduced {
                content.glassEffect(.regular.interactive(), in: shape)
            } else {
                content.glassEffect(.regular, in: shape)
            }
        } else {
            content.background(.regularMaterial, in: shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.63), Color.ink.opacity(0.08)], startPoint: .topLeading,
                            endPoint: .bottomTrailing), lineWidth: 0.8
                    ).allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(0.065), radius: 8, y: 3)
        }
    }
}

extension View {
    func glassPanel(_ radius: CGFloat = 22, interactive: Bool = false) -> some View {
        modifier(GlassPanel(radius: radius, interactive: interactive))
    }

    @ViewBuilder func glassButton(primary: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if primary { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if primary {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(GlassTile(radius: 100, padded: true))
            }
        }
    }
}

// Rows and small controls stay visually quiet at rest. The pressed surface
// follows the label bounds, without changing the row's layout or hit testing.
struct GlassPress: ButtonStyle {
    var radius: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && enabled
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? Color.issue : Color.ink)
            .contentShape(Rectangle())
            .background {
                if pressed {
                    Color.clear.glassPanel(radius, interactive: true)
                        .padding(.horizontal, -5).padding(.vertical, -4)
                        .allowsHitTesting(false).transition(.opacity)
                }
            }
            .opacity(enabled ? 1 : 0.44)
            .scaleEffect(reduced || !pressed ? 1 : 0.968)
            .animation(reduced ? nil : .snappy(duration: pressed ? 0.1 : 0.28, extraBounce: 0.12), value: pressed)
    }
}

struct GlassTile: ButtonStyle {
    var radius: CGFloat = 20
    var padded = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? Color.issue : Color.ink)
            .padding(.horizontal, padded ? 13 : 0)
            .padding(.vertical, padded ? 8 : 0)
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .glassPanel(radius, interactive: enabled)
            .opacity(enabled ? 1 : 0.48)
            .scaleEffect(reduced || !configuration.isPressed ? 1 : 0.975)
            .animation(reduced ? nil : .snappy(duration: 0.23), value: configuration.isPressed)
    }
}

struct GlassSend: View {
    let enabled: Bool
    let send: () -> Void
    @AppStorage("accent") private var accent = "默认"
    var body: some View {
        Button(action: send) {
            Image(systemName: "arrow.up").font(.headline.bold()).frame(width: 24, height: 28)
        }.glassButton(primary: enabled)
            .buttonBorderShape(.circle).tint(Palette.color(accent))
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel("发送").disabled(!enabled)
            .keyboardShortcut(.return, modifiers: .command)
    }
}
