import SwiftUI

struct RunMetrics: View {
    let id: String
    var body: some View {
        RemoteList(path: "/haivos/loops/" + id.escaped + "/metrics") { data in
            Section("全部版本") { summary(data) }
            ForEach(data.by_revision.items, id: \.spec_revision_id.string) { version in
                Section("版本 " + String(version.spec_revision_id.string.prefix(8))) { summary(version) }
            }
        }.navigationTitle("运行统计")
    }
    @ViewBuilder private func summary(_ data: JSON) -> some View {
        let total = data.total_runs.number
        let terminal = data.terminal_runs.number
        let success = data.succeeded_runs.number
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(total.formatted()).font(.largeTitle.bold()).monospacedDigit()
            Text("次运行").foregroundStyle(Color.subtext)
        }.padding(.vertical, 5)
        if terminal > 0 {
            let rate = Double(success) / Double(terminal)
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("成功率", value: rate.formatted(.percent.precision(.fractionLength(1))))
                ProgressView(value: min(rate, 1)).tint(.positive)
                Text("已结束 \(terminal) 次，成功 \(success) 次").font(.caption).foregroundStyle(Color.subtext)
            }
        }
        if let duration = data.average_duration_ms.raw as? Double {
            LabeledContent("平均耗时", value: (duration / 1000).formatted(.number.precision(.fractionLength(1))) + " 秒")
        }
        if let counts = data.status_counts.raw as? [String: Int] {
            ForEach(counts.keys.sorted(), id: \.self) { status in
                HStack {
                    StatusPill(status: status)
                    Spacer()
                    Text("\(counts[status] ?? 0) 次")
                }
            }
        }
    }
}

struct RunDetails: View {
    let id: String
    @Environment(Session.self) private var session
    @State private var revision = 0
    @State private var error = ""
    @State private var note = ""
    @State private var busy = false
    @State private var action = ""
    @State private var version: Int?
    private var path: String { "/haivos/loop-runs/" + id.escaped }
    private var labels: [String: String] {
        ["accept_review": "接受结果并完成", "reject": "拒绝并标记为失败", "resume": "继续执行", "cancel": "结束运行"]
    }

    var body: some View {
        RemoteList(path: path, revision: revision) { run in
            if busy { ProgressView() }
            if !error.isEmpty { Notice(error) }
            Section {
                HStack {
                    StatusPill(status: run.status.string)
                    Spacer()
                    Text(run.shortDate).font(.caption).foregroundStyle(Color.subtext)
                }
                if !run.result_summary.string.isEmpty { RichText(run.result_summary.string) }
                if !run.failure_reason.string.isEmpty { Notice(run.failure_reason.string) }
                if !run.human_reason.string.isEmpty { Text(run.human_reason.string) }
            }
            if run.id == id && !run.state_version.missing { controls(run) }
            if !run.attempts.items.isEmpty {
                Section("执行记录") {
                    ForEach(run.attempts.items) { attempt in
                        HStack {
                            Text("第 \(attempt.attempt_no.number) 次")
                            Spacer()
                            StatusPill(status: attempt.status.string)
                        }
                        if !attempt.failure_class.string.isEmpty { Notice(attempt.failure_class.string) }
                        if !attempt.conversation_id.string.isEmpty {
                            NavigationLink("查看过程") { ExecutionTranscript(id: attempt.conversation_id.string) }
                        }
                    }
                }
            }
            if !run.verifications.items.isEmpty {
                Section("验证") {
                    ForEach(run.verifications.items) { check in
                        DisclosureGroup {
                            Text(verbatim: check.command.string).reading(code: true)
                            Text(verbatim: check.output_preview.string).reading(code: true).textSelection(.enabled)
                        } label: {
                            HStack {
                                Text(check.name.string.or(check.kind.string))
                                Spacer()
                                StatusPill(status: check.status.string)
                            }
                        }
                    }
                }
            }
            if !run.worktree.missing {
                Section("工作树") {
                    LabeledContent("分支", value: run.worktree.worktree_branch.string)
                    LabeledContent("状态", value: statusName(run.worktree.state.string))
                    Notice(run.worktree.last_error.string)
                }
            }
        }.navigationTitle("运行详情").navigationBarTitleDisplayMode(.inline)
            .confirmationDialog(
                "确认" + (labels[action] ?? "") + "？",
                isPresented: .init(get: { version != nil }, set: { if !$0 { version = nil } }),
                titleVisibility: .visible, presenting: version
            ) { number in
                Button(labels[action] ?? "确认", role: action == "cancel" || action == "reject" ? .destructive : nil) {
                    respond(number)
                }
            }
    }
    @ViewBuilder private func controls(_ run: JSON) -> some View {
        if run.status.string == "waiting_for_human" {
            let review =
                run.failure_reason.string.isEmpty && (run.attempts.items.last?.failure_class.string ?? "").isEmpty
            Section("等待处理") {
                if review {
                    choice("accept_review", run)
                    choice("reject", run)
                } else {
                    choice("cancel", run)
                }
                TextField("继续执行的补充要求", text: $note, axis: .vertical)
                choice("resume", run).disabled(review && note.trimmed.isEmpty)
            }.disabled(busy)
        } else if ["pending", "preparing", "running", "verifying", "retrying"].contains(run.status.string) {
            choice("cancel", run).disabled(busy)
        }
    }
    private func choice(_ key: String, _ run: JSON) -> some View {
        Button(labels[key] ?? key, role: key == "cancel" || key == "reject" ? .destructive : nil) {
            action = key
            version = run.state_version.number
        }
    }
    private func respond(_ number: Int) {
        guard !busy else { return }
        busy = true
        let payload: [String: String] = action == "resume" && !note.trimmed.isEmpty ? ["note": note.trimmed] : [:]
        let body: Fields = [
            "action": action, "expected_state_version": number, "idempotency_key": identifier(), "payload": payload,
        ]
        Task {
            defer {
                busy = false
                revision += 1
            }
            do {
                try await session.api.call(path + "/actions", body)
                error = ""
                note = ""
            } catch { self.error = error.localizedDescription }
        }
    }
}

// Automation and knowledge runs are inspected without re-dispatching chat input.
struct ExecutionTranscript: View {
    let id: String
    @Environment(Session.self) private var session
    @State private var model: ChatModel
    init(id: String) {
        self.id = id
        _model = State(initialValue: ChatModel(room: Room(channel: .cloud, id: id), initial: ""))
    }
    var body: some View {
        RemoteList(path: model.room.history(nil)) { page in
            if !page.history.next_before.string.isEmpty {
                NavigationLink("较早的执行记录") { EarlierActivity(room: model.room, before: page.history.next_before.string) }
            }
            if !model.warning.isEmpty { Notice(model.warning) }
            ForEach(page.messages.items.compactMap(Line.history)) { line in
                MessageRow(line: line, model: model, canFork: false)
            }
            if page.messages.items.isEmpty { StatePanel(title: "暂时没有记录", detail: "下拉刷新以查看最新进展。", symbol: "clock") }
        }.navigationTitle("执行过程").task { model.configure(session.api, account: nil) }
    }
}
private struct EarlierActivity: View {
    let room: Room
    let before: String
    var body: some View {
        RemoteList(path: room.history(before)) { page in
            if !page.history.next_before.string.isEmpty && page.history.next_before.string != before {
                NavigationLink("较早的执行记录") { EarlierActivity(room: room, before: page.history.next_before.string) }
            }
            ForEach(page.messages.items.compactMap(Line.history)) { line in
                if !line.tool.isEmpty { Label(line.tool, systemImage: "terminal") }
                RichText(line.text)
            }
        }.navigationTitle("执行过程")
    }
}
