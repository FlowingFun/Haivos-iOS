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
                            Image(systemName: "clock").font(.system(size: size)).accessibilityHidden(true)
                            if active, let start = live?.started {
                                TimelineView(.periodic(from: .now, by: phase == .active ? 1 : 60)) { tick in
                                    Text("已处理 " + ExecutionTiming.elapsed(tick.date.timeIntervalSince(start)))
                                        .monospacedDigit()
                                }
                            } else {
                                Text(timing?.label ?? (count > 0 ? "执行过程 · \(count) 步" : "执行过程"))
                            }
                            Image(systemName: "chevron.forward").font(.caption.weight(.medium))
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
                    let part = lines[segment.range]
                    if let first = part.first, first.commentary && first.tool.isEmpty {
                        MessageRow(line: first, model: model, streaming: streaming, canFork: false)
                            .background(first.id == highlight ? Color.slate.opacity(0.17) : .clear)
                    } else if showTools || part.contains(where: { $0.id == highlight }) {
                        ToolSequence(steps: part, model: model, streaming: streaming, highlight: highlight)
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

private struct ProcessSegment: Identifiable {
    let id: String
    var range: Range<Int>

    static func group(_ lines: ArraySlice<Line>) -> [ProcessSegment] {
        var groups: [ProcessSegment] = []
        for index in lines.indices {
            if index > lines.startIndex && !lines[index].tool.isEmpty && !lines[index - 1].tool.isEmpty {
                groups[groups.count - 1].range = groups[groups.count - 1].range.lowerBound..<(index + 1)
            } else {
                groups.append(ProcessSegment(id: lines[index].id, range: index..<(index + 1)))
            }
        }
        return groups
    }
}

private struct ToolSequence: View {
    let steps: ArraySlice<Line>
    let model: ChatModel
    let streaming: Bool
    let highlight: String
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let running = steps.contains { $0.running }
        let label = ToolOperation.summary(steps)
        let open = expanded || (!highlight.isEmpty && steps.contains { $0.id == highlight })
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(reduced ? nil : .snappy(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: steps.first?.tool == "Bash" ? "terminal" : "wrench.and.screwdriver")
                        .accessibilityHidden(true)
                    if running { ProgressCaption(text: label) }
                    else { Text(verbatim: label).multilineTextAlignment(.leading).lineLimit(2) }
                    Image(systemName: "chevron.forward").font(.caption.weight(.medium))
                        .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                }.font(.subheadline).foregroundStyle(Color.quiet)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(open ? "已展开" : "已收起")
                .accessibilityIdentifier("tool-summary")
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(steps) { step in
                        MessageRow(line: step, model: model, streaming: streaming, canFork: false)
                            .background(step.id == highlight ? Color.slate.opacity(0.17) : .clear)
                    }
                }.padding(.leading, 16)
                    .overlay(alignment: .leading) { Capsule().fill(Color.slate.opacity(0.23)).frame(width: 2) }
            }
        }
    }
}
