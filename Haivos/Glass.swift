import SwiftUI

extension Color {
    static func adaptive(_ light: UInt32, _ dark: UInt32, increased: (UInt32, UInt32)? = nil) -> Color {
        Color(
            uiColor: UIColor { traits in
                let pair = traits.accessibilityContrast == .high ? (increased ?? (light, dark)) : (light, dark)
                let code = traits.userInterfaceStyle == .dark ? pair.1 : pair.0
                return UIColor(
                    red: CGFloat((code >> 16) & 255) / 255, green: CGFloat((code >> 8) & 255) / 255,
                    blue: CGFloat(code & 255) / 255, alpha: 1)
            })
    }
    static func adaptive(_ pair: Palette.Pair, increased: (UInt32, UInt32)? = nil) -> Color {
        adaptive(pair.light, pair.dark, increased: increased)
    }

    // Shared by SwiftUI controls, attributed replies and UIKit bridges.
    static let ink = adaptive(Palette.ink, increased: (0x090a0d, 0xffffff))
    static let subtext = adaptive(Palette.subtext, increased: (0x272934, 0xe8e9f1))
    static let quiet = adaptive(0x6a6e7c, 0x9da1b0, increased: (0x373b48, 0xd9dbe8))
    static let graphite = adaptive(Palette.graphite)
    static let slate = subtext
    static let positive = adaptive(0x27765d, 0x95d7b9)
    static let caution = adaptive(0xa8561f, 0xf4bc88)
    static let issue = adaptive(0xb4364d, 0xffa1ae)
    static let referenceLink = adaptive(Palette.link, increased: (0x173969, 0xe1efff))
    static let paper = adaptive(Palette.paper, increased: (0xffffff, 0x000000))
    static let panel = adaptive(Palette.panel)
    static let mist = adaptive(0xe2e5f2, 0x282b36)
    static let inset = adaptive(0xe6e9f2, 0x333642)
    static let line = adaptive(Palette.line, increased: (0x999ca9, 0x858997))
    static let canvas = paper
    static let groupedCanvas = adaptive(0xedf0f7, 0x15161c)
    static let sheetSurface = adaptive(0xffffff, 0x1b1d23)
    static let glassTint = adaptive(0xe4ebfc, 0x32374a)
    static let silverEdge = adaptive(0x707eaa, 0xb8c5ed)
    static let cardShade = adaptive(0x46527d, 0x000000)
    static let statusSurface = adaptive(0x171921, 0x0b0e14)
}

struct GlassCanvas: View {
    enum Context {
        case workspace, home, reading, welcome, welcomeCompact, grouped, havi

        var asset: String {
            switch self {
            case .workspace, .reading: "ReadingCanvas"
            case .home: "HomeCanvas"
            case .welcome: "WelcomeBackdrop"
            case .welcomeCompact: "WelcomeCompact"
            case .grouped: "GroupCanvas"
            case .havi: "HaviCanvas"
            }
        }
    }
    var context: Context = .workspace
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            if solid || contrast == .increased {
                context == .grouped ? Color.groupedCanvas : Color.paper
            } else {
                // Only the static lighting is baked. Glass and all controls remain live.
                Image(context.asset)
                    .renderingMode(.original).resizable()
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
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
        let edge = Color.silverEdge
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
                } else if #available(iOS 26.0, *) {
                    material(shape).padding(.vertical, inset)
                } else {
                    // Bound the fallback shadow to the lens. Nearby tiles in horizontal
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
                shape.fill(LinearGradient(colors: [.white.opacity(0.12), .clear, .black.opacity(0.035)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .glassEffect(.regular.tint(dye).interactive(interactive && !reduced), in: shape)
            } else if clear {
                shape.fill(tint).glassEffect(.clear.interactive(interactive && !reduced), in: shape)
            } else {
                shape.fill(tint).glassEffect(.regular.tint(Color.glassTint.opacity(0.10)).interactive(interactive && !reduced), in: shape)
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

// Put the native lens on the complete field so buttons share its optical
// boundary. The pre-iOS 26 material and accessibility fallback stay separate.
struct ComposerGlass: ViewModifier {
    let compact: Bool
    let focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 24 : 26, style: compact ? .circular : .continuous)
        if solid || contrast == .increased {
            content.background {
                shape.fill(Color.sheetSurface)
                    .overlay { shape.strokeBorder(Color.ink.opacity(0.4), lineWidth: 1) }
            }
        } else if #available(iOS 26.0, *) {
            // Light the top of the same lens. The system draws its own rim in
            // dark mode, where a second stroke reads as a bright grey outline.
            let dark = scheme == .dark
            let sheen = LinearGradient(
                colors: [.white.opacity(dark ? 0.09 : 0.52), .white.opacity(dark ? 0.012 : 0.12),
                         Color.glassTint.opacity(dark ? 0.15 : 0.07)],
                startPoint: .topLeading, endPoint: UnitPoint(x: 0.28, y: 1))
            content.background { shape.fill(sheen).allowsHitTesting(false) }
                .glassEffect(.regular.tint(Color.glassTint.opacity(focused ? 0.18 : 0.10)).interactive(!reduced), in: shape)
                .overlay {
                    if !dark || focused { LensRim(shape: shape, focused: focused, subtle: !focused) }
                }
        } else {
            content.background {
                shape.fill(.thinMaterial)
                    .overlay { LensRim(shape: shape, focused: focused) }
                    .shadow(color: Color.black.opacity(0.08), radius: focused ? 8 : 5, y: 2)
                    .allowsHitTesting(false)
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
        textFieldStyle(.plain).interfaceText(.input)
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

    func glassButton(primary: Bool = false) -> some View {
        // Primary and secondary actions in a row share one silhouette and
        // minimum target. GlassTile applies the native material once.
        buttonStyle(GlassTile(radius: 19, padded: true, prominent: primary, clear: false))
    }
}

// Use a light highlight on a list row. Creating a blur view after the
// finger is already down is expensive and can obscure the row's text.
struct GlassPress: ButtonStyle {
    var radius: CGFloat = 16
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && enabled
        let color = configuration.role == .destructive ? Color.issue : Color.ink
        return configuration.label
            .foregroundStyle(color)
            .contentShape(Rectangle())
            .background {
                if pressed {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(color.opacity(0.08)).allowsHitTesting(false)
                        .transition(reduced ? .identity : .opacity)
                }
            }
            .modifier(PressFeedback(surface: .row, pressed: pressed))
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
    @AppStorage("accent") private var accent = "默认"

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && enabled
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let color = configuration.role == .destructive ? Color.issue : Color.ink
        return configuration.label
            .foregroundStyle(prominent ? Palette.foreground(accent) : color)
            .font(padded ? .subheadline.weight(.medium) : nil)
            .padding(.horizontal, padded ? 12 : 0)
            .padding(.vertical, padded ? 8 : 0)
            .frame(minWidth: padded ? ControlMetrics.hit : nil, minHeight: padded ? ControlMetrics.hit : nil)
            .contentShape(shape)
            .glassPanel(
                radius, interactive: enabled, tint: pressed ? Color.graphite.opacity(0.12) : tint,
                pressed: pressed, clear: clear && !prominent, dye: prominent ? Palette.fill(accent) : nil,
                inset: padded ? ControlMetrics.actionInset : 0
            )
            .modifier(PressFeedback(surface: .glass, pressed: pressed))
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
            content.glassEffect(.regular.tint(Color.glassTint.opacity(0.10)).interactive(interactive && !reduced), in: Capsule())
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
    @Environment(\.isEnabled) private var enabled
    @AppStorage("accent") private var accent = "默认"
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        let color = configuration.role == .destructive ? Color.issue : Color.ink
        let label = configuration.label
            .foregroundStyle(prominent ? Palette.foreground(accent) : color)
            .contentShape(Capsule())
        if #available(iOS 26.0, *), !solid, contrast != .increased {
            if prominent {
                label.glassEffect(.regular.tint(Palette.fill(accent)).interactive(enabled && !reduced), in: Capsule())
                    .modifier(PressFeedback(surface: .glass, pressed: configuration.isPressed))
            } else {
                label.glassEffect(.regular.tint(Color.glassTint.opacity(0.10)).interactive(enabled && !reduced), in: Capsule())
                    .modifier(PressFeedback(surface: .glass, pressed: configuration.isPressed))
            }
        } else {
            label.glassPanel(100, pressed: configuration.isPressed, dye: prominent ? Palette.fill(accent) : nil)
                .modifier(PressFeedback(surface: .glass, pressed: configuration.isPressed))
        }
    }
}

// The composer owns the glass. A single flat disk keeps the trailing
// action legible without another refractive edge or shadow inside it.
private struct ComposerActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(PressFeedback(surface: .icon, pressed: configuration.isPressed))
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
            Circle().fill(stopping || enabled ? Palette.fill(accent) : Color.ink.opacity(0.10))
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
                        .font(.system(size: 17, weight: .bold))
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

// The stack and the tools grid share the same small enamel symbols.
struct CardGlyph: View {
    enum Tone {
        case sky, amber, violet, indigo, mint, rose, slate
        var colors: (UInt32, UInt32) {
            switch self {
            case .sky: (0x75d8ff, 0x2287df)
            case .amber: (0xffda83, 0xe89b28)
            case .violet: (0xb899ff, 0x7452dc)
            case .indigo: (0x8eabff, 0x495ad8)
            case .mint: (0x76ebc7, 0x199d8a)
            case .rose: (0xff94bc, 0xcc457f)
            case .slate: (0x9097ab, 0x535865)
            }
        }
    }

    let symbol: String
    let tone: Tone
    var round = false
    var halo = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let (top, bottom) = tone.colors
        let base = Color.adaptive(bottom, bottom)
        let bright = Color.adaptive(top, top)
        let shape = RoundedRectangle(cornerRadius: round ? 14 : 9, style: .continuous)
        let high = contrast == .increased
        let fill = LinearGradient(colors: [high ? base : bright, base],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold)).symbolRenderingMode(.monochrome)
            .foregroundStyle(.white).frame(width: 27, height: 27)
            .background {
                shape.fill(fill)
                    .overlay { if high { shape.fill(.black.opacity(0.32)) } }
                    .overlay { shape.strokeBorder(.white.opacity(0.25), lineWidth: 0.6) }
                    .shadow(color: base.opacity(0.23), radius: 3, y: 2)
            }
            .frame(width: halo ? 42 : 27, height: halo ? 42 : 27)
            .background {
                if halo {
                    Circle().fill(LinearGradient(colors: [base.opacity(0.20), base.opacity(0.07)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .accessibilityHidden(true)
    }
}

// Static cards keep their shadow on the silhouette, without blurring every row
// during a stack drag. Interactive lenses still use the system glass material.
struct CardSurface: View {
    let radius: CGFloat
    var stacked = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        let opaque = solid || contrast == .increased
        let end = stacked ? Color.adaptive(0xf9faff, 0x24262f) : Color.adaptive(0xf3f6ff, 0x21232b)
        let surface = LinearGradient(
            colors: [Color.adaptive(0xffffff, 0x303440), Color.sheetSurface, end],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        shape.fill(opaque ? AnyShapeStyle(Color.sheetSurface) : AnyShapeStyle(surface))
            .overlay {
                if opaque {
                    shape.strokeBorder(Color.line, lineWidth: 1)
                } else {
                    LensRim(shape: shape, subtle: !stacked)
                }
            }
            .shadow(color: Color.cardShade.opacity(stacked ? (dark ? 0.16 : 0.065) : (dark ? 0.24 : 0.105)),
                    radius: stacked ? 6 : 8, y: stacked ? 2 : 5)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
