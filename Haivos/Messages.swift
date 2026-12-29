import QuickLook
import SwiftUI

struct RichText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { FormattedReply(source: text).equatable() }
}

// Keep completed Markdown on screen when generation resumes after a pause.
struct StreamingText: View {
    let text: String
    @State private var reply = StreamingReply()
    var body: some View {
        StreamParagraphs(reply: reply).modifier(StreamEntrance()).onChange(of: text, initial: true) { reply.update(text) }
    }
}

struct StreamParagraphs: View {
    let reply: StreamingReply

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<reply.visibleCount, id: \.self) { index in
                FormattedReply(source: reply.paragraph(index),
                               plain: reply.isPlain(index), preceding: reply.boundary(before: index),
                               writing: index == reply.sections.count).equatable()
            }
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
                withAnimation(reduced ? nil : .snappy(duration: 0.2)) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                configuration.label
                    .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? "已展开" : "已收起")
            if configuration.isExpanded {
                configuration.content.padding(.leading, 20).padding(.bottom, 6)
            }
        }
    }
}

// Limit the measured bubble, leaving short messages at their intrinsic width.
private struct UserBubbleLayout: Layout {
    let fraction: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let bubble = subviews.first else { return .zero }
        let width = proposal.width.flatMap { $0.isFinite ? $0 * fraction : nil }
        return bubble.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

struct MessageRow: View {
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduced
    let line: Line
    let model: ChatModel
    var streaming = false
    var canFork = true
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
    @AppStorage("textSize") private var bodySize = 16.0
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    private var stepFont: Font { .system(size: max(12, bodySize - 4) * scale) }
    @State private var expanded = false
    @State private var fork = false
    @State private var output = ""
    @State private var reading = false
    @State private var nextOffset: Int?
    @State private var complete = false
    var body: some View {
        VStack(alignment: line.mine ? .trailing : .leading, spacing: 10) {
            if line.photos.count > 1 {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 2), spacing: 4) {
                    ForEach(line.photos, id: \.self) { id in
                        Attachment(id: id, model: model, thumbnail: true)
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
                        let remote = model.room.channel.device != nil
                        Image(systemName: remote ? "terminal" : "chevron.left.forwardslash.chevron.right")
                            .font(remote ? .system(size: 16) : .caption2)
                            .foregroundStyle(Color.quiet).accessibilityHidden(true)
                        DetailTitle(title: line.tool, expanded: expanded).font(stepFont).foregroundStyle(Color.subtext)
                        if line.failed {
                            Label("未完成", systemImage: "exclamationmark.circle")
                                .font(.caption).foregroundStyle(Color.issue)
                        }
                    }
                }.disclosureGroupStyle(ToolStepStyle())
                    .task(id: expanded) { if expanded && output.isEmpty { await loadTool() } }
                FileDiff(changes: line.changes)
            } else {
                if !line.text.isEmpty {
                    if line.mine {
                        UserBubbleLayout(fraction: typeSize.isAccessibilitySize ? 1 : 0.78) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: line.text + output).reading().textSelection(.enabled)
                                    .lineLimit(longQuestion && !unfolded ? 8 : nil)
                                if longQuestion {
                                    Button(unfolded ? "收起" : "展开全文") {
                                        withAnimation(reduced ? nil : .snappy(duration: 0.2)) { unfolded.toggle() }
                                    }.font(.subheadline.weight(.medium)).buttonStyle(.plain).foregroundStyle(.secondary)
                                }
                            }.foregroundStyle(.primary)
                                .padding(.horizontal, 18).padding(.vertical, 10)
                                .frame(minHeight: 48)
                                .background(
                                    accent == "默认"
                                        ? Color.adaptive(0xf3f3f3, 0x414141)
                                        : Palette.color(accent).opacity(scheme == .dark ? 0.20 : 0.10),
                                    in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                                )
                        }
                    } else {
                        if !model.room.channel.agent && !line.commentary {
                            HStack(spacing: 7) {
                                ChannelMark(channel: model.room.channel)
                                Text(model.room.channel.label).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.ink)
                            }.accessibilityHidden(true)
                        }
                        if line.failed {
                            Label("未完成", systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Color.issue)
                        }
                        if line.commentary {
                            Text(verbatim: line.text + output).font(stepFont).foregroundStyle(Color.subtext).textSelection(.enabled)
                        } else if streaming, let reply = line.stream {
                            StreamParagraphs(reply: reply).modifier(StreamEntrance())
                        } else {
                            RichText(line.text + output)
                        }
                    }
                }
                if !line.contentRef.next_offset.missing && !complete {
                    Button(reading ? "读取中…" : "继续阅读") { Task { await readContent() } }.glassButton().disabled(reading)
                }
                References(summary: line.sources)
                if !line.report.missing { ReportLink(item: line.report) }
                ForEach(line.files, id: \.file.id) { item in FileLink(file: item.file) }
                if !streaming && !line.mine && !line.commentary && !line.text.isEmpty {
                    replyActions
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
        }.padding(.vertical, line.tool.isEmpty ? 4 : 0).frame(maxWidth: .infinity, alignment: line.mine ? .trailing : .leading)
            .anchorPreference(key: TurnAnchor.self, value: .bounds) { bounds in
                line.mine ? TurnAnchor.Entry(id: line.inputID.or(line.id), rect: bounds) : nil
            }
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: line.mine ? 24 : 16, style: .continuous))
            .contextMenu {
                if !line.text.isEmpty {
                    Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.text + output }
                    if !streaming && line.tool.isEmpty {
                        Button("选择文本", systemImage: "text.cursor") { selecting = true }
                        if !line.mine { readAloud }
                        if !line.mine && canInsert {
                            Button("引用追问", systemImage: "quote.bubble") {
                                model.draft.insert(line.text + output, quoting: true)
                                focus?()
                            }
                        }
                        if line.mine && canInsert {
                            Button("放回输入框", systemImage: "pencil.line") {
                                model.draft.insert(line.text + output, quoting: false)
                                focus?()
                            }
                        }
                    }
                    ShareLink(item: line.text + output)
                }
                if canFork && !streaming && !line.mine && !line.commentary && !line.failed && model.room.channel == .cloud && line.tool.isEmpty && model.run.isEmpty {
                    Button("从此处分支", systemImage: "arrow.triangle.branch") { fork = true }.disabled(
                        !model.writable || model.sending)
                }
            }.confirmationDialog("保留当前会话，另建一条会话分支？", isPresented: $fork, titleVisibility: .visible) {
                Button("新建分支") { model.fork(line.id) }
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
                TextSelectionSheet(source: line.text + output, canQuote: canInsert, quote: $pendingQuote)
            }
    }

    private var readAloud: some View {
        let active = session.reader.current == line.id
        return Button {
            session.reader.toggle(id: line.id, text: line.text + output)
        } label: {
            Label(active ? "停止朗读" : "朗读", systemImage: active ? "stop.fill" : "speaker.wave.2")
        }
    }

    private var replyActions: some View {
        let value = line.text + output
        return HStack(spacing: 0) {
            CopyControl(value: value)
            readAloud.labelStyle(.iconOnly).frame(width: 44, height: 44)
            ShareLink(item: value) {
                Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
            }.accessibilityLabel("分享回复")
            Menu {
                Button(canInsert ? "选择文本并引用" : "选择文本", systemImage: "text.cursor") { selecting = true }
                if canInsert && !line.failed && model.room.channel == .cloud && canFork && model.run.isEmpty {
                    Button("从此处分支", systemImage: "arrow.triangle.branch") { fork = true }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
            }.accessibilityLabel("更多操作")
        }.font(.system(size: 16)).foregroundStyle(.secondary).buttonStyle(GlassPress(radius: 22))
            .padding(.leading, -12).padding(.top, -6)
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
                    }.accessibilityLabel("预览图片")
                        .modifier(PhotoPresentation(image: photo.image, bytes: photo.bytes, presented: $preview))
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
                let cache = session.attachments
                failure = false
                if let cached = cache.resource(for: key as NSString) {
                    display(cached)
                    return
                }
                photo = nil
                do {
                    let bytes: Data
                    if let device = room.channel.device {
                        let result = try await model.api.relay(
                            device, "image", ["conversation_id": room.id, "attachment_id": id])
                        bytes = Data(base64Encoded: result.data_base64.string) ?? Data()
                    } else {
                        bytes = try await model.api.download(
                            model.api.request("/haivos/attachments/" + id.escaped + "/content"))
                    }
                    let image = try await Photo.thumbnail(bytes, pixels: pixels)
                    try Task.checkCancellation()
                    let resource = PhotoResource(image: image, bytes: bytes)
                    cache.insert(resource, key: key as NSString)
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
    @State private var directory: URL?
    var body: some View {
        VStack {
            Button(file.name.string.or("打开成果"), systemImage: "doc") {
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        let api = session.api
                        let data = try await api.download(
                            api.request("/assistant/files/" + file.id.escaped + "/content"))
                        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(identifier())
                        let name = (file.name.string as NSString).lastPathComponent
                        guard !name.isEmpty, ![".", "..", "/"].contains(name) else { throw Failure("文件名无效。") }
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        let path = folder.appendingPathComponent(name)
                        try data.write(to: path, options: .completeFileProtection)
                        directory = folder
                        url = path
                    } catch { self.error = error.localizedDescription }
                }
            }.glassButton().disabled(busy)
            if busy { ProgressView().frame(maxWidth: .infinity) }
            if !error.isEmpty { Notice(error) }
        }.quickLookPreview($url).onChange(of: url) {
            if url == nil, let directory { try? FileManager.default.removeItem(at: directory) }
        }
    }
}

struct Decision: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: JSON
    let busy: Bool
    var remote = false
    let refresh: () -> Void
    let submit: (Fields) -> Void
    @State private var showPage = false
    @State private var choices = [String: [String]]()
    @State private var notes = [String: String]()
    var questions: [JSON] { item.data.questions.items + item.questions.items }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if item.kind.string == "browser" {
                Label("网页需要你登录", systemImage: "globe").font(.headline)
                if let url = URL(string: item.browser.url.string), let name = url.host {
                    Text(name).font(.callout).foregroundStyle(Color.subtext)
                }
                Button("查看云端网页") { showPage = true }
                    .glassButton(primary: true)
                    .fullScreenCover(isPresented: $showPage, onDismiss: refresh) {
                        WebHandoff(item: item)
                    }
            } else if item.type.string == "permission_request" || item.kind.string == "permission" {
                let info = item.data.missing ? item.approval : item.data
                Label(info.tool_name.string.isEmpty ? "确认操作" : "确认操作 · " + info.tool_name.string,
                      systemImage: "lock.shield").font(.headline)
                if !info.action.string.isEmpty { Text(verbatim: info.action.string) }
                if !info.reason.string.isEmpty { Text(verbatim: info.reason.string) }
                if !info.arguments.missing {
                    Text(verbatim: info.arguments.pretty).reading(code: true)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                let layout =
                    typeSize.isAccessibilitySize || item.approval.allow_task.flag
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Button("拒绝", role: .destructive) { submit(["decision": "deny"]) }.glassButton()
                    if item.approval.allow_task.flag {
                        Button("允许本任务") { submit(["decision": "allow_task"]) }.glassButton()
                    }
                    Button("仅允许本次") { submit(["decision": "allow_once"]) }.glassButton(primary: true)
                }
            } else if !questions.isEmpty {
                ForEach(questions, id: \.question.string) { q in
                    let key = q.question.string
                    Text(key).font(.headline)
                    ForEach(q.options.items, id: \.label.string) { option in
                        let label = option.label.string
                        let selected = choices[key, default: []].contains(label)
                        Button {
                            if selected {
                                choices[key]?.removeAll { $0 == label }
                            } else if q.multi_select.flag {
                                choices[key, default: []].append(label)
                            } else {
                                choices[key] = [label]
                                notes[key] = ""
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Label(label, systemImage: selected ? "checkmark.circle.fill" : "circle")
                                if !option.description.string.isEmpty {
                                    Text(option.description.string).font(.caption).foregroundStyle(Color.subtext)
                                }
                            }
                        }.buttonStyle(GlassPress())
                    }
                    TextField(
                        "其他回答", text: Binding(get: { notes[key] ?? "" }, set: { notes[key] = $0 }), axis: .vertical
                    ).glassInput()
                }
                HStack {
                    Button("取消") { submit(["answers": Fields(), "cancelled": true]) }.glassButton()
                    Button("提交回答") { submit(["answers": answers, "cancelled": false]) }
                        .glassButton(primary: true).disabled(answers.count != questions.count)
                }
            } else {
                Text("需要在桌面端继续处理。")
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if remote {
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.panel)
                        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.08)) }
                } else {
                    Color.clear.glassPanel(20, tint: Color.brand.opacity(0.07))
                }
            }.disabled(busy)
    }
    var answers: Fields {
        var result = Fields()
        for question in questions {
            let key = question.question.string
            let note = notes[key, default: ""].trimmed
            let values = choices[key, default: []] + (note.isEmpty ? [] : [note])
            if let last = values.last { result[key] = question.multi_select.flag ? values as Any : last }
        }
        return result
    }
}

struct FileDiff: View {
    let changes: JSON
    var body: some View {
        if !changes.missing {
            let files = changes.files.items.isEmpty ? [changes] : changes.files.items
            ForEach(files.indices, id: \.self) { index in
                let file = files[index]
                let diff = file.diff.missing ? file : file.diff
                let hunks = diff.hunks.items
                if hunks.contains(where: { !($0.lines.raw as? [Any] ?? []).isEmpty }) {
                    DetailFold(title: file.file_path.string.or("文件改动"),
                               changes: (diff.additions.number, diff.deletions.number), compact: true) {
                        DiffLines(hunks: hunks)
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

    var body: some View {
        let rows = hunks.flatMap { $0.lines.items }
        return ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    let add = row.type.string == "add"
                    let del = row.type.string == "del"
                    let color: Color = add ? .positive : (del ? .issue : .ink)
                    Text(verbatim: (add ? "+ " : (del ? "− " : "  ")) + row.text.string)
                        .foregroundStyle(color).padding(.horizontal, 10).padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(color.opacity(add || del ? 0.09 : 0))
                }
            }.reading(code: true).textSelection(.enabled)
        }.frame(maxHeight: 360).background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct ConversationDocument: View {
    let file: JSON
    let room: Room
    @Environment(Session.self) private var session
    @State private var preview: URL?
    @State private var busy = false
    @State private var error = ""
    @State private var folder: URL?
    var body: some View {
        VStack(alignment: .leading) {
            Button { open() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "doc.text").font(.title3)
                        .frame(width: 38, height: 42).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.label.string.or("查看附件")).font(.subheadline.weight(.medium))
                            .lineLimit(1).truncationMode(.middle)
                        Text((file.label.string as NSString).pathExtension.uppercased().or("文件"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.down.circle").foregroundStyle(.secondary)
                }.padding(10).frame(maxWidth: 280)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.12)) }
            }.buttonStyle(.plain).disabled(busy)
            if busy { ProgressView().frame(maxWidth: .infinity) }
            Notice(error)
        }.quickLookPreview($preview).onChange(of: preview) {
            if preview == nil, let folder { try? FileManager.default.removeItem(at: folder) }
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
                let bytes = try await api.download(api.request(route))
                let location = FileManager.default.temporaryDirectory.appendingPathComponent(identifier())
                let raw = (file.label.string as NSString).lastPathComponent
                let filename =
                    room.channel == .havi || raw.isEmpty || !raw.contains(".") || [".", ".."].contains(raw)
                    ? "附件.txt" : String(raw.suffix(70))
                let url = location.appendingPathComponent(filename)
                try await Task.detached {
                    try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
                    try bytes.write(to: url, options: .completeFileProtection)
                }.value
                folder = location
                preview = url
                error = ""
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct CopyControl: View {
    let value: String
    var label = "复制回复"
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var copies = 0
    @State private var copied = false
    var body: some View {
        Button {
            UIPasteboard.general.string = value
            copied = true
            copies += 1
            UIAccessibility.post(notification: .announcement, argument: "已复制")
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .foregroundStyle(copied ? Color.positive : Color.subtext)
                .contentTransition(reduced ? .identity : .symbolEffect(.replace))
                .animation(reduced ? nil : .easeOut(duration: 0.16), value: copied)
                .frame(width: 44, height: 44)
        }.buttonStyle(IconPress()).accessibilityLabel(copied ? "已复制" : label)
            .onDisappear { copied = false }
            .sensoryFeedback(.success, trigger: copies)
            .task(id: copies) {
                guard copies > 0, copied else { return }
                do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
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
                    ToolbarItem(placement: .topBarTrailing) { SheetClose() }
                }
                .safeAreaInset(edge: .bottom) {
                    HStack(spacing: 10) {
                        CopyControl(value: selection.or(source), label: selection.isEmpty ? "复制全部" : "复制所选")
                        Text(selection.isEmpty ? "长按选取部分文字" : "已选择 \(selection.count) 个字符")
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
        view.textColor = .label
        view.text = text
        view.delegate = context.coordinator
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {}
}
