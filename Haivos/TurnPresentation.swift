import SwiftUI

struct TurnAnchor: PreferenceKey {
    struct Entry {
        let id: String
        let rect: Anchor<CGRect>
    }
    static var defaultValue: Entry? { nil }
    static func reduce(value: inout Entry?, nextValue: () -> Entry?) {
        if let next = nextValue() { value = next }
    }
}

struct ProgressCaption: View {
    let text: String
    @State private var start = Date()
    @Environment(\.scenePhase) private var phase
    @Environment(\.conservePower) private var lowPower
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        Text(verbatim: text)
            .foregroundStyle(Color.quiet)
            .overlay {
                if phase == .active && !reduced && !solid && !lowPower {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { frame in
                        let progress = frame.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 1.8) / 1.8
                        LinearGradient(colors: [.clear, .primary, .clear],
                            startPoint: UnitPoint(x: progress * 1.8 - 0.8, y: 0.35),
                            endPoint: UnitPoint(x: progress * 1.8, y: 0.65))
                    }.mask(Text(verbatim: text)).accessibilityHidden(true)
                }
            }
            .font(.subheadline).frame(minHeight: 32)
    }
}

// A new commentary delta restarts the quiet period. Real activity replaces
// this view immediately, cancelling the pending timer on both transports.
struct ProcessWait: View {
    let text: String
    let after: Int?
    @State private var ready: Int?

    var body: some View {
        Group {
            if after == nil || after == ready {
                ProgressCaption(text: text)
            } else {
                Color.clear.frame(height: 0)
            }
        }.task(id: after) {
            guard let after else { return }
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            ready = after
        }
    }
}

// Only live content enters here. Historical rows and the final rich-text
// replacement must not replay the first-token animation.
struct StreamEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var appeared = false

    func body(content: Content) -> some View {
        content.opacity(appeared || reduced || contrast == .increased ? 1 : 0)
            .onAppear {
                guard !appeared else { return }
                withAnimation(reduced ? nil : .timingCurve(0.4, 0, 0.2, 1, duration: 0.4)) { appeared = true }
            }
    }
}

// Capture the actual pre-dismissal keyboard position without publishing frame
// changes. A receipt, scroll reuse or history reload must never replay the lift.
final class MessageDeparture {
    var composerY: CGFloat = 0
    private var pending: (id: String, origin: CGFloat, time: TimeInterval)?

    func begin(_ id: String, origin: CGFloat) {
        pending = (id, origin, ProcessInfo.processInfo.systemUptime)
    }

    func take(_ id: String) -> CGFloat? {
        guard let pending, pending.id == id else { return nil }
        self.pending = nil
        return ProcessInfo.processInfo.systemUptime - pending.time < 0.45 ? pending.origin : nil
    }
}

struct OutgoingMotion: ViewModifier {
    let id: String
    let departure: MessageDeparture
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var lift: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(y: lift)
            .opacity(lift > 0 ? 0.35 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                guard !reduced, let origin = departure.take(id), origin > frame.maxY else { return }
                lift = origin - frame.maxY
                Task { @MainActor in
                    await Task.yield()
                    withAnimation(.timingCurve(0.18, 0.82, 0.25, 1, duration: 0.36)) { lift = 0 }
                }
            }
    }
}
