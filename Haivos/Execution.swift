import SwiftUI

// Keep disclosure geometry local. A new row can be drawn at its full
// intrinsic height before the surrounding lazy transcript moves the answer.
extension View {
    func executionBounds() -> some View {
        frame(maxWidth: .infinity, alignment: .topLeading).clipped()
    }

    func executionText() -> some View { modifier(ExecutionText()) }
}

private struct ExecutionText: ViewModifier {
    var preferences = ReadingPreferences()

    func body(content: Content) -> some View {
        let type = preferences.typography
        let size = max(14, type.bodySize - 2) * type.scale
        let font = UIFont.systemFont(ofSize: size)
        content.font(Font(font)).lineSpacing(max(0, size * 1.47 - font.lineHeight))
            .monospacedDigit()
    }
}

// One timer per live execution. Replaying history uses only the reported
// duration, never the age of the conversation.
struct ActivitySummary: View, Equatable {
    let lines: ArraySlice<Line>
    let model: ChatModel
    let streaming: Bool
    let highlight: String
    let showTools: Bool
    let last: Bool
    let revision: Int?
    let started: Date?
    let runTiming: ExecutionTiming?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        guard let revision = lhs.revision, revision >= 0 else { return false }
        return revision == rhs.revision && lhs.model === rhs.model && lhs.started == rhs.started
            && lhs.runTiming == rhs.runTiming && lhs.last == rhs.last && lhs.highlight == rhs.highlight
            && lhs.showTools == rhs.showTools && lhs.lines.first?.id == rhs.lines.first?.id
    }
    @State private var overrideOpen: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 16

    var body: some View {
        let active = last && started != nil
        let timing = lines.first?.execution ?? runTiming
        let count = showTools ? lines.reduce(0) { $0 + ($1.tool.isEmpty ? 0 : 1) } : 0
        let selected = !highlight.isEmpty && lines.contains { $0.id == highlight }
        let hasHeader = showTools && (count > 0 || timing != nil)
        let open = !hasHeader || selected || (overrideOpen ?? (active || timing?.failed == true))
        VStack(alignment: .leading, spacing: 4) {
            if hasHeader {
                VStack(spacing: 0) {
                    Button {
                        withAnimation(reduced ? nil : .easeInOut(duration: 0.18)) { overrideOpen = !open }
                    } label: {
                        HStack(spacing: 8) {
                            ExecutionGlyph(name: "Clock3", size: iconSize)
                            if active, let start = started {
                                TimelineView(.periodic(from: .now, by: phase == .active ? 1 : 60)) { tick in
                                    Text("已处理 " + ExecutionTiming.elapsed(tick.date.timeIntervalSince(start)))
                                        .monospacedDigit()
                                }
                            } else {
                                Text(timing?.label ?? (count > 0 ? "执行过程 · \(count)\u{00a0}步" : "执行过程"))
                            }
                            ExecutionGlyph(name: "ChevronRight", size: 14)
                                .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                        }.executionText().foregroundStyle(Color.quiet)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPress()).accessibilityIdentifier("execution-summary")
                    .accessibilityValue(open ? "已展开" : "已收起")
                }
            }
            if !showTools && !selected {
                ForEach(lines.filter { $0.commentary && $0.tool.isEmpty }) { line in
                    MessageRow(line: line, model: model, streaming: streaming, canFork: false)
                }
            } else if open {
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
        .executionBounds()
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
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 16
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let running = steps.contains { $0.running }
        let label = segment.family == .computer ? segment.computerTitle(active: running) : ToolOperation.summary(steps)
        let open = expanded || (!highlight.isEmpty && steps.contains { $0.id == highlight })
        VStack(alignment: .leading, spacing: 2) {
            Button {
                withAnimation(reduced ? nil : .easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    ExecutionGlyph(name: (steps.last(where: \.running) ?? steps.first)?.operation?.icon.rawValue ?? "Wrench", size: iconSize)
                    if running { ProgressCaption(text: label) }
                    else { Text(verbatim: label).multilineTextAlignment(.leading).lineLimit(typeSize.isAccessibilitySize ? nil : 2) }
                    ExecutionGlyph(name: "ChevronRight", size: 14)
                        .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                }.executionText().foregroundStyle(Color.quiet)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(RowPress()).accessibilityValue(open ? "已展开" : "已收起")
                .accessibilityIdentifier("tool-summary")
            if open {
                let titles = ToolOperation.rowLabels(steps)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(steps) { step in
                        MessageRow(line: step, model: model, streaming: streaming, canFork: false, operationLabel: titles[step.id])
                            .background(step.id == highlight ? Color.slate.opacity(0.17) : .clear)
                    }
                }.padding(.leading, 12)
                    .overlay(alignment: .leading) { Capsule().fill(Color.slate.opacity(0.23)).frame(width: 1) }
                    .transition(.opacity)
            }
        }.executionBounds()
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
