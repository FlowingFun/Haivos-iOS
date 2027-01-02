import QuickLook
import SafariServices
import SwiftUI

struct SourceTree: View {
    let root: String
    @State private var query = ""
    @State private var settled = ""
    @State private var mode = "path"
    @State private var sensitive = false
    var body: some View {
        Group {
            if query.trimmed.isEmpty {
                RemoteList(path: root + "/tree") { data in
                    Section(data.root_name.string) { SourceNodes(root: root, nodes: data.entries.items) }
                    if data.truncated.flag { Text("目录较大，仅展示部分文件。可通过搜索查找。").foregroundStyle(Color.subtext) }
                }
            } else if query.trimmed.count > 256 {
                StatePanel(title: "搜索词过长", detail: "请缩短到 256 个字符以内。")
            } else if query.trimmed != settled {
                PageLoading()
            } else {
                RemoteList(
                    path: root + "/search?mode=" + mode + "&case_sensitive=" + String(sensitive) + "&query="
                        + settled.escaped
                ) { data in
                    if data.matches.items.isEmpty {
                        StatePanel(title: "没有匹配项", detail: "尝试其他关键词或切换搜索范围。", symbol: "magnifyingglass")
                    }
                    ForEach(Array(data.matches.items.enumerated()), id: \.offset) { _, hit in
                        NavigationLink {
                            SourceViewer(root: root, path: hit.path.string, line: hit.line.number)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(hit.path.string).font(.subheadline.weight(.medium))
                                if mode == "text" {
                                    Text("\(hit.line.number)  " + hit.content.string).font(.caption.monospaced())
                                        .foregroundStyle(Color.subtext).lineLimit(3)
                                }
                            }
                        }
                    }
                    if data.truncated.flag { Text(data.reason.string.or("仅显示部分结果")).foregroundStyle(Color.subtext) }
                }
            }
        }.navigationTitle("项目文件")
            .searchable(text: $query, prompt: mode == "path" ? "搜索文件名" : "搜索文件内容")
            .toolbar {
                HeaderControl(placement: .topBarTrailing) {
                    Menu {
                        Picker("搜索范围", selection: $mode) {
                            Text("文件名").tag("path")
                            Text("文件内容").tag("text")
                        }
                        Toggle("区分大小写", isOn: $sensitive)
                    } label: {
                        Label("搜索选项", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
            }
            .task(id: query) {
                do {
                    try await Task.sleep(for: .milliseconds(350))
                    settled = query.trimmed
                } catch {}
            }
    }
}

private struct SourceNodes: View {
    let root: String
    let nodes: [JSON]
    var body: some View {
        if nodes.isEmpty { StatePanel(title: "空文件夹", detail: "", symbol: "folder") }
        ForEach(nodes, id: \.path.string) { entry in
            let folder = entry.kind.string == "directory"
            NavigationLink {
                if folder {
                    GlassList { SourceNodes(root: root, nodes: entry.children.items) }.navigationTitle(
                        entry.name.string)
                } else {
                    SourceViewer(root: root, path: entry.path.string)
                }
            } label: {
                HStack(spacing: 12) {
                    Glyph(symbol: folder ? "folder.fill" : "doc.text", color: folder ? .graphite : .subtext, size: 34)
                    Text(entry.name.string).lineLimit(2).truncationMode(.middle)
                }
            }
        }
    }
}

private struct SourceViewer: View {
    let root: String
    let path: String
    var line = 0
    var reference: ProjectReference?
    var computer: Room?
    @State private var remoteText: String?
    @Environment(Session.self) private var session
    @State private var file: SourceFile?
    @State private var draft = ""
    @State private var editor = false
    @State private var markdown = false
    @State private var discard = false
    @State private var busy = false
    @State private var error = ""
    @State private var preview: URL?
    @State private var download: PreviewDownload?
    var changed: Bool { editor && file?.text != draft }
    var filename: String { (path as NSString).lastPathComponent }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !error.isEmpty { Notice(error).padding(.horizontal) }
            if computer != nil, let download {
                RemotePreview(item: download)
            } else if let text = remoteText ?? file?.text {
                if let file, !file.reason.isEmpty {
                    Text(file.reason).font(.footnote).foregroundStyle(Color.subtext).padding(.horizontal)
                }
                if editor {
                    TextEditor(text: $draft).reading(code: true).autocorrectionDisabled().textInputAutocapitalization(
                        .never
                    ).disabled(busy).scrollContentBackground(.hidden).padding(10)
                        .glassPanel(20).padding(.horizontal, 12)
                } else if text.isEmpty {
                    StatePanel(title: "空文件", detail: "", symbol: "doc")
                } else {
                    if ["md", "markdown", "mdx"].contains((filename as NSString).pathExtension.lowercased()),
                       text.utf8.count <= 100_000 {
                        Picker("查看方式", selection: $markdown) {
                            Text("原文").tag(false)
                            Text("排版").tag(true)
                        }.pickerStyle(.segmented).padding(.horizontal)
                    }
                    if markdown {
                        ScrollView {
                            FormattedReply(source: text).equatable()
                                .frame(maxWidth: .infinity, alignment: .leading).padding()
                        }.modifier(ConversationLinks())
                    } else {
                        SourceText(text: text, line: line, reference: reference)
                    }
                }
            } else if !busy && !error.isEmpty {
                Button("重新读取") { Task { await load() } }.glassButton().padding(.horizontal)
                if computer == nil {
                    Button("系统预览", systemImage: "eye") { Task { await openMedia() } }
                        .glassButton().padding(.horizontal)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay { if busy { PageLoading() } }
            .navigationTitle(filename).navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(editor)
            .toolbar {
                if editor {
                    HeaderControl(placement: .cancellationAction, text: true) {
                        Button("取消") { if changed { discard = true } else { editor = false } }.disabled(busy)
                    }
                    HeaderControl(placement: .confirmationAction, text: true) {
                        Button("保存") { Task { await save() } }.disabled(!changed || busy)
                    }
                } else if let text = remoteText ?? file?.text, reference != nil {
                    HeaderControl(placement: .topBarTrailing) { CopyControl(value: text, label: "复制文件内容") }
                } else if let file, file.reason.isEmpty {
                    HeaderControl(placement: .topBarTrailing, text: true) {
                        Button("编辑") {
                            draft = file.text
                            editor = true
                        }
                    }
                }
            }
            .confirmationDialog("放弃未保存的修改？", isPresented: $discard, titleVisibility: .visible) {
                Button("放弃修改", role: .destructive) {
                    editor = false
                    error = ""
                    draft = ""
                }
            }
            .quickLookPreview($preview)
            .onChange(of: preview) { if preview == nil { download = nil } }
            .task { if file == nil && remoteText == nil && download == nil { await load() } }
    }
    func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if let computer {
                if ComputerDocument.isMedia(path) {
                    let bytes = try await ComputerDocument.bytes(room: computer, path: path, api: session.api)
                    let item = try await PreviewDownload.store(bytes, filename: filename)
                    guard QLPreviewController.canPreview(item.url as NSURL) else {
                        throw Failure("系统不支持此文件格式，请在电脑上查看。")
                    }
                    download = item
                } else {
                    remoteText = try await ComputerDocument.read(room: computer, path: path, api: session.api)
                }
            } else {
                let value = try await session.api.call(root + "/document?path=" + path.escaped)
                file = try SourceFile(value, path: path)
            }
            error = ""
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
    func save() async {
        guard !busy, let previous = file, changed else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await session.api.call(root + "/document", previous.save(draft), method: "PUT")
            file = try SourceFile(result, path: path)
            editor = false
            error = ""
        } catch { self.error = error.localizedDescription + " 编辑内容已保留，可复制备份。" }
    }
    func openMedia() async {
        guard !busy, !filename.isEmpty, ![".", ".."].contains(filename) else { return }
        busy = true
        defer { busy = false }
        do {
            let request = try session.api.request(root + "/content?path=" + path.escaped)
            let item = try await PreviewDownload.fetch(request, filename: filename)
            download = item
            preview = item.url
        } catch { self.error = error.localizedDescription }
    }
}

// Stream attachments directly to protected temporary storage. The last
// reference is released on dismissal, or if the presenting row disappears.
final class PreviewDownload: Sendable {
    let url: URL
    private init(url: URL) { self.url = url }
    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    static func store(_ bytes: Data, filename: String) async throws -> PreviewDownload {
        try Task.checkCancellation()
        guard !bytes.isEmpty, ComputerDocument.isMedia(filename), filename == (filename as NSString).lastPathComponent,
              !filename.contains("\0") else { throw Failure("预览文件无效。") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(identifier(), isDirectory: true)
        let item = PreviewDownload(url: folder.appendingPathComponent(filename))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try bytes.write(to: item.url, options: .completeFileProtection)
        return item
    }

    static func fetch(_ request: URLRequest, filename: String) async throws -> PreviewDownload {
        guard !filename.isEmpty, ![".", "..", "/"].contains(filename),
              !filename.contains("/"), !filename.contains("\0") else { throw Failure("文件名无效。") }
        let (temporary, response) = try await Service.session.download(for: request)
        let manager = FileManager.default
        defer { try? manager.removeItem(at: temporary) }
        try Service.validate(response)
        try Task.checkCancellation()
        let folder = manager.temporaryDirectory.appendingPathComponent(identifier(), isDirectory: true)
        let item = PreviewDownload(url: folder.appendingPathComponent(filename))
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try manager.moveItem(at: temporary, to: item.url)
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: item.url.path)
        return item
    }
}

private struct RemotePreview: UIViewControllerRepresentable {
    let item: PreviewDownload
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let item: PreviewDownload
        init(_ item: PreviewDownload) { self.item = item }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            item.url as NSURL
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(item) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
}

private struct SourceText: View {
    let lines: [String]
    let line: Int
    let end: Int
    let missing: Bool
    init(text: String, line: Int, reference: ProjectReference?) {
        let parts = text.components(separatedBy: "\n")
        lines = parts
        let start = reference?.location(in: parts) ?? line
        self.line = start
        end = max(start, reference?.end ?? 0)
        missing = start > parts.count || (start == 0 && !(reference?.heading ?? "").isEmpty)
    }
    var body: some View {
        if missing { Text("未找到引用位置，已显示完整文件。").font(.footnote).foregroundStyle(Color.quiet) }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.indices, id: \.self) { i in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(i+1)").font(.caption.monospacedDigit()).foregroundStyle(Color.subtext).frame(
                                minWidth: 34, alignment: .trailing)
                            Text(verbatim: lines[i]).reading(code: true).textSelection(.enabled)
                        }.padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading)
                            .background(i + 1 >= line && i + 1 <= end ? Color.yellow.opacity(0.18) : Color.clear)
                    }
                }.padding(.trailing)
            }.background { GlassCanvas(context: .reading) }.onAppear {
                if line > 0 && line <= lines.count { proxy.scrollTo(line - 1, anchor: .center) }
            }
        }
    }
}


private struct ProjectLinksKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var projectLinks: Bool {
        get { self[ProjectLinksKey.self] }
        set { self[ProjectLinksKey.self] = newValue }
    }
}

private struct ReadingTarget: Identifiable {
    let id = UUID()
    let url: URL
    var file: ProjectReference?
}

// Keep presentation on the transcript, so consolidating the streaming row
// into history cannot dismiss a preview or recreate the conversation.
struct ConversationLinks: ViewModifier {
    var room: Room? = nil
    @State private var target: ReadingTarget?
    func body(content: Content) -> some View {
        let available = room?.channel.agent == true && room?.id.isEmpty == false
        content.environment(\.projectLinks, available)
            .environment(\.openURL, OpenURLAction { url in
                if AnswerLink.webURL(url) {
                    target = ReadingTarget(url: url)
                } else if available, url.scheme == nil, let file = ProjectReference(url.absoluteString) {
                    target = ReadingTarget(url: url, file: file)
                } else {
                    return url.scheme?.lowercased() == "mailto" ? .systemAction : .discarded
                }
                return .handled
            })
            .sheet(item: $target) { item in
                if let file = item.file, let room {
                    ReferencedFile(room: room, reference: file)
                } else if AnswerLink.webURL(item.url) {
                    WebReader(url: item.url).ignoresSafeArea()
                }
            }
            .onChange(of: room?.id) { target = nil }
    }
}

private struct WebReader: UIViewControllerRepresentable {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { close() }
    }
    func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let reader = SFSafariViewController(url: url)
        reader.delegate = context.coordinator
        return reader
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct ReferencedFile: View {
    let room: Room
    let reference: ProjectReference
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var resolved: String?
    @State private var error = ""
    @State private var attempt = 0
    var body: some View {
        NavigationStack {
            Group {
                if room.channel.device != nil {
                    SourceViewer(root: "", path: reference.path, line: reference.line, reference: reference, computer: room)
                } else if let resolved {
                    SourceViewer(root: room.desk + "/files", path: resolved, line: reference.line, reference: reference)
                } else if error.isEmpty {
                    ProgressView()
                } else {
                    VStack(spacing: 12) {
                        Text(verbatim: reference.path).font(.callout.monospaced()).textSelection(.enabled)
                        Notice(error)
                        Button("重试") { attempt += 1 }.glassButton()
                    }.padding()
                }
            }.toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }.task(id: attempt) {
            guard room.channel.device == nil else { return }
            error = ""
            do {
                var cwd = ""
                if reference.path.hasPrefix("/") {
                    let info = try await session.api.call(room.desk + "/workspace-directories")
                    cwd = info.cwd.string
                }
                guard let path = reference.relative(to: cwd) else { throw Failure("文件不在当前项目目录中。") }
                resolved = path
            } catch { self.error = error.localizedDescription }
        }
    }
}
