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

    // Never fold user content, actionable changes, errors or attachments.
    var isActivity: Bool {
        !mine && (commentary || !tool.isEmpty) && !failed && changes.missing
            && photos.isEmpty && documents.isEmpty && files.isEmpty && reply.isEmpty
    }

    static func failedStep(_ data: JSON) -> Bool {
        ["error", "failed", "failure", "denied", "rejected", "cancelled", "canceled", "interrupted"]
            .contains(data.status.string.lowercased()) || data.is_error.flag || !data.error.string.isEmpty
    }

    static func history(_ item: JSON) -> Line? {
        let kind = item.display_type.string
        let data = item.data
        guard !item.message_id.string.isEmpty, item.state_action.string != "tombstone" else { return nil }
        var line = Line(id: item.message_id.string, text: data.content.string, mine: kind == "user")
        line.runID = data.run_id.string.or(item.run_id.string)
        line.commentary = kind == "commentary" || (kind == "assistant" && data.phase.string == "commentary")
        line.failed = failedStep(data)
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

    static func merge(_ old: [Line], _ latest: [Line]) -> [Line] {
        var seen = Set<String>()
        return (old + latest).reversed().filter { seen.insert($0.id).inserted }.reversed()
    }
}

/// Each consecutive activity gets one scroll target. Preserve the original
/// IDs so a search hit can reveal the matching step without rewriting history.
struct TranscriptBlock: Identifiable {
    let id: String
    let activity: Bool
    var lines: [Line]

    static func group(_ lines: [Line]) -> [TranscriptBlock] {
        var blocks = [TranscriptBlock]()
        for line in lines {
            if line.isActivity, let index = blocks.indices.last, blocks[index].activity,
               blocks[index].lines.last?.runID == line.runID {
                blocks[index].lines.append(line)
            } else {
                blocks.append(TranscriptBlock(id: line.id, activity: line.isActivity, lines: [line]))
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
    var commentaryBlocks = Set<String>()
    var lines = [Line]()
    var requests = [JSON]()
    var finished = false
    var issue = ""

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
                        visibleSequence = seq
                    }
                }
                return
            }
            let content = payload["content"] as? String ?? ""
            guard !content.isEmpty else { return }
            visibleSequence = seq
            if let index = lines.lastIndex(where: { $0.id == id }) {
                lines[index].stream?.append(content)
                lines[index].text += content
                lines[index].commentary = commentaryBlocks.contains(id)
            } else {
                var stream = StreamingReply()
                stream.append(content)
                lines.append(Line(id: id, text: content, commentary: commentaryBlocks.contains(id), stream: stream))
            }
            return
        }
        let data = JSON(payload)
        let call = data.call_id.string
        switch type {
        case "permission_request", "ask_user_request":
            guard !call.isEmpty else { return }
            requests.removeAll { $0.data.call_id.string == call }
            requests.append(event)
        case "subagent_start":
            lines.append(
                Line(
                    id: "agent-" + data.instance_id.string, text: data.goal.string.or(data.description.string),
                    tool: data.display_name.string.or("子任务")))
        case "subagent_complete":
            if let index = lines.lastIndex(where: { $0.id == "agent-" + data.instance_id.string }) {
                lines[index].failed = Line.failedStep(data)
                lines[index].text +=
                    "\n" + data.result.string.or(data.summary.string.or(statusName(data.status.string)))
            }
        case "tool_call":
            lines.append(Line(id: "tool-" + call, text: Line.detail(data), tool: data.tool_name.string.or("工具")))
        case "tool_result":
            requests.removeAll { $0.data.call_id.string == call }
            if let index = lines.lastIndex(where: { $0.id == "tool-" + call }) {
                lines[index].text += "\n" + Line.detail(data)
                lines[index].failed = Line.failedStep(data)
                lines[index].changes = data.diff
                lines[index].photos = data.images.items.map { $0.attachment_id.string.or($0.id) }.filter { !$0.isEmpty }
            }
        case "error", "agent_done":
            if event.type.string == "error" { issue = data.message.string.or(data.content.string.or("执行中断")) }
            requests.removeAll()
            finished = true
        default: return
        }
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
        "cloning": "克隆中",
        "unsupported": "暂不支持", "pending": "等待处理", "ready": "已就绪",
    ][status] ?? status
}

// Materialize history only on snapshot or paging changes. Stream events and
// keystrokes reuse the same array, including its stable server identifiers.
struct Timeline {
    private(set) var rows = [Line]()
    private(set) var revision = 0
    private var latestStart = 0

    mutating func replace(_ page: [Line]) {
        var cut = latestStart
        if let first = page.first, let match = rows.firstIndex(where: { $0.id == first.id }) {
            cut = match
        }
        let next = Line.merge(Array(rows.prefix(cut)), page)
        latestStart = max(0, next.count - Set(page.map(\.id)).count)
        rows = next
        revision += 1
    }

    mutating func prepend(_ older: [Line]) {
        let next = Line.merge(older, rows)
        latestStart += next.count - rows.count
        rows = next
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
                let match = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])
            else { continue }
            let start = text.index(match.lowerBound, offsetBy: -24, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(match.upperBound, offsetBy: 56, limitedBy: text.endIndex) ?? text.endIndex
            let excerpt = (start == text.startIndex ? "" : "…") + text[start..<end] + (end == text.endIndex ? "" : "…")
            results.append(MessageMatch(id: entry.id, mine: entry.mine, text: String(excerpt)))
        }
        return results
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
    // Rebuild only when the server snapshot changes. Draft edits and pin
    // changes need at most the pinned IDs plus the first twelve rooms.
    private var byID = [String: JSON]()
    private var firstPage = [JSON]()
    // The compact home card follows server recency, independent of sidebar pins.
    var latest: ArraySlice<JSON> { firstPage.prefix(4) }
    func recent(_ pins: RoomPins) -> [JSON] {
        guard !pins.ids.isEmpty else { return firstPage }
        let pinned = pins.ids.compactMap { byID[$0] }
        guard pinned.count < 12 else { return pinned }
        let skip = Set(pins.ids)
        return pinned + firstPage.lazy.filter { !skip.contains($0.id) }.prefix(12 - pinned.count)
    }
    var running = [JSON]()
    var countByProject = [String: Int]()
    var nameByProject = [String: String]()
    init(rooms: [JSON] = [], projects: [JSON] = []) {
        for project in projects { nameByProject[project.id] = project.name.string }
        firstPage = Array(rooms.prefix(12))
        byID.reserveCapacity(rooms.count)
        for room in rooms {
            byID[room.id] = room
            if room.run_active.flag { running.append(room) }
            let project = room.project_id.string
            if !project.isEmpty { countByProject[project, default: 0] += 1 }
        }
    }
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
    private var entries = [Entry]()
    private let capacity: Int
    init(capacity: Int = 6) { self.capacity = capacity }

    func lookup(_ room: Room) -> Entry? {
        entries.last { $0.id == room.id && $0.channel == room.channel }
    }

    func remember(_ room: Room, timeline: Timeline, before: String) {
        guard room.channel.agent, !room.id.isEmpty else { return }
        remove(room)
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

    func remove(_ room: Room) { entries.removeAll { $0.channel == room.channel && $0.id == room.id } }
    func forget(_ device: String) { entries.removeAll { $0.channel.device == device } }
    func clear() { entries.removeAll() }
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

/// Project geometry to thresholds so a scroll does not invalidate the chat on every pixel.
struct TranscriptViewport: Equatable, Sendable {
    let nearStart: Bool
    let atEnd: Bool
    let extent: Int

    // ScrollViewProxy aligns the same fraction of the row and the viewport.
    static func anchor(top: CGFloat, row: CGFloat, height: CGFloat) -> CGFloat {
        let span = height - row
        guard abs(span) > 1 else { return 0 }
        return min(1, max(0, top / span))
    }

    init(top: CGFloat, height: CGFloat, content: CGFloat) {
        nearStart = top <= min(240, height * 0.4)
        atEnd = content - (top + height) <= 24
        extent = Int((content - height).rounded())
    }
}


// Group each device snapshot once. Preserve orphaned rooms when projects fail to load.
struct ComputerRooms {
    let byProject: [String: [JSON]]
    let recent: [JSON]

    init(projects: [JSON], rooms: [JSON]) {
        let ids = Set(projects.map(\.id))
        let ordered = rooms.filter { $0.run_active.flag } + rooms.filter { !$0.run_active.flag }
        var groups = Dictionary(grouping: ordered) { room in
            let id = room.project_id.string
            return ids.contains(id) ? id : ""
        }
        recent = groups.removeValue(forKey: "") ?? []
        byProject = groups
    }
}
