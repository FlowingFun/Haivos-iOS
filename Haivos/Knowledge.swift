import SwiftUI

struct KnowledgeCare: View {
    let id: String
    let files: [JSON]
    let archived: Bool
    @Environment(Session.self) private var session
    @State private var paths = Set<String>()
    @State private var focus = ""
    @State private var busy = false
    @State private var error = ""
    @State private var record = ""
    @State private var revision = 0
    private var root: String { "/haivos/knowledge-bases/" + id.escaped }
    var body: some View {
        RemoteList(path: root + "/runs", revision: revision) { response in
            if !error.isEmpty { Notice(error) }
            if busy { ProgressView() }
            if !record.isEmpty { NavigationLink("查看本次执行") { ExecutionTranscript(id: record) } }
            let running = response.runs.items.contains { $0.status.string == "running" }
            if running { Label("正在整理，请下拉刷新进展", systemImage: "clock") }
            if !archived {
                if !files.isEmpty {
                    Section {
                        DisclosureGroup("选择原始资料 · \(paths.count) / 20") {
                            ForEach(files, id: \.path.string) { file in
                                let path = file.path.string
                                let on = paths.contains(path)
                                Button {
                                    if on { paths.remove(path) } else { paths.insert(path) }
                                } label: {
                                    Label(file.name.string, systemImage: on ? "checkmark.circle.fill" : "circle")
                                }.disabled(!on && paths.count >= 20)
                            }
                        }
                        Button("整理选中资料", systemImage: "books.vertical") { start("ingest") }.disabled(paths.isEmpty)
                    } header: {
                        Text("更新知识文档")
                    } footer: {
                        Text("根据选中的资料更新知识文档和索引，会使用模型额度。")
                    }
                    .disabled(busy || running)
                }
                Section {
                    TextField("检查重点（可选）", text: $focus, axis: .vertical)
                    Button("检查知识库", systemImage: "doc.text.magnifyingglass") { start("lint") }
                        .disabled(focus.utf8.count > 4096)
                } footer: {
                    Text("检查文档关联和内容质量，可能消耗模型额度。")
                }
                .disabled(busy || running)
            }
            Section("整理记录") {
                if response.runs.items.isEmpty {
                    StatePanel(title: "暂无维护记录", detail: "", symbol: "clock.arrow.circlepath")
                }
                ForEach(response.runs.items) { run in
                    DisclosureGroup {
                        if !run.conversation_id.string.isEmpty {
                            NavigationLink("执行过程") { ExecutionTranscript(id: run.conversation_id.string) }
                        }
                        if !run.commit_sha.string.isEmpty {
                            NavigationLink("文档变更") {
                                RemoteList(path: root + "/commits/" + run.commit_sha.string.escaped + "/diff") { item in
                                    if item.truncated.flag { Notice("内容较长，仅显示部分变更。") }
                                    Text(verbatim: item.diff.string).reading(code: true).textSelection(.enabled)
                                }.navigationTitle("文档变更")
                            }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(run.action.string == "lint" ? "检查" : "整理资料")
                                Text(run.shortDate).font(.caption).foregroundStyle(Color.subtext)
                            }
                            Spacer()
                            StatusPill(status: run.status.string)
                        }
                    }
                }
            }
        }.navigationTitle("知识维护")
    }
    private func start(_ action: String) {
        guard !busy else { return }
        busy = true
        var body: Fields = ["user_id": "default"]
        if action == "lint" { body["focus"] = focus.trimmed } else { body["paths"] = paths.sorted() }
        Task {
            defer {
                busy = false
                revision += 1
            }
            do {
                let req = try session.api.request(root + "/" + action, method: "POST", body: body)
                let (bytes, response) = try await Service.session.bytes(for: req)
                defer { bytes.task.cancel() }
                try Service.validate(response)
                guard let room = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "x-haivos-conversation-id"),
                    !room.isEmpty
                else {
                    throw Failure("没有收到执行编号，请下拉核对记录。")
                }
                record = room
                error = ""
                if action == "ingest" { paths.removeAll() }
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct KnowledgeLinks: View {
    let manager: Manager
    let id: String
    @State private var query = ""
    var body: some View {
        RemoteList(path: "/haivos/knowledge-bases/" + id.escaped + "/wiki/graph") { graph in
            let nodes = graph.nodes.items
            let edges = graph.edges.items
            let outgoing = Dictionary(grouping: edges, by: { $0.source.string })
            let incoming = Dictionary(grouping: edges, by: { $0.target.string })
            if graph.truncated.flag { Notice("关联较多，仅显示部分文档。") }
            if nodes.isEmpty {
                StatePanel(title: "暂无关联文档", detail: "整理原始资料后再来查看。", symbol: "point.3.connected.trianglepath.dotted")
            }
            Section("\(nodes.count) 篇文档 · \(edges.count) 条关联") {
                ForEach(
                    nodes.filter {
                        query.isEmpty || ($0.title.string + $0.path.string).localizedCaseInsensitiveContains(query)
                    }, id: \.path.string
                ) { node in
                    let path = node.path.string
                    let links = outgoing[path] ?? []
                    let refs = incoming[path] ?? []
                    DisclosureGroup {
                        document(path, "打开文档")
                        ForEach(links, id: \.target.string) { edge in
                            document(edge.target.string, "引用 · " + edge.target.string)
                        }
                        ForEach(refs, id: \.source.string) { edge in
                            document(edge.source.string, "来自 · " + edge.source.string)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(node.title.string.or(path))
                            Text("引用 \(links.count) · 被引用 \(refs.count)").font(.caption).foregroundStyle(Color.subtext)
                        }
                    }
                }
            }
        }.navigationTitle("文档关联").searchable(text: $query, prompt: "搜索文档")
    }
    private func document(_ path: String, _ title: String) -> some View {
        NavigationLink(title) {
            DocumentPage(
                manager: manager, base: id, kind: "wiki", name: (path as NSString).lastPathComponent, path: path)
        }
    }
}
