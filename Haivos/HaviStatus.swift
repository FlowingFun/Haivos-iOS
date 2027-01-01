import SwiftUI

/// The status expands around the existing title. It never changes the
/// transcript's top inset or replaces the button that opens activity.
struct HaviStatus: View {
    let model: ChatModel
    let title: String
    let portrait: Bool
    let listening: Bool
    let covered: Bool
    let showActivity: () -> Void

    @Environment(\.scenePhase) private var phase
    @Environment(\.conservePower) private var lowPower
    @Environment(\.pauseHaviPortrait) private var paused
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var displayed = HaviProgress.idle
    @State private var visible = false

    private var active: Bool { displayed != .idle }
    private var motion: Bool { !reduced && !lowPower }
    private var animate: Bool { motion && phase == .active && !covered && !paused && visible }

    var body: some View {
        Button(action: showActivity) {
            VStack(spacing: 0) {
                if portrait {
                    HaviPortrait(size: 62, listening: listening || (active && !displayed.transient))
                        .environment(\.pauseHaviPortrait, covered || paused)
                        .padding(.vertical, -5)
                }
                capsule
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .padding(.horizontal, 66)
        .accessibilityLabel(title + "，查看 Havi 活动")
        .accessibilityValue(displayed.rawValue)
        .accessibilityIdentifier("havi-activity")
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .onChange(of: model.haviProgress, initial: true) { old, next in
            if next == .idle && displayed.transient { return }
            if next == .sending || (old == next && next.transient) { return }
            displayed = next
        }
        .task(id: model.haviProgress == .sending) {
            // A fast POST can return a queued or completed turn in a single
            // frame. Do not expand twice for such a short-lived send phase.
            guard model.haviProgress == .sending else { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            if model.haviProgress == .sending { displayed = .sending }
        }
        .task(id: displayed) {
            guard displayed.transient else { return }
            do { try await Task.sleep(for: .milliseconds(1200)) } catch { return }
            if displayed.transient { displayed = .idle }
        }
    }

    private var capsule: some View {
        HStack(spacing: 8) {
            Text(verbatim: title)
                .font(.body.weight(.semibold))
                .foregroundStyle(active ? Color.white : Color.ink)
                .lineLimit(1).truncationMode(.tail)
            if active {
                HStack(spacing: 7) {
                    HaviSignal(state: displayed, animate: animate)
                    Text(verbatim: displayed.rawValue)
                        .font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1).minimumScaleFactor(0.82).contentTransition(.opacity)
                }
                .layoutPriority(1)
                .transition(motion ? .opacity.combined(with: .scale(scale: 0.82, anchor: .leading)) : .opacity)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, active ? 15 : 13)
        .frame(minHeight: active ? 38 : 34)
        .background { lens }
        .animation(animate ? .spring(response: 0.38, dampingFraction: 0.83) : nil, value: displayed)
    }

    @ViewBuilder private var lens: some View {
        if #available(iOS 26.0, *), !solid, contrast != .increased {
            Color.clear.glassEffect(.regular.tint(active ? Color.statusSurface.opacity(0.96) : Color.glassTint.opacity(0.12))
                .interactive(motion), in: Capsule())
        } else {
            Capsule().fill(active ? Color.statusSurface : Color.sheetSurface)
                .overlay { Capsule().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.75) }
                .shadow(color: Color.black.opacity(0.09), radius: 6, y: 2)
        }
    }
}

// Only this 20 pt indicator animates continuously, never the room or its header.
private struct HaviSignal: View {
    let state: HaviProgress
    let animate: Bool

    var body: some View {
        Group {
            switch state {
            case .processing, .replying:
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animate)) { tick in
                    waves(animate ? tick.date.timeIntervalSinceReferenceDate : 0)
                }
            case .queued: Image(systemName: "clock").foregroundStyle(.cyan)
            case .sending: Image(systemName: "arrow.up.circle.fill").foregroundStyle(.cyan)
            case .waiting: Image(systemName: "hand.tap.fill").foregroundStyle(.orange)
            case .finished: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mint)
            case .stopping, .stopped: Image(systemName: "stop.circle.fill").foregroundStyle(.white.opacity(0.85))
            case .failed: Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
            case .idle: EmptyView()
            }
        }
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }

    private func waves(_ time: Double) -> some View {
        HStack(spacing: 2.25) {
            ForEach(0..<5, id: \.self) { i in
                let speed = state == .replying ? 7.8 : 4.8
                let pulse = 0.5 + 0.5 * cos(time * speed - Double(i - 2) * 1.3)
                let span = state == .replying ? 12.0 : 9.5
                Capsule().frame(width: 2.2, height: 4 + span * pulse)
            }
        }
        .foregroundStyle(LinearGradient(colors: [Color(red: 0.50, green: 0.94, blue: 1),
                                                Color(red: 0.50, green: 0.73, blue: 1),
                                                Color(red: 0.81, green: 0.69, blue: 1)],
                                        startPoint: .leading, endPoint: .trailing))
    }
}
