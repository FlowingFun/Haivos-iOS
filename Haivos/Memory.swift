import SwiftUI

struct MemoryList: View {
    var havi = false
    @Environment(Session.self) private var session
    @State private var scope = ""
    @State private var projects = [JSON]()
    @State private var query = ""
    @State private var editing: JSON?
    @State private var data = JSON()
    @State private var blocked = [JSON]()
    @State private var pref = JSON()
    @State private var removing: JSON?
    @State private var error = ""
    @State private var busy = false
    @State private var version = 0
    private var suffix: String { scope.isEmpty ? "" : "?project_id=" + scope.escaped }
    var body: some View {
        GlassList {
            if !havi {
                Picker("范围", selection: $scope) {
                    Text("用户记忆").tag("")
                    ForEach(projects) { Text($0.name.string).tag($0.id) }
                }.disabled(busy)
            } else if !pref.missing {
                Toggle(
                    "允许 Havi 自动记忆",
                    isOn: Binding(
                        get: { pref.auto_memory.flag },
                        set: { next in
                            change(
                                "/havi/preferences", "PATCH",
                                [
                                    "auto_memory": next, "client_request_id": identifier(),
                                    "expected_version": pref.version.number,
                                ])
                        })
                ).disabled(busy)
            }
            if !error.isEmpty { Notice(error) }
            if data.missing && error.isEmpty { ProgressView() }
            let rows = (havi ? data.items : data.itemsFromPage).filter { row in
                let info = havi ? row.spec : row
                return query.isEmpty
                    || (info.title.string + info.description.string + info.content.string)
                        .localizedCaseInsensitiveContains(query)
            }
            Section("已保存 · " + String(rows.count)) {
                if rows.isEmpty && !data.missing {
                    StatePanel(title: query.trimmed.isEmpty ? "还没有保存的记忆" : "没有匹配的记忆", detail: "", symbol: "brain", havi: havi)
                }
                ForEach(rows, id: \.name.string) { item in
                    let info = havi ? item.spec : item
                    DisclosureGroup {
                        Text(info.content.string).textSelection(.enabled)
                        if !item.evidence.quote.string.isEmpty {
                            Text(item.evidence.quote.string).foregroundStyle(Color.subtext)
                        }
                        if !havi {
                            NavigationLink("修订历史") {
                                RemoteList(path: "/haivos/memories/" + item.name.string.escaped + "/history" + suffix) {
                                    history in
                                    ForEach(history.items.indices, id: \.self) { i in
                                        Text(history.items[i].string).textSelection(.enabled)
                                    }
                                }.navigationTitle("修订历史")
                            }
                        }
                        Button("修改") { editing = item }.disabled(info.missing)
                        Button("忘记", role: .destructive) { removing = item }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(info.title.string.or(item.name.string), systemImage: "bookmark").font(.headline)
                            Text(info.description.string).font(.subheadline).foregroundStyle(Color.subtext).lineLimit(2)
                            if item.expired.flag { Text("已过期").font(.caption) }
                        }.padding(.vertical, 5)
                    }.disabled(busy)
                }
            }
            if !blocked.isEmpty && query.trimmed.isEmpty {
                Section("不再记录") {
                    ForEach(blocked.indices, id: \.self) { i in
                        let row = blocked[i]
                        HStack {
                            Text(havi ? row.topic.string.or(row.name.string) : row.string)
                            Spacer()
                            Button("允许记录") {
                                if havi {
                                    change(
                                        "/havi/memory-blocks/" + row.id.escaped + "/actions", "POST",
                                        [
                                            "action": "allow", "client_request_id": identifier(),
                                            "expected_version": row.version.number,
                                        ])
                                } else {
                                    change("/haivos/memories/" + row.string.escaped + "/allow" + suffix, "POST", [:])
                                }
                            }.buttonStyle(GlassPress()).disabled(busy)
                        }
                    }
                }
            }
        }.navigationTitle(havi ? "Havi 记忆" : "记忆管理").searchable(text: $query)
            .toolbar { if havi { Button("添加", systemImage: "plus") { editing = JSON() } } }
            .task { if !havi { projects = (try? await session.api.call("/haivos/projects").rows()) ?? [] } }
            .task(id: scope) {
                data = JSON()
                blocked = []
                await load()
            }.refreshable { await load() }
            .appSheet(item: $editing, onDismiss: { Task { await load() } }) {
                MemoryEditor(item: $0, havi: havi, suffix: suffix)
            }
            .confirmationDialog(
                "忘记这条记忆？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible, presenting: removing
            ) { item in
                Button("忘记并阻止再次记录", role: .destructive) { forget(item, true) }
                Button("只忘记这一次", role: .destructive) { forget(item, false) }
            }
    }
    func forget(_ item: JSON, _ block: Bool) {
        var params: Fields = ["block_future": block, "expected_version": item.version.number]
        if havi { params["client_request_id"] = identifier() }
        change(
            havi ? "/havi/memories/" + item.id.escaped : "/haivos/memories/" + item.name.string.escaped + suffix,
            "DELETE", params)
    }
    func change(_ path: String, _ method: String, _ fields: Fields) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await session.api.call(path, fields, method: method)
                await load()
            } catch { self.error = error.localizedDescription }
        }
    }
    func load() async {
        version += 1
        let ticket = version
        do {
            let api = session.api
            let value = try await api.call(havi ? "/havi/memories" : "/haivos/memories" + suffix)
            var blocks = value.blocked.items
            var settings = JSON()
            if havi {
                blocks = try await api.call("/havi/memory-blocks").rows().filter { $0.active.flag }
                settings = try await api.call("/havi/preferences")
            }
            guard version == ticket, !Task.isCancelled else { return }
            data = value
            blocked = blocks
            pref = settings
            error = ""
        } catch { if !Task.isCancelled && ticket == version { self.error = error.localizedDescription } }
    }
}

private struct MemoryEditor: View {
    let item: JSON
    let havi: Bool
    let suffix: String
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var detail = ""
    @State private var bodyText = ""
    @State private var error = ""
    @State private var busy = false
    @State private var key = identifier()
    var body: some View {
        NavigationStack {
            GlassForm {
                TextField("标题", text: $title)
                TextField("一句话说明", text: $detail)
                TextField("记忆内容", text: $bodyText, axis: .vertical).lineLimit(5...18)
                Notice(error)
            }.navigationTitle(item.missing ? "添加记忆" : "修改记忆").navigationBarTitleDisplayMode(.inline)
                .onAppear {
                    let doc = havi ? item.spec : item
                    title = doc.title.string
                    detail = doc.description.string
                    bodyText = doc.content.string
                }.toolbar {
                    ToolbarItem(placement: .cancellationAction) { SheetClose() }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { save() }.disabled(
                            title.trimmed.isEmpty || detail.trimmed.isEmpty || bodyText.trimmed.isEmpty)
                    }
                }.disabled(busy)
        }
    }
    func save() {
        busy = true
        Task {
            defer { busy = false }
            var fields: Fields = ["title": title.trimmed, "description": detail.trimmed, "content": bodyText.trimmed]
            do {
                if havi {
                    fields["name"] = item.name.string.or("note-" + key)
                    fields["type"] = item.spec.type.string.or("feedback")
                    fields["keywords"] = item.spec.keywords.items.map(\.string)
                    let path = "/havi/memories" + (item.missing ? "" : "/" + item.id.escaped)
                    try await session.api.call(
                        path, ["spec": fields, "expected_version": item.version.number, "client_request_id": key],
                        method: item.missing ? "POST" : "PATCH")
                } else {
                    fields["expected_version"] = item.version.number
                    fields["expires_at"] = item.expires_at.string
                    try await session.api.call(
                        "/haivos/memories/" + item.name.string.escaped + suffix, fields, method: "PUT")
                }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
