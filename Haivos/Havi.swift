import SwiftUI

struct HaviHeaderButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.medium)).foregroundStyle(Color.ink)
            .frame(width: 42, height: 42).contentShape(Circle())
            .floatingLens().opacity(configuration.isPressed ? 0.75 : 1)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

struct HaviHub: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Session.self) var session
    @State private var boot = JSON()
    @State private var loadGeneration = 0
    @State private var error = ""
    @State private var creating = false
    @State private var rename: JSON?
    @State private var remove: JSON?
    @State private var name = ""
    @State private var room: Room?
    @State private var pendingTopic: Room?
    @State private var shortcut: InventoryMode?
    @State private var busy = false
    @State private var more = [JSON]()
    @State private var cursor = ""
    @State private var paging = false
    @State private var paged = false
    @State private var topicRevision = 0
    @Environment(\.scenePhase) var phase
    @State private var main: ChatModel?
    @State private var showingTopics = false
    @State private var topicQuery = ""

    var body: some View {
        Group {
            if let main {
                Chat(continuing: main, tabRoot: true, haviTopics: { showingTopics = true })
                    .environment(\.pauseHaviPortrait, showingTopics)
                    .appSheet(isPresented: $showingTopics, onDismiss: {
                        if let pendingTopic {
                            room = pendingTopic
                            self.pendingTopic = nil
                        }
                        shortcut = nil
                        topicQuery = ""
                    }) {
                        NavigationStack {
                            panel.toolbar { ToolbarItem(placement: .topBarLeading) { SheetClose() } }
                        }
                    }
            } else if !boot.missing {
                panel
            } else if !error.isEmpty {
                VStack {
                    Notice(error)
                    Button("重试") { Task { await start() } }.glassButton()
                }.padding()
            } else {
                PageLoading()
            }
        }
        .navigationDestination(item: $room) { Chat(room: $0) }
        .task(id: phase) {
            if phase == .active && main == nil { await start() }
        }
        #if DEBUG
        .onChange(of: main != nil) {
            if main != nil && ProcessInfo.processInfo.environment["GALLERY"] == "haviTopics" {
                showingTopics = true
            }
        }
        #endif
    }

    private func enterTopic(_ destination: Room) {
        // A topic is a chat in the Havi stack. Close the picker before
        // pushing so Back always returns to the actual main conversation.
        if showingTopics {
            pendingTopic = destination
            showingTopics = false
        } else if main == nil {
            room = destination
        }
    }

    private func start() async {
        error = ""
        do {
            let snapshot = try await session.api.call("/havi/bootstrap")
            try Task.checkCancellation()
            let id = snapshot.main_conversation_id.string
            guard !id.isEmpty else { boot = snapshot; return }
            let model = ChatModel(room: Room(channel: .havi, id: id, title: "Havi"), initial: "")
            model.initialHaviBoot = snapshot
            boot = snapshot
            main = model
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private var panel: some View {
        GlassList(loading: boot.missing && error.isEmpty) {
            if !error.isEmpty { Notice(error) }
            let pending = boot.attention.items.filter { $0.status.string == "pending" && $0.kind.string != "memory" }
            if !pending.isEmpty {
                Section("等待你处理") {
                    DecisionInbox(items: pending, busy: busy, warning: error,
                                  refresh: { Task { await load(keepPage: true) } }) { item, result in
                        action {
                            try await session.api.haviResponse(item, result)
                            main?.reload += 1
                        }
                    }
                }
            }
            topicsSection
        }.navigationTitle("话题").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $topicQuery, prompt: "搜索话题")
            .contentMargins(.top, 0, for: .scrollContent)
            .navigationDestination(item: $shortcut) { mode in
                // A full-screen activity cover owns its own navigation. Only a
                // push directly in the workspace can hide the workspace strip.
                Inventory(mode: mode)
                    .preference(key: HideWorkspaceTabs.self, value: mode == .activity && !showingTopics)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button("活动", systemImage: "clock") { shortcut = .activity }
                        Button("长期委托", systemImage: "arrow.triangle.2.circlepath") { shortcut = .commitments }
                        Button("成果", systemImage: "tray.full") { shortcut = .results }
                    } label: {
                        Label("话题选项", systemImage: "ellipsis")
                    }
                    NavigationLink {
                        Reports(boot: boot)
                    } label: {
                        let count = boot.read_states.items.reduce(0) { $0 + $1.unread_count.number }
                        Image(systemName: "bell").overlay(alignment: .topTrailing) {
                            if count > 0 { Circle().fill(.red).frame(width: 8, height: 8).offset(x: 2, y: -1) }
                        }.accessibilityLabel("进展通知，未读 \(count) 条")
                    }.disabled(boot.missing)
                }
            }
            .refreshable { await load() }
            .task(id: phase) {
                while phase == .active && !Task.isCancelled {
                    await load(keepPage: true)
                    do { try await Task.sleep(for: .seconds(20)) } catch { break }
                }
            }
            .alert(
                "修改话题", isPresented: .init(get: { rename != nil }, set: { if !$0 { rename = nil } }), presenting: rename
            ) { topic in
                TextField("话题名称", text: $name)
                Button("保存") {
                    action {
                        try await session.api.call(
                            "/havi/conversations/" + topic.id.escaped,
                            ["title": name.trimmed, "expected_version": topic.version.number], method: "PATCH")
                        name = ""
                    }
                }.disabled(name.trimmed.isEmpty)
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog(
                "删除话题及其中的消息？", isPresented: .init(get: { remove != nil }, set: { if !$0 { remove = nil } }),
                titleVisibility: .visible, presenting: remove
            ) { topic in
                Button("删除", role: .destructive) {
                    action {
                        try await session.api.call(
                            "/havi/conversations/" + topic.id.escaped, ["expected_version": topic.version.number],
                            method: "DELETE")
                    }
                }
            }
            .alert("新话题", isPresented: $creating) {
                TextField("话题名称", text: $name)
                Button("创建") {
                    action {
                        let result = try await session.api.call(
                            "/havi/conversations", ["title": name.trimmed, "client_request_id": identifier()])
                        enterTopic(Room(channel: .havi, id: result.id, title: result.title.string))
                        name = ""
                    }
                }.disabled(name.trimmed.isEmpty)
                Button("取消", role: .cancel) {}
            }
    }

    @ViewBuilder private func topicRow(_ topic: JSON) -> some View {
        Button {
            enterTopic(Room(channel: .havi, id: topic.id, title: topic.title.string))
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bubble.left").font(.system(size: 19))
                    .foregroundStyle(Color.subtext).frame(width: 24, height: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    SearchMatchText(text: topic.title.string.or("新话题"), query: topicQuery)
                        .interfaceText(.row).foregroundStyle(Color.ink).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    if !topic.shortDate.isEmpty {
                        Text(topic.shortDate).interfaceText(.time).foregroundStyle(Color.quiet)
                    }
                }
            }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("havi-topic-\(topic.id)")
        .contextMenu {
            Button("修改名称") {
                name = topic.title.string
                rename = topic
            }
            Button("删除", role: .destructive) { remove = topic }
        }
        .swipeActions(allowsFullSwipe: false) {
            Button("归档") {
                action {
                    try await session.api.call(
                        "/havi/conversations/" + topic.id.escaped + "/actions",
                        ["expected_version": topic.version.number, "action": "archive"])
                }
            }.tint(.brand)
        }
    }

    @ViewBuilder private var topicsSection: some View {
        Section {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button {
                    name = ""
                    creating = true
                } label: {
                    Label("新建话题", systemImage: "plus.circle.fill").frame(minHeight: 44)
                }.disabled(busy || boot.missing)
                if !typeSize.isAccessibilitySize { Spacer() }
                Button { shortcut = .archived } label: {
                    Label("已归档", systemImage: "archivebox").font(.subheadline)
                        .foregroundStyle(Color.subtext).frame(minHeight: 44)
                }
            }.buttonStyle(GlassPress()).padding(.vertical, 2)
            let search = ListSearch(topicQuery)
            let topics = (boot.conversations.items + more).filter {
                $0.kind.string == "topic" && $0.archived_at.missing && search.matches($0.title.string)
            }
            ForEach(topics) { topic in topicRow(topic) }
            if topics.isEmpty && !search.term.isEmpty {
                ContentUnavailableView.search(text: topicQuery)
            }
            if !cursor.isEmpty {
                Button(paging ? "正在读取…" : "更多话题") {
                    guard !paging, !busy else { return }
                    paging = true
                    let request = cursor
                    let revision = topicRevision
                    let api = session.api
                    Task {
                        defer { if revision == topicRevision { paging = false } }
                        do {
                            let page = try await api.call("/havi/conversations?archived=false&before=" + request.escaped)
                            guard revision == topicRevision, request == cursor else { return }
                            let known = Set(boot.conversations.items.map(\.id))
                            let additions = HaviPages.additions(page.topics.items, after: more, excluding: known)
                            more += additions
                            cursor = page.next_before.string == request ? "" : page.next_before.string
                            paged = true
                            error = ""
                        } catch { if revision == topicRevision { self.error = error.localizedDescription } }
                    }
                }.glassButton().disabled(paging || busy)
            }

        }
    }

    func action(_ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await work()
                await load()
            } catch { self.error = error.localizedDescription }
        }
    }
    func load(keepPage: Bool = false) async {
        if !keepPage { topicRevision += 1; paging = false }
        loadGeneration += 1
        let ticket = loadGeneration
        do {
            let api = session.api
            let fetchTopics = !paging && !(keepPage && paged)
            async let conversations: JSON? = fetchTopics ? try? api.call("/havi/conversations?archived=false") : nil
            let result = try await api.call("/havi/bootstrap")
            guard !Task.isCancelled && ticket == loadGeneration else { return }
            boot = result
            main?.updateHaviBadge(result)
            error = ""
            let known = Set(result.conversations.items.map(\.id))
            more.removeAll { known.contains($0.id) }
            if paging || (keepPage && paged) { return }
            if let topics = await conversations {
                try Task.checkCancellation()
                guard ticket == loadGeneration, !paging, !(keepPage && paged) else { return }
                more = HaviPages.additions(topics.topics.items, after: [], excluding: known)
                cursor = topics.next_before.string
                paged = false
            }
        } catch { if ticket == loadGeneration && !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

enum InventoryMode: String, Hashable {
    case activity = "活动"
    case results = "成果"
    case commitments = "长期委托"
    case books = "工作簿"
    case archived = "已归档"
}

private struct HaviActivityRow: View {
    var item: HaviActivity
    let query: String
    @Environment(\.dynamicTypeSize) private var type

    private var badge: (String, Color) {
        if item.state == .attention { return ("💬", .gray) }
        if item.scheduled { return ("🔔", .orange) }
        if item.source == .workbook { return ("📊", .green) }
        if !item.row.artifact_id.string.isEmpty { return ("📄", .blue) }
        if item.state == .running { return ("⚡️", .orange) }
        return ("🛠️", .gray)
    }

    private var summary: Text {
        let date = item.row.shortDate
        let status = statusName(item.row.status.string)
        let fallback = [status, date].filter { !$0.isEmpty }.joined(separator: " · ")
        if item.state == .attention {
            let tail = item.detail.or(date)
            let label = Text("需要关注").foregroundColor(Color.adaptive(0xad4604, 0xffac69))
            return Text("\(label)\(tail.isEmpty ? "" : " · " + tail)")
        }
        return Text(verbatim: item.detail.or(fallback))
    }

    var body: some View {
        HStack(alignment: type.isAccessibilitySize ? .top : .center, spacing: 15) {
            VStack(alignment: .leading, spacing: 8) {
                SearchMatchText(text: item.title, query: query)
                    .font(.body.weight(.medium)).foregroundStyle(Color.ink)
                    .lineLimit(type.isAccessibilitySize ? nil : 1)
                summary.font(.body).lineSpacing(4).foregroundStyle(Color.quiet)
                    .lineLimit(type.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            Text(verbatim: badge.0).font(.system(size: 23))
                .frame(width: 43, height: 43)
                .background(badge.1.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
        }.padding(.vertical, 22).frame(minHeight: 104).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}

private struct HaviActivitySection: View {
    let section: HaviActivity.Section
    let items: [HaviActivity]
    let query: String
    @State private var expanded = true
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        if !items.isEmpty {
            Button {
                withAnimation(reduced ? nil : .snappy(duration: 0.22)) { expanded.toggle() }
            } label: {
                HStack(spacing: 9) {
                    Text(section.rawValue).font(.body.weight(.medium))
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                        .accessibilityHidden(true)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                }.foregroundStyle(Color.quiet).frame(minHeight: 44)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.accessibilityAddTraits(.isHeader)
                .accessibilityValue(expanded ? "已展开" : "已折叠")
                .accessibilityIdentifier("havi-group-\(section.rawValue)")
                .padding(.top, 15)
            if expanded {
                ForEach(items) { item in
                    NavigationLink {
                        switch item.source {
                        case .request:
                            Chat(room: Room(channel: .workbook, id: item.row.conversation_id.string,
                                            title: item.row.conversation_title.string))
                        case .work, .workbook:
                            WorkDetail(row: item.row, book: item.source == .workbook)
                        }
                    } label: {
                        HaviActivityRow(item: item, query: query)
                    }.accessibilityIdentifier("havi-\(item.id)")
                    if item.id != items.last?.id { Divider() }
                }
            }
        }
    }
}

struct Inventory: View {
    @Environment(Session.self) var session
    let mode: InventoryMode
    @State private var searching = false
    @State private var entries = [JSON]()
    @State private var generation = 0
    @State private var workspace = JSON()
    @State private var error = ""
    @State private var query = ""
    @State private var filter = 0
    @State private var loading = true
    @State private var hideScheduled = false
    @State private var compose = false
    @State private var next = ""
    @State private var restoring: String?
    var body: some View {
        Group {
            if mode == .activity { activity } else { inventoryList }
        }
        .appSheet(isPresented: $compose, onDismiss: { Task { await load() } }) {
            HaviAssignment(recurring: mode == .commitments)
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private var activityHeader: some View {
        ZStack(alignment: .top) {
            HStack {
                SheetClose().accessibilityIdentifier("havi-activity-close")
                Spacer()
                Menu {
                    Button("新建任务", systemImage: "plus") { compose = true }
                    Button(searching ? "结束搜索" : "搜索活动", systemImage: "magnifyingglass") {
                        searching.toggle()
                        if !searching { query = "" }
                    }
                    Picker("筛选", selection: $filter) {
                        Text("全部").tag(0)
                        Text("进行中").tag(1)
                        Text("待处理").tag(2)
                        Text("已完成").tag(3)
                    }
                    Toggle("隐藏定时任务", isOn: $hideScheduled)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 42, height: 42)
                        .accessibilityLabel("活动操作")
                }
            }.buttonStyle(HaviHeaderButton()).padding(.horizontal, 16)
            VStack(spacing: 6) {
                HaviPortrait(size: 64).padding(.top, -4)
                Text("Havi").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("havi-activity-list")
            }
        }
    }

    private var activity: some View {
        let search = ListSearch(query)
        let all = workspace.workbook_requests.items.map { HaviActivity($0, source: .request) }
            + workspace.tasks.items.map { HaviActivity($0, source: .workbook) }
            + entries.map { HaviActivity($0, source: .work) }
        let rows = all.filter {
            (!hideScheduled || !$0.scheduled) && (filter == 0 || $0.state.filter == filter)
                && (search.matches($0.title) || search.matches($0.detail) || search.matches($0.row.content.string)
                    || search.matches($0.row.instruction.string) || search.matches($0.row.question.string))
        }
        let groups = Dictionary(grouping: rows, by: \.section)
        return VStack(spacing: 0) {
            activityHeader
            if searching { GlassSearchField(text: $query, prompt: "搜索活动", autofocus: true) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !error.isEmpty { Notice(error) }
                    if filter != 0 || hideScheduled {
                        Button("清除筛选", systemImage: "xmark.circle") {
                            filter = 0
                            hideScheduled = false
                        }.font(.subheadline).padding(.top)
                    }
                    ForEach(HaviActivity.Section.allCases, id: \.self) { section in
                        HaviActivitySection(section: section, items: groups[section] ?? [], query: search.term)
                    }
                    if rows.isEmpty && error.isEmpty {
                        if loading {
                            PageLoading()
                        } else if !search.term.isEmpty {
                            ContentUnavailableView.search(text: search.term)
                        } else {
                            Text(all.isEmpty ? "暂无活动" : "没有匹配的活动")
                                .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 48)
                        }
                    }
                    if !next.isEmpty {
                        Button("查看更多") { Task { await load(next) } }.glassButton().disabled(loading)
                    }
                }.buttonStyle(.plain).padding(.horizontal, 22).padding(.bottom, 24)
            }.scrollDismissesKeyboard(.interactively)
        }.background(Color.adaptive(0xefefef, 0x141414).ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
    }

    private var inventoryList: some View {
        let search = ListSearch(query)
        func matches(_ row: JSON) -> Bool {
            search.matches(row.title.string) || search.matches(row.content.string)
                || search.matches(row.instruction.string) || search.matches(row.question.string)
                || search.matches(row.conversation_title.string)
        }
        let visibleEntries = entries.filter(matches)
        let artifacts = workspace.artifacts.items.filter(matches)
        return GlassList(loading: loading && entries.isEmpty && workspace.missing, placeholder: true) {
            if !error.isEmpty { Notice(error) }
            if mode == .books {
                NavigationLink {
                    Chat(room: Room(channel: .workbook))
                } label: {
                    FeatureRow(title: "新建工作簿会话", icon: "plus.circle", tint: .positive)
                }
            }
            if mode == .results {
                ForEach(artifacts) { item in
                    NavigationLink(item.title.string) {
                        ResultPage(
                            id: item.id, version: item.latest_version_id.string, title: item.title.string, book: true)
                    }
                }
            }
            ForEach(visibleEntries) { item in
                switch mode {
                case .books:
                    NavigationLink(item.title.string.or("工作簿")) {
                        Chat(room: Room(channel: .workbook, id: item.id, title: item.title.string))
                    }
                case .activity: EmptyView()
                case .results:
                    NavigationLink(item.title.string) {
                        ResultPage(id: item.id, version: item.latest_version.id, title: item.title.string, book: false)
                    }
                case .commitments:
                    NavigationLink {
                        Commitment(row: item)
                    } label: {
                        InventoryLabel(row: item, title: item.title.string, query: search.term)
                    }
                case .archived:
                    HStack(spacing: 12) {
                        SearchMatchText(text: item.title.string.or("未命名话题"), query: search.term)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Button { restore(item) } label: {
                            ZStack {
                                Text("恢复").opacity(restoring == item.id ? 0 : 1)
                                if restoring == item.id { ProgressView().controlSize(.small) }
                            }.frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(GlassPress())
                        .accessibilityLabel(restoring == item.id ? "正在恢复" : "恢复话题")
                        .disabled(restoring != nil || loading)
                    }
                }
            }
            if !next.isEmpty { Button("查看更多") { Task { await load(next) } }.glassButton().disabled(loading || restoring != nil) }
            if !loading && error.isEmpty && visibleEntries.isEmpty
                && (mode != .results || artifacts.isEmpty) {
                if !query.trimmed.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    StatePanel(title: "暂无" + mode.rawValue, detail: "", havi: true)
                }
            }
        }.navigationTitle(mode.rawValue).searchable(text: $query)
            .toolbar {
                if mode == .commitments {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("新建", systemImage: "plus") { compose = true }
                    }
                }
            }
    }

    private func restore(_ item: JSON) {
        guard restoring == nil, !loading else { return }
        restoring = item.id
        Task {
            defer { restoring = nil }
            do {
                try await session.api.call(
                    "/havi/conversations/" + item.id.escaped + "/actions",
                    ["action": "restore", "expected_version": item.version.number])
                // Keep the current page and scroll position after a successful restore.
                entries.removeAll { $0.id == item.id }
                error = ""
            } catch { self.error = error.localizedDescription }
        }
    }

    func load(_ cursor: String = "") async {
        guard restoring == nil else { return }
        generation += 1
        let ticket = generation
        loading = true
        defer { if generation == ticket { loading = false } }
        do {
            let api = session.api
            let suffix = cursor.isEmpty ? "" : "&before=" + cursor.escaped
            var rows = [JSON]()
            var after = ""
            let includeBooks = cursor.isEmpty && (mode == .activity || mode == .results)
            async let books: JSON? = includeBooks ? try? api.call("/assistant/bootstrap") : nil
            switch mode {
            case .books:
                rows = try await api.call(
                    "/assistant/conversations" + (cursor.isEmpty ? "" : "?before=" + cursor.escaped)
                ).rows()
                if rows.count == 30 { after = rows.last?.id ?? "" }
            case .activity:
                rows = try await api.call("/havi/work-tasks?limit=50" + suffix).rows()
                if rows.count == 50 { after = String(rows.map { $0.sequence.number }.min() ?? 0) }
            case .results:
                let page = try await api.call("/havi/artifacts?limit=50" + suffix)
                rows = page.itemsFromPage
                after = page.next_before.string
            case .commitments:
                rows = try await api.call("/havi/commitments?limit=50" + suffix).rows()
                if rows.count == 50 { after = rows.last?.id ?? "" }
            case .archived:
                let page = try await api.call("/havi/conversations?archived=true" + suffix)
                rows = page.topics.items
                after = page.next_before.string
            }
            let snapshot = await books
            guard ticket == generation && !Task.isCancelled else { return }
            if let snapshot { workspace = snapshot }
            let previous = cursor.isEmpty ? [] : entries
            entries = previous + HaviPages.additions(rows, after: previous)
            next = after == cursor ? "" : after
            error = ""
        } catch { if generation == ticket && !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

struct InventoryLabel: View {
    let row: JSON
    let title: String
    var query = ""
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let status = row.status.string
        let tint = StatusPill(status: status).tint
        let date = row.shortDate
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(tint)
                .frame(width: 24, height: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                SearchMatchText(text: title.or("任务"), query: query)
                    .interfaceText(.row).foregroundStyle(Color.ink).lineLimit(type.isAccessibilitySize ? nil : 3)
                let stacked = type.isAccessibilitySize
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text(statusName(status)).foregroundStyle(tint)
                    if !stacked { Spacer() }
                    if !date.isEmpty { Text(date).foregroundStyle(Color.quiet) }
                }.interfaceText(.metadata)
            }
        }.padding(.vertical, 4).accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch ActivityState(rawStatus: row.status.string) {
        case .completed: "checkmark.circle.fill"
        case .stopped: "xmark.circle"
        case .attention: "exclamationmark.circle"
        case .running: "circle.dotted"
        case .other: "circle"
        }
    }
}

struct WorkDetail: View {
    @Environment(\.scenePhase) private var phase
    @State private var revision = 0
    @Environment(Session.self) var session
    @State var row: JSON
    var book = false
    @State private var error = ""
    @State private var busy = false
    var body: some View {
        GlassList {
            InventoryLabel(row: row, title: row.content.string.or(row.instruction.string))
            if !error.isEmpty { Notice(error) }
            AssistantReply(text: row.output.string, summary: row.source_summary)
            Notice(row.error.string.or(row.error_message.string))
            if !row.origin_conversation_id.string.isEmpty && !book {
                NavigationLink("来源会话") { Chat(room: Room(channel: .havi, id: row.origin_conversation_id.string)) }
            }
            if !row.artifact_id.string.isEmpty && row.outputs.items.isEmpty {
                NavigationLink("查看成果") {
                    ResultPage(
                        id: row.artifact_id.string, version: row.artifact_version_id.string, title: "任务成果", book: book)
                }
            }
            ForEach(row.outputs.items, id: \.key.string) { item in
                NavigationLink(item.key.string) {
                    ResultPage(
                        id: item.artifact_id.string, version: item.artifact_version_id.string, title: "任务成果", book: true
                    )
                }
            }
            if ["queued", "running", "waiting"].contains(row.status.string) {
                Button("停止任务", role: .destructive) { update("stop") }.glassButton().disabled(busy)
            } else if book && ["failed", "interrupted", "cancelled"].contains(row.status.string) {
                Button("重新执行") { update("retries") }.glassButton().disabled(busy)
            }
        }.navigationTitle("任务详情").task(id: "\(phase)-\(row.id)-\(revision)-\(busy)") {
            guard phase == .active, !busy else { return }
            while !Task.isCancelled {
                do {
                    try await read()
                    if ActivityState(rawStatus: row.status.string) != .running && row.status.string != "waiting" { return }
                    try await Task.sleep(for: .seconds(4))
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                    return
                }
            }
        }
    }
    func read() async throws {
        let snapshot = try await session.api.call((book ? "/assistant/tasks/" : "/havi/work-tasks/") + row.id.escaped)
        try Task.checkCancellation()
        row = snapshot
    }
    func update(_ action: String) {
        busy = true
        Task {
            defer { busy = false }
            do {
                if book {
                    try await session.api.call(
                        "/assistant/tasks/" + row.id.escaped + "/" + action, ["run_id": row.run_id.string],
                        key: identifier())
                } else {
                    try await session.api.call("/havi/work-tasks/" + row.id.escaped + "/actions", ["action": action])
                }
                error = ""
                revision += 1
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct ResultPage: View {
    @Environment(Session.self) var session
    let id: String
    let version: String
    let title: String
    let book: Bool
    @State private var result = JSON()
    @State private var content = ""
    @State private var instruction = ""
    @State private var error = ""
    @State private var busy = false
    @State private var info = ""
    var body: some View {
        GlassList(loading: result.missing && content.isEmpty && error.isEmpty) {
            if !error.isEmpty { Notice(error) }
            if book {
                if !result.file.id.isEmpty {
                    FileLink(file: result.file)
                    NavigationLink("版本历史") { VersionHistory(id: id, title: title, book: true) }
                    NavigationLink("写入文档") {
                        WriteDestination(artifact: id, version: version, filename: result.file.name.string)
                    }
                    LabeledContent("版本", value: String(result.version.number))
                    LabeledContent("已验证行数", value: String(result.verification.verified_rows.number))
                }
            } else if !content.isEmpty {
                AssistantReply(text: content, summary: result.latest_version.id == version ? result.latest_version.source_summary : JSON())
                NavigationLink {
                    VersionHistory(id: id, title: title)
                } label: {
                    Label("版本历史", systemImage: "clock.arrow.circlepath")
                }
                ShareLink(item: content)
                Button("复制 Markdown") { UIPasteboard.general.string = content }.glassButton()
                if result.latest_version.id == version {
                    Section("继续修改") {
                        TextField("说明修改要求", text: $instruction, axis: .vertical).glassInput()
                        Button("提交修改") { revise() }
                            .glassButton(primary: true).disabled(busy || instruction.trimmed.isEmpty)
                        if !info.isEmpty { Text(info) }
                    }
                }
            }
        }.navigationTitle(title).task {
            do {
                let path = (book ? "/assistant" : "/havi") + "/artifacts/" + id.escaped
                let url = path + "/versions/" + version.escaped
                if book {
                    result = try await session.api.call(url)
                } else {
                    let api = session.api
                    content = String(decoding: try await api.download(api.request(url + "/content")), as: UTF8.self)
                    result = try await api.call(path)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
    func revise() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let path = "/havi/work-tasks/" + result.latest_version.run_id.string.escaped
                let source = try await session.api.call(path)
                try await session.api.call(
                    path + "/revisions",
                    [
                        "client_request_id": identifier(), "base_version_id": version,
                        "instruction": instruction.trimmed,
                        "origin_conversation_id": source.origin_conversation_id.string.or(
                            source.conversation_id.string),
                        "model": source.model.string, "reasoning_effort": source.reasoning_effort.string,
                    ])
                info = "已提交，可在活动中查看进度。"
                instruction = ""
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct Commitment: View {
    @Environment(Session.self) var session
    @State var row: JSON
    @State private var runs = [JSON]()
    @State private var busy = false
    @State private var error = ""
    @State private var confirm = false
    var body: some View {
        GlassList {
            InventoryLabel(row: row, title: row.title.string)
            Text(row.spec.instruction.string)
            if !error.isEmpty { Notice(error) }
            if row.status.string == "active" {
                Button("暂停委托") { change("pause") }.glassButton()
                Button("立即执行") { change("run") }.glassButton(primary: true)
            }
            if row.status.string == "paused" { Button("恢复委托") { change("resume") }.glassButton() }
            if ["active", "paused"].contains(row.status.string) {
                Button("结束委托", role: .destructive) { confirm = true }.glassButton()
            }
            Section("执行记录") {
                ForEach(runs) { item in
                    NavigationLink {
                        WorkDetail(row: item)
                    } label: {
                        InventoryLabel(row: item, title: item.content.string)
                    }
                }
            }
        }.disabled(busy).navigationTitle("长期委托").task { await load() }
            .confirmationDialog("结束这项委托？", isPresented: $confirm) { Button("结束", role: .destructive) { change("end") } }
    }
    func change(_ action: String) { Task { await load(action) } }
    func load(_ action: String = "") async {
        busy = true
        defer { busy = false }
        do {
            let path = "/havi/commitments/" + row.id.escaped
            if !action.isEmpty {
                row = try await session.api.call(
                    path + "/actions",
                    ["action": action, "client_request_id": identifier(), "expected_version": row.version.number])
            }
            runs = try await session.api.call(path + "/runs?limit=50").rows()
        } catch { self.error = error.localizedDescription }
    }
}

struct HaviStage: View {
    let listening: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(spacing: 8) {
            HaviPortrait(size: listening ? 68 : 94, listening: listening, interactive: true)
                .padding(.bottom, 6)
            if !listening {
                Text("今天想聊点什么？").font(.title3.weight(.medium))
            }
        }
        .multilineTextAlignment(.center).padding(.horizontal, 20)
        .offset(y: listening || size.isAccessibilitySize ? 0 : -24)
        .animation(reduced ? nil : .snappy(duration: 0.28), value: listening)
    }
}

struct HaviAssignment: View {
    let recurring: Bool
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var content = ""
    @State private var schedule = "manual"
    @State private var planned = Date().addingTimeInterval(3600)
    @State private var cron = "0 9 * * 1-5"
    @State private var key = identifier()
    @State private var busy = false
    @State private var error = ""
    var body: some View {
        NavigationStack {
            GlassForm {
                if recurring { TextField("委托名称", text: $title).glassInput() }
                TextField("需要完成的事情、交付要求和注意事项", text: $content, axis: .vertical).lineLimit(4...16).glassInput()
                if recurring {
                    Section("执行安排") {
                        Picker("频率", selection: $schedule) {
                            Text("手动").tag("manual")
                            Text("指定时间").tag("once")
                            Text("定期").tag("cron")
                        }
                        if schedule == "once" { DatePicker("执行时间", selection: $planned, in: Date()...) }
                        if schedule == "cron" {
                            TextField("五字段 Cron 表达式", text: $cron).glassInput()
                            Text("按 \(TimeZone.current.identifier) 执行，至少间隔 15 分钟。").font(.caption).foregroundStyle(
                                Color.subtext)
                        }
                    }
                }
                Notice(error)
            }.navigationTitle(recurring ? "新建长期委托" : "新建后台任务").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { SheetClose() }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(recurring ? "创建" : "开始") { submit() }
                            .disabled(content.trimmed.isEmpty || (recurring && title.trimmed.isEmpty))
                    }
                }.disabled(busy).interactiveDismissDisabled(busy)
        }
    }
    func submit() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                if recurring {
                    var timing: Fields = ["kind": schedule, "timezone": TimeZone.current.identifier]
                    if schedule == "once" { timing["at"] = planned.ISO8601Format() }
                    if schedule == "cron" { timing["cron"] = cron.trimmed }
                    let spec: Fields = ["title": title.trimmed, "instruction": content.trimmed, "schedule": timing]
                    try await session.api.call("/havi/commitments", ["spec": spec, "client_request_id": key])
                } else {
                    try await session.api.call(
                        "/havi/work-tasks", ["client_request_id": key, "content": content.trimmed])
                }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct VersionHistory: View {
    let id: String
    let title: String
    var book = false
    var body: some View {
        RemoteList(path: (book ? "/assistant" : "/havi") + "/artifacts/" + id.escaped + "/versions") { value in
            let versions = value.raw is [Any] ? value.items : value.itemsFromPage
            ForEach(versions) { item in
                NavigationLink {
                    ResultPage(id: id, version: item.id, title: title, book: book)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("版本 \(book ? item.version.number : item[dynamicMember:"number"].number)").font(.headline)
                        Text(item.shortDate).font(.caption).foregroundStyle(Color.subtext)
                    }
                }
            }
        }.navigationTitle("版本历史")
    }
}
