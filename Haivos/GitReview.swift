import SwiftUI

struct GitChanges: View {
    let root: String
    @Environment(Session.self) private var session
    @State private var revision = 0
    @State private var message = ""
    @State private var error = ""
    @State private var confirmation: JSON?
    @State private var busy = false
    @State private var receipt = ""
    var body: some View {
        RemoteList(path: root + "/changes", revision: revision) { changes in
            if !error.isEmpty { Notice(error) }
            if busy { ProgressView().frame(maxWidth: .infinity) }
            Section {
                FeatureRow(
                    title: changes.branch.string.or(String(changes.head.string.prefix(10))),
                    detail: "\(changes.files.items.count) 个文件有变动", icon: "arrow.triangle.branch", tint: .positive)
                if changes.readonly.flag { Label("此工作区只读", systemImage: "lock").font(.footnote) }
                if !receipt.isEmpty {
                    Label("已提交 " + String(receipt.prefix(10)), systemImage: "checkmark.circle").foregroundStyle(
                        Color.positive)
                }
            }
            if changes.files.items.isEmpty {
                StatePanel(title: "工作区干净", detail: "没有待提交的更改。", symbol: "checkmark")
            } else {
                ForEach(FileChange.allCases, id: \.self) { kind in
                    files(changes, kind)
                }
            }
            if !changes.readonly.flag && changes.files.items.contains(where: FileChange.staged.contains) {
                Section("暂存区") {
                    TextField("提交说明", text: $message, axis: .vertical).lineLimit(2...8).glassInput()
                    Button("提交已暂存的文件", systemImage: "checkmark.circle") { confirmation = changes }
                        .glassButton(primary: true)
                        .disabled(message.trimmed.isEmpty || busy)
                }
            }
        }.navigationTitle("Git 变更")
            .confirmationDialog(
                "确认提交暂存区中的全部修改？",
                isPresented: .init(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
                titleVisibility: .visible, presenting: confirmation
            ) { changes in
                Button("提交") { update(changes, nil, nil) }
            } message: { changes in
                Text(changes.branch.string + " · " + message.trimmed)
            }
    }
    @ViewBuilder private func files(_ changes: JSON, _ kind: FileChange) -> some View {
        let entries = changes.files.items.filter(kind.contains)
        if !entries.isEmpty {
            Section(kind.title + " · \(entries.count)") {
                ForEach(entries, id: \.path.string) { file in
                    let path = file.path.string
                    HStack(spacing: 6) {
                        if !changes.readonly.flag {
                            Button {
                                update(changes, path, kind)
                            } label: {
                                Image(systemName: kind == .staged ? "minus.circle" : "plus.circle")
                                    .font(.body).frame(width: 44, height: 44)
                            }.accessibilityLabel(kind == .staged ? "取消暂存" : "暂存").buttonStyle(GlassPress()).disabled(
                                busy)
                        }
                        NavigationLink {
                            ReviewFile(path: root + "/diff?kind=" + kind.rawValue + "&path=" + path.escaped, name: path)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text((path as NSString).lastPathComponent).font(.body.weight(.medium))
                                Text(path).font(.caption).lineLimit(2).truncationMode(.middle).foregroundStyle(
                                    Color.subtext)
                                if !file.previous_path.string.isEmpty {
                                    Text("原路径 " + file.previous_path.string).font(.caption)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    func update(_ snapshot: JSON, _ filename: String?, _ kind: FileChange?) {
        guard !busy && !snapshot.readonly.flag else { return }
        busy = true
        let description = message.trimmed
        Task {
            defer { busy = false }
            do {
                let token = try snapshot.token.required()
                if let filename, let kind {
                    try await session.api.call(
                        root + "/index",
                        ["action": kind == .staged ? "unstage" : "stage", "paths": [filename], "expected_token": token])
                } else {
                    let result = try await session.api.call(
                        root + "/commit", ["message": description, "expected_token": token])
                    if message.trimmed == description { message = "" }
                    receipt = result.string
                }
                error = ""
                revision += 1
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct BranchComparison: View {
    let root: String
    @State private var base = ""
    @State private var target = ""
    @State private var common = true
    private var route: String {
        root + "/compare?base=" + base.escaped + "&target=" + target.escaped + "&merge_base=" + String(common)
    }
    var body: some View {
        RemoteList(path: root + "/branches") { data in
            let branches = data.branches.items.map(\.string)
            if branches.count < 2 {
                StatePanel(title: "没有可对比的分支", detail: "需要至少两个可读分支。", symbol: "arrow.triangle.branch")
            } else {
                Section {
                    Picker("基准分支", selection: $base) { options(branches) }
                    Picker("目标分支", selection: $target) { options(branches) }
                    Toggle("从共同祖先开始对比", isOn: $common)
                }.onAppear {
                    if target.isEmpty { target = data.current.string }
                }
                NavigationLink("查看差异") {
                    RemoteList(path: route) { reply in
                        if reply.files.items.isEmpty { StatePanel(title: "没有差异", detail: "", symbol: "checkmark") }
                        ForEach(reply.files.items, id: \.path.string) { file in
                            NavigationLink {
                                ReviewFile(
                                    path: route + "&path=" + file.path.string.escaped + "&token="
                                        + reply.token.string.escaped, name: file.path.string)
                            } label: {
                                HStack {
                                    Text(file.status.string).font(.caption.monospaced()).foregroundStyle(Color.subtext)
                                    Text(file.path.string)
                                }
                            }
                        }
                    }.navigationTitle("分支差异")
                }.disabled(base == target || !branches.contains(base) || !branches.contains(target))
            }
        }.navigationTitle("分支对比")
    }
    @ViewBuilder private func options(_ branches: [String]) -> some View {
        Text("选择分支").tag("")
        ForEach(branches, id: \.self) { branch in Text(branch).tag(branch) }
    }
}

private struct ReviewFile: View {
    let path: String
    let name: String
    var body: some View {
        RemoteList(path: path) { file in
            if !file.reason.string.isEmpty {
                Notice(file.reason.string)
            } else {
                ReviewBody(old: file.original.string, new: file.modified.string).id(file.token.string)
            }
        }.navigationTitle((name as NSString).lastPathComponent)
    }
}

private struct ReviewBody: View {
    let old: String
    let new: String
    @State private var mode = 0
    @State private var lines: [ReviewLine]?
    @State private var loaded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("内容", selection: $mode) {
                Text("差异").tag(0)
                Text("原文件").tag(1)
                Text("修改后").tag(2)
            }.pickerStyle(.segmented)
            if mode == 0 {
                if let lines {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { row in
                            let color: Color = row.sign == "+" ? .green : row.sign == "−" ? .red : .clear
                            HStack(alignment: .top, spacing: 7) {
                                Text(row.sign).foregroundStyle(color)
                                Text(verbatim: row.content).textSelection(.enabled)
                            }.reading(code: true).padding(3).frame(maxWidth: .infinity, alignment: .leading).background(
                                color.opacity(0.12))
                        }
                    }
                } else if loaded {
                    Text("改动较大，请切换到原文件或修改后查看全文。").foregroundStyle(Color.subtext)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } else {
                Text(verbatim: mode == 1 ? old : new).reading(code: true).textSelection(.enabled)
            }
        }.task {
            guard !loaded else { return }
            lines = await ReviewLine.comparison(old, new)
            if !Task.isCancelled { loaded = true }
        }
    }
}
