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
    // Keep surfaces neutral so the backdrop and semantic icons supply the color.
    static let ink = adaptive(0x121212, 0xf3f3f3)
    static let subtext = adaptive(0x525252, 0xbdbdbd)
    static let quiet = adaptive(0x666666, 0xa3a3a3)
    static let graphite = adaptive(0x212121, 0xededed)
    static let slate = adaptive(0x585858, 0xb8b8b8)
    static let positive = adaptive(0x206853, 0x91d7bb)
    static let caution = adaptive(0x864c1b, 0xeec294)
    static let issue = adaptive(0xad3046, 0xffa2af)
    static let paper = adaptive(0xffffff, 0x0a0a0a)
    static let panel = adaptive(0xf7f7f7, 0x212121)
    static let mist = adaptive(0xf1f1f1, 0x262626)
    static let inset = adaptive(0xebebeb, 0x303030)
    static let line = adaptive(0xe0e0e0, 0x424242)
    static let canvas = adaptive(0xffffff, 0x101010)
    static let sheetSurface = adaptive(0xffffff, 0x202020)
}

struct GlassCanvas: View {
    enum Context { case workspace, welcome, reading, havi }
    var context: Context = .workspace
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            if context == .welcome && !solid && contrast != .increased {
                Color.canvas
                Image("LaunchBackdrop").resizable().opacity(0.54)
            } else if context == .havi && !solid && contrast != .increased {
                EllipticalGradient(colors: [Color.adaptive(0xe6efff, 0x192234), Color.canvas],
                                   center: UnitPoint(x: 0.5, y: 0.24), endRadiusFraction: 0.48)
            } else if context == .workspace || context == .havi {
                Color.canvas
            } else {
                Color.paper
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            .preference(key: ReadingPage.self, value: context == .reading)
    }
}

// Edge lighting only. Never add another blur or hit target over native glass.
private struct LensRim<Contour: InsettableShape>: View {
    let shape: Contour
    var focused = false
    var pressed = false
    var subtle = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.displayScale) private var scale

    var body: some View {
        let dark = scheme == .dark
        let width = max(1 / scale, focused ? 0.9 : 0.67)
        let edge = dark ? Color.white : Color.black
        let hot = pressed || focused
        let glint = Color.white.opacity(dark ? (hot ? 0.68 : 0.45) : 0.95)
        let border = LinearGradient(
            colors: [edge.opacity(dark ? 0.32 : 0.21), edge.opacity(dark ? 0.11 : 0.07),
                     edge.opacity(dark ? 0.25 : 0.19)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        let light = LinearGradient(
            colors: [glint, .clear, glint.opacity(0.72)],
            startPoint: hot && !reduced ? .topTrailing : .topLeading,
            endPoint: hot && !reduced ? .bottomLeading : .bottomTrailing)
        shape.strokeBorder(border, lineWidth: width)
            .overlay { shape.inset(by: width).strokeBorder(light, lineWidth: width) }
            .opacity(subtle ? 0.68 : 1)
            .animation(reduced ? nil : .easeInOut(duration: 0.18), value: hot)
            .allowsHitTesting(false).accessibilityHidden(true)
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
    let dye: Color?
    let capsule: Bool
    let inset: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: capsule ? .circular : .continuous)
        let opaque = solid || contrast == .increased
        return
            content
            .background {
                if opaque {
                    shape.fill(dye ?? Color.sheetSurface)
                        .overlay { shape.strokeBorder(Color.ink.opacity(0.38), lineWidth: 1) }
                        .padding(.vertical, inset)
                } else {
                    // Bound the system shadow to the lens. Nearby tiles in horizontal
                    // scroll views otherwise form a rectangular band around the row.
                    material(shape)
                        .overlay {
                            shape.fill(reflection)
                                .animation(reduced ? nil : .easeInOut(duration: 0.24), value: focused)
                            shape.fill(glaze)
                            LensRim(shape: shape, focused: focused, pressed: pressed, subtle: clear || dye != nil)
                        }
                        .clipShape(shape)
                        .shadow(
                            color: Color.black.opacity(
                                scheme == .dark ? 0.22 : focused ? 0.095 : 0.06),
                            radius: pressed ? 2 : focused ? 8 : 5, y: pressed ? 1 : 2)
                        .padding(.vertical, inset)
                }
            }
    }

    private var reflection: LinearGradient {
        let shift: CGFloat = reduced ? 0 : pressed ? 0.16 : focused ? 0.08 : 0
        return LinearGradient(
            colors: [.white.opacity(dye != nil ? 0.09 : scheme == .dark ? 0.065 : 0.18), .clear, .black.opacity(0.014)],
            startPoint: UnitPoint(x: shift, y: 0), endPoint: UnitPoint(x: 1 + shift, y: 1))
    }

    private var glaze: LinearGradient {
        // Native glass already provides an edge. Keep extra light off the lower lip.
        let shine = dye != nil ? 0.10 : scheme == .dark ? 0.06 : 0.14
        return LinearGradient(
            stops: [
                .init(color: .white.opacity(pressed ? (scheme == .dark ? 0.16 : 0.35) : shine), location: 0),
                .init(color: tint, location: 0.38),
                .init(color: .clear, location: 0.75),
            ],
            startPoint: pressed && !reduced ? .topTrailing : .topLeading,
            endPoint: pressed && !reduced ? .bottomLeading : .bottomTrailing)
    }

    @ViewBuilder private func material(_ shape: RoundedRectangle) -> some View {
        if #available(iOS 26.0, *) {
            // Use clear glass only over our own background. Floating text controls
            // above scrolling content need the system's adaptive regular material.
            if let dye {
                shape.fill(dye.opacity(0.63))
                    .glassEffect(.regular.tint(dye).interactive(interactive && !reduced), in: shape)
            } else if clear {
                let veil = Color.sheetSurface.opacity(scheme == .dark ? 0.24 : 0.055)
                shape.fill(veil).glassEffect(.clear.interactive(interactive && !reduced), in: shape)
            } else {
                Color.clear.glassEffect(.regular.interactive(interactive && !reduced), in: shape)
            }
        } else {
            if let dye {
                shape.fill(.thinMaterial).overlay { shape.fill(dye.opacity(0.90)) }
            } else if clear && scheme == .light {
                shape.fill(.ultraThinMaterial)
            } else {
                shape.fill(.thinMaterial)
            }
        }
    }
}

// Standalone fields only. Search, sign-in and the composer each share one
// surface with their inline controls. System alerts keep their native styling.
private struct GlassInput: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content.focused($focused).glassInput(focused: focused)
    }
}

// The TabView clips just above the tab strip. Limit the system shadow to
// the lens and cast a short shadow that fits inside the dock's clearance.
struct ComposerGlass: ViewModifier {
    let compact: Bool
    let focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 24 : 26, style: compact ? .circular : .continuous)
        let dark = scheme == .dark
        return content.background {
            if solid || contrast == .increased {
                shape.fill(Color.sheetSurface)
                    .overlay { shape.strokeBorder(Color.ink.opacity(0.4), lineWidth: 1) }
            } else {
                ZStack {
                    if #available(iOS 26.0, *) {
                        Color.clear.glassEffect(.regular, in: shape)
                    } else {
                        shape.fill(.thinMaterial)
                    }
                    // A narrow neutral edge leaves actual content visible through the lens.
                    shape.fill(LinearGradient(
                        colors: [.white.opacity(dark ? 0.06 : 0.28), .clear, .white.opacity(dark ? 0.02 : 0.15)],
                        startPoint: .top, endPoint: .bottom))
                    shape.strokeBorder(LinearGradient(
                        colors: [.white.opacity(dark ? 0.40 : 0.88), Color.primary.opacity(dark ? 0.15 : 0.20),
                                 Color.primary.opacity(0.07), .white.opacity(dark ? 0.20 : 0.86)],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.65)
                }
                .shadow(color: Color.black.opacity(dark ? 0.25 : 0.075), radius: focused ? 10 : 7, y: 2)
                .animation(reduced ? nil : .easeInOut(duration: 0.22), value: focused)
            }
        }
    }
}

extension View {
    func glassInput() -> some View {
        modifier(GlassInput())
    }

    // Forms that move focus with Return own a single focus binding.
    func glassInput(focused: Bool) -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(minHeight: 44)
            .glassPanel(16, focused: focused)
    }

    func glassPanel(
        _ radius: CGFloat = 22, interactive: Bool = false, tint: Color = .clear, pressed: Bool = false,
        clear: Bool = false, focused: Bool = false, dye: Color? = nil, capsule: Bool = false, inset: CGFloat = 0
    )
        -> some View
    {
        modifier(
            GlassPanel(
                radius: radius, interactive: interactive, tint: tint, pressed: pressed,
                clear: clear, focused: focused, dye: dye, capsule: capsule, inset: inset))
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

/// Keep the hit target fixed and avoid stacking a second material on an icon.
struct IconPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let active = enabled && configuration.isPressed
        return configuration.label
            .scaleEffect(active && !reduced ? 0.94 : 1)
            .opacity(enabled ? (active ? 0.62 : 1) : 0.44)
            .animation(reduced ? nil : (active ? .easeOut(duration: 0.07) : .snappy(duration: 0.18)), value: active)
            .contentShape(Rectangle())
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
    var clear = true
    var tint: Color = .clear
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("accent") private var accent = "默认"

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && enabled
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let color = configuration.role == .destructive ? Color.issue : Color.ink
        return configuration.label
            .foregroundStyle(prominent ? Palette.foreground(accent) : color)
            .padding(.horizontal, padded ? 13 : 0)
            .padding(.vertical, padded ? 8 : 0)
            .frame(minHeight: padded ? 44 : nil)
            .contentShape(shape)
            .glassPanel(
                radius, interactive: enabled, tint: pressed ? Color.graphite.opacity(0.12) : tint,
                pressed: pressed, clear: clear && !prominent, dye: prominent ? Palette.fill(accent) : nil
            )
            .opacity(enabled ? 1 : 0.48)
            .scaleEffect(reduced || !pressed ? 1 : 0.966)
            .animation(reduced ? nil : (pressed ? .easeOut(duration: 0.075) : .bouncy(duration: 0.36)), value: pressed)
    }
}

// Apply one system surface directly to a floating title or menu.
private struct FloatingLens: ViewModifier {
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduced

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !solid, contrast != .increased {
            content.glassEffect(.regular.interactive(interactive && !reduced), in: Capsule())
                .overlay { LensRim(shape: Capsule(), subtle: true) }
        } else {
            content.glassPanel(100, interactive: interactive)
        }
    }
}

extension View {
    func floatingLens(interactive: Bool = true) -> some View {
        modifier(FloatingLens(interactive: interactive))
    }
}

// Floating controls sit over the scrolling list or the home canvas. Keep
// the native lens on the label, with no painted fill or clipped highlights.
struct FloatingGlass: ButtonStyle {
    var prominent = false
    @AppStorage("accent") private var accent = "默认"
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .foregroundStyle(prominent ? Palette.foreground(accent) : Color.ink)
            .contentShape(Capsule())
        if #available(iOS 26.0, *), !solid, contrast != .increased {
            if prominent {
                label.glassEffect(.regular.tint(Palette.fill(accent)).interactive(!reduced), in: Capsule())
                    .overlay { LensRim(shape: Capsule(), pressed: configuration.isPressed, subtle: true) }
            } else {
                label.glassEffect(.regular.interactive(!reduced), in: Capsule())
                    .overlay { LensRim(shape: Capsule(), pressed: configuration.isPressed, subtle: true) }
            }
        } else {
            label.glassPanel(100, pressed: configuration.isPressed, dye: prominent ? Palette.fill(accent) : nil)
                .opacity(configuration.isPressed ? 0.76 : 1)
        }
    }
}

// The composer owns the glass. A single flat disk keeps the trailing
// action legible without another refractive edge or shadow inside it.
private struct ComposerActionStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? 0.91 : 1)
            .opacity(configuration.isPressed ? 0.80 : 1)
            .animation(reduced ? nil : .snappy(duration: 0.18), value: configuration.isPressed)
            .frame(width: 44, height: 44).contentShape(Circle())
    }
}

// The buttons have separate actions and shortcuts. Only their symbols
// cross-fade, leaving a single continuous disk behind both states.
struct ComposerAction: View {
    enum Action {
        case send(() -> Void)
        case stop(ChatModel)
    }
    let action: Action
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("accent") private var accent = "默认"

    private var stopping: Bool {
        if case .stop = action { return true }
        return false
    }

    var body: some View {
        ZStack {
            Circle().fill(stopping || enabled ? Palette.fill(accent) : Color.primary.opacity(0.10))
                .frame(width: 32, height: 32).allowsHitTesting(false)
            switch action {
            case .stop(let model):
                Button { model.stop() } label: {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Palette.foreground(accent)).frame(width: 11, height: 11)
                }.accessibilityLabel("停止执行").disabled(model.sending || model.run.isEmpty)
                    .transition(reduced ? .identity : .opacity)
            case .send(let send):
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(enabled ? Palette.foreground(accent) : Color.quiet)
                }.accessibilityLabel("发送").keyboardShortcut(.return, modifiers: .command)
                    .transition(reduced ? .identity : .opacity)
            }
        }
        .buttonStyle(ComposerActionStyle())
        .frame(width: 44, height: 44)
        .animation(reduced ? nil : .easeInOut(duration: 0.15), value: stopping)
    }
}
