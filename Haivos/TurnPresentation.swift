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
        TimelineView(.periodic(from: start, by: 1)) { tick in
            let seconds = max(0, Int(tick.date.timeIntervalSince(start)))
            HStack(spacing: 8) {
                ThinkingDots()
                Text(text).overlay {
                    if phase == .active && !reduced && !solid && !lowPower {
                        TimelineView(.animation(minimumInterval: 1 / 30)) { frame in
                            let phase = frame.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 1.8) / 1.8
                            LinearGradient(colors: [.clear, .primary, .clear],
                                startPoint: UnitPoint(x: phase * 2 - 1, y: 0.5),
                                endPoint: UnitPoint(x: phase * 2, y: 0.5))
                        }.mask(Text(text)).accessibilityHidden(true)
                    }
                }
                if seconds >= 2 {
                    Text("\(seconds) 秒").monospacedDigit().font(.caption)
                }
            }.font(.subheadline).foregroundStyle(Color.subtext).accessibilityElement(children: .combine)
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
