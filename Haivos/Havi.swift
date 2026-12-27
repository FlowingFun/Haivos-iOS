import SwiftUI

struct HaviHub: View {
    @Environment(Session.self) var session
    @State private var boot = JSON()
    @State private var error = ""
    @State private var creating = false
    @State private var rename: JSON?
    @State private var remove: JSON?
    @State private var name = ""
    @State private var room: Room?
    @State private var shortcut: InventoryMode?
    @State private var busy = false
    @State private var more = [JSON]()
    @State private var cursor = ""
    @State private var paging = false
    @State private var paged = false
    @Environment(\.scenePhase) var phase
    var body: some View {
        List {
            if !error.isEmpty { Notice(error) }
            if boot.missing && error.isEmpty { ProgressView() }
            greeting
            let pending = boot.attention.items.filter { $0.status.string == "pending" && $0.kind.string != "memory" }
            if !pending.isEmpty {
                Section("等待你处理") {
                    ForEach(pending) { item in
                        Decision(item: item, busy: busy, refresh: { Task { await load(keepPage: true) } }) { result in
                            action { try await session.api.haviResponse(item, result) }
                        }
                    }
                }
            }
            shortcuts
            topicsSection
            resources
        }.navigationTitle("Havi").navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background {
                LinearGradient(colors: [.sky, .canvas, .canvas], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
            .contentMargins(.top, 0, for: .scrollContent)
            .listSectionSpacing(14)
            .navigationDestination(item: $shortcut) { Inventory(mode: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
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
                        room = Room(channel: .havi, id: result.id, title: result.title.string)
                        name = ""
                    }
                }.disabled(name.trimmed.isEmpty)
                Button("取消", role: .cancel) {}
            }.navigationDestination(item: $room) { Chat(room: $0) }
    }

    @ViewBuilder private func topicRow(_ topic: JSON) -> some View {
        NavigationLink {
            Chat(room: Room(channel: .havi, id: topic.id, title: topic.title.string))
        } label: {
            FeatureRow(title: topic.title.string, detail: topic.shortDate, icon: "number", tint: .subtext)
        }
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
            HStack(spacing: 10) {
                Button("新建话题", systemImage: "plus.circle.fill") {
                    name = ""
                    creating = true
                }.disabled(busy || boot.missing)
                Spacer()
                Button("已归档", systemImage: "archivebox") { shortcut = .archived }
                    .font(.subheadline).foregroundStyle(Color.subtext)
            }.buttonStyle(GlassPress()).padding(.vertical, 5)
            ForEach(
                (boot.conversations.items + more).filter { $0.kind.string == "topic" && $0.archived_at.missing }
            ) { topic in
                topicRow(topic)
            }
            if !cursor.isEmpty {
                Button(paging ? "正在读取…" : "更多话题") {
                    paging = true
                    Task {
                        defer { paging = false }
                        do {
                            let page = try await session.api.call(
                                "/havi/conversations?archived=false&before=" + cursor.escaped)
                            let existing = Set((boot.conversations.items + more).map(\.id))
                            more += page.topics.items.filter { !existing.contains($0.id) }
                            cursor = page.next_before.string
                            paged = true
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(paging)
            }

        }
    }

    @ViewBuilder private var greeting: some View {
        if !boot.main_conversation_id.string.isEmpty {
            VStack(spacing: 12) {
                HaviStage(size: 126)
                Text("有什么事需要我跟进？").font(.title3.bold())
                    .multilineTextAlignment(.center).foregroundStyle(Color.ink)
                Button {
                    room = Room(channel: .havi, id: boot.main_conversation_id.string, title: "Havi")
                } label: {
                    HStack(spacing: 14) {
                        Text("与 Havi 对话").font(.headline)
                        Image(systemName: "arrow.up.right").font(.subheadline.bold())
                    }.padding(.horizontal, 14).frame(minHeight: 36).foregroundStyle(Color.paper)
                }.glassButton(primary: true).buttonBorderShape(.capsule).tint(Color.ink)
                    .padding(.top, 6)
            }.padding(.vertical, 12).frame(maxWidth: .infinity).coverRow()
        }
    }

    private var shortcuts: some View {
        HStack(alignment: .top, spacing: 4) {
            HaviShortcut(selection: $shortcut, mode: .activity, symbol: "waveform.path.ecg", color: .ocean)
            HaviShortcut(selection: $shortcut, mode: .results, symbol: "tray.full", color: .ocean)
            HaviShortcut(selection: $shortcut, mode: .commitments, symbol: "arrow.triangle.2.circlepath", color: .ocean)
        }.padding(.vertical, 8).coverRow()
    }

    private var resources: some View {
        Section("更多") {
            NavigationLink {
                OfficeHub()
            } label: {
                FeatureRow(title: "办公与交付", icon: "doc.richtext")
            }
            NavigationLink {
                Inventory(mode: .books)
            } label: {
                FeatureRow(title: "工作簿", icon: "tablecells", tint: .positive)
            }
            NavigationLink {
                MemoryList(havi: true)
            } label: {
                FeatureRow(title: "Havi 记忆", icon: "brain", tint: .apricot)
            }
        }
    }

    func action(_ work: @escaping () async throws -> Void) {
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
        do {
            let result = try await session.api.call("/havi/bootstrap")
            try Task.checkCancellation()
            boot = result
            error = ""
            let known = Set(result.conversations.items.map(\.id))
            more.removeAll { known.contains($0.id) }
            if paging || (keepPage && paged) { return }
            if let topics = try? await session.api.call("/havi/conversations?archived=false") {
                try Task.checkCancellation()
                guard !paging, !(keepPage && paged) else { return }
                more = topics.topics.items.filter { !known.contains($0.id) }
                cursor = topics.next_before.string
                paged = false
            }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

enum InventoryMode: String, Hashable {
    case activity = "活动"
    case results = "成果"
    case commitments = "长期委托"
    case books = "工作簿"
    case archived = "已归档"
}

struct Inventory: View {
    @Environment(Session.self) var session
    let mode: InventoryMode
    @State private var entries = [JSON]()
    @State private var workspace = JSON()
    @State private var error = ""
    @State private var query = ""
    @State private var filter = 0
    @State private var loading = true
    @State private var hideScheduled = false
    @State private var compose = false
    @State private var next = ""
    var body: some View {
        List {
            if !error.isEmpty { Notice(error) }
            if loading { ProgressView() }
            if mode == .books {
                NavigationLink {
                    Chat(room: Room(channel: .workbook))
                } label: {
                    FeatureRow(title: "新建工作簿会话", icon: "plus.circle", tint: .positive)
                }
            }
            if mode == .activity {
                Picker("筛选", selection: $filter) {
                    Text("全部").tag(0)
                    Text("进行中").tag(1)
                    Text("待处理").tag(2)
                    Text("已完成").tag(3)
                }.pickerStyle(.segmented).padding(.vertical, 4)
                Toggle("隐藏定时任务", isOn: $hideScheduled)
                ForEach(workspace.workbook_requests.items.filter { matches($0) }, id: \.message_id.string) { item in
                    NavigationLink {
                        Chat(
                            room: Room(
                                channel: .workbook, id: item.conversation_id.string,
                                title: item.conversation_title.string))
                    } label: {
                        InventoryLabel(row: item, title: item.question.string.or(item.conversation_title.string))
                    }
                }
                ForEach(workspace.tasks.items.filter { matches($0) }) { item in
                    NavigationLink {
                        WorkDetail(row: item, book: true)
                    } label: {
                        InventoryLabel(row: item, title: item.instruction.string)
                    }
                }
            }
            if mode == .results {
                ForEach(workspace.artifacts.items.filter { matches($0) }) { item in
                    NavigationLink(item.title.string) {
                        ResultPage(
                            id: item.id, version: item.latest_version_id.string, title: item.title.string, book: true)
                    }
                }
            }
            ForEach(entries.filter { matches($0) }) { item in
                switch mode {
                case .books:
                    NavigationLink(item.title.string.or("工作簿")) {
                        Chat(room: Room(channel: .workbook, id: item.id, title: item.title.string))
                    }
                case .activity:
                    NavigationLink {
                        WorkDetail(row: item)
                    } label: {
                        InventoryLabel(row: item, title: item.content.string)
                    }
                case .results:
                    NavigationLink(item.title.string) {
                        ResultPage(id: item.id, version: item.latest_version.id, title: item.title.string, book: false)
                    }
                case .commitments:
                    NavigationLink {
                        Commitment(row: item)
                    } label: {
                        InventoryLabel(row: item, title: item.title.string)
                    }
                case .archived:
                    HStack {
                        Text(item.title.string)
                        Spacer()
                        Button("恢复") {
                            Task {
                                do {
                                    try await session.api.call(
                                        "/havi/conversations/" + item.id.escaped + "/actions",
                                        ["action": "restore", "expected_version": item.version.number])
                                    await load()
                                } catch { self.error = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            if !next.isEmpty { Button("查看更多") { Task { await load(next) } }.disabled(loading) }
            if !loading && entries.isEmpty && workspace.tasks.items.isEmpty && workspace.artifacts.items.isEmpty
                && workspace.workbook_requests.items.isEmpty
            {
                StatePanel(title: "暂无" + mode.rawValue, detail: mode == .activity ? "新建任务后可在这里查看进度" : "", havi: true)
            }
        }.workspacePage().navigationTitle(mode.rawValue).searchable(text: $query)
            .toolbar {
                if mode == .activity || mode == .commitments {
                    Button("新建", systemImage: "plus") { compose = true }
                }
            }
            .sheet(isPresented: $compose, onDismiss: { Task { await load() } }) {
                HaviAssignment(recurring: mode == .commitments)
            }
            .refreshable { await load() }
            .task { await load() }
    }

    func matches(_ row: JSON) -> Bool {
        let text = row.title.string + row.content.string + row.instruction.string + row.question.string
        if !query.isEmpty && !text.localizedCaseInsensitiveContains(query) { return false }
        if hideScheduled && (row.scheduled.flag || !row.commitment_id.missing) { return false }
        let status = row.status.string
        let group =
            ["queued", "running", "planning", "stopping"].contains(status)
            ? 1 : (["needs_input", "waiting"].contains(status) ? 2 : 3)
        return filter == 0 || filter == group
    }

    func load(_ cursor: String = "") async {
        loading = true
        defer { loading = false }
        do {
            let api = session.api
            let suffix = cursor.isEmpty ? "" : "&before=" + cursor.escaped
            var rows = [JSON]()
            var after = ""
            if mode == .activity || mode == .results {
                workspace = (try? await api.call("/assistant/bootstrap")) ?? JSON()
            }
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
            entries = (cursor.isEmpty ? [] : entries) + rows
            next = after
            error = ""
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

struct InventoryLabel: View {
    let row: JSON
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.or("任务")).font(.body.weight(.medium)).foregroundStyle(Color.ink).lineLimit(3)
            HStack {
                StatusPill(status: row.status.string)
                Spacer()
                Text(row.shortDate).foregroundStyle(Color.quiet)
            }.font(.caption)
        }.padding(.vertical, 5)
    }
}

struct WorkDetail: View {
    @Environment(Session.self) var session
    @State var row: JSON
    var book = false
    @State private var error = ""
    @State private var busy = false
    var body: some View {
        List {
            InventoryLabel(row: row, title: row.content.string.or(row.instruction.string))
            if !error.isEmpty { Notice(error) }
            if !row.output.string.isEmpty { RichText(row.output.string) }
            Notice(row.error.string.or(row.error_message.string))
            References(summary: row.source_summary)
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
                Button("停止任务", role: .destructive) { update("stop") }.disabled(busy)
            } else if book && ["failed", "interrupted", "cancelled"].contains(row.status.string) {
                Button("重新执行") { update("retries") }.disabled(busy)
            }
        }.workspacePage().navigationTitle("任务详情").task(id: row.id) {
            while !Task.isCancelled {
                do {
                    try await read()
                    if !["queued", "running", "waiting", "stopping"].contains(row.status.string) { return }
                    try await Task.sleep(for: .seconds(4))
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                    return
                }
            }
        }
    }
    func read() async throws {
        row = try await session.api.call((book ? "/assistant/tasks/" : "/havi/work-tasks/") + row.id.escaped)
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
                try await read()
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
        List {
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
                RichText(content)
                if result.latest_version.id == version { References(summary: result.latest_version.source_summary) }
                NavigationLink {
                    VersionHistory(id: id, title: title)
                } label: {
                    Label("版本历史", systemImage: "clock.arrow.circlepath")
                }
                ShareLink(item: content)
                Button("复制 Markdown") { UIPasteboard.general.string = content }
                if result.latest_version.id == version {
                    Section("继续修改") {
                        TextField("说明修改要求", text: $instruction, axis: .vertical)
                        Button("提交修改") { revise() }.disabled(busy || instruction.trimmed.isEmpty)
                        if !info.isEmpty { Text(info) }
                    }
                }
            } else if error.isEmpty {
                ProgressView()
            }
        }.workspacePage().navigationTitle(title).task {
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
        List {
            InventoryLabel(row: row, title: row.title.string)
            Text(row.spec.instruction.string)
            if !error.isEmpty { Notice(error) }
            if row.status.string == "active" {
                Button("暂停委托") { change("pause") }
                Button("立即执行") { change("run") }
            }
            if row.status.string == "paused" { Button("恢复委托") { change("resume") } }
            if ["active", "paused"].contains(row.status.string) {
                Button("结束委托", role: .destructive) { confirm = true }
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
        }.workspacePage().disabled(busy).navigationTitle("长期委托").task { await load() }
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
    var size: CGFloat
    var listening = false
    var body: some View {
        HaviPortrait(size: size, listening: listening, interactive: true)
            .background {
                ZStack {
                    RadialGradient(
                        colors: [Color.ocean.opacity(0.12), .clear],
                        center: .center, startRadius: 0, endRadius: size)
                    ForEach(0..<3, id: \.self) { i in
                        Ellipse().stroke(Color.ocean.opacity(0.16 - Double(i) * 0.04), lineWidth: 0.8)
                            .frame(
                                width: size * (1.5 + CGFloat(i) * 0.56),
                                height: size * (0.55 + CGFloat(i) * 0.19))
                    }
                    Circle().fill(Color.ocean.opacity(0.55)).frame(width: 6, height: 6)
                        .offset(x: -size * 0.9, y: -size * 0.18)
                    Circle().fill(Color.apricot.opacity(0.68)).frame(width: 5, height: 5)
                        .offset(x: size * 0.78, y: size * 0.24)
                }.rotationEffect(.degrees(-12)).frame(width: size * 2.9, height: size * 1.5)
                    .accessibilityHidden(true).allowsHitTesting(false)
            }
    }
}

private struct HaviShortcut: View {
    @Binding var selection: InventoryMode?
    let mode: InventoryMode
    let symbol: String
    let color: Color
    var body: some View {
        Button {
            selection = mode
        } label: {
            VStack(spacing: 9) {
                Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(color)
                    .frame(width: 48, height: 48).glassPanel(24, interactive: true)
                Text(mode.rawValue).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity).padding(.vertical, 3)
        }.buttonStyle(GlassPress())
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
            Form {
                if recurring { TextField("委托名称", text: $title) }
                TextField("需要完成的事情、交付要求和注意事项", text: $content, axis: .vertical).lineLimit(4...16)
                if recurring {
                    Section("执行安排") {
                        Picker("频率", selection: $schedule) {
                            Text("手动").tag("manual")
                            Text("指定时间").tag("once")
                            Text("定期").tag("cron")
                        }
                        if schedule == "once" { DatePicker("执行时间", selection: $planned, in: Date()...) }
                        if schedule == "cron" {
                            TextField("五字段 Cron 表达式", text: $cron)
                            Text("按 \(TimeZone.current.identifier) 执行，至少间隔 15 分钟。").font(.caption).foregroundStyle(
                                Color.subtext)
                        }
                    }
                }
                Notice(error)
            }.workspacePage().navigationTitle(recurring ? "新建长期委托" : "新建后台任务").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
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
