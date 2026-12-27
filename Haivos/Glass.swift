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
    static let apricot = adaptive(0xb74917, 0xffa073)
}

/// A fixed light source gives the controls something to refract as the content scrolls.
/// Text-heavy screens keep a neutral reading area between the top and bottom bars.
struct GlassCanvas: View {
    enum Context { case workspace, welcome, reading }
    var context: Context = .workspace
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            if context == .reading { Color.paper } else { Color.canvas }
            if !solid && contrast != .increased {
                GeometryReader { proxy in
                    let span = min(proxy.size.width, 720)
                    let top: CGFloat = context == .reading ? 0.18 : context == .welcome ? 0.65 : 0.45
                    let height = min(proxy.size.height * top, 620)
                    ZStack {
                        LinearGradient(
                            colors: [
                                .adaptive(0xbce8fe, 0x113648), .adaptive(0xc7dafe, 0x182e50),
                                .adaptive(0xddd6ff, 0x302650),
                            ],
                            startPoint: .topLeading, endPoint: .bottomTrailing)
                        RadialGradient(
                            stops: [
                                .init(color: Color.paper.opacity(0.08), location: 0.4),
                                .init(color: Color.paper.opacity(0.34), location: 0.82),
                                .init(color: Color.paper.opacity(0.04), location: 0.86),
                                .init(color: Color.paper.opacity(0.25), location: 1),
                            ], center: UnitPoint(x: 0.94, y: -0.2), startRadius: 0, endRadius: span * 1.08)
                    }
                    .frame(height: height)
                    .mask(
                        LinearGradient(
                            colors: [.black, .black.opacity(0.77), .clear], startPoint: .top, endPoint: .bottom)
                    )
                    .opacity(context == .welcome ? 1 : context == .reading ? 0.45 : 0.78)

                    LinearGradient(
                        colors: [
                            .adaptive(0xc8dcff, 0x132843), .adaptive(0xd1f0fc, 0x143443), .adaptive(0xe3dfff, 0x252341),
                        ],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(height: min(350, proxy.size.height * 0.35))
                    .mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
                    .opacity(context == .reading ? 0.62 : 0.87)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

// Keep a constant hit area. Only the optical surface follows the press.
private struct GlassPanel: ViewModifier {
    let radius: CGFloat
    let interactive: Bool
    let tint: Color
    let pressed: Bool
    let clear: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let opaque = solid || contrast == .increased
        return
            content
            .background {
                if opaque {
                    shape.fill(Color.sheetSurface)
                } else {
                    // Bound the system shadow to the lens. Nearby tiles in horizontal
                    // scroll views otherwise form a rectangular band around the row.
                    material(shape)
                        .overlay { shape.fill(glaze) }
                        .clipShape(shape)
                        .shadow(
                            color: Color.adaptive(0x193764, 0x000000).opacity(scheme == .dark ? 0.2 : 0.085),
                            radius: pressed ? 1 : 4, y: pressed ? 1 : 2)
                }
            }
            .overlay {
                if opaque {
                    shape.strokeBorder(Color.ink.opacity(0.38), lineWidth: 1).allowsHitTesting(false)
                } else {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white, .white.opacity(0.52), Color.ink.opacity(0.085), .white.opacity(0.78)],
                            startPoint: pressed ? .topTrailing : .topLeading,
                            endPoint: pressed ? .bottomLeading : .bottomTrailing
                        ), lineWidth: pressed ? 1.65 : 1
                    ).opacity(scheme == .dark && !pressed ? 0.46 : 0.94).allowsHitTesting(false)
                }
            }
    }

    private var glaze: LinearGradient {
        let shine = scheme == .dark ? 0.095 : 0.56
        return LinearGradient(
            stops: [
                .init(color: .white.opacity(pressed ? 0.35 : shine), location: 0),
                .init(color: tint, location: 0.38),
                .init(color: .clear, location: 0.75),
                .init(color: Color.white.opacity(shine * 0.55), location: 1),
            ],
            startPoint: pressed ? .topTrailing : .topLeading,
            endPoint: pressed ? .bottomLeading : .bottomTrailing)
    }

    @ViewBuilder private func material(_ shape: RoundedRectangle) -> some View {
        if #available(iOS 26.0, *) {
            // Use clear glass only over our own background. Floating text controls
            // above scrolling content need the system's adaptive regular material.
            if clear {
                let veil = Color.sheetSurface.opacity(scheme == .dark ? 0.38 : 0.44)
                shape.fill(veil).glassEffect(.clear.interactive(interactive && !reduced), in: shape)
            } else {
                Color.clear.glassEffect(.regular.interactive(interactive && !reduced), in: shape)
            }
        } else {
            shape.fill(.thinMaterial)
        }
    }
}

extension View {
    func glassPanel(
        _ radius: CGFloat = 22, interactive: Bool = false, tint: Color = .clear, pressed: Bool = false,
        clear: Bool = false
    )
        -> some View
    {
        modifier(GlassPanel(radius: radius, interactive: interactive, tint: tint, pressed: pressed, clear: clear))
    }

    @ViewBuilder func glassButton(primary: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if primary { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            self.buttonStyle(GlassTile(radius: 100, padded: true, prominent: primary))
        }
    }
}

/// Row buttons share a transient lens, so a long list has no per-row backdrop filters at rest.
struct GlassPress: ButtonStyle {
    var radius: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && enabled
        let color = configuration.role == .destructive ? Color.issue : Color.ocean
        return configuration.label
            .foregroundStyle(configuration.role == .destructive ? Color.issue : Color.ink)
            .contentShape(Rectangle())
            .background {
                if pressed {
                    Color.clear.glassPanel(radius, interactive: true, tint: color.opacity(0.16), pressed: true)
                        .padding(.horizontal, -5).padding(.vertical, -4)
                        .allowsHitTesting(false).transition(.opacity)
                }
            }
            .opacity(enabled ? 1 : 0.44)
            .scaleEffect(reduced || !pressed ? 1 : 0.964)
            .animation(reduced ? nil : (pressed ? .easeOut(duration: 0.06) : .bouncy(duration: 0.34)), value: pressed)
    }
}

/// Persistent controls. The colored lens uses the same material and a high-contrast foreground.
struct GlassTile: ButtonStyle {
    var radius: CGFloat = 20
    var padded = false
    var prominent = false
    var tint: Color = .clear
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("accent") private var accent = "默认"

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && enabled
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let color = configuration.role == .destructive ? Color.issue : Color.ink
        return configuration.label
            .foregroundStyle(prominent ? Color.white : color)
            .padding(.horizontal, padded ? 13 : 0)
            .padding(.vertical, padded ? 8 : 0)
            .contentShape(shape)
            .background {
                if prominent {
                    let dye = Palette.fill(accent)
                    if solid || contrast == .increased {
                        shape.fill(Color(red: 0.09, green: 0.24, blue: 0.53))
                    } else {
                        shape.fill(
                            LinearGradient(
                                colors: [dye.opacity(0.78), dye, dye.opacity(0.87)],
                                startPoint: .topLeading, endPoint: .bottomTrailing))
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    .white.opacity(pressed ? 0.3 : 0.14), .black.opacity(0.08), .black.opacity(0.13),
                                    .white.opacity(0.08),
                                ],
                                startPoint: .top, endPoint: .bottom))
                    }
                }
            }
            .glassPanel(
                radius, interactive: enabled, tint: pressed ? Color.ocean.opacity(0.20) : tint, pressed: pressed,
                clear: true
            )
            .opacity(enabled ? 1 : 0.48)
            .scaleEffect(reduced || !pressed ? 1 : 0.966)
            .animation(reduced ? nil : (pressed ? .easeOut(duration: 0.075) : .bouncy(duration: 0.36)), value: pressed)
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
