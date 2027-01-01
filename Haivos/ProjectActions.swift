import SwiftUI

struct ImportRepository: View {
    @Environment(Session.self) var session
    @Environment(\.dismiss) var dismiss
    @State private var repository = JSON()
    @State private var branch = ""
    @State private var rows = [JSON]()
    @State private var revision = 0
    @State private var next = 0
    @State private var query = ""
    @State private var name = ""
    @State private var error = ""
    @State private var busy = false
    @State private var key = identifier()
    let root = "/haivos/integrations/github"
    var body: some View {
        NavigationStack {
            GlassList(loading: busy && rows.isEmpty && repository.missing) {
                if !error.isEmpty { Notice(error) }
                if !repository.missing {
                    Button(repository.full_name.string, systemImage: "chevron.backward") {
                        repository = JSON()
                        query = ""
                        branch = ""
                        Task { await load() }
                    }
                }
                if !branch.isEmpty {
                    FeatureRow(title: branch, detail: "导入分支", icon: "arrow.triangle.branch", tint: .positive)
                    TextField("项目名称", text: $name).glassInput()
                    Text("导入到新的云端项目，保留原仓库不变。").foregroundStyle(Color.subtext)
                    Button("确认导入") { submit() }
                        .glassButton(primary: true).disabled(name.trimmed.isEmpty || name.count > 100)
                } else {
                    ForEach(
                        rows.filter {
                            query.isEmpty
                                || $0.full_name.string.or($0.name.string).localizedCaseInsensitiveContains(query)
                        }, id: \.name.string
                    ) { item in
                        Button(item.full_name.string.or(item.name.string)) {
                            if repository.missing {
                                repository = item
                                name = item.name.string
                                query = ""
                                Task { await load() }
                            } else {
                                branch = item.name.string
                                key = identifier()
                            }
                        }
                    }
                    if next > 0 { Button("加载更多") { Task { await load(next) } } }
                    if !busy && rows.isEmpty && error.isEmpty {
                        StatePanel(
                            title: repository.missing ? "没有可用仓库" : "没有可用分支",
                            detail: repository.missing ? "请在桌面端检查 GitHub 连接。" : "", symbol: "arrow.triangle.branch")
                    }
                }
                if busy && (!rows.isEmpty || !repository.missing) { ProgressView().frame(maxWidth: .infinity) }
            }.disabled(busy).searchable(text: $query)
                .navigationTitle(repository.missing ? "GitHub 仓库" : "选择分支")
                .toolbar { HeaderControl(placement: .topBarTrailing) { SheetClose().disabled(busy) } }
                .task { await load() }
        }
    }
    func load(_ page: Int = 1) async {
        busy = true
        defer { busy = false }
        if page == 1 {
            rows = []
            next = 0
        }
        do {
            if repository.missing && page == 1 {
                let connection = try await session.api.call(root)
                guard connection.available.flag && connection.configured.flag && !connection.confirmation_required.flag
                else {
                    throw Failure("请先在 Haivos 网页或桌面端连接并确认 GitHub 账号。")
                }
                revision = connection.revision.number
            }
            let suffix = repository.missing ? "" : "/\(repository[dynamicMember:"id"].number)/branches"
            let result = try await session.api.call(
                root + "/repositories" + suffix + "?page=\(page)&revision=\(revision)")
            guard result.revision.number == revision else { throw Failure("连接已变更，请重新选择仓库。") }
            rows += try result.data.rows()
            next = result.next_page.number
            error = ""
        } catch { self.error = error.localizedDescription }
    }
    func submit() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let source: Fields = [
                    "provider": "github", "repository_id": repository[dynamicMember: "id"].number, "branch": branch,
                    "connection_revision": revision,
                ]
                try await session.api.call(
                    "/haivos/projects",
                    ["user_id": "default", "mode": "new", "name": name.trimmed, "request_id": key, "source": source])
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct MoveRoom: View {
    @Environment(Session.self) var session
    @Environment(\.dismiss) var dismiss
    let item: JSON
    let device: String
    @State private var rows = [JSON]()
    @State private var target: JSON?
    @State private var busy = false
    @State private var error = ""
    @State private var request = identifier()
    var body: some View {
        NavigationStack {
            GlassList(loading: busy && rows.isEmpty) {
                if !error.isEmpty { Notice(error) }
                if busy && !rows.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                ForEach(rows) { project in Button(project.name.string) { target = project } }
                if rows.isEmpty && !busy { Text("请先新建项目") }
            }.disabled(busy).navigationTitle("添加到项目")
                .toolbar { HeaderControl(placement: .topBarTrailing) { SheetClose() } }
                .confirmationDialog(
                    "迁移到「\(target?.name.string ?? "")」？将复制会话文件并切换工作目录，原目录保留备份。",
                    isPresented: .init(get: { target != nil }, set: { if !$0 { target = nil } }),
                    titleVisibility: .visible, presenting: target
                ) { project in
                    Button("迁移并加入") { Task { await move(project) } }
                }.task {
                    busy = true
                    defer { busy = false }
                    do {
                        if device.isEmpty {
                            rows = try await session.api.call("/haivos/projects").rows()
                        } else {
                            rows = try await session.api.relay(device, "projects").rows()
                        }
                    } catch { self.error = error.localizedDescription }
                }
        }
    }
    func move(_ project: JSON) async {
        busy = true
        defer { busy = false }
        do {
            let payload = ["project_id": project.id, "request_id": request]
            if device.isEmpty {
                try await session.api.call("/haivos/conversations/" + item.id.escaped + "/move-project", payload)
            } else {
                _ = try await session.api.relay(
                    device, "move-conversation",
                    payload.merging(["conversation_id": item.id]) { previous, _ in previous })
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct BranchPicker: View {
    @Environment(Session.self) var session
    let device: String
    let project: String
    @State private var data = JSON()
    @State private var branch = ""
    @State private var busy = false
    @State private var error = ""
    var body: some View {
        Group {
            if data.is_git.flag {
                Menu {
                    ForEach(data.branches.items, id: \.string) { option in
                        let selected = option.string == data.current_branch.string
                        Button {
                            branch = option.string
                        } label: {
                            if selected { Label(option.string, systemImage: "checkmark") }
                            else { Text(verbatim: option.string) }
                        }.disabled(selected)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.branch").font(.system(size: 16))
                        Text(verbatim: data.current_branch.string.or("选择分支"))
                            .lineLimit(1).truncationMode(.middle)
                        if busy { ProgressView().controlSize(.mini) }
                        else { Image(systemName: "chevron.down").font(.caption2) }
                    }.foregroundStyle(Color.quiet).frame(minHeight: 44)
                }.accessibilityLabel("切换项目分支").accessibilityValue(data.current_branch.string)
            }
            if !error.isEmpty {
                Notice(error)
                Button("重新加载分支") { Task { await load() } }.frame(minHeight: 44)
            }
        }.disabled(busy).task { await load() }
            .confirmationDialog(
                "切换到「\(branch)」？本机未提交的修改会先提交到当前分支，关闭会话也不会撤销。",
                isPresented: .init(get: { !branch.isEmpty }, set: { if !$0 { branch = "" } }),
                titleVisibility: .visible, presenting: branch
            ) { target in
                Button("确认提交并切换") { Task { await load(target) } }
            }
    }
    func load(_ target: String = "") async {
        busy = true
        defer { busy = false }
        do {
            if !target.isEmpty {
                _ = try await session.api.relay(
                    device, "switch-project-branch", ["project_id": project, "branch": target, "confirm_commit": true])
            }
            let next = try await session.api.relay(device, "project-branches", ["project_id": project])
            guard !Task.isCancelled else { return }
            data = next
            error = ""
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
