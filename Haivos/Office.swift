import SwiftUI
import UniformTypeIdentifiers

extension LocalFile {
    static func read(_ url: URL, formats: [String], maxBytes: Int = 32_000_000) async throws -> Self {
        try await Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard formats.contains(url.pathExtension.lowercased()) else { throw Failure("请选择受支持的文件格式。") }
            let count = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard count <= maxBytes else { throw Failure("文件超过大小限制。") }
            let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
            guard !bytes.isEmpty, bytes.count <= maxBytes else { throw Failure("文件为空或超过大小限制。") }
            return Self(name: url.lastPathComponent, bytes: bytes)
        }.value
    }
}

struct OfficeHub: View {
    var body: some View {
        List {
            PageHeading(title: "从模板开始", detail: "选择要处理的文件类型")
            Section {
                ForEach(["docx", "pptx", "xlsx"], id: \.self) { kind in
                    NavigationLink {
                        OfficeJob(kind: kind)
                    } label: {
                        HStack(spacing: 15) {
                            document(kind)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(OfficeJob.label(kind)).font(.headline)
                                Text(kind == "docx" ? "按字段填入内容" : (kind == "pptx" ? "按标题和要点生成幻灯片" : "按列排序或分组汇总"))
                                    .foregroundStyle(Color.subtext).font(.footnote)
                            }
                        }.padding(.vertical, 10)
                    }
                }
            }
            Section("任务与成果") {
                NavigationLink {
                    Matters()
                } label: {
                    Label("事项与进度", systemImage: "list.bullet.clipboard")
                }
                NavigationLink {
                    OfficeEvents(deliveries: false)
                } label: {
                    Label("定期安排", systemImage: "calendar")
                }
                NavigationLink {
                    OfficeEvents(deliveries: true)
                } label: {
                    Label("交付记录", systemImage: "tray")
                }
                NavigationLink {
                    WorkspaceNotes()
                } label: {
                    Label("办公记忆", systemImage: "bookmark")
                }
                NavigationLink {
                    Inventory(mode: .results)
                } label: {
                    Label("查看成果", systemImage: "doc.on.doc")
                }
            }
        }.workspacePage().navigationTitle("办公与交付")
    }
    private func document(_ kind: String) -> some View {
        let tint: Color = kind == "docx" ? .ocean : (kind == "pptx" ? .apricot : .positive)
        return ZStack {
            RoundedRectangle(cornerRadius: 9).fill(tint.opacity(0.18)).rotationEffect(.degrees(-10))
            RoundedRectangle(cornerRadius: 9).fill(tint.gradient)
            Text(kind.uppercased()).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(
                Color.paper)
        }.frame(width: 44, height: 54).accessibilityHidden(true)
    }
}

private struct OfficeJob: View {
    let kind: String
    @Environment(Session.self) private var session
    @State private var outputs = [OfficeOutput()]
    @State private var file: LocalFile?
    @State private var picking = false
    @State private var title = ""
    @State private var scheduled = false
    @State private var start = Date().addingTimeInterval(3600)
    @State private var interval = "1440"
    @State private var delivery = "result"
    @State private var error = ""
    @State private var busy = false
    @State private var receipt = JSON()
    @State private var uploaded = ""
    @State private var requestID = identifier()
    static func label(_ kind: String) -> String {
        kind == "docx" ? "填写 Word 模板" : (kind == "pptx" ? "制作演示文稿" : "处理 Excel")
    }
    var body: some View {
        Form {
            if receipt.missing {
                Section("模板与任务") {
                    Button(file?.name ?? "选择 .\(kind) 文件", systemImage: "paperclip") { picking = true }
                    TextField("描述要生成的内容", text: $title, axis: .vertical).lineLimit(2...5)
                }
                ForEach($outputs) { $item in
                    Section("输出设置") {
                        OutputEditor(item: $item, kind: kind)
                        if outputs.count > 1 {
                            Button("移除此输出", role: .destructive) {
                                let id = item.id
                                outputs.removeAll { $0.id == id }
                            }
                        }
                    }
                }
                if outputs.count < 4 { Button("添加一份输出", systemImage: "plus") { outputs.append(OfficeOutput()) } }
                Section {
                    Toggle("定期执行", isOn: $scheduled)
                    if scheduled {
                        DatePicker("首次执行", selection: $start, in: Date()...)
                        TextField("间隔分钟数", text: $interval).keyboardType(.numberPad)
                        Picker("交付方式", selection: $delivery) {
                            Text("直接交付").tag("result")
                            Text("每日汇总").tag("digest")
                            Text("只记录").tag("record")
                        }
                    }
                }
                Notice(error)
                ActionButton(title: scheduled ? "创建定期安排" : "开始处理", busy: busy) { submit() }
                    .disabled(file == nil || title.trimmed.isEmpty).listRowBackground(Color.clear)
            } else if scheduled {
                NavigationLink("查看定期安排") { OfficeEvents(deliveries: false) }
            } else {
                NavigationLink("已提交，查看进度") {
                    WorkDetail(row: JSON(["id": receipt.task_id.string, "instruction": title]), book: true)
                }
            }
        }.workspacePage().disabled(busy).navigationTitle(Self.label(kind)).navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: kind) ?? .data]) {
                result in
                guard case .success(let url) = result else { return }
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        file = try await LocalFile.read(url, formats: [kind])
                        uploaded = ""
                        error = ""
                        requestID = identifier()
                    } catch { self.error = error.localizedDescription }
                }
            }
    }
    func submit() {
        guard let file, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let operation = try OfficeOutput.request(outputs, ext: kind)
                guard !scheduled || (1...525600).contains(Int(interval) ?? 0) else { throw Failure("请填写有效的执行间隔。") }
                let api = session.api
                if uploaded.isEmpty {
                    var req = try api.request("/assistant/files?filename=" + file.name.escaped, method: "POST")
                    req.httpBody = file.bytes
                    req.setValue(file.mime, forHTTPHeaderField: "Content-Type")
                    let result = try JSON(data: await api.download(req))
                    uploaded = try result[dynamicMember: "id"].required()
                }
                let task: Fields = [
                    "instruction": title.trimmed, "operation": operation,
                    "inputs": [["type": "file_version", "id": uploaded]],
                ]
                if scheduled {
                    let body: Fields = [
                        "title": String(title.trimmed.prefix(200)), "start_at": start.ISO8601Format(),
                        "interval_minutes": Int(interval) ?? 0, "delivery": delivery, "task": task,
                    ]
                    receipt = try await api.call("/assistant/schedules", body, key: requestID)
                } else {
                    receipt = try await api.call("/assistant/tasks", task, key: requestID)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct OutputEditor: View {
    @Binding var item: OfficeOutput
    let kind: String
    var body: some View {
        if kind == "xlsx" {
            Picker("处理方式", selection: $item.group) {
                Text("排序").tag(false)
                Text("汇总").tag(true)
            }
            TextField("工作表名称", text: $item.sheet)
            TextField("区域，如 A1:D100", text: $item.cells)
            TextField(item.group ? "分组列，如 A" : "排序列，如 C", text: $item.column)
            if item.group {
                TextField("数值列，如 B", text: $item.value)
                TextField("输出表名", text: $item.output)
            } else {
                Toggle("降序", isOn: $item.descending)
            }
        } else {
            if kind == "pptx" { Stepper("版式编号 \(item.layout)", value: $item.layout, in: 0...63) }
            Text(kind == "docx" ? "每行一个字段，例如 name=陈晨。" : "每行一页，用 | 分隔标题与要点，例如 计划 | 调研 | 验收。")
                .font(.footnote).foregroundStyle(Color.subtext)
            TextField(kind == "docx" ? "字段名=内容" : "标题 | 要点", text: $item.specification, axis: .vertical)
                .lineLimit(4...15).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }
}

private struct OfficeEvents: View {
    let deliveries: Bool
    @Environment(Session.self) private var session
    @State private var revision = 0
    @State private var error = ""
    @State private var busy = false
    var body: some View {
        RemoteList(path: deliveries ? "/assistant/deliveries" : "/assistant/schedules", revision: revision) { data in
            Notice(error)
            if data.items.isEmpty { StatePanel(title: deliveries ? "还没有交付" : "没有定期安排", detail: "", havi: true) }
            ForEach(data.items) { row in
                Section {
                    if deliveries {
                        NavigationLink {
                            WorkDetail(row: JSON(["id": row.task_id.string]), book: true)
                        } label: {
                            InventoryLabel(row: row, title: row.title.string)
                        }
                        if row.read_at.missing { Button("标为已读") { change(row) }.disabled(busy) }
                    } else {
                        Toggle(row.title.string, isOn: Binding(get: { row.enabled.flag }, set: { _ in change(row) }))
                            .disabled(busy)
                        Text(
                            "每 \(row.interval_minutes.number) 分钟 · "
                                + String(row.next_at.string.prefix(16)).replacingOccurrences(of: "T", with: " ")
                        ).font(.caption).foregroundStyle(Color.subtext)
                    }
                }
            }
        }.navigationTitle(deliveries ? "交付记录" : "定期安排")
    }
    func change(_ item: JSON) {
        busy = true
        Task {
            defer { busy = false }
            do {
                if deliveries {
                    try await session.api.call("/assistant/deliveries/" + item.id.escaped + "/read", method: "PUT")
                } else {
                    try await session.api.call(
                        "/assistant/schedules/" + item.id.escaped, ["enabled": !item.enabled.flag], method: "PATCH")
                }
                revision += 1
                error = ""
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct WriteDestination: View {
    let artifact: String
    let version: String
    @State var filename: String
    @Environment(Session.self) private var session
    @State private var error = ""
    @State private var write = JSON()
    @State private var busy = false
    @State private var confirm = false
    @State private var history = [JSON]()
    var body: some View {
        RemoteList(path: "/assistant/document-targets") { data in
            Section("写入位置") {
                TextField("文件名", text: $filename)
                if data.items.isEmpty { Text("服务端尚未配置文档位置。").foregroundStyle(Color.subtext) }
                ForEach(data.items, id: \.kind.string) { target in
                    Button(target[dynamicMember: "label"].string.or(target.kind.string)) { prepare(target) }.disabled(
                        busy || filename.trimmed.isEmpty)
                }
            }
            Notice(error)
            if !write.missing {
                LabeledContent("写入状态") { StatusPill(status: write.status.string) }
            }
            Section("记录") {
                ForEach(history) { row in
                    Text(row.destination.string)
                    StatusPill(status: row.status.string)
                    if row.status.string == "needs_reconciliation" {
                        Button("核对结果") { act(row, approve: false) }.disabled(busy)
                    } else if row.status.string == "pending_approval" {
                        Button("核对并确认") {
                            write = row
                            confirm = true
                        }.disabled(busy)
                    }
                }
            }
        }.navigationTitle("写入文档").task { await load() }
            .confirmationDialog(
                "写入 \(write.destination.string)？\(write.expected_version.missing ? "" : "已有文件会被替换。")",
                isPresented: $confirm, titleVisibility: .visible
            ) {
                Button("确认写入") { act(write, approve: true) }
            }
    }
    func load() async {
        do {
            history = try await session.api.call("/assistant/document-writes?version_id=" + version.escaped).rows()
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
    func prepare(_ target: JSON) {
        busy = true
        Task {
            defer { busy = false }
            do {
                write = try await session.api.call(
                    "/assistant/document-writes",
                    [
                        "target": target.kind.string, "filename": filename.trimmed, "version_id": version,
                        "artifact_id": artifact,
                    ], key: identifier())
                confirm = write.status.string == "pending_approval"
                error = ""
                await load()
            } catch { self.error = error.localizedDescription }
        }
    }
    func act(_ row: JSON, approve: Bool) {
        busy = true
        Task {
            defer { busy = false }
            do {
                write = try await session.api.call(
                    "/assistant/document-writes/" + row.id.escaped + (approve ? "/apply" : "/reconcile"),
                    approve ? ["approved": true] : nil, method: "POST")
                error = ""
            } catch { self.error = error.localizedDescription }
            await load()
        }
    }
}
