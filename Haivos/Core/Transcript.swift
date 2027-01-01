import Foundation
#if canImport(CoreGraphics)
    import CoreGraphics
#endif

enum Channel: Hashable {
    case cloud
    case computer(String)
    case havi, workbook

    var device: String? {
        if case .computer(let id) = self { return id }
        return nil
    }
    var agent: Bool { self == .cloud || device != nil }
    var label: String {
        switch self {
        case .cloud: "Haivos"
        case .computer: "电脑会话"
        case .havi: "Havi"
        case .workbook: "工作簿"
        }
    }
}

struct Room: Hashable, Identifiable {
    var channel: Channel
    var id = ""
    var title = ""
    var project = ""
    var context = ""
    var base: String { "/haivos/chat/completions/" + id.escaped }

    func history(_ before: String?) -> String {
        let page =
            before.map { "history_limit=40&before_message_id=" + $0.escaped } ?? "history_limit=100&history_turns=5"
        return base + "/bootstrap?for_replay=true&tool_result_refs=true&" + page
    }
}

struct Line: Identifiable {
    var id: String
    var text: String
    var mine = false
    var photos: [String] = []
    var documents: [JSON] = []
    var tool = ""
    var ref = JSON()
    var files: [JSON] = []
    var reply = ""
    var report = JSON()
    var sources = JSON()
    var changes = JSON()
    var contentRef = JSON()
    var commentary = false
    var runID = ""
    var failed = false
    var stream: StreamingReply?
    var inputID = ""

    var execution: ExecutionTiming?
    var approvalArguments = JSON()
    var operation: ToolOperation?
    var running = false
    var created: Date?

    // Keep files, approvals and diffs accessible when the process is folded.
    var isActivity: Bool {
        !mine && (commentary || !tool.isEmpty) && (!failed || !tool.isEmpty) && changes.missing
            && photos.isEmpty && documents.isEmpty && files.isEmpty && reply.isEmpty
    }

    func messageTime(now: Date = .now, calendar: Calendar = .current) -> String? {
        guard let created else { return nil }
        let date = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: created)
        guard let year = date.year, let month = date.month, let day = date.day,
              let hour = date.hour, let minute = date.minute else { return nil }
        let time = String(format: "%02d:%02d", hour, minute)
        if calendar.isDate(created, inSameDayAs: now) { return time }
        let part = String(format: "%02d/%02d", month, day) + " " + time
        return year == calendar.component(.year, from: now) ? part : "\(year)/" + part
    }

    static func failedStep(_ data: JSON) -> Bool {
        ["error", "failed", "failure", "denied", "rejected", "cancelled", "canceled", "interrupted"]
            .contains(data.status.string.lowercased()) || data.is_error.flag || !data.error.string.isEmpty
    }

    static func historyPage(_ items: [JSON]) -> [Line] {
        var result = [Line]()
        result.reserveCapacity(items.count)
        var processStart: Int?
        for item in items {
            let error = item.display_type.string == "error"
            if item.display_type.string == "agent_done" || error {
                if let index = processStart {
                    let id = item.data.run_id.string.or(item.run_id.string)
                    if id.isEmpty || result[index].runID.isEmpty || result[index].runID == id {
                        result[index].execution = ExecutionTiming(item.data, error: error)
                    }
                }
                processStart = nil
                if !error { continue }
            }
            guard let line = history(item) else { continue }
            if line.mine { processStart = nil }
            if line.isActivity && (processStart == nil || result.last?.runID != line.runID) {
                processStart = result.count
            }
            result.append(line)
        }
        return result
    }

    static func history(_ item: JSON) -> Line? {
        let kind = item.display_type.string
        let data = item.data
        guard !item.message_id.string.isEmpty, item.state_action.string != "tombstone" else { return nil }
        var line = Line(id: item.message_id.string, text: data.content.string, mine: kind == "user")
        if kind == "error" { line.text = data.message.string.or(line.text) }
        if kind == "user" || (kind == "assistant" && data.phase.string != "commentary") {
            line.created = item.created_at.string.serverDate
        }
        line.inputID = data.client_input_id.string.or(data.queued_input_id.string)
        line.sources = data.source_summary
        line.runID = data.run_id.string.or(item.run_id.string)
        line.commentary = kind == "commentary" || (kind == "assistant" && data.phase.string == "commentary")
        line.failed = kind == "error" || failedStep(data)
        line.changes = data.diff
        line.contentRef = item.content_ref
        line.documents = data.content_parts.items.filter {
            ["document", "media"].contains($0.type.string) && !$0.attachment_id.string.isEmpty
        }
        var refs = data.images.items + [data.image]
        refs += data.content_parts.items.filter { $0.type.string == "image" }
        refs += data.attachments.items.filter { $0.kind.string == "image" }
        for ref in refs {
            let id = ref.attachment_id.string.or(ref.id)
            if !id.isEmpty && !line.photos.contains(id) { line.photos.append(id) }
        }
        if kind == "tool_call" || kind == "subagent_start" {
            line.tool = data.tool_name.string.or(data.display_name.string.or("子任务"))
            line.ref = item.tool_result_ref
            line.operation = kind == "subagent_start" ? ToolOperation(data.display_name.string, data, subagent: true)
                : ToolOperation(line.tool, data.arguments)
            line.operation?.receive(data)
            line.text = detail(data).or(data.goal.string)
        } else if !["user", "assistant", "plan", "commentary", "error"].contains(kind) {
            line.text = ""
        }
        return line.text.isEmpty && line.photos.isEmpty && line.documents.isEmpty && line.tool.isEmpty ? nil : line
    }

    static func detail(_ data: JSON) -> String {
        let args = data.arguments
        let result = data.result
        return [
            args.missing ? "" : args.command.string.or(args.pretty),
            result.missing ? "" : result.string.or(result.pretty),
        ].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    // Be conservative with structured payloads. A reference or approval can
    // change while its visible text and message ID remain identical.
    private var plainSnapshot: Bool {
        documents.isEmpty && files.isEmpty && photos.isEmpty && tool.isEmpty && stream == nil
            && ref.missing && report.missing && sources.missing && changes.missing && contentRef.missing
    }

    func matchesPlainSnapshot(_ other: Line) -> Bool {
        id == other.id && mine == other.mine && commentary == other.commentary && failed == other.failed
            && execution == other.execution && created == other.created
            && runID == other.runID && inputID == other.inputID && reply == other.reply
            && plainSnapshot && other.plainSnapshot && text.utf8.elementsEqual(other.text.utf8)
    }

    static func merge(_ old: [Line], _ latest: [Line]) -> [Line] {
        var seen = Set<String>()
        seen.reserveCapacity(old.count + latest.count)
        var result = [Line]()
        result.reserveCapacity(old.count + latest.count)
        for line in latest.reversed() where seen.insert(line.id).inserted { result.append(line) }
        for line in old.reversed() where seen.insert(line.id).inserted { result.append(line) }
        result.reverse()
        return result
    }
}

/// Each consecutive activity gets one scroll target. Preserve the original
/// IDs so a search hit can reveal the matching step without rewriting history.
struct TranscriptBlock: Identifiable, Equatable {
    let id: String
    let activity: Bool
    // Offsets refer to this timeline revision only. Avoid allocating an array
    // per message or retaining old row buffers in the index.
    var range: Range<Int>

    // Match group() without creating an array per message just to scroll.
    static func target(for id: String, in lines: [Line]) -> String? {
        guard var index = lines.lastIndex(where: { $0.id == id }) else { return nil }
        guard lines[index].isActivity else { return id }
        let run = lines[index].runID
        while index > 0, lines[index - 1].isActivity, lines[index - 1].runID == run {
            index -= 1
        }
        return lines[index].id
    }

    static func group(_ lines: [Line]) -> [TranscriptBlock] {
        var blocks = [TranscriptBlock]()
        blocks.reserveCapacity(lines.count)
        for (i, line) in lines.enumerated() {
            let activity = line.isActivity
            if activity, let last = blocks.indices.last, blocks[last].activity, lines[i - 1].runID == line.runID {
                blocks[last].range = blocks[last].range.lowerBound..<(i + 1)
            } else {
                blocks.append(TranscriptBlock(id: line.id, activity: activity, range: i..<(i + 1)))
            }
        }
        return blocks
    }
}

struct LiveRun {
    let conversation: String
    let run: String
    var sequence = -1
    private(set) var visibleSequence = -1
    // Continue painting the live text without rebuilding prior tool groups.
    private(set) var activitySequence = -1
    var started = Date()
    private(set) var runningIDs = Set<String>()
    var thinking = false
    var retry: String?
    var compacting = false
    var timing: ExecutionTiming?
    var commentaryBlocks = Set<String>()
    var lines = [Line]()
    var requests = [JSON]()
    var finished = false
    var issue = ""

    var inlineWait: Bool {
        guard !compacting, let last = lines.last, last.isActivity, !last.tool.isEmpty else { return false }
        return (last.operation?.family ?? .tools) == .tools
    }

    var waiting: String? {
        guard !finished, requests.isEmpty, runningIDs.isEmpty else { return nil }
        if compacting { return "正在压缩上下文" }
        if let last = lines.last, last.tool.isEmpty && !last.commentary && !last.text.isEmpty { return nil }
        if let retry { return retry }
        return thinking ? "正在思考" : "正在处理"
    }

    // Join only contiguous, ordered text for the same block and phase.
    // All boundaries and replayed events use the ordinary reducer.
    mutating func applyBatch(_ events: [JSON]) {
        var i = 0
        while i < events.count {
            let first = events[i]
            i += 1
            guard i < events.count, var fields = first.raw as? Fields,
                  fields["type"] as? String == "text_delta",
                  fields["conversation_id"] as? String == conversation, fields["run_id"] as? String == run,
                  var seq = fields["sequence"] as? Int, seq > sequence,
                  var data = fields["data"] as? Fields,
                  var text = data["content"] as? String, !text.isEmpty else {
                apply(first)
                continue
            }
            let start = i
            let block = data["block_id"] as? String
            let phase = data["phase"] as? String
            while i < events.count {
                guard let next = events[i].raw as? Fields, next["type"] as? String == "text_delta",
                      next["conversation_id"] as? String == conversation, next["run_id"] as? String == run,
                      let n = next["sequence"] as? Int, n > seq,
                      let payload = next["data"] as? Fields, payload["block_id"] as? String == block,
                      payload["phase"] as? String == phase,
                      let delta = payload["content"] as? String, !delta.isEmpty else { break }
                text += delta
                seq = n
                i += 1
            }
            if i > start {
                fields["sequence"] = seq
                data["content"] = text
                fields["data"] = data
                apply(JSON(fields))
            } else { apply(first) }
        }
    }

    mutating func apply(_ event: JSON) {
        guard !finished, let fields = event.raw as? Fields,
            fields["conversation_id"] as? String == conversation, fields["run_id"] as? String == run,
            let seq = fields["sequence"] as? Int, seq > sequence, let type = fields["type"] as? String,
            let payload = fields["data"] as? Fields
        else { return }
        sequence = seq
        if type == "text_delta" || type == "text_phase" {
            let id = "live-" + run + "-" + (payload["block_id"] as? String ?? "")
            if let phase = payload["phase"] as? String, !phase.isEmpty {
                if phase == "commentary" { commentaryBlocks.insert(id) } else { commentaryBlocks.remove(id) }
            }
            if type == "text_phase" {
                if let index = lines.lastIndex(where: { $0.id == id }) {
                    let commentary = commentaryBlocks.contains(id)
                    if lines[index].commentary != commentary {
                        lines[index].commentary = commentary
                        activitySequence = seq
                        visibleSequence = seq
                    }
                }
                return
            }
            let content = payload["content"] as? String ?? ""
            guard !content.isEmpty else { return }
            thinking = false
            retry = nil
            visibleSequence = seq
            if let index = lines.lastIndex(where: { $0.id == id }) {
                if lines[index].commentary || commentaryBlocks.contains(id) { activitySequence = seq }
                lines[index].stream?.append(content)
                lines[index].text += content
                lines[index].commentary = commentaryBlocks.contains(id)
            } else {
                activitySequence = seq
                var stream = StreamingReply()
                stream.append(content)
                lines.append(Line(id: id, text: content, commentary: commentaryBlocks.contains(id), stream: stream))
            }
            return
        }
        let data = JSON(payload)
        let call = data.call_id.string
        switch type {
        case "thinking_start", "thinking_delta":
            guard !thinking else { return }
            thinking = true
            retry = nil
        case "thinking_end":
            thinking = false
        case "status":
            switch data.event_type.string {
            case "llm.retry":
                let attempt = data.detail.attempt.number
                let limit = data.detail.max_attempts.number
                guard attempt >= 2, attempt <= limit else { return }
                retry = "正在重试 \(attempt - 1)/\(limit - 1)"
            case "llm.response":
                guard retry != nil else { return }
                retry = nil
            case "context.usage":
                guard data.detail.kind.string != "microcompact", let flag = data.detail.compacting.raw as? Bool,
                      compacting != flag else { return }
                compacting = flag
            default: return
            }
        case "permission_request", "ask_user_request":
            guard !call.isEmpty else { return }
            var request = event
            if type == "permission_request", data.tool_name.missing || data.arguments.missing,
               let parent = lines.last(where: { $0.id == "tool-" + data.parent_call_id.string.or(call) }) {
                var details = payload
                if data.tool_name.missing && parent.tool != "工具" { details["tool_name"] = parent.tool }
                if data.arguments.missing { details["arguments"] = parent.approvalArguments.raw }
                var enriched = fields
                enriched["data"] = details
                request = JSON(enriched)
            }
            if let index = requests.firstIndex(where: { $0.data.call_id.string == call }) {
                requests[index] = request
            } else {
                requests.append(request)
            }
        case "subagent_start":
            runningIDs.insert("agent-" + data.instance_id.string)
            lines.append(
                Line(
                    id: "agent-" + data.instance_id.string, text: data.goal.string.or(data.description.string),
                    tool: data.display_name.string.or("子任务"), operation: ToolOperation(data.display_name.string, data, subagent: true), running: true))
        case "subagent_complete":
            runningIDs.remove("agent-" + data.instance_id.string)
            if let index = lines.lastIndex(where: { $0.id == "agent-" + data.instance_id.string }) {
                lines[index].running = false
                lines[index].approvalArguments = JSON()
                lines[index].failed = Line.failedStep(data)
                lines[index].text +=
                    "\n" + data.result.string.or(data.summary.string.or(statusName(data.status.string)))
            }
        case "tool_call":
            runningIDs.insert("tool-" + call)
            thinking = false
            retry = nil
            let name = data.tool_name.string.or("工具")
            lines.append(Line(id: "tool-" + call, text: Line.detail(data), tool: name,
                              approvalArguments: data.arguments, operation: ToolOperation(name, data.arguments), running: true))
        case "tool_result":
            runningIDs.remove("tool-" + call)
            requests.removeAll { $0.data.call_id.string == call }
            if let index = lines.lastIndex(where: { $0.id == "tool-" + call }) {
                lines[index].text += "\n" + Line.detail(data)
                lines[index].running = false
                lines[index].approvalArguments = JSON()
                lines[index].failed = Line.failedStep(data)
                lines[index].operation?.receive(data)
                lines[index].changes = data.diff
                lines[index].photos = data.images.items.map { $0.attachment_id.string.or($0.id) }.filter { !$0.isEmpty }
            }
        case "error", "agent_done":
            if event.type.string == "error" { issue = data.message.string.or(data.content.string.or("执行中断")) }
            requests.removeAll()
            runningIDs.removeAll()
            for index in lines.indices where lines[index].running { lines[index].running = false }
            timing = ExecutionTiming(data, fallback: Date().timeIntervalSince(started), error: type == "error")
            finished = true
        default: return
        }
        activitySequence = seq
        visibleSequence = seq
    }
}

extension Service {
    static func dispatchBody(_ room: Room, item: JSON) throws -> Fields {
        var body: Fields = [
            "conversation_id": room.id, "queued_input_id": try item[dynamicMember: "id"].required(),
            "message": item.text.string,
        ]
        let options = item.opts
        if !options.contentParts.missing { body["content_parts"] = options.contentParts.raw }
        if room.channel == .cloud {
            if options.fastMode.flag { body["fast_mode"] = true }
            if !options.selectedExtensions.missing { body["selected_extensions"] = options.selectedExtensions.raw }
            if !options.targetAgentId.string.isEmpty { throw Failure("指定本机智能体的队列请在电脑上继续。") }
            if !["", "none"].contains(options.planAction.string) { throw Failure("请在原客户端处理旧版计划消息。") }
        }
        if !options.model.string.isEmpty { body["model"] = options.model.string }
        if !options.reasoningEffort.string.isEmpty { body["reasoning_effort"] = options.reasoningEffort.string }
        if !options.permissionMode.string.isEmpty { body["permission_mode"] = options.permissionMode.string }
        return body
    }

    #if !os(Linux) || DEBUG
    // The initial POST is already an SSE stream. Only reconnect via GET.
    func dispatch(_ room: Room, item: JSON, started: @escaping (String) async -> Void,
                  consume: (JSON) async throws -> Bool) async throws {
        let fields = try Self.dispatchBody(room, item: item)
        if let device = room.channel.device {
            _ = try await relay(device, "send", fields)
            return
        }
        try await events("/haivos/chat/completions", body: fields, started: started, consume: consume)
    }

    #endif
    #if !os(Linux)
        func events(_ path: String, after: Int? = nil, body: Fields? = nil,
                    started: ((String) async -> Void)? = nil, consume: (JSON) async throws -> Bool) async throws {
            #if DEBUG
                if sample != nil {
                    if let body { try await previewStream(body, started: started, consume: consume) }
                    return
                }
            #endif
            var req = try request(path, method: body == nil ? "GET" : "POST", body: body)
            req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            if let after { req.setValue(String(after), forHTTPHeaderField: "Last-Event-ID") }
            let (bytes, response) = try await Self.session.bytes(for: req)
            defer { bytes.task.cancel() }
            try Self.validate(response)
            if let started {
                guard let id = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "x-haivos-run-id"),
                    !id.isEmpty else { throw Failure("尚未收到执行回执，请刷新查看。") }
                try Task.checkCancellation()
                await started(id)
            }
            guard response.mimeType == "text/event-stream" else { throw Failure("服务未提供事件流。") }
            for try await line in bytes.lines where line.hasPrefix("data:") {
                try Task.checkCancellation()
                let payload = String(line.dropFirst(5)).trimmed
                if payload == "[DONE]" { break }
                if payload.isEmpty { continue }
                guard payload.utf8.count < 1_048_576 else { throw Failure("事件过大，请刷新会话。") }
                if try await !consume(JSON(data: Data(payload.utf8))) { return }
            }
        }
    #endif
}

enum ActivityState {
    case running, attention, completed, stopped, other

    init(rawStatus: String) {
        switch rawStatus {
        case "queued", "running", "planning", "stopping", "active", "in_progress", "preparing": self = .running
        case "needs_input", "waiting", "pending", "blocked", "needs_attention", "pending_approval",
             "waiting_for_human", "awaiting_review": self = .attention
        case "succeeded", "completed", "complete": self = .completed
        case "failed", "error", "interrupted", "cancelled", "canceled": self = .stopped
        default: self = .other
        }
    }

    var filter: Int {
        switch self {
        case .running: 1
        case .attention: 2
        case .completed: 3
        case .stopped, .other: -1
        }
    }
}

struct HaviActivity: Identifiable {
    enum Source: String { case work, workbook, request }
    enum Section: String, CaseIterable {
        case active = "处理中", completed = "已完成", stopped = "已停止", other = "其他"
    }
    let row: JSON
    let source: Source
    let state: ActivityState
    let title: String
    let detail: String
    var id: String { source.rawValue + "-" + (source == .request ? row.message_id.string : row.id) }
    var scheduled: Bool { row.scheduled.flag || !row.commitment_id.string.isEmpty }
    var section: Section {
        switch state {
        case .attention, .running: .active
        case .completed: .completed
        case .stopped: .stopped
        case .other: .other
        }
    }

    init(_ row: JSON, source: Source) {
        self.row = row
        self.source = source
        state = source == .request ? .attention : ActivityState(rawStatus: row.status.string)
        let input = row.content.string.or(row.instruction.string).or(row.question.string).trimmed
        let name = row.title.string.or(row.conversation_title.string).trimmed
        // A work task can have only an instruction. Split at its first sentence,
        // without repeating that title as the summary or inventing a result.
        let first = input.prefix(32).prefix { !$0.isNewline && !"。！？!?".contains($0) }
        title = name.or(String(first).trimmed).or("任务")
        let rest = name.isEmpty || name == input
            ? String(input.dropFirst(name.isEmpty ? first.count : input.count)
                .drop(while: { $0.isWhitespace || "。！？!?".contains($0) })) : input
        let output = row.output.string.or(row.response.string)
        let error = row.error.string.or(row.error_message.string)
        let summary = (state == .stopped ? error.or(output) : output.or(error)).or(rest)
        detail = summary.prefix(240).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

func statusName(_ status: String) -> String {
    [
        "running": "执行中", "queued": "已排队", "planning": "规划中", "needs_input": "需要补充信息",
        "waiting": "等待回复", "interrupted": "已中断", "succeeded": "已完成", "completed": "已完成",
        "stopping": "正在停止", "failed": "失败", "cancelled": "已停止", "active": "进行中", "paused": "已暂停",
        "accepted": "已受理", "ended": "已结束", "waiting_for_human": "等待确认", "preparing": "准备中",
        "disabled": "已停用", "enabled": "已启用", "connected": "已连接", "connecting": "连接中", "in_progress": "执行中",
        "pending_approval": "等待批准", "writing": "写入中", "needs_reconciliation": "待核对", "conflict": "有冲突",
        "expired": "已过期", "verifying": "验证中", "retrying": "正在重试", "skipped": "已跳过", "passed": "通过", "error": "错误",
        "retained": "已保留", "cleaned": "已清理", "cleaning": "清理中", "cleanup_pending": "等待清理", "cleanup_failed": "清理失败",
        "complete": "已完成", "blocked": "受阻", "budget_limited": "已达上限", "idle": "空闲", "incomplete": "未完成",
        "cloning": "克隆中", "needs_attention": "待处理", "canceled": "已停止", "awaiting_review": "等待审核",
        "unsupported": "暂不支持", "pending": "等待处理", "ready": "已就绪",
    ][status] ?? status
}

// Materialize history only on snapshot or paging changes. Stream events and
// keystrokes reuse the same array, including its stable server identifiers.
struct Timeline {
    private(set) var rows = [Line]()
    private(set) var blocks = [TranscriptBlock]()
    private(set) var revision = 0
    private var latestStart = 0
    var lastPrompt: Int? { blocks.lastIndex { rows[$0.range.lowerBound].mine } }

    mutating func clear() {
        rows = []
        blocks = []
        latestStart = 0
        revision += 1
    }

    mutating func replace(_ page: [Line]) {
        if rows.count - latestStart == page.count {
            let indices = latestStart..<rows.count
            if zip(indices, page).allSatisfy({ rows[$0].matchesPlainSnapshot($1) }) { return }
            // The existing tail is already unique and disjoint from the prefix.
            // Keep every incoming field, including changed tool and attachment payloads.
            if zip(indices, page).allSatisfy({ rows[$0].id == $1.id }) {
                // An error or attachment can split an activity even when IDs
                // stay unchanged. Only those structural changes require regrouping.
                let sameGroups = zip(indices, page).allSatisfy { index, line in
                    let active = line.isActivity
                    return active == rows[index].isActivity && (!active || rows[index].runID == line.runID)
                }
                rows.replaceSubrange(latestStart..., with: page)
                if !sameGroups { blocks = TranscriptBlock.group(rows) }
                revision += 1
                return
            }
        }
        var cut = latestStart
        if let first = page.first, let match = rows.lastIndex(where: { $0.id == first.id }) {
            cut = match
        }
        let next = Line.merge(Array(rows.prefix(cut)), page)
        latestStart = max(0, next.count - Set(page.map(\.id)).count)
        rows = next
        blocks = TranscriptBlock.group(rows)
        revision += 1
    }

    mutating func prepend(_ older: [Line]) {
        guard !older.isEmpty else { return }
        let next = Line.merge(older, rows)
        latestStart += next.count - rows.count
        rows = next
        blocks = TranscriptBlock.group(rows)
        revision += 1
    }
}

/// A Sendable snapshot keeps JSON payloads, attachments and the observable
/// timeline off the search worker. Results are excerpts, newest first.
struct MessageMatch: Identifiable, Sendable {
    let id: String
    let mine: Bool
    let text: String

    static func search(_ entries: [MessageMatch], for query: String) async -> [MessageMatch] {
        let term = query.trimmed
        guard !term.isEmpty else { return [] }
        var results = [MessageMatch]()
        for entry in entries.reversed() {
            if Task.isCancelled { return [] }
            let text = entry.text
            guard
                let match = text.range(of: term, options: ListSearch.options)
            else { continue }
            let preview = excerpt(text, match: match)
            // A search window can cut a pair in half. Verify the pairs in
            // the source first, then take the excerpt around the visible term.
            // Keep large messages, user text and literal syntax untouched.
            let label: String
            if !entry.mine, !term.contains("*"), preview.contains("**"), text.utf8.count <= 8192,
               let visible = withoutEmphasis(text),
               let hit = visible.range(of: term, options: ListSearch.options) {
                label = excerpt(visible, match: hit)
            } else {
                label = preview
            }
            results.append(MessageMatch(id: entry.id, mine: entry.mine, text: label))
        }
        return results
    }

    private static func withoutEmphasis(_ text: String) -> String? {
        guard !text.contains("\\"), !text.contains("$"), !text.contains("***"), !text.contains("`") else { return nil }
        let parts = text.components(separatedBy: "**")
        guard parts.count > 2, !parts.count.isMultiple(of: 2) else { return nil }
        for i in stride(from: 1, to: parts.count, by: 2) {
            guard let first = parts[i].first, let last = parts[i].last,
                  !first.isWhitespace, !last.isWhitespace else { return nil }
        }
        return parts.joined()
    }

    // Only the preview is flattened. Keep the match in the original string
    // so navigation and literal searches never depend on display indices.
    static func excerpt(_ text: String, match: Range<String.Index>?) -> String {
        var start = text.startIndex
        var end = text.endIndex
        if let match, text.utf16.prefix(51).count > 50 {
            // Eight UTF-16 units of context, rounded out to a whole grapheme.
            start = match.lowerBound
            var kept = 0
            while start > text.startIndex && kept < 8 {
                let previous = text.index(before: start)
                kept += text[previous..<start].utf16.count
                start = previous
            }
            end = text.index(match.upperBound, offsetBy: 56, limitedBy: text.endIndex) ?? text.endIndex
        }
        let snippet = text[start..<end].split(whereSeparator: { $0.isNewline }).joined(separator: " ").trimmed
        return (start == text.startIndex ? "" : "…") + snippet + (end == text.endIndex ? "" : "…")
    }
}

extension Timeline {
    var searchableMessages: [MessageMatch] {
        rows.compactMap { line in
            guard line.tool.isEmpty, !line.text.isEmpty else { return nil }
            return MessageMatch(id: line.id, mine: line.mine, text: line.text)
        }
    }
}

enum AttachmentKey {
    static func make(room: Room, id: String, pixels: Int) -> String {
        [room.channel.label, room.channel.device ?? "", room.id, id, String(pixels)]
            .map { "\($0.utf8.count):" + $0 }.joined()
    }
}

struct RoomPins: Codable, Equatable {
    private(set) var ids: [String] = []

    mutating func toggle(_ id: String) {
        guard !id.isEmpty else { return }
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
        } else {
            ids.insert(id, at: 0)
        }
    }

    func ordered(_ rooms: [JSON]) -> [JSON] {
        guard !ids.isEmpty else { return rooms }
        let wanted = Set(ids)
        var pinned = [String: JSON]()
        var rest = [JSON]()
        for room in rooms {
            if wanted.contains(room.id) { pinned[room.id] = room } else { rest.append(room) }
        }
        return ids.compactMap { pinned[$0] } + rest
    }
}

struct HomeIndex {
    let rooms: [JSON]
    // Pin ordering changes on refresh or pin edits, never during a drag or keystroke.
    private(set) var history: [JSON]
    var latest: ArraySlice<JSON> { rooms.prefix(4) }
    mutating func orderHistory(_ pins: RoomPins) { history = pins.ordered(rooms) }
    var running = [JSON]()
    var countByProject = [String: Int]()
    var nameByProject = [String: String]()
    // Decode and index both responses away from the animation's main actor.
    // A failed project refresh must not discard a valid conversation list.
    @concurrent func refresh(api: Service, pins: RoomPins) async throws -> (index: HomeIndex?, warning: String) {
        async let catalog = api.call("/haivos/projects")
        let incoming = try await api.call("/haivos/conversations").rows()
        try Task.checkCancellation()
        var names = [String: String]()
        var warning = ""
        do {
            for project in try await catalog.rows() { names[project.id] = project.name.string }
        } catch {
            names = nameByProject
            warning = error.localizedDescription
        }
        try Task.checkCancellation()
        // An active run polls every eight seconds. Avoid invalidating the
        // home stack, search seed and hidden sidebar for an identical result.
        // Compare complete rows in order, including project and run changes.
        if names == nameByProject, rooms.count == incoming.count,
           rooms.elementsEqual(incoming, by: { lhs, rhs in
               guard let row = lhs.raw as? NSDictionary else { return false }
               return row.isEqual(rhs.raw)
           }) {
            return (nil, warning)
        }
        var replacement = HomeIndex(rooms: incoming, pins: pins)
        replacement.nameByProject = names
        return (replacement, warning)
    }

    init(rooms: [JSON] = [], projects: [JSON] = [], pins: RoomPins = RoomPins()) {
        self.rooms = rooms
        for project in projects { nameByProject[project.id] = project.name.string }
        history = pins.ordered(rooms)
        for room in rooms {
            if room.run_active.flag { running.append(room) }
            let project = room.project_id.string
            if !project.isEmpty { countByProject[project, default: 0] += 1 }
        }
    }
}

struct ReadingAnchor: Equatable {
    let id: String
    let fraction: CGFloat
}

// Session-scoped, read-only history. Never replay queue state, approvals or
// run controls from a previous visit. Large scrollbacks stay out of the cache.
@MainActor
final class HistoryCache {
    struct Entry {
        let channel: Channel
        let id: String
        let timeline: Timeline
        let before: String
        let cost: Int
    }
    // Keep a small position even when a conversation is too large to cache.
    private var positions: [(channel: Channel, id: String, mark: ReadingAnchor)] = []
    func position(_ room: Room) -> ReadingAnchor? {
        positions.last { $0.id == room.id && $0.channel == room.channel }?.mark
    }
    private var entries = [Entry]()
    private let capacity: Int
    init(capacity: Int = 6) { self.capacity = capacity }

    func lookup(_ room: Room) -> Entry? {
        entries.last { $0.id == room.id && $0.channel == room.channel }
    }

    func remember(_ room: Room, timeline: Timeline, before: String, position: ReadingAnchor? = nil) {
        guard room.channel.agent, !room.id.isEmpty else { return }
        remove(room)
        if let position, timeline.rows.contains(where: { $0.id == position.id }) {
            positions.append((room.channel, room.id, position))
            if positions.count > 32 { positions.removeFirst() }
        }
        guard !timeline.rows.isEmpty, timeline.rows.count <= 240 else { return }
        var cost = 0
        for line in timeline.rows {
            guard line.changes.missing else { return }
            cost += line.text.utf8.count + 512
            guard cost <= 2_000_000 else { return }
        }
        let remote = room.channel.device != nil
        entries.append(Entry(channel: room.channel, id: room.id, timeline: timeline, before: before, cost: cost))
        if entries.filter({ ($0.channel.device != nil) == remote }).count > capacity,
            let first = entries.firstIndex(where: { ($0.channel.device != nil) == remote })
        {
            entries.remove(at: first)
        }
        while entries.reduce(0, { $0 + $1.cost }) > 8_000_000 { entries.removeFirst() }
    }

    func remove(_ room: Room) {
        entries.removeAll { $0.channel == room.channel && $0.id == room.id }
        positions.removeAll { $0.channel == room.channel && $0.id == room.id }
    }
    func forget(_ device: String) {
        entries.removeAll { $0.channel.device == device }
        positions.removeAll { $0.channel.device == device }
    }
    func clear() { entries.removeAll(); positions.removeAll() }
}

/// Local list filters use the same comparison as the highlighted text.
struct ListSearch {
    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
    let term: String
    init(_ query: String) { term = query.trimmingCharacters(in: .whitespacesAndNewlines) }

    func matches(_ field: @autoclosure () -> String) -> Bool {
        term.isEmpty || field().range(of: term, options: Self.options) != nil
    }
}

// Build the project scope and date buckets once per snapshot. Filtering
// titles must not reparse dates or rebuild the message search allow-list.
struct DirectoryIndex {
    private var records: [(row: JSON, title: String, project: String)]
    private(set) var allowed: Set<String>?
    private(set) var sections: [HistorySection]
    var isEmpty: Bool { records.isEmpty }

    init(rows: [JSON] = [], project: String = "", pins: RoomPins = RoomPins()) {
        let scoped = project.isEmpty ? rows : rows.filter { $0.project_id.string == project }
        records = scoped.map { ($0, $0.title.string, $0.project_name.string) }
        allowed = project.isEmpty ? nil : Set(scoped.map(\.id))
        sections = HistorySection.group(scoped, pinned: pins, searching: false)
    }

    mutating func regroup(_ pins: RoomPins) {
        sections = HistorySection.group(records.map { $0.row }, pinned: pins, searching: false)
    }

    // Keep a confirmed mutation visible if the following list read fails.
    mutating func applyConfirmed(id: String, title: String?, pins: RoomPins) {
        guard let index = records.firstIndex(where: { $0.row.id == id }) else { return }
        if let title {
            guard var fields = records[index].row.raw as? Fields else { return }
            fields["title"] = title
            records[index].row = JSON(fields)
            records[index].title = title
        } else {
            records.remove(at: index)
            allowed?.remove(id)
        }
        regroup(pins)
    }

    func results(_ term: String) -> [HistorySection] {
        let search = ListSearch(term)
        guard !search.term.isEmpty else { return sections }
        let matches = records.compactMap { item -> JSON? in
            search.matches(item.title) || search.matches(item.project) ? item.row : nil
        }
        return matches.isEmpty ? [] : [HistorySection(title: "匹配的会话", rows: matches)]
    }
}

struct HistorySection: Identifiable {
    let title: String
    let rows: [JSON]
    var id: String { title }

    static func group(_ rows: [JSON], pinned: RoomPins, searching: Bool,
                      now: Date = Date(), calendar: Calendar = .current) -> [HistorySection] {
        guard !rows.isEmpty else { return [] }
        if searching { return [HistorySection(title: "匹配的会话", rows: rows)] }
        let pinnedIDs = Set(pinned.ids)
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let week = calendar.date(byAdding: .day, value: -7, to: today) ?? yesterday
        var buckets = [[JSON]](repeating: [], count: 6)
        for item in pinned.ordered(rows) {
            if pinnedIDs.contains(item.id) { buckets[0].append(item); continue }
            let raw = item.updated_at.string.or(item.created_at.string)
            guard let date = (try? Date(raw, strategy: .iso8601)) ??
                (try? Date(raw, strategy: .iso8601.time(includingFractionalSeconds: true)))
            else { buckets[5].append(item); continue }
            let index = date >= today ? 1 : date >= yesterday ? 2 : date >= week ? 3 : 4
            buckets[index].append(item)
        }
        return zip(["已置顶", "今天", "昨天", "过去 7 天", "更早", "其他会话"], buckets).compactMap { title, entries in
            entries.isEmpty ? nil : HistorySection(title: title, rows: entries)
        }
    }
}

// Only explicit submissions from global history, never keystrokes or persisted data.
struct RecentSearches {
    private(set) var terms = [String]()

    mutating func submit(_ text: String) {
        let term = text.trimmed
        guard !term.isEmpty, term.unicodeScalars.count <= 200 else { return }
        terms.removeAll { $0.localizedCaseInsensitiveCompare(term) == .orderedSame }
        terms.insert(term, at: 0)
        if terms.count > 5 { terms.removeLast() }
    }

    mutating func remove(_ term: String) { terms.removeAll { $0 == term } }
}

// The glass reaches full opacity early. Reveal the fixed content from the
// first accepted sample instead of waiting for a 24 pt dead zone.
struct SidebarPhases {
    let backdrop: Double
    let content: Double

    let leadingOffset: CGFloat

    init(progress: CGFloat) {
        let visible = min(1, max(0, progress))
        let remaining = 1 - visible
        // The glass leads the text so the two pages remain legible in flight.
        backdrop = Double(1 - remaining * remaining)
        content = Double(visible)
        // A single short horizontal path for the entire panel. No vertical
        // translation and no travel beyond either endpoint on overscroll.
        leadingOffset = -32 * remaining
    }
}

// A drag that began as vertical scrolling must not take over the drawer
// when the finger moves sideways later in the same gesture.
struct SidebarDrag: Equatable {
    private enum Axis { case forward, backward, vertical }
    private var axis: Axis?
    var horizontalLocked: Bool { axis == .forward || axis == .backward }
    private(set) var distance: CGFloat = 0

    private func direction(horizontal: CGFloat, vertical: CGFloat) -> Axis {
        guard abs(horizontal) > 1.35 * abs(vertical) else { return .vertical }
        return horizontal > 0 ? .forward : .backward
    }

    mutating func update(horizontal: CGFloat, vertical: CGFloat) {
        if axis == nil { axis = direction(horizontal: horizontal, vertical: vertical) }
        guard axis == .forward else { return }
        distance = max(0, horizontal)
    }

    // Leave room to preview or reverse a swipe beyond its commit threshold.
    static func travel(width: CGFloat) -> CGFloat { max(1, width * 0.62) }

    func preview(opening: Bool, width: CGFloat, reduced: Bool) -> CGFloat? {
        guard axis == .forward, !reduced, width > 0 else { return nil }
        let fraction = min(1, distance / Self.travel(width: width))
        return opening ? fraction : 1 - fraction
    }

    func commits(horizontal: CGFloat, vertical: CGFloat, projected: CGFloat, width: CGFloat) -> Bool {
        guard (axis ?? direction(horizontal: horizontal, vertical: vertical)) == .forward,
              horizontal > 0, width > 0 else { return false }
        // A deliberate reversal near the release point cancels the swipe.
        if projected < horizontal - width * 0.12 && projected < width * 0.5 { return false }
        return projected >= width / 5 || horizontal >= width / 6
    }
}

enum TranscriptScrollMode: Equatable {
    case following, jumpingToLatest, readingHistory

    // A programmatic jump can span multiple layout passes (keyboard and lazy rows).
    // A user drag cancels it, even if the old viewport was still near the bottom.
    mutating func moved(from previous: TranscriptViewport?, to next: TranscriptViewport, draggingBack: Bool) -> Bool {
        if draggingBack {
            self = .readingHistory
            return false
        }
        if self == .readingHistory {
            if previous?.atEnd == false && next.atEnd { self = .following }
            return false
        }
        if self == .jumpingToLatest && next.atEnd { self = .following }
        return next.extent > 0 && previous?.extent != next.extent
    }
}

/// Project geometry to thresholds so a scroll does not invalidate the chat on every pixel.
struct TranscriptViewport: Equatable, Sendable {
    let nearStart: Bool
    let atEnd: Bool
    let extent: Int
    let height: CGFloat

    // ScrollViewProxy aligns the same fraction of the row and the viewport.
    static func anchor(top: CGFloat, row: CGFloat, height: CGFloat) -> CGFloat {
        let span = height - row
        guard abs(span) > 1 else { return 0 }
        return min(1, max(0, top / span))
    }

    init(top: CGFloat, height: CGFloat, content: CGFloat) {
        self.height = height.rounded()
        nearStart = top <= min(240, height * 0.4)
        atEnd = content - (top + height) <= 24
        extent = Int((content - height).rounded())
    }
}


// Keep the same image point under the viewport center across a rotation
// or when the high-resolution image replaces its thumbnail.
struct PhotoFocus {
    let x: CGFloat
    let y: CGFloat

    init(offset: CGPoint, viewport: CGSize, image: CGSize) {
        func relative(_ origin: CGFloat, _ length: CGFloat, _ extent: CGFloat) -> CGFloat {
            guard extent > length, length > 0 else { return 0.5 }
            return min(1, max(0, (origin + length / 2) / extent))
        }
        x = relative(offset.x, viewport.width, image.width)
        y = relative(offset.y, viewport.height, image.height)
    }

    func offset(viewport: CGSize, image: CGSize) -> CGPoint {
        func origin(_ fraction: CGFloat, _ length: CGFloat, _ extent: CGFloat) -> CGFloat {
            if extent <= length { return (extent - length) / 2 }
            return min(extent - length, max(0, fraction * extent - length / 2))
        }
        return CGPoint(x: origin(x, viewport.width, image.width), y: origin(y, viewport.height, image.height))
    }
}

// Geometry is relative to the item. Keep the current state between the two
// thresholds so small scroll reversals do not recreate web views and downloads.
enum MediaProximity: Equatable {
    case near, buffer, far

    static func measure(viewport: CGRect?, height: CGFloat) -> Self {
        guard let viewport else { return .near }
        let distance = max(-viewport.maxY, viewport.minY - height)
        if distance <= 320 { return .near }
        return distance <= 640 ? .buffer : .far
    }

    func shouldLoad(previous: Bool) -> Bool {
        self == .near || (self == .buffer && previous)
    }
}

// Group each device snapshot once. Preserve orphaned rooms when projects fail to load.
struct ComputerDirectory {
    private(set) var projects = [JSON]()
    private(set) var rooms = [JSON]()
    private(set) var projectNames = [String: String]()
    private(set) var groups = ComputerRooms(projects: [], rooms: [])

    mutating func replaceProjects(_ items: [JSON]) {
        projects = items
        projectNames = items.reduce(into: [:]) { names, item in
            if !item.id.isEmpty { names[item.id] = item.name.string }
        }
        groups = ComputerRooms(projects: projects, rooms: rooms)
    }

    mutating func replaceRooms(_ items: [JSON]) {
        rooms = items
        groups = ComputerRooms(projects: projects, rooms: rooms)
    }
}

struct ComputerRooms {
    // Relayed rows may include just project_id. Enrich the local search
    // snapshot once, so filtering never needs a lookup or a device call.
    static func named(_ rows: [JSON], projects: [String: String]) -> [JSON] {
        guard !projects.isEmpty else { return rows }
        return rows.map { item in
            guard item.project_name.string.isEmpty, let name = projects[item.project_id.string],
                  var fields = item.raw as? Fields else { return item }
            fields["project_name"] = name
            return JSON(fields)
        }
    }

    static func context(host: String, project: String) -> String {
        [host, project].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // Never switch the destination of a new conversation when a selected host drops offline.
    static func host(in devices: [JSON], selected: String) -> JSON? {
        let online = devices.filter { $0.online.flag && !$0.id.isEmpty }
        if selected.isEmpty { return online.count == 1 ? online.first : nil }
        return online.first { $0.id == selected }
    }

    let byProject: [String: [JSON]]
    let recent: [JSON]

    init(projects: [JSON], rooms: [JSON]) {
        let ids = Set(projects.map(\.id))
        var active = [JSON]()
        var idle = [JSON]()
        for room in rooms {
            if room.run_active.flag { active.append(room) } else { idle.append(room) }
        }
        var groups = Dictionary(grouping: active + idle) { room in
            let id = room.project_id.string
            return ids.contains(id) ? id : ""
        }
        recent = groups.removeValue(forKey: "") ?? []
        byProject = groups
    }
}

// Only reserve space under the submitted turn. The space contracts as text,
// attachments and late formula measurements take up the available height.
// Keep an outgoing turn together across the local -> queue -> history handoff.
// Older servers may omit input IDs. Never reuse the preceding prompt just
// because the same question was sent twice.
struct SentTurn {
    let input: String
    let previous: String?
    let text: String

    func historyStart(in timeline: Timeline) -> Int? {
        guard let index = timeline.lastPrompt else { return nil }
        let row = timeline.rows[timeline.blocks[index].range.lowerBound]
        guard row.id != previous else { return nil }
        if !row.inputID.isEmpty { return row.inputID == input ? index : nil }
        return row.id == input || (!text.isEmpty && text == row.text) ? index : nil
    }

    static func minimumHeight(viewport: CGFloat) -> CGFloat {
        // The transcript adds 8 points above the turn and 4 below it.
        max(0, viewport - 12)
    }
}

struct ExecutionTiming: Equatable {
    let seconds: Double?
    let stopped: Bool
    let failed: Bool

    init(_ data: JSON, fallback: Double? = nil, error: Bool = false) {
        let ms = (data.execution_time_ms.raw as? NSNumber)?.doubleValue
        seconds = ms.flatMap { $0 >= 0 && $0.isFinite ? $0 / 1000 : nil } ?? fallback
        stopped = ["cancelled", "stopped"].contains(data.status.string)
        failed = error || ["failed", "interrupted", "max_steps_reached"].contains(data.status.string)
    }

    static func elapsed(_ interval: Double, localized: Bool = false) -> String {
        if localized && interval < 1 { return "不足1秒" }
        let value = max(1, Int(min(interval, 1e12).rounded()))
        var parts = [String]()
        if value >= 3600 { parts.append("\(value / 3600)" + (localized ? "小时" : "h")) }
        if value >= 60 { parts.append("\(value / 60 % 60)" + (localized ? "分" : "m")) }
        parts.append("\(value % 60)" + (localized ? "秒" : "s"))
        return parts.joined(separator: " ")
    }

    var label: String? {
        if stopped {
            return seconds.map { "你在 " + Self.elapsed($0, localized: true) + "后停止了" } ?? "你停止了这次回复"
        }
        guard let seconds, seconds > 0 else { return nil }
        return "用时 " + Self.elapsed(seconds)
    }
}
