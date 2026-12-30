import SwiftUI

// One timer per live execution. Replaying history uses only the reported
// duration, never the age of the conversation.
struct ActivitySummary: View {
    let lines: ArraySlice<Line>
    let model: ChatModel
    let streaming: Bool
    let highlight: String
    let showTools: Bool
    let last: Bool
    @State private var overrideOpen: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 15.5

    var body: some View {
        let live = streaming ? model.live : nil
        let active = last && live?.finished == false
        let timing = lines.first?.execution ?? live?.timing
        let count = lines.reduce(0) { $0 + ($1.tool.isEmpty ? 0 : 1) }
        let selected = !highlight.isEmpty && lines.contains { $0.id == highlight }
        let hasHeader = showTools && (count > 0 || timing != nil)
        let open = !hasHeader || selected || (overrideOpen ?? (active || timing?.failed == true))
        VStack(alignment: .leading, spacing: 12) {
            if hasHeader {
                VStack(spacing: 0) {
                    Button {
                        withAnimation(reduced ? nil : .easeInOut(duration: 0.18)) { overrideOpen = !open }
                    } label: {
                        HStack(spacing: 8) {
                            ExecutionGlyph(name: "Clock3", size: size)
                            if active, let start = live?.started {
                                TimelineView(.periodic(from: .now, by: phase == .active ? 1 : 60)) { tick in
                                    Text("已处理 " + ExecutionTiming.elapsed(tick.date.timeIntervalSince(start)))
                                        .monospacedDigit()
                                }
                            } else {
                                Text(timing?.label ?? (count > 0 ? "执行过程 · \(count) 步" : "执行过程"))
                            }
                            ExecutionGlyph(name: "ChevronRight", size: 14)
                                .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                        }.font(.system(size: size)).foregroundStyle(Color.quiet)
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("execution-summary")
                    .accessibilityValue(open ? "已展开" : "已收起")
                    Divider()
                }
            }
            if open {
                ForEach(ProcessSegment.group(lines)) { segment in
                    let part = segment.steps[...]
                    if let first = part.first, first.commentary && first.tool.isEmpty {
                        MessageRow(line: first, model: model, streaming: streaming, canFork: false)
                            .background(first.id == highlight ? Color.slate.opacity(0.17) : .clear)
                    } else if showTools || part.contains(where: { $0.id == highlight }) {
                        ToolSequence(segment: segment, model: model, streaming: streaming, highlight: highlight)
                    }
                }
            } else if active, let step = lines.last(where: { $0.running }) {
                ProgressCaption(text: ToolOperation.summary([step][...]))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        #if DEBUG
        .onAppear {
            let page = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
            if page.hasPrefix("activityOpen") || page == "agentOpen" { overrideOpen = true }
        }
        #endif
    }
}

private struct ToolSequence: View {
    let segment: ProcessSegment
    private var steps: ArraySlice<Line> { segment.steps[...] }
    let model: ChatModel
    let streaming: Bool
    let highlight: String
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let running = steps.contains { $0.running }
        let label = segment.family == .computer ? segment.computerTitle(active: running) : ToolOperation.summary(steps)
        let open = expanded || (!highlight.isEmpty && steps.contains { $0.id == highlight })
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(reduced ? nil : .snappy(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    ExecutionGlyph(name: (steps.last(where: \.running) ?? steps.first)?.operation?.icon.rawValue ?? "Wrench")
                    if running { ProgressCaption(text: label) }
                    else { Text(verbatim: label).multilineTextAlignment(.leading).lineLimit(2) }
                    ExecutionGlyph(name: "ChevronRight", size: 14)
                        .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                }.font(.subheadline).foregroundStyle(Color.quiet)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(open ? "已展开" : "已收起")
                .accessibilityIdentifier("tool-summary")
            if open {
                let titles = ToolOperation.rowLabels(steps)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(steps) { step in
                        MessageRow(line: step, model: model, streaming: streaming, canFork: false, operationLabel: titles[step.id])
                            .background(step.id == highlight ? Color.slate.opacity(0.17) : .clear)
                    }
                }.padding(.leading, 16)
                    .overlay(alignment: .leading) { Capsule().fill(Color.slate.opacity(0.23)).frame(width: 2) }
            }
        }
    }
}

struct ExecutionGlyph: View {
    let name: String
    var size: CGFloat = 16
    var body: some View {
        Image("Execution" + name).renderingMode(.template)
            .resizable().scaledToFit().frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
