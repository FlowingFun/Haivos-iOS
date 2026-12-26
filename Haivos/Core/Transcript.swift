import Foundation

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
    var tool = ""
    var ref = JSON()
    var files: [JSON] = []
    var reply = ""
    var report = JSON()
    var sources = JSON()

    static func history(_ item: JSON) -> Line? {
        let kind = item.display_type.string
        let data = item.data
        guard !item.message_id.string.isEmpty, item.state_action.string != "tombstone" else { return nil }
        var line = Line(id: item.message_id.string, text: data.content.string, mine: kind == "user")
        var refs = data.images.items + [data.image]
        refs += data.content_parts.items.filter { $0.type.string == "image" }
        refs += data.attachments.items.filter { $0.kind.string == "image" }
        for ref in refs {
            let id = ref.attachment_id.string.or(ref.id)
            if !id.isEmpty && !line.photos.contains(id) { line.photos.append(id) }
        }
        if kind == "tool_call" || kind == "subagent_start" {
            line.tool = data.tool_name.string.or("子任务")
            line.ref = item.tool_result_ref
            line.text = detail(data)
        } else if !["user", "assistant", "plan", "commentary", "error"].contains(kind) {
            line.text = ""
        }
        return line.text.isEmpty && line.photos.isEmpty && line.tool.isEmpty ? nil : line
    }

    static func detail(_ data: JSON) -> String {
        let args = data.arguments
        let result = data.result
        return [
            args.missing ? "" : args.command.string.or(args.pretty),
            result.missing ? "" : result.string.or(result.pretty),
        ].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func merge(_ old: [Line], _ latest: [Line]) -> [Line] {
        var seen = Set<String>()
        return (old + latest).reversed().filter { seen.insert($0.id).inserted }.reversed()
    }
}

struct LiveRun {
    let conversation: String
    let run: String
    var sequence = -1
    var lines = [Line]()
    var requests = [JSON]()
    var finished = false
    var issue = ""

    mutating func apply(_ event: JSON) {
        guard !finished, event.conversation_id.string == conversation, event.run_id.string == run,
            let seq = event.sequence.raw as? Int, seq > sequence
        else { return }
        sequence = seq
        let data = event.data
        let call = data.call_id.string
        switch event.type.string {
        case "text_delta":
            let id = "live-" + run + "-" + data.block_id.string
            if let index = lines.lastIndex(where: { $0.id == id }) {
                lines[index].text += data.content.string
            } else {
                lines.append(Line(id: id, text: data.content.string))
            }
        case "permission_request", "ask_user_request":
            guard !call.isEmpty else { return }
            requests.removeAll { $0.data.call_id.string == call }
            requests.append(event)
        case "subagent_start":
            lines.append(
                Line(
                    id: "agent-" + data.instance_id.string, text: data.description.string,
                    tool: data.name.string.or("子任务")))
        case "subagent_complete":
            if let index = lines.lastIndex(where: { $0.id == "agent-" + data.instance_id.string }) {
                lines[index].text += "\n" + data.result.string.or(data.summary.string)
            }
        case "tool_call":
            lines.append(Line(id: "tool-" + call, text: Line.detail(data), tool: data.tool_name.string.or("工具")))
        case "tool_result":
            requests.removeAll { $0.data.call_id.string == call }
            if let index = lines.lastIndex(where: { $0.id == "tool-" + call }) {
                lines[index].text += "\n" + Line.detail(data)
            }
        case "error", "agent_done":
            if event.type.string == "error" { issue = data.message.string.or(data.content.string.or("执行中断")) }
            requests.removeAll()
            finished = true
        default: break
        }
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
        if !options.model.string.isEmpty { body["model"] = options.model.string }
        if !options.reasoningEffort.string.isEmpty { body["reasoning_effort"] = options.reasoningEffort.string }
        if !options.permissionMode.string.isEmpty { body["permission_mode"] = options.permissionMode.string }
        return body
    }

    #if !os(Linux)
        // The worker outlives this POST. Subscribe separately from sequence -1
        // so a reconnect also restores unanswered questions and partial blocks.
        func dispatch(_ room: Room, item: JSON) async throws {
            let fields = try Self.dispatchBody(room, item: item)
            if let device = room.channel.device {
                _ = try await relay(device, "send", fields)
                return
            }
            let req = try request("/haivos/chat/completions", method: "POST", body: fields)
            let (bytes, response) = try await Self.session.bytes(for: req)
            defer { bytes.task.cancel() }
            try Self.validate(response)
            guard let run = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "x-haivos-run-id"), !run.isEmpty
            else {
                throw Failure("尚未收到执行回执，请刷新查看。")
            }
        }

        func events(_ path: String, after: Int? = nil, consume: (JSON) async throws -> Bool) async throws {
            var req = try request(path)
            req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            if let after { req.setValue(String(after), forHTTPHeaderField: "Last-Event-ID") }
            let (bytes, response) = try await Self.session.bytes(for: req)
            defer { bytes.task.cancel() }
            try Self.validate(response)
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

func statusName(_ status: String) -> String {
    [
        "running": "执行中", "queued": "已排队", "planning": "规划中", "needs_input": "需要补充信息",
        "waiting": "等待回复", "interrupted": "已中断", "succeeded": "已完成", "completed": "已完成",
        "stopping": "正在停止", "failed": "失败", "cancelled": "已停止", "active": "进行中", "paused": "已暂停",
        "accepted": "已受理", "ended": "已结束", "waiting_for_human": "等待确认", "preparing": "准备中",
        "unsupported": "暂不支持", "pending": "等待处理", "ready": "已就绪",
    ][status] ?? status
}
