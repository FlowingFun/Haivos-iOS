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
            .background { GlassCanvas() }
            .safeAreaInset(edge: .bottom, spacing: 0) { dock }
            .refreshable { await load() }
            .sensoryFeedback(.selection, trigger: filter)
            .sensoryFeedback(.selection, trigger: session.pins)
            .task(id: phase) {
                while phase == .active && !Task.isCancelled {
                    await load()
                    do { try await Task.sleep(for: .seconds(active == 0 ? 30 : 8)) } catch { break }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $target) { Chat(room: $0) }
            .navigationDestination(isPresented: $showNew) {
                if let submitted { Chat(continuing: submitted) }
            }
            .appSheet(isPresented: $options, onDismiss: { compose.save() }) { ModelOptions(model: compose) }
            .onAppear { prepare() }
            #if DEBUG
                .task {
                    if ["picker", "pickerDark"].contains(ProcessInfo.processInfo.environment["GALLERY"] ?? "") {
                        try? await Task.sleep(for: .milliseconds(800))
                        options = true
                        Gallery.settled = true
                    } else if ProcessInfo.processInfo.environment["GALLERY"] == "homeKeyboard" {
                        do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
                        suggest("帮我调研以下主题，列出对比和参考来源：")
                        Gallery.settled = true
                    } else if ProcessInfo.processInfo.environment["GALLERY"] == "composeDark" {
                        compose.draft.text = "帮我调研以下主题，列出对比和参考来源："
                        Gallery.settled = true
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
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 0) {
                    if !error.isEmpty { Notice(error).padding(.top) }
                    if loading { ProgressView().padding().frame(maxWidth: .infinity) }
                    if !loading || !projects.isEmpty { projectShelf }
                    recent
                }.padding(.horizontal, 21).padding(.bottom, 26).frame(maxWidth: 790)
            }.frame(maxWidth: .infinity)
        }
    }

    private var projectShelf: some View {
        VStack(spacing: 9) {
            HStack(spacing: 2) {
                Text("项目").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                NavigationLink {
                    Projects(creating: true)
                } label: {
                    Image(systemName: "plus").font(.body.weight(.medium)).frame(width: 44, height: 44)
                }.buttonStyle(GlassTile(radius: 22)).padding(.trailing, 9).accessibilityLabel("新建项目")
                NavigationLink {
                    Projects()
                } label: {
                    moreLabel("全部")
                }.accessibilityLabel("所有项目")
            }
            if projects.isEmpty {
                NavigationLink {
                    Projects(creating: true)
                } label: {
                    Label("创建第一个项目", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity, minHeight: 58)
                }.buttonStyle(GlassTile(radius: 20))
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 11) {
                        ForEach(projects) { item in
                            NavigationLink {
                                if item.source.missing || item.source.status.string == "ready" {
                                    Directory(project: item.id, title: item.name.string)
                                } else {
                                    Projects()
                                }
                            } label: {
                                ProjectCover(item: item, count: index.countByProject[item.id, default: 0])
                            }.buttonStyle(GlassTile(radius: 21))
                                .containerRelativeFrame(.horizontal, count: projects.count == 1 ? 1 : 2, spacing: 11)
                        }
                    }.scrollTargetLayout()
                }.scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
                    .scrollClipDisabled()
            }
        }.padding(.top, 14)
    }

    private func moreLabel(_ name: String) -> some View {
        HStack(spacing: 5) {
            Text(name).font(.subheadline)
            Image(systemName: "chevron.right").font(.caption2.bold())
        }.foregroundStyle(Color.subtext).frame(minWidth: 44, minHeight: 44)
    }

    private var recent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(filter ? "执行中" : "最近会话").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if filter || active > 0 {
                    Button {
                        filter.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(Color.positive).frame(width: 6, height: 6)
                            Text(filter ? "显示全部" : "\(active) 个执行中")
                        }.font(.caption.weight(.medium)).foregroundStyle(Color.positive)
                            .padding(.horizontal, 9).padding(.vertical, 6)
                            .glassPanel(16, interactive: true, tint: Color.positive.opacity(0.1))
                            .frame(minHeight: 44)
                    }
                }
                NavigationLink {
                    Directory()
                } label: {
                    moreLabel("全部")
                }
                .accessibilityLabel("所有会话")
            }
            let visible = filter ? index.running : index.recent(session.pins)
            if !loading && visible.isEmpty && error.isEmpty {
                StatePanel(title: "开始第一段会话", detail: "在下方输入任务，或从上方选择一个示例。", symbol: "text.bubble")
            }
            LazyVStack(spacing: 0) {
                ForEach(visible) { item in
                    Button {
                        typing = false
                        target = Room(
                            channel: .cloud, id: item.id, title: item.title.string, context: projectName(item))
                    } label: {
                        RoomRow(item: item, detail: projectName(item), pinned: session.pins.ids.contains(item.id))
                            .padding(.vertical, 11)
                    }.buttonStyle(GlassPress())
                        .contextMenu {
                            PinRoomButton(id: item.id)
                            Button("复制标题", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.title.string }
                        }
                        .accessibilityAction(named: session.pins.ids.contains(item.id) ? "取消置顶" : "置顶会话") {
                            session.togglePin(item.id)
                        }
                }
            }
        }.padding(.top, 19)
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
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                ChannelMark(channel: .cloud, size: 34)
                Text("Haivos").font(.title3.weight(.semibold)).tracking(-0.55).foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                NavigationLink {
                    Directory(focusSearch: true)
                } label: {
                    Image(systemName: "magnifyingglass").font(.body.weight(.medium)).frame(width: 44, height: 44)
                }.buttonStyle(GlassTile(radius: 22)).accessibilityLabel("搜索会话")
                NavigationLink {
                    Preferences()
                } label: {
                    AccountAvatar(size: 36).padding(4)
                }.buttonStyle(GlassTile(radius: 22)).accessibilityLabel("设置")
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(greeting + "，" + String(session.displayName.prefix(12)))
                    .font(.largeTitle.weight(.semibold)).tracking(-0.7).foregroundStyle(Color.ink).lineLimit(2)
                let today = Date.now
                HStack(spacing: 8) {
                    Text(today, format: .dateTime.month(.abbreviated).day())
                    Text(today, format: .dateTime.weekday(.wide))
                }.environment(\.locale, Locale(identifier: "zh_CN"))
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.subtext)
                    .accessibilityElement(children: .combine)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { quickActions }
                VStack(spacing: 8) { quickActions }
            }.font(.subheadline.weight(.medium)).buttonStyle(GlassTile(radius: 23))
                .disabled(compose.sending || !compose.draft.pending.isEmpty)
        }.padding(.horizontal, 21).padding(.top, 3).frame(maxWidth: 790)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var quickActions: some View {
        prompt("调研", "globe.asia.australia", "帮我调研以下主题，列出对比和参考来源：")
        prompt("整理", "doc.text", "整理以下材料，提炼结论和行动项：")
        prompt("计划", "checklist", "请制定一个分步骤的计划，目标是：")
    }

    private func prompt(_ label: String, _ symbol: String, _ text: String) -> some View {
        Button {
            suggest(text)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                Text(label)
            }.fixedSize(horizontal: true, vertical: false).frame(maxWidth: .infinity, minHeight: 46)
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

private struct ProjectCover: View {
    let item: JSON
    let count: Int
    private var tint: Color { item.source.missing ? .slate : .graphite }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: "folder.fill").symbolRenderingMode(.hierarchical)
                    .font(.system(size: 23)).foregroundStyle(tint)
                Spacer()
                if !item.source.missing { Image(systemName: "arrow.triangle.branch").foregroundStyle(tint) }
            }.padding(.bottom, 4)
            Text(item.name.string).font(.headline).lineLimit(1)
            Text(
                !item.source.missing && item.source.status.string != "ready"
                    ? statusName(item.source.status.string) : "\(count) 个会话"
            )
            .font(.caption).foregroundStyle(Color.subtext).lineLimit(1)
        }.padding(.horizontal, 16).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}

private struct PinRoomButton: View {
    @Environment(Session.self) private var session
    let id: String
    var body: some View {
        let pinned = session.pins.ids.contains(id)
        Button(pinned ? "取消置顶" : "置顶会话", systemImage: pinned ? "pin.slash" : "pin") {
            session.togglePin(id)
        }
    }
}

struct RoomRow: View {
    let item: JSON
    var detail = ""
    var pinned = false
    var query = ""
    var body: some View {
        HStack(spacing: 13) {
            if item.run_active.flag {
                ProgressView().tint(.positive).controlSize(.small)
                    .frame(width: 38, height: 38).background(Color.positive.opacity(0.09), in: Circle())
                    .accessibilityLabel("执行中")
            } else {
                Glyph(symbol: "text.bubble", color: .subtext, size: 38)
            }
            VStack(alignment: .leading, spacing: 5) {
                SearchMatchText(text: item.title.string.or("新会话"), query: query).font(.body.weight(.medium)).lineLimit(2).foregroundStyle(Color.ink)
                if !detail.isEmpty { SearchMatchText(text: detail, query: query).font(.footnote).foregroundStyle(Color.subtext).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if pinned {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(Color.slate).accessibilityLabel("已置顶")
            }
            if !item.shortDate.isEmpty {
                Text(item.shortDate).font(.caption).foregroundStyle(Color.quiet).lineLimit(1)
            }
        }.frame(minHeight: 40).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

struct Directory: View {
    @Environment(Session.self) var session
    var project = ""
    var title = "所有会话"
    var device = ""
    var focusSearch = false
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
    private var globalSearch: Bool { device.isEmpty && project.isEmpty }
    private var term: String { query.trimmed }
    private var searchesMessages: Bool { device.isEmpty && term.unicodeScalars.count >= 2 }
    private var recent: some View {
        Section {
            ForEach(session.recentSearches.terms, id: \.self) { word in
                HStack {
                    Button { query = word } label: {
                        Label(word, systemImage: "clock").lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    Button { session.recentSearches.remove(word) } label: {
                        Image(systemName: "xmark").font(.footnote).foregroundStyle(Color.subtext)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("移除搜索“\(word)”")
                }.buttonStyle(.plain)
            }
        } header: {
            HStack {
                Text("最近搜索")
                Spacer()
                Button("清空") { session.recentSearches = RecentSearches() }
                    .accessibilityLabel("清空最近搜索")
            }
        }
    }
    var projectTitle: String { updatedName.or(title) }
    var channel: Channel { device.isEmpty ? .cloud : .computer(device) }
    var body: some View {
        GlassList {
            if !error.isEmpty {
                Notice(error)
                Button("重新加载", systemImage: "arrow.clockwise") { Task { await load() } }
            }
            if globalSearch && focusSearch && term.isEmpty && !session.recentSearches.terms.isEmpty { recent }
            if !device.isEmpty && !project.isEmpty { BranchPicker(device: device, project: project) }
            if device.isEmpty && query.trimmed.isEmpty {
                NavigationLink {
                    Chat(room: Room(channel: .cloud, project: project, context: project.isEmpty ? "" : projectTitle))
                } label: {
                    Label("新建会话", systemImage: "square.and.pencil").foregroundStyle(Color.brand)
                }
            }
            if !project.isEmpty && device.isEmpty && term.isEmpty {
                NavigationLink {
                    ProjectBranches(project: project, name: projectTitle)
                } label: {
                    Label("分支与工作树", systemImage: "arrow.triangle.branch")
                }
            }
            if loading { ProgressView() }
            let results = rows.filter {
                (project.isEmpty || $0.project_id.string == project)
                    && (term.isEmpty
                        || ($0.title.string.localizedCaseInsensitiveContains(term) || $0.project_name.string.localizedCaseInsensitiveContains(term)))
            }
            if results.isEmpty && !loading && error.isEmpty {
                if term.isEmpty {
                    StatePanel(
                        title: "还没有会话", detail: device.isEmpty ? "新建会话后，记录会保存在这里。" : "请先在电脑端新建会话。",
                        symbol: "text.bubble")
                } else if !searchesMessages {
                    StatePanel(title: "没有匹配的会话", detail: device.isEmpty ? "输入至少两个字符可搜索消息内容。" : "换个关键词试试。", symbol: "magnifyingglass")
                }
            }
            ForEach(HistorySection.group(results, pinned: device.isEmpty ? session.pins : RoomPins(), searching: !query.trimmed.isEmpty)) { section in
                Section(section.title) {
                    ForEach(section.rows) { row in roomLink(row) }
                }
            }
            if searchesMessages {
                MessageHits(
                    query: term, hasTitles: !results.isEmpty,
                    allowed: project.isEmpty ? nil : Set(rows.filter { $0.project_id.string == project }.map(\.id)))
            }
        }.navigationTitle(projectTitle)
        .safeAreaInset(edge: .top, spacing: 0) {
            GlassSearchField(text: $query, prompt: device.isEmpty ? "搜索标题、项目或消息内容" : "搜索会话或项目", autofocus: focusSearch) {
                if globalSearch { session.recentSearches.submit(term) }
            }
        }
        .sensoryFeedback(.selection, trigger: session.pins)
        .toolbar {
            if !project.isEmpty && device.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("项目设置", systemImage: "slider.horizontal.3") { settings = true }
                }
            }
        }
        .appSheet(isPresented: $settings, onDismiss: { if removed { dismiss() } else { Task { await load() } } }) {
            ProjectSettings(id: project, title: $updatedName, removed: $removed)
        }
        .task { await load() }.refreshable { await load() }
        .appSheet(item: $move, onDismiss: { Task { await load() } }) { MoveRoom(item: $0, device: device) }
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

    private func roomLink(_ row: JSON) -> some View {
        NavigationLink {
            Chat(
                room: Room(
                    channel: channel, id: row.id, title: row.title.string,
                    context: device.isEmpty ? row.project_name.string : title))
        } label: {
            RoomRow(
                item: row, detail: project.isEmpty ? row.project_name.string : "",
                pinned: device.isEmpty && session.pins.ids.contains(row.id), query: term
            ).padding(.vertical, 4)
        }.contextMenu {
            if device.isEmpty { PinRoomButton(id: row.id) }
            Button("复制标题", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.title.string }
            if !row.run_active.flag {
                Button("重命名", systemImage: "pencil") { name = row.title.string; rename = row }
                if row.project_id.string.isEmpty {
                    Button("加入项目", systemImage: "folder.badge.plus") { move = row }
                }
                Divider()
                Button("删除会话", systemImage: "trash", role: .destructive) { remove = row }
            }
        }.swipeActions(edge: .leading, allowsFullSwipe: false) {
            if device.isEmpty { PinRoomButton(id: row.id).tint(.slate) }
        }.swipeActions(allowsFullSwipe: false) {
            if !row.run_active.flag {
                Button("删除", role: .destructive) { remove = row }
                if row.project_id.string.isEmpty {
                    Button("加入项目") { move = row }.tint(.slate)
                }
                Button("改名") {
                    name = row.title.string
                    rename = row
                }.tint(.brand)
            }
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
                if name == nil {
                    session.history.remove(Room(channel: channel, id: id))
                    if device.isEmpty && session.pins.ids.contains(id) { session.togglePin(id) }
                }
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
        GlassList {
            if !error.isEmpty { Notice(error) }
            if busy { ProgressView() }
            Button {
                importing = true
            } label: {
                FeatureRow(title: "从 GitHub 导入", detail: "选择仓库与分支", icon: "arrow.down.circle", tint: .ink)
            }
            Section("我的项目") {
                ForEach(rows.filter { query.isEmpty || $0.name.string.localizedCaseInsensitiveContains(query) }) {
                    row in
                    NavigationLink {
                        Directory(project: row.id, title: row.name.string)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            FeatureRow(
                                title: row.name.string,
                                detail: row.source.missing ? "云端项目" : row.source.full_name.string, icon: "folder.fill")
                            if !row.source.missing {
                                Text(
                                    row.source.branch.string + " · "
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
                if !busy && rows.isEmpty {
                    StatePanel(title: "还没有项目", detail: "点右上角的加号创建项目，或导入已有仓库。", symbol: "folder.badge.plus")
                } else if !busy && !query.isEmpty
                    && !rows.contains(where: { $0.name.string.localizedCaseInsensitiveContains(query) })
                {
                    ContentUnavailableView.search(text: query)
                }
            }
        }.navigationTitle("项目").searchable(text: $query, prompt: "搜索项目")
            .toolbar { Button("新建", systemImage: "plus") { creating = true }.disabled(busy) }
            .appSheet(isPresented: $importing, onDismiss: { Task { await load() } }) { ImportRepository() }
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
    let hasTitles: Bool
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
                if matches.isEmpty {
                    Text(hasTitles ? "未找到相关消息" : "没有匹配的会话或消息，换个关键词试试。").foregroundStyle(Color.subtext)
                }
                ForEach(Array(matches.enumerated()), id: \.offset) { _, hit in
                    NavigationLink {
                        Chat(
                            room: Room(channel: .cloud, id: hit.conversation_id.string, title: hit.title.string),
                            anchor: hit.message_id.string)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            SearchMatchText(text: hit.title.string.or("新会话"), query: query).font(.subheadline.weight(.semibold))
                            SearchMatchText(text: hit.excerpt.string, query: query).font(.callout).foregroundStyle(Color.subtext).lineLimit(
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
