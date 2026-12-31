import SwiftUI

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
            .executionText().frame(minHeight: 32)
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
