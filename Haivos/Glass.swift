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
    // E1: charcoal under a frosted silver pane. Keep chroma for meaning.
    static let ink = adaptive(0x1c1d23, 0xf4f4f7)
    static let subtext = adaptive(0x50525d, 0xc5c6cf)
    static let quiet = adaptive(0x5f606c, 0xb0b1bd)
    static let graphite = adaptive(0x30313c, 0xe5e6ef)
    static let slate = adaptive(0x54576c, 0xbfc2d8)
    static let positive = adaptive(0x206853, 0x91d7bb)
    static let caution = adaptive(0x864c1b, 0xeec294)
    static let issue = adaptive(0xad3046, 0xffa2af)
    static let paper = adaptive(0xfefefe, 0x131418)
    static let panel = adaptive(0xf6f6f8, 0x212228)
    static let mist = adaptive(0xf1f1f5, 0x24252b)
    static let inset = adaptive(0xececf2, 0x303139)
    static let line = adaptive(0xdedee5, 0x414249)
    static let canvas = adaptive(0xe5e7ef, 0x141519)
    static let sheetSurface = adaptive(0xffffff, 0x282930)
    static let silver = adaptive(0xaebad2, 0x414451)
    static let pearl = adaptive(0xf6e8eb, 0x302b34)
}

/// Light from the upper right picks up the two planes of the app icon.
/// The reading surface keeps both highlights outside the column of text.
struct GlassCanvas: View {
    enum Context { case workspace, welcome, reading }
    var context: Context = .workspace
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            if context == .reading { Color.paper } else { Color.canvas }
            if !solid && contrast != .increased {
                GeometryReader { proxy in
                    let span = min(max(proxy.size.width, 390), 860)
                    let reading = context == .reading
                    let welcome = context == .welcome
                    ZStack {
                        if welcome {
                            Image("LaunchBackdrop").resizable()
                        } else {
                            RadialGradient(
                                colors: [.silver, .silver.opacity(0)], center: UnitPoint(x: 0.92, y: -0.08),
                                startRadius: 0, endRadius: span * (reading ? 0.73 : 1.29))
                            RadialGradient(
                                colors: [.pearl, .pearl.opacity(0)], center: UnitPoint(x: -0.08, y: 0.19),
                                startRadius: 0, endRadius: span * 0.89)
                            RadialGradient(
                                colors: [.silver.opacity(0.84), .silver.opacity(0)],
                                center: UnitPoint(x: 0.14, y: 1.16),
                                startRadius: 0, endRadius: span * (reading ? 0.72 : 1.1))
                            if scheme == .light && !reading {
                                // A stationary reflection crosses the scrolling surfaces. The
                                // system lens refracts it independently at each card edge.
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.22),
                                        .init(color: Color.white.opacity(0.37), location: 0.39),
                                        .init(color: Color.silver.opacity(0.25), location: 0.54),
                                        .init(color: Color.silver.opacity(0.06), location: 0.67),
                                        .init(color: Color.pearl.opacity(0.65), location: 0.90),
                                    ], startPoint: .topLeading, endPoint: .bottomTrailing)
                                RadialGradient(
                                    colors: [Color.slate.opacity(0.21), .clear],
                                    center: UnitPoint(x: 1.12, y: 0.54), startRadius: 0, endRadius: span * 0.83)
                                RadialGradient(
                                    colors: [Color.white.opacity(0.62), .clear],
                                    center: UnitPoint(x: 0.03, y: 0.66), startRadius: 0, endRadius: span * 0.49)
                            }
                        }
                        if welcome || (scheme == .light && !reading) {
                            // A single broad reflection, clipped to the canvas even on an iPad.
                            RoundedRectangle(cornerRadius: span * 0.24, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [.white.opacity(scheme == .dark ? 0.13 : 0.32), .clear],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: span * 0.24, style: .continuous)
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: [.white.opacity(0.26), .clear, .clear],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                                }
                                .frame(width: span * 1.26, height: span * 1.26)
                                .rotationEffect(.degrees(-30))
                                .position(x: proxy.size.width * 0.8, y: proxy.size.height * (welcome ? 0.76 : 0.63))
                        }
                    }
                    .opacity(reading ? (scheme == .light ? 0.39 : 0.29) : (welcome || scheme == .light ? 1 : 0.74))
                }.clipped()
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

// The inner edge catches light on the opposite side to the outer rim.
// Drawing this separately leaves labels, icons and hit testing untouched.
struct LensRim: View {
    let radius: CGFloat
    var pressed = false
    var focused = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let start: UnitPoint = pressed ? .topTrailing : .topLeading
        let end: UnitPoint = pressed ? .bottomLeading : .bottomTrailing
        let light = scheme == .light
        let shade = Color.adaptive(0x586583, 0x030405)
        ZStack {
            shape.strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: .white, location: 0.02),
                        .init(color: .white.opacity(0.73), location: 0.27),
                        .init(color: shade.opacity(0.24), location: 0.52),
                        .init(color: .white.opacity(0.88), location: 0.75),
                        .init(color: .white.opacity(0.50), location: 1),
                    ], startPoint: start, endPoint: end), lineWidth: pressed || focused ? 1.6 : 1.1
            )
            .opacity(light ? 0.98 : focused || pressed ? 0.53 : 0.32)
            if light {
                shape.inset(by: 1).strokeBorder(
                    LinearGradient(
                        colors: [shade.opacity(0.07), .clear, .white.opacity(0.58), shade.opacity(0.16)],
                        startPoint: start, endPoint: end), lineWidth: 1.25)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

// Keep a constant hit area. Only the optical surface follows the press.
private struct GlassPanel: ViewModifier {
    let radius: CGFloat
    let interactive: Bool
    let tint: Color
    let pressed: Bool
    let clear: Bool
    let focused: Bool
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
                        .overlay {
                            if scheme == .light {
                                // Preserve a silver shoulder even over very bright system materials.
                                shape.fill(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .white.opacity(0.47), location: 0),
                                            .init(color: Color.silver.opacity(clear ? 0.17 : 0.09), location: 0.31),
                                            .init(color: Color.slate.opacity(clear ? 0.105 : 0.06), location: 0.62),
                                            .init(color: .white.opacity(0.34), location: 1),
                                        ], startPoint: .topLeading, endPoint: .bottomTrailing))
                            }
                            shape.fill(glaze)
                        }
                        .clipShape(shape)
                        .shadow(
                            color: Color.adaptive(0x343f60, 0x000000).opacity(
                                scheme == .dark ? 0.27 : focused ? 0.23 : 0.15),
                            radius: pressed ? 2 : focused ? 13 : 7, y: pressed ? 1 : 4)
                }
            }
            .overlay {
                if opaque {
                    shape.strokeBorder(Color.ink.opacity(0.38), lineWidth: 1).allowsHitTesting(false)
                } else {
                    LensRim(radius: radius, pressed: pressed, focused: focused)
                }
            }
    }

    private var glaze: LinearGradient {
        let shine = scheme == .dark ? 0.10 : 0.28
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
                let veil = Color.sheetSurface.opacity(scheme == .dark ? 0.62 : 0.15)
                shape.fill(veil).glassEffect(.clear.interactive(interactive && !reduced), in: shape)
            } else {
                Color.clear.glassEffect(.regular.interactive(interactive && !reduced), in: shape)
            }
        } else {
            if clear && scheme == .light {
                shape.fill(.ultraThinMaterial)
            } else {
                shape.fill(.thinMaterial)
            }
        }
    }
}

extension View {
    func glassPanel(
        _ radius: CGFloat = 22, interactive: Bool = false, tint: Color = .clear, pressed: Bool = false,
        clear: Bool = false, focused: Bool = false
    )
        -> some View
    {
        modifier(
            GlassPanel(
                radius: radius, interactive: interactive, tint: tint, pressed: pressed, clear: clear, focused: focused))
    }

    @ViewBuilder func glassButton(primary: Bool = false) -> some View {
        // System prominent glass can pick a white label on a pale dynamic tint.
        // Use the same explicit foreground and surface pair as sign-in and Havi.
        if primary {
            self.buttonStyle(GlassTile(radius: 23, padded: true, prominent: true))
        } else if #available(iOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(GlassTile(radius: 100, padded: true))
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
        let color = configuration.role == .destructive ? Color.issue : Color.graphite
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
            .foregroundStyle(prominent ? Palette.foreground(accent) : color)
            .padding(.horizontal, padded ? 13 : 0)
            .padding(.vertical, padded ? 8 : 0)
            .contentShape(shape)
            .background {
                if prominent {
                    let dye = Palette.fill(accent)
                    if solid || contrast == .increased {
                        shape.fill(dye)
                    } else {
                        shape.fill(
                            LinearGradient(
                                colors: [dye.opacity(0.94), dye, dye.opacity(0.97)],
                                startPoint: .topLeading, endPoint: .bottomTrailing))
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    .white.opacity(pressed ? 0.24 : 0.115), .black.opacity(0.08), .black.opacity(0.055),
                                    .white.opacity(0.08),
                                ],
                                startPoint: .top, endPoint: .bottom))
                    }
                }
            }
            .glassPanel(
                radius, interactive: enabled, tint: pressed ? Color.graphite.opacity(0.20) : tint, pressed: pressed,
                clear: true
            )
            .opacity(enabled ? 1 : 0.48)
            .scaleEffect(reduced || !pressed ? 1 : 0.966)
            .animation(reduced ? nil : (pressed ? .easeOut(duration: 0.075) : .bouncy(duration: 0.36)), value: pressed)
    }
}

struct StopButton: View {
    let model: ChatModel

    var body: some View {
        Button { model.stop() } label: {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color.paper).frame(width: 14, height: 14)
                .frame(width: 36, height: 36).background(Color.ink, in: Circle())
                .frame(width: 44, height: 44).contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel("停止执行")
            .disabled(model.sending || model.run.isEmpty)
    }
}

struct SendButton: View {
    @Environment(\.isEnabled) private var enabled
    let send: () -> Void
    @AppStorage("accent") private var accent = "默认"

    var body: some View {
        Button(action: send) {
            Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold))
                .foregroundStyle(enabled ? Color.white : Color.quiet)
                .frame(width: 36, height: 36)
                .background(enabled ? (accent == "默认" ? Color.blue : Palette.fill(accent)) : Color.ink.opacity(0.08), in: Circle())
                .frame(width: 44, height: 44).contentShape(Circle())
        }.buttonStyle(.plain)
            .accessibilityLabel("发送")
            .keyboardShortcut(.return, modifiers: .command)
    }
}
