import SwiftUI

struct Home: View {
    @Environment(Session.self) var session
    @State private var index = HomeIndex()
    @State private var projects = [JSON]()
    @State private var error = ""
    @State private var loading = true
    @State private var filter = false
    @State private var target: Room?
    @State private var compose = ChatModel(room: Room(channel: .cloud), initial: "")
    @State private var submitted: ChatModel?
    @State private var showNew = false
    @State private var options = false
    @FocusState private var typing: Bool
    @Environment(\.scenePhase) var phase
    var active: Int { index.running.count }
    var body: some View {
        dashboard.scrollDismissesKeyboard(.interactively)
            .background(HomeBackdrop())
            .safeAreaInset(edge: .bottom, spacing: 0) { dock }
            .refreshable { await load() }
            .sensoryFeedback(.selection, trigger: filter)
            .task(id: phase) {
                while phase == .active && !Task.isCancelled {
                    await load()
                    do { try await Task.sleep(for: .seconds(active == 0 ? 30 : 8)) } catch { break }
                }
            }
            .navigationTitle("Haivos").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        Directory()
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }.accessibilityLabel("搜索会话")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        Preferences()
                    } label: {
                        Image(systemName: "person.crop.circle").font(.title2)
                    }.accessibilityLabel("设置")
                }
            }.navigationDestination(item: $target) { Chat(room: $0) }
            .navigationDestination(isPresented: $showNew) {
                if let submitted { Chat(continuing: submitted) }
            }
            .sheet(isPresented: $options) { ModelOptions(model: compose) }
            .onAppear { prepare() }
            #if DEBUG
                .task {
                    if ProcessInfo.processInfo.environment["GALLERY"] == "homeKeyboard" {
                        do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
                        suggest("帮我调研以下主题，列出对比和参考来源：")
                    }
                }
            #endif
            .onDisappear { if !compose.sending { compose.save() } }
            .onChange(of: phase) { if phase == .background { compose.save() } }
            .onChange(of: compose.room.id) { if !showNew { prepare() } }
            .onChange(of: showNew) {
                if !showNew {
                    prepare()
                    submitted = nil
                }
            }
            .task(id: compose.draft.text) {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                if !compose.sending && compose.room.id.isEmpty { compose.save() }
            }
    }

    private var dashboard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 23) {
                hero
                HStack {
                    Text("项目").font(.title3.bold())
                    Spacer()
                    NavigationLink {
                        Projects(creating: true)
                    } label: {
                        Image(systemName: "plus").frame(width: 38, height: 36)
                    }.buttonStyle(GlassTile(radius: 19)).accessibilityLabel("新建项目")
                    NavigationLink {
                        Projects()
                    } label: {
                        HStack(spacing: 5) {
                            Text("全部")
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.font(.subheadline)
                    }
                }
                if projects.isEmpty && !loading {
                    NavigationLink {
                        Projects(creating: true)
                    } label: {
                        Label("创建第一个项目", systemImage: "folder.badge.plus").frame(maxWidth: .infinity).padding()
                            .background(Color.mist, in: RoundedRectangle(cornerRadius: 18))
                    }
                } else if !projects.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(projects.prefix(2)) { item in
                            NavigationLink {
                                if item.source.missing || item.source.status.string == "ready" {
                                    Directory(project: item.id, title: item.name.string)
                                } else {
                                    Projects()
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Image(systemName: "folder.fill").foregroundStyle(Color.ocean.gradient).font(
                                            .title3)
                                        Spacer()
                                        if !item.source.missing {
                                            Image(systemName: "arrow.triangle.branch").foregroundStyle(Color.subtext)
                                        }
                                    }.padding(.bottom, 4)
                                    Text(item.name.string).font(.headline).lineLimit(1)
                                    Text(
                                        !item.source.missing && item.source.status.string != "ready"
                                            ? statusName(item.source.status.string)
                                            : "\(index.countByProject[item.id, default: 0]) 个会话"
                                    )
                                    .font(.caption).foregroundStyle(Color.subtext).lineLimit(1)
                                }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.paper.opacity(0.30), in: RoundedRectangle(cornerRadius: 20))
                            }.buttonStyle(GlassTile(radius: 20))
                        }
                    }.padding(.top, -12)
                }
                HStack {
                    Text("最近会话").font(.title3.bold())
                    Spacer()
                    if active > 0 || filter {
                        Button(filter ? "显示全部" : "\(active) 个执行中") { filter.toggle() }.font(.subheadline)
                    }
                    NavigationLink {
                        Directory()
                    } label: {
                        Image(systemName: "clock.arrow.circlepath").frame(width: 35, height: 36)
                    }.buttonStyle(GlassTile(radius: 18)).accessibilityLabel("历史会话")
                }
                if !error.isEmpty { Notice(error) }
                if loading { ProgressView().frame(maxWidth: .infinity) }
                if !loading && index.recent.isEmpty && error.isEmpty {
                    Label("发送第一项任务后，进展会显示在这里。", systemImage: "tray")
                        .font(.callout).foregroundStyle(Color.subtext).frame(maxWidth: .infinity, alignment: .leading)
                }
                LazyVStack(spacing: 0) {
                    ForEach((filter ? index.running : index.recent).prefix(12)) { item in
                        Button {
                            typing = false
                            target = Room(
                                channel: .cloud, id: item.id, title: item.title.string, context: projectName(item))
                        } label: {
                            RoomRow(item: item, detail: projectName(item)).padding(.vertical, 13)
                        }.buttonStyle(GlassPress())
                        Divider()
                    }
                }.padding(.top, -12)
            }.frame(maxWidth: 760).padding(.horizontal, 20).padding(.bottom, 28).frame(maxWidth: .infinity)
        }
    }

    private var dock: some View {
        VStack(spacing: 4) {
            if !compose.warning.isEmpty { Notice(compose.warning).padding(.horizontal) }
            if !compose.draft.pending.isEmpty && !compose.sending {
                Button("核对上次发送的消息") {
                    submitted = compose
                    showNew = true
                }.glassButton()
            }
            Composer(model: compose, typing: $typing, options: $options) {
                guard !compose.sending && compose.draft.pending.isEmpty else { return }
                typing = false
                submitted = compose
                compose.send()
                showNew = true
            }
        }.frame(maxWidth: .infinity)
    }

    private func prepare() {
        guard !showNew else { return }
        if !compose.room.id.isEmpty { compose = ChatModel(room: Room(channel: .cloud), initial: "") }
        compose.configure(session.api, account: session.account)
        compose.writable = true
    }

    private func suggest(_ text: String) {
        guard !compose.sending && compose.draft.pending.isEmpty else { return }
        if compose.draft.text.trimmed.isEmpty {
            compose.draft.text = text
        } else {
            compose.draft.text = text + compose.draft.text
        }
        typing = true
    }

    var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<11: "早上好"
        case 11..<14: "中午好"
        case 14..<18: "下午好"
        default: "晚上好"
        }
    }

    var hero: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text(greeting).font(.title.bold())
                    Text(active == 0 ? "今天想完成什么？" : "有 \(active) 个任务正在执行").font(.subheadline).foregroundStyle(
                        Color.subtext)
                }
                Spacer()
                Emblem(size: 74).padding(-4)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { quickActions }
                VStack(spacing: 10) { quickActions }
            }.font(.subheadline.weight(.medium)).buttonStyle(GlassTile(radius: 22))
        }.padding(.top, 6)
    }

    @ViewBuilder var quickActions: some View {
        Button {
            suggest("帮我调研以下主题，列出对比和参考来源：")
        } label: {
            Label("调研", systemImage: "globe").frame(maxWidth: .infinity, minHeight: 44)
        }
        Button {
            suggest("整理以下材料，提炼结论和行动项：")
        } label: {
            Label("整理", systemImage: "doc.text").frame(maxWidth: .infinity, minHeight: 44)
        }
        Button {
            suggest("请制定一个分步骤的计划，目标是：")
        } label: {
            Label("计划", systemImage: "checklist").frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    func projectName(_ item: JSON) -> String {
        index.nameByProject[item.project_id.string] ?? item.project_name.string
    }
    func load() async {
        defer { loading = false }
        do {
            let api = session.api
            async let catalog = api.call("/haivos/projects")
            let result = try await api.call("/haivos/conversations").rows()
            try Task.checkCancellation()
            let items: [JSON]
            do { items = try await catalog.rows() } catch {
                try Task.checkCancellation()
                index = HomeIndex(rooms: result, projects: projects)
                throw error
            }
            try Task.checkCancellation()
            index = HomeIndex(rooms: result, projects: items)
            projects = items
            if index.running.isEmpty { filter = false }
            error = ""
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

private struct HomeBackdrop: View {
    var body: some View {
        LinearGradient(
            colors: [Color.adaptive(0xe9f0ff, 0x121a2b), Color.adaptive(0xf7f9fe, 0x0e1118), Color.paper],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

struct RoomRow: View {
    let item: JSON
    var detail = ""
    var body: some View {
        HStack(spacing: 14) {
            if item.run_active.flag {
                ProgressView().tint(.blue).frame(width: 34, height: 34).accessibilityLabel("执行中")
            } else {
                Glyph(
                    symbol: detail.isEmpty ? "text.alignleft" : "folder", color: detail.isEmpty ? .secondary : .ocean,
                    size: 34)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title.string.or("新会话")).lineLimit(2).foregroundStyle(.primary)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(Color.subtext) }
            }
            Spacer()
            if !item.shortDate.isEmpty {
                Text(item.shortDate).font(.caption).foregroundStyle(Color.subtext).lineLimit(1)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.quiet)
        }.contentShape(Rectangle())
    }
}

struct Directory: View {
    @Environment(Session.self) var session
    var project = ""
    var title = "所有会话"
    var device = ""
    @State private var rows = [JSON]()
    @State private var query = ""
    @State private var error = ""
    @State private var loading = true
    @State private var rename: JSON?
    @State private var move: JSON?
    @State private var remove: JSON?
    @State private var name = ""
    @State private var settings = false
    @State private var updatedName = ""
    @State private var removed = false
    @Environment(\.dismiss) private var dismiss
    var projectTitle: String { updatedName.or(title) }
    var channel: Channel { device.isEmpty ? .cloud : .computer(device) }
    var body: some View {
        List {
            if !error.isEmpty { Notice(error) }
            if !device.isEmpty && !project.isEmpty { BranchPicker(device: device, project: project) }
            if device.isEmpty {
                NavigationLink {
                    Chat(room: Room(channel: .cloud, project: project, context: project.isEmpty ? "" : projectTitle))
                } label: {
                    Label("新建会话", systemImage: "square.and.pencil").foregroundStyle(Color.brand)
                }
            }
            if !project.isEmpty && device.isEmpty && query.isEmpty {
                NavigationLink {
                    ProjectBranches(project: project, name: projectTitle)
                } label: {
                    Label("分支与工作树", systemImage: "arrow.triangle.branch")
                }
            }
            if loading { ProgressView() }
            let results = rows.filter {
                (project.isEmpty || $0.project_id.string == project)
                    && (query.isEmpty
                        || ($0.title.string + $0.project_name.string).localizedCaseInsensitiveContains(query))
            }
            if results.isEmpty && !loading && error.isEmpty {
                if query.isEmpty {
                    StatePanel(
                        title: "还没有会话", detail: device.isEmpty ? "新建会话后，记录会保存在这里。" : "请先在电脑端新建会话。",
                        symbol: "text.bubble")
                } else {
                    Text("没有匹配的标题").foregroundStyle(Color.subtext)
                }
            }
            ForEach(results) { row in
                NavigationLink {
                    Chat(
                        room: Room(
                            channel: channel, id: row.id, title: row.title.string,
                            context: device.isEmpty ? row.project_name.string : title))
                } label: {
                    VStack(alignment: .leading) {
                        Text(row.title.string.or("新会话"))
                        if !row.project_name.string.isEmpty {
                            Text(row.project_name.string).font(.caption).foregroundStyle(Color.subtext)
                        }
                    }
                }.swipeActions(allowsFullSwipe: false) {
                    if !row.run_active.flag {
                        Button("删除", role: .destructive) { remove = row }
                        if row.project_id.string.isEmpty {
                            Button("加入项目") { move = row }.tint(.indigo)
                        }
                        Button("改名") {
                            name = row.title.string
                            rename = row
                        }.tint(.brand)
                    }
                }
            }
            if device.isEmpty && query.trimmed.unicodeScalars.count >= 2 {
                MessageHits(
                    query: query.trimmed,
                    allowed: project.isEmpty ? nil : Set(rows.filter { $0.project_id.string == project }.map(\.id)))
            }
        }.navigationTitle(projectTitle).searchable(text: $query, prompt: device.isEmpty ? "搜索标题、项目或消息内容" : "搜索会话或项目")
            .toolbar {
                if !project.isEmpty && device.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("项目设置", systemImage: "slider.horizontal.3") { settings = true }
                    }
                }
            }
            .sheet(isPresented: $settings, onDismiss: { if removed { dismiss() } else { Task { await load() } } }) {
                ProjectSettings(id: project, title: $updatedName, removed: $removed)
            }
            .task { await load() }.refreshable { await load() }
            .sheet(item: $move, onDismiss: { Task { await load() } }) { MoveRoom(item: $0, device: device) }
            .alert(
                "修改会话名称", isPresented: .init(get: { rename != nil }, set: { if !$0 { rename = nil } }),
                presenting: rename
            ) { item in
                TextField("名称", text: $name)
                Button("保存") { change(item.id, name.trimmed) }.disabled(name.trimmed.isEmpty)
                Button("取消", role: .cancel) {}
            }.confirmationDialog(
                "删除“\(remove?.title.string ?? "")”及其会话记录？",
                isPresented: .init(get: { remove != nil }, set: { if !$0 { remove = nil } }), titleVisibility: .visible,
                presenting: remove
            ) { item in
                Button("删除", role: .destructive) { change(item.id, nil) }
            }
    }

    func change(_ id: String, _ name: String?) {
        Task {
            do {
                let path = "/haivos/conversations/" + id.escaped
                if !device.isEmpty {
                    var fields = ["conversation_id": id]
                    if let name { fields["title"] = name }
                    _ = try await session.api.relay(
                        device, name == nil ? "delete-conversation" : "rename-conversation", fields)
                } else if let name {
                    try await session.api.call(path + "/rename", ["title": name])
                } else {
                    try await session.api.call(path, method: "DELETE")
                }
                if name == nil { session.history.remove(Room(channel: channel, id: id)) }
                await load()
            } catch { self.error = error.localizedDescription }
        }
    }
    func load() async {
        defer { loading = false }
        do {
            if device.isEmpty {
                rows = try await session.api.call("/haivos/conversations").rows()
            } else {
                rows = try await session.api.relay(device, "conversations").rows()
            }
            error = ""
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

struct Projects: View {
    @Environment(Session.self) var session
    @State var creating = false
    @State private var importing = false
    @State private var name = ""
    @State private var error = ""
    @State private var rows = [JSON]()
    @State private var query = ""
    @State private var busy = false
    var body: some View {
        List {
            if !error.isEmpty { Notice(error) }
            if busy { ProgressView() }
            Button("从 GitHub 导入", systemImage: "arrow.down.circle") { importing = true }
            ForEach(rows.filter { query.isEmpty || $0.name.string.localizedCaseInsensitiveContains(query) }) { row in
                NavigationLink {
                    Directory(project: row.id, title: row.name.string)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(row.name.string, systemImage: "folder.fill")
                        if !row.source.missing {
                            Text(
                                row.source.full_name.string + " · " + row.source.branch.string + " · "
                                    + statusName(row.source.status.string)
                            ).font(.caption).foregroundStyle(Color.subtext)
                            Notice(row.source.error.string)
                        }
                    }
                }.disabled(!row.source.missing && row.source.status.string != "ready")
                if ["failed", "interrupted"].contains(row.source.status.string) {
                    Button("重试导入 " + row.name.string) {
                        Task {
                            do {
                                try await session.api.call(
                                    "/haivos/projects/" + row.id.escaped + "/source/retry",
                                    ["request_id": identifier(), "expected_revision": row.source.revision.number])
                                await load()
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                }
            }
            if !busy && rows.isEmpty { Text("还没有项目，点右上角新建。").foregroundStyle(Color.subtext) }
        }.navigationTitle("项目").searchable(text: $query)
            .toolbar { Button("新建", systemImage: "plus") { creating = true }.disabled(busy) }
            .sheet(isPresented: $importing, onDismiss: { Task { await load() } }) { ImportRepository() }
            .alert("新建云端项目", isPresented: $creating) {
                TextField("项目名称", text: $name)
                Button("新建") { Task { await load(create: true) } }.disabled(name.trimmed.isEmpty)
                Button("取消", role: .cancel) {}
            }.task { await load() }.refreshable { await load() }
            .task(id: rows.contains { ["accepted", "cloning", "preparing"].contains($0.source.status.string) }) {
                while rows.contains(where: { ["accepted", "cloning", "preparing"].contains($0.source.status.string) })
                    && !Task.isCancelled
                {
                    do { try await Task.sleep(for: .seconds(4)) } catch { break }
                    await load()
                }
            }
    }
    func load(create: Bool = false) async {
        busy = true
        defer { busy = false }
        do {
            if create {
                try await session.api.call(
                    "/haivos/projects", ["name": name.trimmed, "mode": "new", "user_id": "default"])
                name = ""
            }
            rows = try await session.api.call("/haivos/projects").rows()
            error = ""
        } catch { self.error = error.localizedDescription }
    }
}

private struct MessageHits: View {
    let query: String
    let allowed: Set<String>?
    @Environment(Session.self) private var session
    @State private var hits = [JSON]()
    @State private var last = ""
    @State private var error = ""
    var body: some View {
        Section("消息内容") {
            if query.unicodeScalars.count > 200 {
                Text("全文搜索最多支持 200 个字符。").foregroundStyle(Color.subtext)
            } else if last != query {
                ProgressView()
            } else if !error.isEmpty {
                Notice(error)
            } else {
                let matches = hits.filter { allowed?.contains($0.conversation_id.string) ?? true }
                if matches.isEmpty { Text("未找到相关消息").foregroundStyle(Color.subtext) }
                ForEach(Array(matches.enumerated()), id: \.offset) { _, hit in
                    NavigationLink {
                        Chat(
                            room: Room(channel: .cloud, id: hit.conversation_id.string, title: hit.title.string),
                            anchor: hit.message_id.string)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(hit.title.string.or("新会话")).font(.subheadline.weight(.semibold))
                            Text(verbatim: hit.excerpt.string).font(.callout).foregroundStyle(Color.subtext).lineLimit(
                                4)
                        }.padding(.vertical, 3)
                    }
                }
            }
        }.task(id: query) {
            guard (2...200).contains(query.unicodeScalars.count) else { return }
            do {
                try await Task.sleep(for: .milliseconds(380))
                let answer = try await session.api.call("/haivos/conversations/message-search?q=" + query.escaped)
                    .rows()
                try Task.checkCancellation()
                hits = answer.filter { !$0.conversation_id.string.isEmpty && !$0.message_id.string.isEmpty }
                error = ""
                last = query
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                    last = query
                }
            }
        }
    }
}
