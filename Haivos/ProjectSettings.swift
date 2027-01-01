import SwiftUI

struct ProjectSettings: View {
    let id: String
    @Binding var title: String
    @Binding var removed: Bool
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var summary = ""
    @State private var initial: JSON?
    @State private var impact: JSON?
    @State private var confirm = false
    @State private var busy = false
    @State private var error = ""
    private var path: String { "/haivos/projects/" + id.escaped }

    var body: some View {
        NavigationStack {
            GlassForm(loading: busy && initial == nil) {
                if !error.isEmpty { Notice(error) }
                if busy && initial != nil { ProgressView().frame(maxWidth: .infinity) }
                if let initial {
                    Section("基本信息") {
                        TextField("项目名称", text: $name).glassInput()
                        TextField("描述项目用途与背景", text: $summary, axis: .vertical).lineLimit(3...10).glassInput()
                    }
                    if !initial.source.missing {
                        Section("来源") {
                            FeatureRow(title: initial.source.full_name.string, icon: "archivebox")
                            LabeledContent("导入分支", value: initial.source.branch.string)
                            StatusPill(status: initial.source.status.string)
                        }
                    }
                    if !initial.directories.items.isEmpty {
                        Section("项目目录") {
                            ForEach(initial.directories.items, id: \.path.string) { directory in
                                Label(
                                    directory.path.string,
                                    systemImage: directory.exists.flag ? "folder" : "folder.badge.questionmark"
                                ).textSelection(.enabled)
                            }
                        }
                    }
                    Section {
                        if let impact {
                            impactSummary(impact)
                        } else {
                            Button("查看删除影响", systemImage: "trash", role: .destructive) { reviewRemoval() }.glassButton()
                        }
                    }
                } else if !busy {
                    Button("重新加载") { Task { await load() } }.glassButton()
                }
            }.navigationTitle("项目设置").navigationBarTitleDisplayMode(.inline)
                .disabled(busy).interactiveDismissDisabled(busy)
                .toolbar {
                    HeaderControl(placement: .cancellationAction) { SheetClose().disabled(busy) }
                    HeaderControl(placement: .confirmationAction, text: true) {
                        Button("保存") { save() }.disabled(
                            busy || initial == nil || name.trimmed.isEmpty || name.count > 500)
                    }
                }
                .task { await load() }
                .confirmationDialog(
                    "永久删除「\(impact?.project_name.string ?? "")」及关联记录？", isPresented: $confirm, titleVisibility: .visible
                ) {
                    Button("删除项目", role: .destructive) { remove() }
                } message: {
                    Text("此操作不可撤销。")
                }
        }
    }

    @ViewBuilder private func impactSummary(_ data: JSON) -> some View {
        LabeledContent("关联会话", value: String(data.conversation_count.number))
        LabeledContent("定时任务", value: String(data.loop_count.number))
        LabeledContent("执行记录", value: String(data.loop_run_count.number))
        LabeledContent("任务记忆", value: String(data.loop_memory_count.number))
        LabeledContent("工作树", value: String(data.worktree_count.number))
        if data.active_conversation_count.number + data.active_loop_run_count.number > 0 {
            Notice("还有任务在运行，请等任务结束后重新检查。")
            Button("重新检查") { reviewRemoval() }.glassButton()
        } else {
            Button("删除项目", role: .destructive) { confirm = true }.glassButton()
        }
    }
    func load() async {
        busy = true
        defer { busy = false }
        do {
            let project = try await session.api.call(path)
            guard project.id == id else { throw Failure("项目与请求不符。") }
            name = project.name.string
            summary = project.description.string
            initial = project
            error = ""
        } catch { self.error = error.localizedDescription }
    }
    func perform(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do { try await action() } catch { self.error = error.localizedDescription }
        }
    }
    func save() {
        guard let initial else { return }
        perform {
            let fields: Fields = [
                "name": name.trimmed, "description": summary.trimmed,
                "expected_updated_at": try initial.updated_at.required(),
            ]
            try await session.api.call(path, fields, method: "PATCH")
            title = name.trimmed
            dismiss()
        }
    }
    func reviewRemoval() {
        perform {
            let data = try await session.api.call(path + "/deletion-impact")
            guard data.project_id.string == id, !data.conversation_count.missing, !data.loop_count.missing,
                !data.worktree_count.missing
            else {
                throw Failure("无法确认关联记录，请稍后再试。")
            }
            impact = data
        }
    }
    func remove() {
        guard impact?.project_id.string == id else { return }
        perform {
            try await session.api.call(path + "?confirmed=true", method: "DELETE")
            session.history.clear()
            removed = true
            dismiss()
        }
    }
}

struct ProjectBranches: View {
    let project: String
    let name: String
    @Environment(Session.self) private var session
    @State private var target = ""
    @State private var message = ""
    @State private var tree = ""
    @State private var busy = false
    @State private var revision = 0
    @State private var confirmation = false
    @State private var error = ""
    @State private var request = identifier()
    @State private var room: Room?
    private var path: String { "/haivos/projects/" + project.escaped + "/git" }
    var body: some View {
        RemoteList(path: path + "/branches", revision: revision) { data in
            if !error.isEmpty { Notice(error) }
            if busy { ProgressView().frame(maxWidth: .infinity) }
            if !data.is_git.flag {
                StatePanel(title: "这个项目没有 Git 仓库", detail: "", symbol: "arrow.triangle.branch")
            } else {
                Section {
                    LabeledContent("当前分支", value: data.current_branch.string.or("未签出"))
                    Picker("选择分支", selection: $target) {
                        Text("请选择").tag("")
                        ForEach(data.branches.items, id: \.name.string) { branch in
                            Text(branch.name.string).tag(branch.name.string)
                        }
                    }
                }.onAppear { if target.isEmpty { target = data.current_branch.string } }
                Section {
                    TextField("工作树名称（可选）", text: $tree).textInputAutocapitalization(.never).autocorrectionDisabled().glassInput()
                    Button("创建独立工作树会话", systemImage: "plus.square.on.square") { run(create: true) }
                        .glassButton(primary: true)
                        .disabled(busy || target.isEmpty)
                } footer: {
                    Text("从所选分支建立独立工作区，保留当前分支。")
                }
                if target != data.current_branch.string && !target.isEmpty {
                    Section {
                        TextField("自动提交说明（可选）", text: $message, axis: .vertical).glassInput()
                        Button("切换项目分支") { confirmation = true }.glassButton().disabled(busy)
                    } footer: {
                        Text("服务器会先将项目中未提交的更改提交到当前分支。")
                    }
                }
            }
        }.navigationTitle("分支与工作树")
            .confirmationDialog(
                "提交项目中未保存到 Git 的更改并切换到「\(target)」？", isPresented: $confirmation, titleVisibility: .visible
            ) {
                Button("确认提交并切换") { run(create: false) }
            }
            .navigationDestination(item: $room) { Chat(room: $0) }
    }
    func run(create: Bool) {
        guard !busy, !target.isEmpty else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                if create {
                    var body: Fields = [
                        "user_id": "default", "client_conversation_id": request, "launch_mode": "worktree",
                        "base_branch": target, "project_id": project,
                    ]
                    if !tree.trimmed.isEmpty { body["worktree_name"] = tree.trimmed }
                    let result = try await session.api.call("/haivos/conversations", body)
                    guard result.id == request else { throw Failure("请返回项目列表核对会话。") }
                    room = Room(
                        channel: .cloud, id: result.id, title: result.title.string, project: project, context: name)
                    request = identifier()
                    tree = ""
                } else {
                    try await session.api.call(path + "/switch", ["branch": target, "commit_message": message.trimmed])
                    message = ""
                    revision += 1
                }
                error = ""
            } catch { self.error = error.localizedDescription }
        }
    }
}
