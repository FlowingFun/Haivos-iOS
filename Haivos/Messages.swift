import QuickLook
import SwiftUI

struct RichText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { FormattedReply(source: text).equatable() }
}

struct AssistantReply: View {
    let text: String
    var summary = JSON()
    var writing = false
    private var metadata: AnswerSources {
        var sources = AnswerSources()
        sources.merge(summary)
        return sources
    }
    var body: some View {
        FormattedReply(source: text, writing: writing, assistantSources: metadata).equatable()
    }
}

// Keep completed Markdown on screen when generation resumes after a pause.
struct StreamingText: View {
    let text: String
    var body: some View {
        StreamParagraphs(reply: nil, source: text)
    }
}

// One consumer per visible answer, at most one newer snapshot waiting.
// A slow parse never builds an unbounded queue or cancels the current frame.
struct StreamParagraphs: View {
    let reply: StreamingReply?
    let source: String
    var summary = JSON()
    @State private var frame: ReplyFrame?
    @State private var updates: AsyncStream<Input>.Continuation?

    private struct Input {
        let reply: StreamingReply?
        let source: String
    }

    var body: some View {
        Group {
            if let frame {
                paragraphs(frame)
            } else if let reply, reply.plainTail {
                paragraphs(ReplyFrame(reply))
            } else {
                Color.clear.frame(height: 1).accessibilityHidden(true)
            }
        }
        .onChange(of: source) { _, text in
            updates?.yield(Input(reply: reply, source: text))
        }
        .task {
            let (stream, continuation) = AsyncStream<Input>.makeStream(bufferingPolicy: .bufferingNewest(1))
            updates = continuation
            defer { continuation.finish() }
            continuation.yield(Input(reply: reply, source: source))
            for await input in stream {
                guard !Task.isCancelled else { return }
                let next: ReplyFrame
                if let ready = input.reply {
                    next = await ReplyFrame.prepare(ready, previous: frame)
                } else {
                    next = await ReplyFrame.prepare(snapshot: input.source, previous: frame)
                }
                guard !Task.isCancelled else { return }
                if let frame, frame.text == next.text, frame.reply.sections == next.reply.sections,
                   frame.reply.plainTail == next.reply.plainTail { continue }
                frame = next
            }
        }
    }

    private func paragraphs(_ frame: ReplyFrame) -> some View {
        let reply = frame.reply
        var sources = frame.sources
        sources.merge(summary)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<reply.visibleCount, id: \.self) { index in
                let writing = index == reply.sections.count
                FormattedReply(source: writing ? frame.text : reply.sections[index],
                               plain: reply.isPlain(index), preceding: reply.boundary(before: index),
                               writing: writing, prepared: writing ? frame.blocks : reply.prepared[index]).equatable()
            }
            if !sources.isEmpty { References(sources: sources).padding(.top, 12) }
        }
    }
}

struct ChannelMark: View {
    let channel: Channel
    var size: CGFloat = 24

    var body: some View {
        Group {
            switch channel {
            case .havi: Image("HaviMascot").resizable().scaledToFit()
            case .cloud:
                Image("Emblem").renderingMode(.original).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            case .computer: Image(systemName: "desktopcomputer").foregroundStyle(Color.graphite)
            case .workbook: Image(systemName: "tablecells").foregroundStyle(Color.positive)
            }
        }
        .font(.system(size: size * 0.64, weight: .medium))
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

// Keep the disclosure next to the title while the whole row remains tappable.
private struct ToolStepStyle: DisclosureGroupStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 32

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(reduced ? nil : .easeInOut(duration: 0.18)) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                configuration.label
                    .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RowPress())
            .accessibilityValue(configuration.isExpanded ? "已展开" : "已收起")
            if configuration.isExpanded {
                configuration.content.padding(.leading, 20).padding(.bottom, 6).transition(.opacity)
            }
        }.executionBounds()
    }
}

// Limit the measured bubble, leaving short messages at their intrinsic width.
private struct BubbleLayout: Layout {
    let fraction: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let bubble = subviews.first else { return .zero }
        let width = proposal.width.flatMap { $0.isFinite ? $0 * fraction : nil }
        let size = bubble.sizeThatFits(ProposedViewSize(width: width, height: nil))
        // Intrinsic widths can be a fraction narrower than the width used to
        // measure wrapped Chinese paragraphs. Keep the same proposal at placement.
        guard let width, size.width < width else { return size }
        let actual = min(width, ceil(size.width))
        let placed = bubble.sizeThatFits(ProposedViewSize(width: actual, height: nil))
        return CGSize(width: actual, height: max(size.height, placed.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

struct HaviReplyBubble: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    var enabled = true

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            BubbleLayout(fraction: typeSize.isAccessibilitySize ? 1 : 0.85) {
                content.tint(Color.referenceLink)
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    .background(Color.panel,
                                in: RoundedRectangle(cornerRadius: 23, style: .continuous))
            }
        } else {
            content
        }
    }
}

struct MessageRow: View {
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduced
    let line: Line
    let model: ChatModel
    var streaming = false
    var canFork = true
    var operationLabel: String? = nil
    var focus: (() -> Void)?
    @State private var selecting = false
    @State private var actionsVisible = false
    @State private var unfolded = false
    private var longQuestion: Bool {
        line.text.utf8.count > 480 || line.text.prefix(480).filter { $0.isNewline }.count >= 10
    }
    @State private var pendingQuote = ""
    private var canInsert: Bool {
        focus != nil && !model.selectedAgent && !model.sending && model.draft.pending.isEmpty && model.writable
    }
    @AppStorage("accent") private var accent = "默认"
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var stepIcon: CGFloat = 16
    @State private var expanded = false
    @State private var output = ""
    @State private var reading = false
    @State private var nextOffset: Int?
    @State private var complete = false
    var body: some View {
        VStack(alignment: line.mine ? .trailing : .leading, spacing: 10) {
            if line.photos.count > 1 {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 2), spacing: 4) {
                    ForEach(line.photos, id: \.self) { id in
                        Attachment(id: id, model: model, thumbnail: true, siblings: line.photos)
                    }
                }.frame(maxWidth: 278)
            } else if let id = line.photos.first {
                Attachment(id: id, model: model)
            }
            ForEach(line.documents, id: \.attachment_id.string) { file in
                ConversationDocument(file: file, room: model.room)
            }
            if !line.tool.isEmpty {
                DisclosureGroup(isExpanded: $expanded) {
                    if line.operation?.icon == .read, let path = line.operation?.paths.first {
                        ReadActions(path: path, output: line.text + output)
                    }
                    Text(verbatim: line.text + output).reading(code: true).textSelection(
                        .enabled
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if reading { ProgressView() }
                    if !line.ref.next_offset.missing && !complete && model.room.channel == .cloud && !reading {
                        Button(output.isEmpty ? "读取完整输出" : "继续读取输出") { Task { await loadTool() } }
                            .glassButton()
                    }
                } label: {
                    HStack(spacing: 6) {
                        ExecutionGlyph(name: line.operation?.icon.rawValue ?? "Wrench", size: stepIcon)
                            .foregroundStyle(Color.quiet)
                        DetailTitle(title: operationLabel ?? line.operation?.detail.or(line.tool) ?? line.tool, expanded: expanded)
                            .executionText().foregroundStyle(Color.subtext)
                    }
                }.disclosureGroupStyle(ToolStepStyle())
                    .task(id: expanded) { if expanded && output.isEmpty { await loadTool() } }
                FileDiff(changes: line.changes, fallback: line.operation?.paths.first ?? "")
            } else {
                if !line.text.isEmpty {
                    if line.mine {
                        BubbleLayout(fraction: typeSize.isAccessibilitySize ? 1 : 0.78) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: line.text + output).reading().textSelection(.enabled)
                                    .lineLimit(longQuestion && !unfolded ? 8 : nil)
                                if longQuestion {
                                    Button {
                                        withAnimation(reduced ? nil : .snappy(duration: 0.2)) { unfolded.toggle() }
                                    } label: {
                                        Text(unfolded ? "收起" : "展开全文")
                                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                                    }.font(.subheadline.weight(.medium)).buttonStyle(RowPress()).foregroundStyle(Color.quiet)
                                }
                            }.foregroundStyle(Color.ink)
                                .padding(.horizontal, model.room.channel == .havi ? 14 : 16)
                                .padding(.vertical, 11)
                                .frame(minHeight: 44)
                                .background(
                                    accent == "默认"
                                        ? AnyShapeStyle(LinearGradient(colors: [Color.panel, Color.mist],
                                                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                                        : AnyShapeStyle(Palette.color(accent).opacity(scheme == .dark ? 0.20 : 0.08)),
                                    in: RoundedRectangle(cornerRadius: 23, style: .continuous)
                                )
                        }
                    } else {
                        if model.room.channel == .workbook && !line.commentary {
                            HStack(spacing: 7) {
                                ChannelMark(channel: model.room.channel)
                                Text(model.room.channel.label).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.ink)
                            }.accessibilityHidden(true)
                        }
                        if line.failed {
                            Label("未完成", systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        if streaming, let reply = line.stream {
                            StreamParagraphs(reply: reply, source: line.text, summary: line.sources)
                        } else {
                            AssistantReply(text: line.text + output, summary: line.sources, writing: streaming)
                        }
                    }
                }
                if !line.contentRef.next_offset.missing && !complete {
                    Button(reading ? "读取中…" : "继续阅读") { Task { await readContent() } }.glassButton().disabled(reading)
                }
                if (line.mine || line.text.isEmpty) && !line.sources.missing {
                    AssistantReply(text: "", summary: line.sources)
                }
                if !line.report.missing { ReportLink(item: line.report) }
                ForEach(line.files, id: \.file.id) { item in FileLink(file: item.file) }
                if (line.mine || !streaming) && model.room.channel.agent && !line.commentary && !line.failed && !line.text.isEmpty {
                    messageActions
                        .opacity(actionsVisible || reduced ? 1 : 0)
                        .onAppear {
                            let animate = !reduced && model.justCompleted(line.id)
                            withAnimation(animate ? .easeOut(duration: 0.15).delay(0.05) : nil) {
                                actionsVisible = true
                            }
                        }
                }
                if !line.reply.isEmpty {
                    Button("补充信息", systemImage: "arrowshape.turn.up.left") {
                        model.sheet = nil
                        model.draft.reply = line.reply
                    }.glassButton().disabled(model.sending || !model.draft.pending.isEmpty)
                }
            }
        }
        .modifier(HaviReplyBubble(enabled: !line.mine && model.room.channel == .havi))
        .modifier(MessageArrival(line: line, model: model))
        .padding(.vertical, line.tool.isEmpty ? 4 : 0).frame(maxWidth: .infinity, alignment: line.mine ? .trailing : .leading)
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: line.mine ? 24 : 16, style: .continuous))
            .contextMenu {
                if !line.text.isEmpty {
                    Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = readable }
                    if !streaming && line.tool.isEmpty {
                        Button("选择文本", systemImage: "text.cursor") { selecting = true }
                        if !line.mine { readAloud }
                        if !line.mine && canInsert {
                            Button("引用追问", systemImage: "quote.bubble") {
                                model.draft.insert(readable, quoting: true)
                                focus?()
                            }
                        }
                        if line.mine && canInsert {
                            Button("放回输入框", systemImage: "pencil.line") {
                                model.draft.insert(readable, quoting: false)
                                focus?()
                            }
                        }
                    }
                }
            }
            .appSheet(
                isPresented: $selecting,
                onDismiss: {
                    defer { pendingQuote = "" }
                    guard canInsert, !pendingQuote.isEmpty else { return }
                    model.draft.insert(pendingQuote, quoting: true)
                    focus?()
                }
            ) {
                TextSelectionSheet(source: readable, canQuote: canInsert, quote: $pendingQuote)
            }
    }

    private var readable: String {
        let text = line.text + output
        return line.mine || !line.tool.isEmpty ? text : AnswerContext.readable(text)
    }

    private var readAloud: some View {
        let active = session.reader.current == line.id
        return Button {
            session.reader.toggle(id: line.id, text: readable)
        } label: {
            Label(active ? "停止朗读" : "朗读", systemImage: active ? "stop.fill" : "speaker.wave.2")
        }
    }

    // Haivos Desktop FinalAnswerActions and UserMessage (ad6f35e).
    // The template paths are glyph183 and glyph210 from its codex-icons/assets.ts.
    private var messageActions: some View {
        HStack(spacing: 0) {
            if line.mine { messageTime }
            CopyControl(value: line.text + output, label: "复制", inline: true, assistant: !line.mine)
                .accessibilityIdentifier(line.mine ? "copy-prompt" : "copy-answer")
            if !line.mine && canFork && !line.id.isEmpty && model.room.channel == .cloud &&
                !model.room.id.isEmpty && model.run.isEmpty {
                Button { model.fork(line.id) } label: {
                    Group {
                        if model.forkingID == line.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Image("ConversationFork").resizable().scaledToFit().frame(width: 16, height: 16)
                        }
                    }.frame(width: typeSize.isAccessibilitySize ? 44 : 32, height: 44)
                }
                .buttonStyle(TranscriptActionStyle())
                .accessibilityLabel(model.forkingID == line.id ? "正在创建新会话" : "从此处创建新会话")
                .accessibilityIdentifier("fork-answer")
                .disabled(!model.writable || model.sending)
            }
            if !line.mine { messageTime }
        }
        .foregroundStyle(Color.quiet)
        .padding(line.mine ? .trailing : .leading, -8)
        .padding(.vertical, -10)
    }

    @ViewBuilder private var messageTime: some View {
        if let label = line.messageTime() {
            Text(verbatim: label).interfaceText(.time)
                .foregroundStyle(Color.quiet).padding(.horizontal, 4)
        }
    }

    func readContent() async {
        guard let device = model.room.channel.device else { return }
        reading = true
        defer { reading = false }
        let ref = line.contentRef
        let offset = nextOffset ?? ref.next_offset.number
        do {
            let part = try await model.api.relay(
                device, "message-content",
                [
                    "conversation_id": model.room.id,
                    "message_id": line.id, "revision": ref.revision.string, "offset": offset,
                ])
            let end = offset + part.content.string.unicodeScalars.count
            guard part.message_id.string == line.id, part.revision.string == ref.revision.string,
                part.offset.number == offset, part.total.number == ref.total.number, end <= part.total.number,
                end > offset, part.next_offset.missing ? end == part.total.number : part.next_offset.number == end
            else { throw Failure("消息内容已更新，请重新打开会话。") }
            output += part.content.string
            nextOffset = end
            complete = part.next_offset.missing
        } catch { model.warning = error.localizedDescription }
    }

    func loadTool() async {
        guard !line.ref.next_offset.missing, model.room.channel == .cloud else { return }
        guard !reading, !complete else { return }
        reading = true
        defer { reading = false }
        var offset = nextOffset ?? line.ref.next_offset.number
        var content = ""
        do {
            var finished = false
            while offset < line.ref.total.number && content.utf8.count < 64000 {
                try Task.checkCancellation()
                let path =
                    model.room.base + "/messages/" + line.id.escaped
                    + "/content?field=result&offset=\(offset)&revision=" + line.ref.revision.string.escaped
                let part = try await model.api.call(path)
                guard part.revision.string == line.ref.revision.string, part.message_id.string == line.id,
                    part.offset.number == offset, !part.content.string.isEmpty
                else { throw Failure("工具输出已变化。") }
                content += part.content.string
                if part.next_offset.missing {
                    finished = true
                    break
                }
                guard part.next_offset.number > offset else { throw Failure("输出分页有误。") }
                offset = part.next_offset.number
            }
            try Task.checkCancellation()
            nextOffset = offset
            complete = finished || offset >= line.ref.total.number
            output += content
        } catch { if !Task.isCancelled { model.warning = error.localizedDescription } }
    }
}

struct Attachment: View {
    let id: String
    let model: ChatModel
    var thumbnail = false
    var siblings: [String] = []
    @Environment(Session.self) private var session
    @State private var photo: PhotoResource?
    @State private var preview = false
    @State private var nearby = false
    @State private var failure = false
    @State private var retry = 0
    @State private var ratio: CGFloat = 1

    var body: some View {
        let room = model.room
        let pixels = thumbnail ? 432 : 780
        let key = AttachmentKey.make(room: room, id: id, pixels: pixels)
        let visible = nearby || preview
        Color.clear.aspectRatio(thumbnail ? 1 : ratio, contentMode: .fit)
            .frame(maxWidth: thumbnail ? nil : 260, maxHeight: thumbnail ? nil : 260)
            .overlay {
                if let photo {
                    Button { preview = true } label: {
                        Image(uiImage: photo.image).resizable()
                            .aspectRatio(contentMode: thumbnail ? .fill : .fit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: thumbnail ? 12 : 16))
                    }.buttonStyle(CardPress()).accessibilityLabel("预览图片")
                        .modifier(PhotoPresentation(image: photo.image, bytes: photo.bytes, presented: $preview,
                                                    siblings: siblings, start: id, model: model))
                } else if failure {
                    Button("重新加载图片") { retry += 1 }.glassButton()
                } else if nearby {
                    ProgressView()
                }
            }
            .onGeometryChange(for: MediaProximity.self) { proxy in
                MediaProximity.measure(viewport: proxy.bounds(of: .scrollView(axis: .vertical)), height: proxy.size.height)
            } action: { nearby = $0.shouldLoad(previous: nearby) }
            .task(id: "\(visible)-\(retry)-\(key)") {
                guard visible else { photo = nil; return }
                failure = false
                do {
                    let resource = try await session.attachments.load(id: id, room: room, api: model.api, pixels: pixels)
                    try Task.checkCancellation()
                    display(resource)
                } catch { if !Task.isCancelled { failure = true } }
            }
    }

    private func display(_ resource: PhotoResource) {
        let size = resource.image.size
        ratio = size.width / max(1, size.height)
        photo = resource
    }
}

struct FileLink: View {
    @Environment(Session.self) var session
    let file: JSON
    @State private var url: URL?
    @State private var busy = false
    @State private var error = ""
    @State private var download: PreviewDownload?
    var body: some View {
        VStack {
            Button(file.name.string.or("打开成果"), systemImage: "doc") {
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        let api = session.api
                        error = ""
                        let request = try api.request("/assistant/files/" + file.id.escaped + "/content")
                        let item = try await PreviewDownload.fetch(request, filename: (file.name.string as NSString).lastPathComponent)
                        download = item
                        url = item.url
                    } catch { self.error = error.localizedDescription }
                }
            }.glassButton().disabled(busy)
            if busy { ProgressView().frame(maxWidth: .infinity) }
            if !error.isEmpty { Notice(error) }
        }.quickLookPreview($url).onChange(of: url) {
            if url == nil { download = nil }
        }
    }
}

private struct ReadActions: View {
    let path: String
    let output: String
    @Environment(\.projectLinks) private var projectLinks
    @Environment(\.openURL) private var openURL
    @State private var showing = false
    var body: some View {
        HStack {
            if projectLinks, let url = URL(string: path.escaped), ProjectReference(url.absoluteString) != nil {
                Button("查看文件", systemImage: "doc.text") { openURL(url) }
            }
            Spacer()
            CopyControl(value: output, label: "复制读取记录")
            Button("展开读取记录", systemImage: "arrow.up.left.and.arrow.down.right") { showing = true }
                .labelStyle(.iconOnly).frame(width: 44, height: 44)
        }.font(.subheadline)
            .sheet(isPresented: $showing) {
                NavigationStack {
                    ScrollView {
                        Text(verbatim: output).reading(code: true).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding()
                    }.navigationTitle((path as NSString).lastPathComponent).navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("完成") { showing = false } }
                }
            }
    }
}

struct FileDiff: View {
    let changes: JSON
    let fallback: String
    var body: some View {
        if !changes.missing {
            let files = changes.files.items.isEmpty ? [changes] : changes.files.items
            ForEach(files.indices, id: \.self) { index in
                let file = files[index]
                let diff = file.diff.missing ? file : file.diff
                let path = file.file_path.string.or(files.count == 1 ? fallback : "")
                let hunks = diff.hunks.items
                if diff.truncated.flag || hunks.contains(where: { !($0.lines.raw as? [Any] ?? []).isEmpty }) {
                    DetailFold(title: path.or("文件改动"),
                               changes: (diff.additions.number, diff.deletions.number), compact: true) {
                        DiffLines(hunks: hunks, path: path)
                        if diff.truncated.flag { Text("内容已截断，请在电脑上查看完整差异。").font(.caption) }
                    }
                }
            }
        }
    }
}

// Only materialize the lines of a change once the file is expanded.
private struct DiffLines: View {
    let hunks: [JSON]
    let path: String
    @Environment(\.openURL) private var openURL
    @Environment(\.projectLinks) private var projectLinks
    @State private var expanded = false

    var body: some View {
        let rows = ReviewLine.recorded(hunks)
        if !rows.isEmpty {
            HStack {
                if projectLinks, let url = URL(string: path.escaped), ProjectReference(url.absoluteString) != nil {
                    Button("查看文件", systemImage: "doc.text") { openURL(url) }
                }
                Spacer()
                CopyControl(value: rows.map { $0.sign + $0.content }.joined(separator: "\n"), label: "复制差异")
                Button("展开差异", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
            }.font(.subheadline)
            content(rows).frame(maxHeight: 360).background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .sheet(isPresented: $expanded) {
                    NavigationStack {
                        content(rows).navigationTitle((path as NSString).lastPathComponent.or("文件改动"))
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar { Button("完成") { expanded = false } }
                    }
                }
        }
    }

    private func content(_ rows: [ReviewLine]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in ChangeRow(row: row) }
            }
        }
    }
}

struct ChangeRow: View {
    let row: ReviewLine
    var body: some View {
        let color: Color = row.sign == "+" ? .positive : row.sign == "−" ? .issue : .ink
        let gap = row.sign == "⋯"
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(row.number > 0 ? String(row.number) : "").font(.caption.monospacedDigit())
                .foregroundStyle(Color.quiet).frame(minWidth: 32, alignment: .trailing).fixedSize()
            Text(row.sign).foregroundStyle(gap ? Color.quiet : color)
            Text(verbatim: row.content.or(" ")).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }.reading(code: true).padding(.horizontal, 6).padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(gap ? 0.04 : row.sign == " " ? 0 : 0.09))
    }
}

struct ConversationDocument: View {
    let file: JSON
    let room: Room
    @Environment(Session.self) private var session
    @State private var preview: URL?
    @State private var busy = false
    @State private var error = ""
    @State private var download: PreviewDownload?
    var body: some View {
        VStack(alignment: .leading) {
            Button { open() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "doc.text").font(.title3)
                        .frame(width: 38, height: 42).background(Color.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.label.string.or("查看附件")).font(.subheadline.weight(.medium))
                            .lineLimit(1).truncationMode(.middle)
                        Text((file.label.string as NSString).pathExtension.uppercased().or("文件"))
                            .font(.caption).foregroundStyle(Color.quiet)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.down.circle").foregroundStyle(Color.quiet)
                }.padding(10).frame(maxWidth: 280)
                    .background(Color.ink.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.ink.opacity(0.12)) }
            }.buttonStyle(RowPress()).disabled(busy)
            if busy { ProgressView().frame(maxWidth: .infinity) }
            Notice(error)
        }.quickLookPreview($preview).onChange(of: preview) {
            if preview == nil { download = nil }
        }
    }
    func open() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let api = session.api
                let route =
                    (room.channel == .havi ? "/havi/" : "/haivos/") + "attachments/" + file.attachment_id.string.escaped
                    + "/content"
                error = ""
                let raw = (file.label.string as NSString).lastPathComponent
                let filename =
                    room.channel == .havi || raw.isEmpty || !raw.contains(".") || [".", ".."].contains(raw)
                    ? "附件.txt" : String(raw.suffix(70))
                let item = try await PreviewDownload.fetch(api.request(route), filename: filename)
                download = item
                preview = item.url
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct CopyControl: View {
    let value: String
    var label = "复制回复"
    var compact = false
    var inline = false
    var assistant = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var copies = 0
    @State private var copied = false
    var body: some View {
        Button {
            UIPasteboard.general.string = assistant ? AnswerContext.readable(value) : value
            copied = true
            copies += 1
            UIAccessibility.post(notification: .announcement, argument: "已复制")
        } label: {
            Group {
                if copied {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .medium))
                } else if inline {
                    Image("ConversationCopy").resizable().scaledToFit().frame(width: 16, height: 16)
                        .scaleEffect(x: -1, y: 1)
                } else {
                    Image(systemName: "doc.on.doc")
                }
            }
            .foregroundStyle(copied ? Color.positive : (inline ? Color.quiet : Color.subtext))
            .frame(width: (inline || compact) && !typeSize.isAccessibilitySize ? 32 : 44, height: 44).contentShape(Rectangle())
            .animation(reduced ? nil : .easeOut(duration: 0.15), value: copied)
        }.buttonStyle(TranscriptActionStyle()).accessibilityLabel(copied ? "已复制" : label)
            .onChange(of: value) { copied = false }
            .onDisappear { copied = false }
            .sensoryFeedback(.success, trigger: copies)
            .task(id: copies) {
                guard copies > 0, copied else { return }
                do { try await Task.sleep(for: .milliseconds(2400)) } catch { return }
                copied = false
            }
    }
}

struct TextSelectionSheet: View {
    let source: String
    let canQuote: Bool
    @Binding var quote: String
    @State private var selection = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            SelectableReply(text: source, selection: $selection)
                .padding(.horizontal, 14)
                .background { GlassCanvas(context: .reading) }
                .navigationTitle("选择文本").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    HeaderControl(placement: .topBarTrailing) { SheetClose() }
                }
                .safeAreaInset(edge: .bottom) {
                    HStack(spacing: 10) {
                        CopyControl(value: selection.or(source), label: selection.isEmpty ? "复制全部" : "复制所选")
                        Text(selection.isEmpty ? "长按选取部分文字" : "已选择 \(selection.count)\u{00a0}个字符")
                            .font(.footnote).foregroundStyle(Color.subtext)
                        Spacer(minLength: 2)
                        if canQuote {
                            Button(selection.isEmpty ? "引用全文" : "引用所选") {
                                quote = selection.or(source)
                                dismiss()
                            }.glassButton(primary: true)
                        }
                    }.padding(.horizontal, 12).padding(.vertical, 7).glassPanel(30)
                        .padding(.horizontal, 14).padding(.bottom, 5)
                }
        }
    }
}

// Native selection can span multiple Markdown paragraphs, code and tables.
private struct SelectableReply: UIViewRepresentable {
    let text: String
    @Binding var selection: String

    final class Coordinator: NSObject, UITextViewDelegate {
        var selection: Binding<String>
        init(_ selection: Binding<String>) { self.selection = selection }
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard let range = textView.selectedTextRange else {
                selection.wrappedValue = ""
                return
            }
            selection.wrappedValue = textView.text(in: range) ?? ""
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator($selection) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textColor = UIColor(Color.ink)
        view.text = text
        view.delegate = context.coordinator
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {}
}

// Reserve the final layout from the start. Wait for a committed frame before
// moving the bubble, so keyboard dismissal cannot consume its initial position.
struct MessageArrival: ViewModifier {
    let line: Line
    let model: ChatModel
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.conservePower) private var lowPower
    @State private var released = false

    func body(content: Content) -> some View {
        let pending = !released && model.arriving(line)
        let entering = pending && !reduced
        let moving = entering && !lowPower
        let mine = line.mine
        return content
            .opacity(entering ? 0.18 : 1)
            .scaleEffect(moving ? (mine ? 0.86 : 0.95) : 1,
                         anchor: mine ? .bottomTrailing : .topLeading)
            .offset(x: moving && mine ? 8 : 0, y: moving ? (mine ? 32 : 16) : 0)
            .overlay {
                if entering {
                    BubbleDisplayGate {
                        let arrival = mine ? Animation.snappy(duration: 0.4) : .easeOut(duration: 0.36)
                        withAnimation(lowPower ? .easeOut(duration: 0.16) : arrival) {
                            released = true
                        }
                        model.didPresent(line)
                    }
                    .allowsHitTesting(false).accessibilityHidden(true)
                } else if pending {
                    Color.clear.allowsHitTesting(false).onAppear { model.didPresent(line) }
                }
            }
    }
}

// Only an arriving bubble installs a clock. Waiting for two consecutive
// refreshes after attachment lets the initial transform reach the display.
private struct BubbleDisplayGate: UIViewRepresentable {
    let start: () -> Void

    final class Marker: UIView {
        var start: (() -> Void)?
        private var clock: CADisplayLink?
        private var primed = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            stop()
            guard window != nil, start != nil else { return }
            let display = CADisplayLink(target: self, selector: #selector(tick(_:)))
            clock = display
            display.add(to: .main, forMode: .common)
        }

        @objc private func tick(_ sender: CADisplayLink) {
            guard sender === clock, window != nil else { sender.invalidate(); return }
            guard primed else { primed = true; return }
            stop()
            let action = start
            start = nil
            action?()
        }

        func stop() {
            clock?.invalidate()
            clock = nil
            primed = false
        }
    }

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        marker.start = start
        return marker
    }

    func updateUIView(_ view: Marker, context: Context) {
        if view.start != nil { view.start = start }
    }

    static func dismantleUIView(_ view: Marker, coordinator: ()) {
        view.stop()
        view.start = nil
    }
}
