import SwiftUI

// Only the overlay subscribes to the destination.
// MainTabs owns this reference, but never reads open while building the tab
// tree, the composer or the conversation list.
@Observable final class SidebarPresentation {
    @ObservationIgnored var prepared = false
    var open = false {
        didSet { if open { prepared = true } }
    }
}

private enum SidebarMotion {
    #if DEBUG
    static let scale = ProcessInfo.processInfo.environment["GALLERY"] == "sidebarMotionSlow" ? 5.0 : 1.0
    #else
    static let scale = 1.0
    #endif

    // The glass and the content settle together from the last drag sample.
    static let settle = Animation.spring(response: 0.265 * scale, dampingFraction: 1, blendDuration: 0)
}

// Keep the axis lock and raw samples out of the SwiftUI dependency graph.
// The only state the drawing code needs is the clamped absolute position.
@Observable private final class SidebarTracking {
    @ObservationIgnored var swipe = SidebarDrag()
    private(set) var position: CGFloat?

    var preparing = false

    func set(_ progress: CGFloat?) {
        guard position != progress else { return }
        position = progress
    }
}

// Interpolate one scalar rather than asking SwiftUI to animate offset and
// opacity independently (the layout transform can otherwise snap on release).
private struct SidebarTransition: ViewModifier, Animatable {
    var animatableData: CGFloat
    let layer: Layer
    let preparing: Bool

    enum Layer {
        case glass
        case panel(direction: CGFloat)
    }

    func body(content: Content) -> some View {
        let phase = SidebarPhases(progress: animatableData)
        switch layer {
        case .glass:
            content.opacity(alpha(phase.backdrop))
        case .panel(let direction):
            content.offset(x: direction * phase.leadingOffset).opacity(alpha(phase.content))
        }
    }

    private func alpha(_ value: Double) -> Double {
        // Give the glass one idle render below a single display code value.
        value == 0 && preparing ? 1.0 / 4096 : value
    }
}

// Limit observation to the two drawing layers. Keep idle preparation and
// direct manipulation unanimated, and settle from the last finger sample.
private struct SidebarDrawing: ViewModifier {
    let input: SidebarTracking
    let open: Bool
    let reduced: Bool
    let layer: SidebarTransition.Layer

    func body(content: Content) -> some View {
        let progress = input.position ?? (open ? 1 : 0)
        let immediate = reduced || input.position != nil || input.preparing
        content
            .animation(nil, value: progress)
            .modifier(SidebarTransition(animatableData: progress, layer: layer, preparing: input.preparing))
            .animation(immediate ? nil : SidebarMotion.settle, value: progress)
    }
}

// Move the title, history and footer as one layer, including on cancellation.
private struct SidebarContents: ViewModifier {
    let input: SidebarTracking
    let open: Bool
    let reduced: Bool

    @Environment(\.layoutDirection) private var direction
    @State private var fading = false

    func body(content: Content) -> some View {
        let active = open || input.position != nil || input.preparing
        let sign: CGFloat = reduced ? 0 : (direction == .leftToRight ? 1 : -1)
        content
            .environment(\.sidebarControlsVisible, active || fading)
            .modifier(SidebarDrawing(input: input, open: open, reduced: reduced, layer: .panel(direction: sign)))
            .task(id: active) {
                if active {
                    fading = true
                } else if fading {
                    if !reduced {
                        do { try await Task.sleep(for: .seconds(0.48 * SidebarMotion.scale)) }
                        catch { return }
                    }
                    fading = false
                }
            }
    }
}

private extension EnvironmentValues {
    @Entry var sidebarControlsVisible = false
}

// Reserve the exact intrinsic height before first open, including after a
// tab or Dynamic Type change. Retire only the button when the fade ends.
struct SidebarLinkControl: ViewModifier {
    @Environment(\.sidebarControlsVisible) private var visible
    let tab: WorkspaceTab
    let selected: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if visible {
            Button(action: action) { content }
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("sidebar-tab-\(tab.id)")
        } else {
            content.hidden()
        }
    }
}

private struct SidebarActions: ViewModifier {
    @Environment(\.sidebarControlsVisible) private var visible

    func body(content: Content) -> some View {
        if visible { content }
    }
}

// Only the middle of the screen can use the wider swipe area. At the
// toolbar and input the buttons start 16 pt from the leading edge.
private struct SidebarEdge: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(CGRect(x: rect.minX, y: rect.minY, width: 16, height: rect.height))
        if rect.height > 188 {
            path.addRect(CGRect(x: rect.minX + 16, y: rect.minY + 56,
                                width: rect.width - 16, height: rect.height - 188))
        }
        return path
    }
}

struct SidebarLayer<Panel: View, Actions: View>: View {
    let presentation: SidebarPresentation
    let reveal: (Bool) -> Void
    let sidebarPanel: Panel
    let actions: Actions
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var phase
    @Environment(\.conservePower) private var lowPower
    @GestureState private var tracking = false
    @State private var input = SidebarTracking()

    var body: some View {
        GeometryReader { geometry in
            #if DEBUG
            let _ = SidebarProbe.layer()
            #endif
            let width = max(1, min(560, geometry.size.width))
            let open = presentation.open
            let direction: CGFloat = layoutDirection == .leftToRight ? 1 : -1
            ZStack(alignment: .leading) {
                SidebarBackdrop()
                    .ignoresSafeArea(.container)
                    .modifier(SidebarDrawing(input: input, open: open, reduced: reduced, layer: .glass))
                    .contentShape(Rectangle()).onTapGesture { reveal(false) }
                    .accessibilityHidden(true).allowsHitTesting(open)
                ZStack(alignment: .bottom) {
                    sidebarPanel
                        .frame(width: width, height: geometry.size.height)
                    actions
                        .frame(width: width)
                        #if DEBUG
                        .onAppear {
                            if !open { SidebarProbe.shared.didPrepareControls() }
                        }
                        #endif
                        .modifier(SidebarActions())
                }
                    .contentShape(Rectangle())
                    // The backdrop intercepts touches everywhere outside the panel.
                    // Scope modal accessibility to this container instead of changing
                    // hit testing and accessibility on every mounted navigation stack.
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(open ? .isModal : [])
                    .accessibilityAction(.escape) { reveal(false) }
                    .simultaneousGesture(sidebarGesture(opening: false, width: width))
                    .modifier(SidebarContents(input: input, open: open, reduced: reduced))
                    .accessibilityHidden(!open)
                    .allowsHitTesting(open)
                Color.clear.frame(width: 28).contentShape(SidebarEdge())
                    .scaleEffect(x: direction, y: 1)
                    .gesture(sidebarGesture(opening: true, width: width))
                    .allowsHitTesting(!open).accessibilityHidden(true)
            }
            // A cold launch can mount the overlay while the scene is still
            // inactive. Start the idle pass when it actually becomes active.
            .task(id: phase, priority: .background) {
                #if DEBUG
                // The slow recording covers the first open without the idle pass.
                if ProcessInfo.processInfo.environment["GALLERY"] == "sidebarMotionSlow" { return }
                #endif
                guard phase == .active, !presentation.prepared, !lowPower, !reduced else { return }
                do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
                guard !Task.isCancelled, !presentation.prepared, !presentation.open,
                      !tracking, input.position == nil else { return }
                input.preparing = true
                defer { input.preparing = false }
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                presentation.prepared = true
            }
            .onChange(of: phase) { if phase != .active { reset() } }
            .onChange(of: open) { reset() }
            .onChange(of: tracking) {
                // iOS can cancel a drag without delivering onEnded.
                if !tracking { reset() }
            }
            #if DEBUG
            .task {
                let page = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
                if page == "sidebarProbe" {
                    try? await SidebarProbe.shared.run(reveal: reveal) { opening, fraction in
                        move(opening, horizontal: width * fraction, vertical: 0, width: width)
                    } release: { opening, fraction, projection in
                        finish(opening, horizontal: width * fraction, vertical: 0, projected: width * projection, width: width)
                    }
                } else if page.hasPrefix("sidebarMotion") {
                    await recordPreview(width: width)
                }
            }
            #endif
        }
    }

    private func sidebarGesture(opening: Bool, width: CGFloat) -> some Gesture {
        let sign: CGFloat = opening == (layoutDirection == .leftToRight) ? 1 : -1
        return DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($tracking) { _, active, _ in if !active { active = true } }
            .onChanged { value in
                move(opening, horizontal: value.translation.width * sign, vertical: value.translation.height, width: width)
            }.onEnded { value in
                finish(opening, horizontal: value.translation.width * sign, vertical: value.translation.height,
                       projected: value.predictedEndTranslation.width * sign, width: width)
            }
    }

    private func move(_ opening: Bool, horizontal: CGFloat, vertical: CGFloat, width: CGFloat) {
        input.swipe.update(horizontal: horizontal, vertical: vertical)
        guard let next = input.swipe.preview(opening: opening, width: width, reduced: reduced) else { return }
        guard input.position != next else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { input.set(next) }
    }

    private func finish(_ opening: Bool, horizontal: CGFloat, vertical: CGFloat, projected: CGFloat, width: CGFloat) {
        let commit = input.swipe.commits(horizontal: horizontal, vertical: vertical, projected: projected, width: width)
        reset(destination: commit ? opening : nil)
    }

    private func reset(destination: Bool? = nil) {
        input.swipe = SidebarDrag()
        guard input.position != nil || destination != nil else { return }
        // Change the destination and discard the absolute override atomically.
        // Subtracting the last drag from the new endpoint produces a one-frame jump.
        // Only the layer modifiers animate, never the workspace or keyboard.
        input.set(nil)
        if let destination { reveal(destination) }
    }

    #if DEBUG
    // Feed scripted translations through the production drag math and spring.
    // No recording or fixture code ships in the app.
    @MainActor private func recordPreview(width: CGFloat) async {
        let documents = URL.documentsDirectory
        do {
            while !FileManager.default.fileExists(atPath: documents.appendingPathComponent("motion-start").path) {
                try await Task.sleep(for: .milliseconds(100))
            }
            try await Task.sleep(for: .milliseconds(650))
            let scale = SidebarMotion.scale
            reveal(true)
            try await Task.sleep(for: .seconds(1.25 + 0.5 * scale))
            reveal(false)
            try await Task.sleep(for: .seconds(0.75 + 0.5 * scale))
            for (opening, amount, projected) in [(true, 0.64, 0.83), (false, 0.27, 0.09), (false, 0.69, 0.88)] {
                let start = ProcessInfo.processInfo.systemUptime
                var t: CGFloat = 0
                repeat {
                    try await Task.sleep(for: .milliseconds(16))
                    t = min(1, CGFloat(ProcessInfo.processInfo.systemUptime - start) / (0.68 * scale))
                    move(opening, horizontal: width * CGFloat(amount) * t * (2 - t), vertical: 0, width: width)
                } while t < 1
                finish(opening, horizontal: CGFloat(amount) * width, vertical: 0,
                       projected: CGFloat(projected) * width, width: width)
                try await Task.sleep(for: .seconds(0.85 + 0.5 * scale))
            }
            try Data().write(to: documents.appendingPathComponent("sidebar-done"))
        } catch { return }
    }
    #endif
}

// Keep the scroll recognizer alive for the whole swipe. Toggling
// scrollDisabled while it tracks can also cancel the simultaneous dismissal.
struct SidebarHistoryAxisLock: UIViewRepresentable {
    final class Marker: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var parent = superview
            while let view = parent {
                if let history = view as? UIScrollView {
                    history.isDirectionalLockEnabled = true
                    return
                }
                parent = view.superview
            }
        }
    }
    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ uiView: Marker, context: Context) {}
}

private struct SidebarBackdrop: View {
    @Environment(\.conservePower) private var lowPower
    @Environment(\.accessibilityReduceTransparency) private var opaqueSidebar
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if opaqueSidebar || contrast == .increased || lowPower {
            Color.paper
        } else {
            // One system backdrop. Let more of the live page show at the trailing
            // edge; fade the silver wash instead of stacking blur layers.
            Rectangle().fill(.ultraThinMaterial)
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: Color.adaptive(0xe3e6ef, 0x1a1d26).opacity(0.83), location: 0),
                            .init(color: Color.adaptive(0xf5f6fa, 0x14161d).opacity(0.68), location: 0.60),
                            .init(color: Color.paper.opacity(0.61), location: 1)
                        ], startPoint: .leading, endPoint: .trailing)
                }
        }
    }
}
