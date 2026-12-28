import QuickLook
import SwiftUI

struct RichText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { FormattedReply(source: text).equatable() }
}

// Render incoming tokens without re-parsing an unfinished Markdown document.
// Switch to formatted content when the stream pauses or history takes over.
struct StreamingText: View {
    let text: String
    @State private var formatted = false
    var body: some View {
        Group {
            if formatted { RichText(text) } else { Text(verbatim: text).reading().textSelection(.enabled) }
        }.task(id: text.utf8.count) {
            formatted = false
            do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
            formatted = true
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
                HStack(spacing: 5) {
                    configuration.label
                    Image(systemName: "chevron.forward")
                        .font(.caption2.weight(.semibold)).foregroundStyle(Color.quiet)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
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

struct MessageRow: View {
    @Environment(Session.self) private var session
    let line: Line
    let model: ChatModel
    var streaming = false
    var canFork = true
    var focus: (() -> Void)?
    @State private var selecting = false
    @State private var pendingQuote = ""
    private var canInsert: Bool {
        focus != nil && !model.selectedAgent && !model.sending && model.draft.pending.isEmpty && model.writable
    }
    @AppStorage("accent") private var accent = "默认"
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("textSize") private var bodySize = 17.0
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
            ForEach(line.photos, id: \.self) { id in Attachment(id: id, model: model) }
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
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.caption2).foregroundStyle(Color.quiet).accessibilityHidden(true)
                        Text(line.tool).font(stepFont).foregroundStyle(Color.subtext)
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
                        Text(verbatim: line.text + output).reading().textSelection(.enabled).padding(.horizontal, 16)
                            .padding(
                                .vertical, 12
                            )
                            .foregroundStyle(Color.ink)
                            .background(
                                accent == "默认"
                                    ? Color.inset : Palette.color(accent).opacity(scheme == .dark ? 0.20 : 0.10),
                                in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                            ).padding(.leading, typeSize.isAccessibilitySize ? 6 : 50)
                    } else {
                        if !model.room.channel.agent && !line.commentary {
                            HStack(spacing: 7) {
                                ChannelMark(channel: model.room.channel)
                                Text(model.room.channel.label).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.ink)
                            }.accessibilityHidden(true)
                        }
                        if line.commentary {
                            Text(verbatim: line.text + output).font(stepFont).foregroundStyle(Color.subtext).textSelection(.enabled)
                        } else if streaming { StreamingText(text: line.text) } else { RichText(line.text + output) }
                    }
                }
                if !line.contentRef.next_offset.missing && !complete {
                    Button(reading ? "读取中…" : "继续阅读") { Task { await readContent() } }.disabled(reading)
                }
                References(summary: line.sources)
                if !line.report.missing { ReportLink(item: line.report) }
                ForEach(line.files, id: \.file.id) { item in FileLink(file: item.file) }
                if !streaming && !line.mine && !line.commentary && !line.text.isEmpty {
                    replyActions
                }
                if !line.reply.isEmpty {
                    Button("补充信息", systemImage: "arrowshape.turn.up.left") {
                        model.sheet = nil
                        model.draft.reply = line.reply
                    }.glassButton().disabled(model.sending || !model.draft.pending.isEmpty)
                }
            }
        }.padding(.vertical, line.tool.isEmpty ? 4 : 0).frame(maxWidth: .infinity, alignment: line.mine ? .trailing : .leading)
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
                if canFork && !streaming && model.room.channel == .cloud && line.tool.isEmpty && model.run.isEmpty {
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
        return HStack(spacing: 1) {
            CopyControl(value: value)
            readAloud.labelStyle(.iconOnly).frame(width: 44, height: 44)
            Button {
                selecting = true
            } label: {
                Image(systemName: canInsert ? "quote.bubble" : "text.cursor")
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(canInsert ? "选择文本并引用" : "选择文本")
            ShareLink(item: value) {
                Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
            }.accessibilityLabel("分享回复")
        }.font(.callout).foregroundStyle(Color.subtext).buttonStyle(GlassPress(radius: 22))
            .padding(.leading, -10).padding(.top, -5)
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
    @State private var image: UIImage?
    @State private var preview = false
    @State private var failure = false
    @State private var retry = 0
    var body: some View {
        Group {
            if let image {
                Button {
                    preview = true
                } label: {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: 260, maxHeight: 260).clipShape(
                        RoundedRectangle(cornerRadius: 16))
                }.fullScreenCover(isPresented: $preview) {
                    ZStack(alignment: .topTrailing) {
                        Color.black.ignoresSafeArea()
                        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                        SheetClose().buttonStyle(GlassTile(radius: 22)).padding(12)
                    }
                }
            } else if failure {
                Button("重新加载图片") { retry += 1 }
            } else {
                ProgressView()
            }
        }.task(id: retry) {
            failure = false
            do {
                let bytes: Data
                if let device = model.room.channel.device {
                    let result = try await model.api.relay(
                        device, "image", ["conversation_id": model.room.id, "attachment_id": id])
                    bytes = Data(base64Encoded: result.data_base64.string) ?? Data()
                } else {
                    bytes = try await model.api.download(
                        model.api.request("/haivos/attachments/" + id.escaped + "/content"))
                }
                image = UIImage(data: bytes)
                failure = image == nil
            } catch { failure = true }
        }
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
            }.disabled(busy)
            if busy { ProgressView() }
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
                Label("确认操作 · " + info.tool_name.string, systemImage: "lock.shield").font(.headline)
                if !info.action.string.isEmpty { Text(info.action.string) }
                Text(info.reason.string)
                Text(verbatim: info.arguments.pretty).reading(code: true).textSelection(
                    .enabled)
                let layout =
                    typeSize.isAccessibilitySize || item.approval.allow_task.flag
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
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
                    ).textFieldStyle(.roundedBorder)
                }
                HStack {
                    Button("取消") { submit(["answers": Fields(), "cancelled": true]) }
                    Button("提交回答") { submit(["answers": answers, "cancelled": false]) }
                        .glassButton(primary: true).disabled(answers.count != questions.count)
                }
            } else {
                Text("需要在桌面端继续处理。")
            }
        }.padding(16).glassPanel(20, tint: Color.brand.opacity(0.07)).disabled(busy)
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
                let rows = diff.hunks.items.flatMap { $0.lines.items }
                if !rows.isEmpty {
                    DisclosureGroup {
                        ScrollView([.horizontal, .vertical]) {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(rows.indices, id: \.self) { i in
                                    let row = rows[i]
                                    let add = row.type.string == "add"
                                    let del = row.type.string == "del"
                                    Text(verbatim: (add ? "+ " : (del ? "− " : "  ")) + row.text.string)
                                        .foregroundStyle(add ? Color.positive : (del ? Color.issue : Color.ink))
                                }
                            }.reading(code: true).textSelection(.enabled)
                        }.frame(maxHeight: 360)
                        if diff.truncated.flag { Text("内容已截断，请在电脑上查看完整差异。").font(.caption) }
                    } label: {
                        HStack {
                            Text(file.file_path.string.or("文件改动")).lineLimit(2)
                            Spacer()
                            Text("+\(diff.additions.number)").foregroundStyle(Color.positive)
                            Text("−\(diff.deletions.number)").foregroundStyle(Color.issue)
                        }.font(.caption.bold())
                    }
                }
            }
        }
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
            Button(file.label.string.or("查看附件"), systemImage: "doc") { open() }
                .glassButton().disabled(busy)
            if busy { ProgressView() }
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
                .frame(width: 44, height: 44)
        }.accessibilityLabel(copied ? "已复制" : label)
            .sensoryFeedback(.success, trigger: copies)
            .task(id: copies) {
                guard copies > 0 else { return }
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
