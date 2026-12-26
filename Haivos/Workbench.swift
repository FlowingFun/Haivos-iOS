import SwiftUI

struct ConversationDesk: View {
    let room: Room
    var body: some View {
        List {
            Section {
                entry("执行目标", "target", .indigo) { Mission(path: room.desk + "/goal") }
                entry("任务计划", "checklist", .blue) { PlanList(path: room.desk + "/plans") }
            } header: {
                Text(room.title.or("当前会话"))
            }
            Section("工作区") {
                entry("浏览与搜索文件", "folder.fill", .orange) { SourceTree(root: room.desk + "/files") }
                entry("Git 变更", "arrow.triangle.branch", .teal) { GitChanges(root: room.desk + "/git") }
                entry("分支对比", "arrow.left.arrow.right", .purple) { BranchComparison(root: room.desk + "/git") }
                entry("工作目录", "externaldrive", .secondary) {
                    RemoteList(path: room.desk + "/workspace-directories") { data in
                        Section("当前位置") { Text(data.cwd.string).textSelection(.enabled) }
                        Section("目录权限") {
                            ForEach(data.directories.items, id: \.path.string) { folder in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(folder.path.string).textSelection(.enabled)
                                    Text(folder.exists.flag ? (folder.writable.flag ? "可读写" : "只读") : "不可用").font(
                                        .caption
                                    ).foregroundStyle(Color.subtext)
                                }
                            }
                        }
                    }.navigationTitle("工作目录")
                }
            }
        }.navigationTitle("工作台").navigationBarTitleDisplayMode(.inline)
    }
    func entry<Destination: View>(
        _ title: String, _ symbol: String, _ color: Color, @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink(destination: destination()) {
            HStack(spacing: 14) {
                Glyph(symbol: symbol, color: color, size: 34)
                Text(title)
            }.padding(.vertical, 3)
        }
    }
}

private struct Mission: View {
    let path: String
    @Environment(Session.self) private var session
    @State private var text = ""
    @State private var error = ""
    @State private var busy = false
    @State private var revision = 0
    @State private var complete: JSON?
    var body: some View {
        RemoteList(path: path, revision: revision) { goal in
            if !error.isEmpty { Notice(error) }
            if !goal.missing {
                Section {
                    StatusPill(status: goal.status.string)
                    Text(goal.objective.string).reading().textSelection(.enabled)
                    if !goal.reason.string.isEmpty { Text(goal.reason.string).foregroundStyle(Color.subtext) }
                }
            }
            if goal.missing || goal.status.string == "complete" {
                Section {
                    TextField("描述目标和完成条件", text: $text, axis: .vertical).lineLimit(4...14)
                    Button("创建并开始执行", systemImage: "play.fill") { submit(nil, "create") }
                        .disabled(text.trimmed.isEmpty || text.unicodeScalars.count > 4000 || busy)
                } header: {
                    Text("新目标")
                } footer: {
                    Text("将启动自动执行，可能产生多轮模型用量。完成的目标会被替换。")
                }
            } else {
                Section {
                    TextField("补充说明（可选）", text: $text, axis: .vertical).lineLimit(2...8)
                    if goal.status.string == "active" {
                        Button("暂停执行", systemImage: "pause.circle") { submit(goal, "pause") }
                    } else {
                        Button("继续执行", systemImage: "play.circle") { submit(goal, "resume") }
                            .disabled(!goal.active_run_id.string.isEmpty || goal.status.string == "budget_limited")
                    }
                    Button("标记为完成", systemImage: "checkmark.circle") { complete = goal }
                }.disabled(busy)
            }
            if busy { ProgressView() }
        }.navigationTitle("执行目标")
            .confirmationDialog(
                "确认完成目标并结束后续执行？", isPresented: .init(get: { complete != nil }, set: { if !$0 { complete = nil } }),
                titleVisibility: .visible, presenting: complete
            ) { item in
                Button("完成目标") { submit(item, "complete") }
            }
    }
    func submit(_ goal: JSON?, _ action: String) {
        guard !busy else { return }
        busy = true
        let note = text.trimmed
        Task {
            defer { busy = false }
            do {
                if let goal {
                    guard !goal.id.isEmpty, !goal.version.missing else { throw Failure("目标版本已变化，请刷新。") }
                    try await session.api.call(
                        path + "/actions",
                        ["goal_id": goal.id, "expected_version": goal.version.number, "action": action, "note": note])
                } else {
                    try await session.api.call(path, ["objective": note])
                }
                if note == text.trimmed { text = "" }
                error = ""
                revision += 1
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct PlanList: View {
    let path: String
    var body: some View {
        RemoteList(path: path) { response in
            if response.items.isEmpty {
                StatePanel(title: "暂无计划", detail: "Agent 拆分任务后，步骤和验证结果会显示在这里。", symbol: "checklist")
            }
            ForEach(response.items) { plan in
                let tasks = plan.tasks.items
                let done = tasks.filter { $0.status.string == "completed" }.count
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(plan.goal.string.or("任务计划")).font(.headline)
                        ProgressView(value: Double(done), total: Double(max(1, tasks.count)))
                        HStack {
                            Text("完成 \(done) / \(tasks.count)").font(.caption)
                            Spacer()
                            StatusPill(status: plan.completion_status.string.or("in_progress"))
                        }
                    }.padding(.vertical, 4)
                    ForEach(tasks) { task in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 10) {
                                if !task.description.string.isEmpty {
                                    Text(task.description.string).foregroundStyle(Color.subtext)
                                }
                                if !task.result.string.isEmpty { RichText(task.result.string) }
                                if !task.error.string.isEmpty { Notice(task.error.string) }
                                ForEach(Array(task.verification_commands.items.enumerated()), id: \.offset) { _, cmd in
                                    Text(verbatim: cmd.string).reading(code: true)
                                }
                                if !task.shortDate.isEmpty {
                                    Text(task.shortDate).font(.caption).foregroundStyle(Color.subtext)
                                }
                            }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(task.title.string)
                                StatusPill(status: task.status.string)
                            }
                        }
                    }
                }
            }
        }.navigationTitle("任务计划")
    }
}
