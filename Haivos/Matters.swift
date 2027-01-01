import SwiftUI

struct WorkspaceNotes: View {
    @Environment(Session.self) private var session
    @State private var revision = 0
    @State private var edit: JSON?
    @State private var remove: JSON?
    @State private var text = ""
    @State private var error = ""
    @State private var busy = false
    var body: some View {
        RemoteList(path: "/assistant/memories", revision: revision) { value in
            Notice(error)
            if value.items.isEmpty { StatePanel(title: "暂无办公记忆", detail: "点右上角记录偏好", havi: true) }
            ForEach(value.items) { note in
                Button {
                    text = note.text.string
                    edit = note
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "bookmark.fill").foregroundStyle(Color.slate)
                        Text(note.text.string).reading()
                    }.padding(.vertical, 7)
                }.buttonStyle(GlassPress()).swipeActions(allowsFullSwipe: false) {
                    Button("忘记", role: .destructive) { remove = note }
                }
            }
        }.navigationTitle("办公记忆").disabled(busy)
            .toolbar {
                HeaderControl(placement: .topBarTrailing) {
                    Button("添加", systemImage: "plus") {
                        text = ""
                        edit = JSON()
                    }
                }
            }
            .alert("办公记忆", isPresented: Binding(get: { edit != nil }, set: { if !$0 { edit = nil } }), presenting: edit)
        { row in
            TextField("需要记住的内容", text: $text)
            Button("保存") { save(row) }.disabled(text.trimmed.isEmpty)
            Button("取消", role: .cancel) {}
        }.confirmationDialog(
            "忘记这条办公记忆？", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
            titleVisibility: .visible, presenting: remove
        ) { row in
            Button("忘记", role: .destructive) { save(row, delete: true) }
        }
    }
    func save(_ row: JSON, delete: Bool = false) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let path = "/assistant/memories"
                let api = session.api
                if delete {
                    try await api.call(
                        path + "/" + row.id.escaped + "?revision=\(row.revision.number)", method: "DELETE")
                } else if row.missing {
                    try await api.call(path, ["text": text.trimmed, "sources": [Fields]()], key: identifier())
                } else {
                    try await api.call(
                        path + "/" + row.id.escaped,
                        [
                            "text": text.trimmed, "revision": row.revision.number,
                            "sources": row.sources.items.map(\.raw),
                        ], method: "PATCH")
                }
                revision += 1
                error = ""
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct Matters: View {
    @Environment(Session.self) private var session
    @State private var title = ""
    @State private var creating = false
    @State private var version = 0
    @State private var error = ""
    @State private var busy = false
    var body: some View {
        RemoteList(path: "/assistant/matters", revision: version) { value in
            Notice(error)
            if value.items.isEmpty { StatePanel(title: "把相关会话放在一起", detail: "新建事项后关联工作簿会话，整理进展、决定和待确认问题。", havi: true) }
            ForEach(value.items) { row in
                NavigationLink {
                    MatterPage(row: row)
                } label: {
                    FeatureRow(title: row.title.string, detail: row.shortDate, icon: "list.bullet.clipboard")
                }
            }
        }.navigationTitle("事项与进度").toolbar {
            HeaderControl(placement: .topBarTrailing) {
                Button("新建", systemImage: "plus") { creating = true }.disabled(busy)
            }
        }
            .alert("新建事项", isPresented: $creating) {
                TextField("事项名称", text: $title)
                Button("新建") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await session.api.call(
                                "/assistant/matters", ["title": title.trimmed], key: identifier())
                            title = ""
                            error = ""
                            version += 1
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(title.trimmed.isEmpty)
                Button("取消", role: .cancel) {}
            }
    }
}

private struct MatterPage: View {
    let row: JSON
    @Environment(Session.self) private var session
    @State private var detail = JSON()
    @State private var conversations = [JSON]()
    @State private var draft = JSON()
    @State private var error = ""
    @State private var busy = false
    @State private var editing: JSON?
    @State private var text = ""
    @State private var removing: JSON?
    var path: String { "/assistant/matters/" + row.id.escaped }
    var body: some View {
        GlassList(loading: busy && detail.missing) {
            Notice(error)
            if busy && !detail.missing { ProgressView().frame(maxWidth: .infinity) }
            Section("关联会话") {
                ForEach(detail.conversations.items, id: \.string) { key in
                    let title = conversations.first { $0.id == key.string }?.title.string ?? "工作簿"
                    NavigationLink(title) { Chat(room: Room(channel: .workbook, id: key.string, title: title)) }
                }
                Menu("添加工作簿会话", systemImage: "plus") {
                    let available = conversations.filter { !detail.conversations.items.map(\.string).contains($0.id) }
                    if available.isEmpty { Text("没有可关联的会话") }
                    ForEach(available) { item in
                        Button(item.title.string) {
                            run {
                                try await session.api.call(path + "/conversations/" + item.id.escaped, method: "PUT")
                            }
                        }
                    }
                }
            }
            Section("当前进展") {
                ForEach(detail.wiki.entries.items) { item in
                    Button {
                        text = item.text.string
                        editing = item
                    } label: {
                        entry(item)
                    }
                    .buttonStyle(GlassPress())
                    .swipeActions(allowsFullSwipe: false) { Button("移除", role: .destructive) { removing = item } }
                }
                Button("根据关联内容整理草稿", systemImage: "doc.text") {
                    run(reload: false) { draft = try await session.api.call(path + "/wiki/draft", method: "POST") }
                }.glassButton(primary: true).disabled(detail.conversations.items.isEmpty)
            }
            if !draft.missing {
                Section("请核对草稿") {
                    ForEach(draft.entries.items) { item in entry(item) }
                    if draft.entries.items.isEmpty {
                        Text("还没有可以整理的进展。")
                    } else {
                        Button("保存草稿内容") {
                            update(draft.entries.items.map(\.raw), remove: [], revision: draft.revision.number)
                        }.glassButton(primary: true)
                    }
                    Button("放弃草稿", role: .cancel) { draft = JSON() }.glassButton()
                }
            }
        }.navigationTitle(row.title.string).disabled(busy).task { await load() }.refreshable {
            await load()
        }
        .alert(
            "编辑进展", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }),
            presenting: editing
        ) { item in
            TextField("内容", text: $text)
            Button("保存") {
                var body = item.raw as? Fields ?? [:]
                body["text"] = text.trimmed
                update([body], remove: [], revision: detail.wiki.revision.number)
            }.disabled(text.trimmed.isEmpty)
            Button("取消", role: .cancel) {}
        }.confirmationDialog(
            "移除这条进展？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { item in
            Button("移除", role: .destructive) {
                update([], remove: [item.id], revision: detail.wiki.revision.number)
            }
        }
    }
    func entry(_ value: JSON) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(["questions": "待确认", "decisions": "决定", "status": "进展"][value.section.string] ?? "进展").font(.caption)
                .foregroundStyle(Color.subtext)
            Text(value.text.string)
        }
    }
    func update(_ entries: [Any], remove: [String], revision: Int) {
        run {
            try await session.api.call(
                path + "/wiki", ["entries": entries, "remove": remove, "revision": revision], method: "PATCH")
            draft = JSON()
        }
    }
    func run(reload: Bool = true, _ action: @escaping () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await action()
                error = ""
                if reload { await load() }
            } catch { self.error = error.localizedDescription }
        }
    }
    func load() async {
        do {
            detail = try await session.api.call(path)
            conversations = try await session.api.call("/assistant/conversations").rows()
            error = ""
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
