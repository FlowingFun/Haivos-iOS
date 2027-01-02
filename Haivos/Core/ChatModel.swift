import Foundation

#if canImport(SwiftUI)
    import Observation
#endif

// Stable identity is independent of picker order and survives deleting a
// neighbor. Even two selections of the same JPEG own different previews.
struct PendingPhoto: Identifiable {
    let id = UUID()
    let bytes: Data
}

struct Draft: Codable {
    var text = ""
    // Avoid trimming and copying a long paste just to update the send button.
    var hasText: Bool {
        text.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
    }
    var needsMultilineInput: Bool {
        text.utf8.count > 112 || text.contains(where: { $0.isNewline })
    }
    // Keep the quote out of the editable prompt until the request is encoded.
    // Optional for drafts saved by earlier releases.
    var quotation: String?
    var outgoing: String {
        guard let quotation, !quotation.trimmed.isEmpty else { return text.trimmed }
        let lines = quotation.trimmed.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: .newlines).map { "> " + $0 }
        return (lines.joined(separator: "\n") + "\n\n" + text).trimmed
    }
    var pending = ""
    var uploadID: String?
    var createID: String?
    // The not-yet-sent computer draft is scoped to the account and host.
    var computerProject: String?
    var computerBranch: String?
    var reply = ""
    var model = ""
    var taskModel: String?
    var haviFiles: [String]?
    var effort = ""
    var permission = "ask"

    // Reuse always edits the local draft. Never replace a pending send or
    // attach the old message's files / approval state to a new request.
    mutating func insert(_ source: String, quoting: Bool) {
        guard pending.isEmpty, !source.trimmed.isEmpty else { return }
        if quoting {
            quotation = [quotation, source.trimmed].compactMap { $0 }.joined(separator: "\n\n")
        } else {
            text = text.isEmpty ? source : text + "\n\n" + source
        }
    }

    static func location(_ account: Account, _ room: Room) -> URL {
        let path = [
            account.server.absoluteString, account.userID, room.channel.label, room.channel.device ?? "",
            room.id.isEmpty ? room.project : "", room.id,
        ].map { Data($0.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_") }.joined(separator: ".")
        var folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Drafts")
        // Keep existing filenames for short keys. Long server paths and device
        // IDs can overflow the filesystem's 255-byte component limit.
        var suffix = path[...]
        while suffix.count > 210 {
            folder.appendPathComponent("part-" + suffix.prefix(200))
            suffix = suffix.dropFirst(200)
        }
        return folder.appendingPathComponent(String(suffix))
    }

    func write(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
    }
}

#if canImport(SwiftUI)
    @Observable
#endif
@MainActor
final class ChatModel {
    var room: Room
    var draft = Draft()
    var api: Service!
    var account: Account?
    var timeline = Timeline()
    var haviDelta = ""
    private(set) var haviProgress = HaviProgress.idle
    private var postingHavi = false
    // One-shot rendering hints. Consuming one must not invalidate other rows.
    private final class Arrivals {
        var submittedHaviID = ""
        var sent: (id: String, date: Date)?
        var reply: (id: String, date: Date)?
    }
    private let arrivals = Arrivals()

    func arriving(_ line: Line) -> Bool {
        guard let arrival = line.mine ? arrivals.sent : arrivals.reply,
              arrival.id == line.id || (line.mine && (arrival.id == line.inputID || line.id == arrivals.submittedHaviID)) else { return false }
        return Date().timeIntervalSince(arrival.date) < 2
    }

    func didPresent(_ line: Line) {
        if line.mine, arrivals.sent?.id == line.id || arrivals.sent?.id == line.inputID { arrivals.sent = nil }
        if !line.mine, arrivals.reply?.id == line.id { arrivals.reply = nil }
    }

    private func showHavi(_ state: HaviProgress) {
        // Avoid subscribing the header to the growing delta string itself.
        if state != haviProgress { haviProgress = state }
    }

    var initialHaviBoot: JSON?
    var haviAttentionCount = 0
    private var buffered = [JSON]()
    private var publishTask: Task<Void, Never>?
    // Receipt cursors and phase metadata can advance without invalidating the transcript.
    private var received: LiveRun?
    // The composer and header only need permission changes, not every text delta.
    private(set) var liveRequests = [JSON]()
    private(set) var liveBlocks = [TranscriptBlock]()
    var live: LiveRun? {
        didSet {
            received = live
            if live?.activitySequence != oldValue?.activitySequence || live?.run != oldValue?.run ||
               live?.lines.count != oldValue?.lines.count {
                liveBlocks = live.map { TranscriptBlock.group($0.lines) } ?? []
            }
            if !liveRequests.isEmpty || live?.requests.isEmpty == false {
                liveRequests = live?.requests ?? []
            }
            if oldValue?.finished != live?.finished { terminal = live?.finished == true }
        }
    }
    private var terminal = false
    private var completion: (id: String, date: Date)?
    func justCompleted(_ id: String) -> Bool {
        guard let completion, completion.id == id else { return false }
        return Date().timeIntervalSince(completion.date) < 1
    }
    var executing: Bool { !run.isEmpty && !terminal }
    var run = ""
    var selectedAgent = false
    var steerable = false
    var requests = [JSON]()
    var queue = JSON()
    var files = [PendingPhoto]()
    var documents = [LocalFile]()
    var selectedTools = [JSON]()
    var fastMode = false
    var forked: Room?
    private(set) var forkingID = ""
    func fork(_ id: String) {
        guard room.channel == .cloud, !room.id.isEmpty, !sending else { return }
        forkingID = id
        perform { [self] in
            defer { forkingID = "" }
            let response = try await api.call(
                "/haivos/conversations/" + room.id.escaped + "/fork", ["target_message_id": id])
            forked = Room(
                channel: .cloud, id: try response[dynamicMember: "id"].required(),
                title: response.title.string.or("会话分支"), context: room.context)
        }
    }
    var sheet: (String, Data)? { didSet { bookID = "" } }
    var models = [JSON]()
    private var defaultModelID = ""
    // The label may describe the server default. Leave the outgoing model
    // unset until the user explicitly selects one.
    var currentModel: JSON? {
        let id = draft.model.or(defaultModelID)
        return id.isEmpty ? nil : models.first { $0.id == id }
    }
    var modelTitle: String {
        let id = draft.model.or(defaultModelID).or("默认模型")
        return currentModel?.display.string.or(id) ?? id
    }
    var effortTitle: String {
        let model = currentModel
        let effort = draft.effort.or(model?.default_reasoning_effort.string ?? "")
        guard !effort.isEmpty else { return "" }
        return model?.supported_reasoning_efforts.items.first { $0.effort.string == effort }?.name.string.or(effort)
            ?? effort
    }
    var before = ""
    var writable = false
    private var historyWindow = 0
    private var needsQueueReview = false
    var loading = true
    var sending = false
    var fetching = false
    var warning = ""
    var error = ""
    var reload = 0
    private var configured = false
    private(set) var starting = ""
    // The local echo is never persisted as history. The queue and server transcript
    // remain authoritative, including after a lost receipt or an interrupted POST.
    private(set) var sentTurn: SentTurn?
    private(set) var submission: Line?
    private(set) var activeInput: Line?
    private var readyInput: JSON?
    private var reconcile = false
    var shownQueue: [JSON] {
        queue.messages.items.filter { $0.id != submission?.id && $0.id != activeInput?.id }
    }
    var processStatus: String? {
        guard room.channel.agent, error.isEmpty, requests.isEmpty else { return nil }
        if let live { return live.waiting }
        if submission != nil && (!files.isEmpty || !documents.isEmpty) { return nil }
        return activeInput != nil || submission != nil ? "正在处理" : nil
    }

    private var bookID: String {
        get { draft.uploadID ?? "" }
        set { draft.uploadID = newValue.isEmpty ? nil : newValue }
    }
    private var currentTask = ""

    init(room: Room, initial: String) {
        self.room = room
        draft.text = initial
    }

    func configure(_ service: Service, account: Account?, cache: HistoryCache? = nil) {
        guard !configured else { return }
        self.account = account
        api = service
        configured = true
        if let cached = cache?.lookup(room) {
            timeline = cached.timeline
            before = cached.before
            loading = false
        }
        if let account, let data = try? Data(contentsOf: Draft.location(account, room)),
            let saved = try? JSONDecoder().decode(Draft.self, from: data), draft.text.isEmpty || !saved.pending.isEmpty
        {
            draft = saved
        }
    }

    func save() {
        guard let account else { return }
        do { try draft.write(Draft.location(account, room)) } catch { warning = "草稿未能保存到本机。" }
    }

    // Batch consecutive deltas within two display frames. User decisions
    // and terminal events bypass the timer, so they are never delayed.
    private func enqueue(_ event: JSON) {
        buffered.append(event)
        let text = event.type.string == "text_delta"
        // A preceding tool often has a nonempty description. It must not
        // delay the first token of the next assistant block.
        let firstText = text && (room.channel == .havi ? haviDelta.isEmpty :
            live?.lines.last?.id != "live-" + run + "-" + event.data.block_id.string)
        if firstText || !text || buffered.count >= 64 {
            publish()
        } else if publishTask == nil {
            publishTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
                self?.publish()
            }
        }
    }

    private func consumeBatch(_ events: [JSON]) {
        guard var current = received else { return }
        let previous = current.sequence
        current.applyBatch(events)
        guard current.sequence != previous else { return }
        if current.visibleSequence != live?.visibleSequence {
            if let tail = current.lines.last, !tail.isActivity, !tail.text.isEmpty,
               tail.id != live?.lines.last?.id, live?.lines.contains(where: { $0.id == tail.id }) != true {
                arrivals.reply = (tail.id, Date())
            }
            live = current
            if current.finished {
                if !current.issue.isEmpty { warning = current.issue }
                reconcile = true
            }
        } else {
            received = current
        }
    }

    private func publish() {
        publishTask?.cancel()
        publishTask = nil
        guard !buffered.isEmpty else { return }
        if room.channel == .havi {
            let delta = buffered.map { $0.content.string }.joined()
            if haviDelta.isEmpty && !delta.isEmpty { arrivals.reply = (run + "-result", Date()) }
            haviDelta += delta
            if !haviDelta.isEmpty && (haviProgress == .processing || haviProgress == .queued) {
                showHavi(.replying)
            }
        } else {
            consumeBatch(buffered)
        }
        buffered.removeAll(keepingCapacity: true)
    }

    func watch() async {
        // Keep the last buffered sequence and its rendered text together across
        // scene changes. The next foreground watch still reconciles with bootstrap.
        defer { publish() }
        var delay = 1
        while !Task.isCancelled {
            do {
                if submission != nil && sending { return }
                if room.id.isEmpty {
                    loading = false
                    writable = true
                    return
                }
                if room.channel.agent {
                    try await agent()
                } else if room.channel == .havi {
                    try await havi()
                } else {
                    try await workbook()
                }
                delay = 1
                if reconcile {
                    reconcile = false
                    continue
                }
                // Re-read promptly once a queued input is admitted. Idle rooms can poll more slowly.
                let waiting = !run.isEmpty || !starting.isEmpty || room.channel == .havi
                try await Task.sleep(for: .seconds(waiting ? 1 : 10))
            } catch {
                if Task.isCancelled { return }
                loading = false
                self.error = error.localizedDescription
                if room.channel == .havi { showHavi(.idle) }
                if (error as? Failure)?.status == 401 { return }
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 20)
            }
        }
    }

    func snapshot(_ cursor: String? = nil) async throws -> JSON {
        if let device = room.channel.device {
            var body: Fields = ["conversation_id": room.id, "content_refs": true]
            if let cursor { body["before_message_id"] = cursor }
            do {
                do { return try await api.relay(device, "snapshot", body) } catch let error as Failure
                    where error.status == 422 && error.message.contains("参数")
                {
                    body.removeValue(forKey: "content_refs")
                    return try await api.relay(device, "snapshot", body)
                }
            } catch let failure as Failure
                where failure.message.contains("过大")
            {
                var buffer = ""
                var index = 0
                while index < 128 {
                    body["index"] = index
                    let part = try await api.relay(device, "snapshot-chunk", body)
                    let id = try part.snapshot_id.required()
                    guard index == part.index.number, index < part.total.number,
                        index == 0 || id == body["snapshot_id"] as? String
                    else {
                        throw Failure("会话分段已变更，请刷新。")
                    }
                    body["snapshot_id"] = id
                    buffer += part.chunk.string
                    index += 1
                    if index == part.total.number { return try JSON(data: Data(buffer.utf8)) }
                }
                throw Failure("会话过大，请在电脑查看。")
            }
        }
        return try await api.call(room.history(cursor))
    }

    private func startQueued(_ item: JSON) async throws {
        starting = item.id
        if room.channel == .cloud {
            if activeInput?.id != item.id {
                activeInput = Line(id: item.id, text: item.text.string.or("附件"), mine: true)
            }
        }
        defer { if !Task.isCancelled { publish() } }
        do {
            try await api.dispatch(room, item: item, started: { [weak self] id in
                guard let self, !Task.isCancelled else { return }
                if var state = self.queue.raw as? Fields {
                    state["messages"] = self.queue.messages.items.filter { $0.id != item.id }.map(\.raw)
                    self.queue = JSON(state)
                }
                self.run = id
                self.live = LiveRun(conversation: self.room.id, run: id)
                self.starting = ""
                self.error = ""
            }) { [weak self] event in
                guard let self, !Task.isCancelled else { return false }
                guard self.run == event.run_id.string else { return true }
                self.enqueue(event)
                return self.live?.finished == false
            }
        } catch {
            if run.isEmpty { activeInput = nil }
            throw error
        }
    }

    func agent() async throws {
        publish()
        if let readyInput, !sending && run.isEmpty {
            self.readyInput = nil
            try await startQueued(readyInput)
            return
        }
        let value = try await snapshot()
        try Task.checkCancellation()
        guard value.run.active.raw is Bool else { throw Failure("未读到执行状态。") }
        let previousRun = run
        run = value.run.active.flag ? try value.run.run_id.required() : ""
        steerable = value.run.supports_steering.flag
        selectedAgent = room.channel.device != nil && !value.run.executor.id.isEmpty
        let rows = Line.historyPage(try value.messages.rows().filter {
            run.isEmpty || $0.data.run_id.string.or($0.run_id.string) != run || $0.display_type.string == "user"
        })
        if !previousRun.isEmpty, run.isEmpty,
           let last = rows.last, last.runID == previousRun, !last.mine, !last.isActivity {
            completion = (last.id, Date())
            // An immediate completion can replace the stream before its first frame.
            if live?.lines.contains(where: { !$0.isActivity && !$0.text.isEmpty }) != true ||
                (arrivals.reply?.id == live?.lines.last?.id && arrivals.reply != nil) {
                arrivals.reply = completion
            }
        }
        replaceHistory(rows, cursor: value.history.next_before.string)
        if let input = activeInput, run != previousRun || run.isEmpty || value.messages.items.contains(where: {
            $0.display_type.string == "user" && ($0.data.client_input_id.string == input.id
                || $0.data.queued_input_id.string == input.id || $0.data.run_id.string.or($0.run_id.string) == run)
        }) { activeInput = nil }
        if run.isEmpty {
            live = nil
        } else if live?.run != run {
            // A terminal event can arrive before bootstrap marks this run idle.
            // Keep the already rendered reply until its history replaces it.
            var incoming = LiveRun(conversation: room.id, run: run)
            let ms = value.run.started_at_ms.number
            if ms > 0 { incoming.started = Date(timeIntervalSince1970: Double(ms) / 1000) }
            live = incoming
        }
        error = ""
        loading = false
        if !selectedAgent && !sending {
            let result = try await getQueue()
            try Task.checkCancellation()
            guard !sending else { return }
            queue = result
            writable = true
            if !draft.pending.isEmpty {
                if value.messages.items.contains(where: { $0.data.client_input_id.string == draft.pending }) {
                    accepted()
                } else {
                    do { try await checkReceipt() } catch {
                        if !Task.isCancelled { warning = error.localizedDescription }
                    }
                }
            }
            if queue.messages.items.isEmpty || queue.paused.flag { needsQueueReview = false }
            if !needsQueueReview, run.isEmpty, !queue.paused.flag, let first = queue.messages.items.first, starting != first.id {
                try await startQueued(first)
                return
            }
            if queue.messages.items.isEmpty { starting = "" }
        }
        guard let cursor = received, !cursor.finished, !run.isEmpty else { return }
        if let device = room.channel.device {
            let batch = try await api.relay(
                device, "events", ["conversation_id": room.id, "run_id": run, "after_sequence": cursor.sequence])
            try Task.checkCancellation()
            consumeBatch(batch.events.items)
        } else {
            defer { if !Task.isCancelled { publish() } }
            try await api.events(room.base + "/stream?run_id=" + run.escaped, after: cursor.sequence) {
                [weak self] event in
                guard let self, !Task.isCancelled else { return false }
                self.enqueue(event)
                return self.live?.finished == false
            }
        }
        if let issue = live?.issue, !issue.isEmpty { warning = issue }
    }

    func retryQueue() {
        needsQueueReview = false
        starting = ""
        reload += 1
    }

    func getQueue() async throws -> JSON {
        let value: JSON
        if let device = room.channel.device {
            value = try await api.relay(device, "queue", ["conversation_id": room.id])
        } else {
            value = try await api.call(room.base + "/queue")
        }
        guard value.revision.raw is Int, value.messages.raw is [Any] else { throw Failure("无法读取消息队列。") }
        return value
    }

    func queueAction(_ action: String, extra: Fields = [:]) async throws {
        let current = try await getQueue()
        if action == "pause" && current.messages.items.isEmpty { return }
        var body = extra
        body["action"] = action
        body["revision"] = current.revision.number
        if let device = room.channel.device {
            body["conversation_id"] = room.id
            queue = try await api.relay(
                device, "queue-action", body, requestID: action == "append" ? draft.pending : identifier())
        } else {
            queue = try await api.call(room.base + "/queue/actions", body)
        }
    }

    func checkReceipt() async throws {
        let id = draft.pending
        guard !id.isEmpty else { return }
        var found = queue.dispatched_id.string == id || queue.messages.items.contains { $0.id == id }
        if !found {
            if let device = room.channel.device {
                let receipt = try await api.relay(
                    device, "input-receipt", ["conversation_id": room.id, "client_input_id": id])
                found = receipt.client_input_id.string == id
            } else {
                let receipt = try await api.call(room.base + "/inputs/" + id.escaped)
                found = receipt.client_input_id.string == id
            }
        }
        if found && draft.pending == id { accepted() }
    }

    func updateHaviBadge(_ boot: JSON) {
        let count = boot.attention.items.filter {
            $0.status.string == "pending" && $0.kind.string != "memory"
        }.count + boot.read_states.items.reduce(0) { $0 + $1.unread_count.number }
        if count != haviAttentionCount { haviAttentionCount = count }
    }

    func havi() async throws {
        publish()
        let boot: JSON
        if let initialHaviBoot {
            boot = initialHaviBoot
            self.initialHaviBoot = nil
        } else {
            boot = try await api.call("/havi/bootstrap")
        }
        try Task.checkCancellation()
        updateHaviBadge(boot)
        let service = api!
        let key = room.id.escaped
        async let updates = service.call("/havi/updates?conversation_id=" + key)
        let turns = try await service.call("/havi/messages?conversation_id=" + key + "&limit=50").rows()
        try Task.checkCancellation()
        let reports = try? await updates
        try Task.checkCancellation()
        let current = turns.first { ["queued", "running", "waiting", "stopping"].contains($0.status.string) }
        let previousRun = run
        run = current?.id ?? ""
        let lines = Self.haviLines(turns, updates: reports?.itemsFromPage ?? [])
        let liveID = run + "-result"
        let snapshot = lines.first(where: { $0.id == liveID })?.text ?? ""
        // A completed turn can arrive in the POST receipt or after a live run.
        // Do not replay cached history or fade text that was already streamed.
        let completedID = previousRun.isEmpty ? arrivals.submittedHaviID : previousRun
        if !completedID.isEmpty, completedID != run, haviDelta.isEmpty,
           let answer = lines.last(where: { $0.id == completedID + "-result" }),
           !timeline.rows.contains(where: { $0.id == answer.id }) {
            arrivals.reply = (answer.id, Date())
        }
        if !arrivals.submittedHaviID.isEmpty, turns.containsID(arrivals.submittedHaviID) {
            activeInput = nil
            if arrivals.sent != nil { arrivals.sent?.id = arrivals.submittedHaviID }
            arrivals.submittedHaviID = ""
        }
        // Reconnecting may return an older prefix of the active stream.
        if run.isEmpty || previousRun != run || !haviDelta.hasPrefix(snapshot) {
            haviDelta = run.isEmpty ? "" : snapshot
        }
        replaceHistory(run.isEmpty ? lines : lines.filter { $0.id != liveID }, cursor: Self.cursor(turns, limit: 50))
        requests = boot.attention.items.filter {
            $0.status.string == "pending" && $0.kind.string != "memory"
                && !$0.run_id.string.isEmpty && turns.containsID($0.run_id.string)
        }
        let previous = previousRun.isEmpty ? nil : turns.first { $0.id == previousRun }
        if current != nil || !postingHavi {
            showHavi(.resolve(status: current?.status.string, hasOutput: !haviDelta.isEmpty,
                              needsInput: !requests.isEmpty, previousStatus: previous?.status.string))
        }
        writable = true
        loading = false
        error = ""
        guard !boot.state_id.string.isEmpty else { return }
        defer { if !Task.isCancelled { publish() } }
        let path = "/havi/events?after=\(boot.cursor.number)&state_id=" + boot.state_id.string.escaped
        try await api.events(path) { [weak self] event in
            guard let self, !Task.isCancelled else { return false }
            if event.type.string == "text_delta", event.run_id.string == self.run, !self.run.isEmpty {
                self.enqueue(event)
            }
            return !["run_status", "run_created", "attention_changed", "update_created", "conversation_deleted"]
                .contains(event.type.string)
        }
    }

    static func haviLines(_ rows: [JSON], updates: [JSON]) -> [Line] {
        var entries = rows.map { ($0.sequence.number, 0, Self.turns([$0], book: false)) }
        for update in updates
        where !update.run_id.string.isEmpty && update.commitment_id.missing && update.attention_id.missing {
            let line = Line(id: "update-" + update.id, text: update.content.string, report: update,
                            created: update.created_at.string.serverDate)
            entries.append((update.anchor_sequence.number, 1 + update.event_cursor.number, [line]))
        }
        return entries.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.flatMap { $0.2 }
    }

    func workbook() async throws {
        let messages = try await api.call("/assistant/conversations/" + room.id.escaped + "/messages").rows()
        try Task.checkCancellation()
        activeInput = nil
        replaceHistory(Self.turns(messages, book: true), cursor: Self.cursor(messages, limit: 30))
        let last = messages.max { $0.sequence.number < $1.sequence.number }
        if let last, ["planning", "queued", "running"].contains(last.status.string) {
            currentTask = last.task.task_id.string
            run = last.task.run_id.string
        } else {
            run = ""
        }
        writable = true
        loading = false
        error = ""
    }

    static func cursor(_ messages: [JSON], limit: Int) -> String {
        guard messages.count >= limit, let first = messages.map({ $0.sequence.number }).min() else { return "" }
        return String(first)
    }

    static func turns(_ rows: [JSON], book: Bool) -> [Line] {
        rows.sorted { $0.sequence.number < $1.sequence.number }.flatMap { row -> [Line] in
            let id = book ? row.message_id.string : row.id
            var lines: [Line] = []
            if !row.content.string.isEmpty {
                var user = Line(id: id, text: row.content.string, mine: true)
                if !book { user.created = row.created_at.string.serverDate }
                if !book {
                    user.documents = row.attachment_ids.items.map {
                        JSON(["attachment_id": $0.string, "label": "查看文本附件"])
                    }
                }
                lines.append(user)
            }
            let answer =
                book
                ? row.question.string.or(
                    row.response.string.or(row.error_message.string.or(statusName(row.status.string))))
                : row.output.string.or(row.error.string)
            if !answer.isEmpty || !row.attachments.items.isEmpty {
                lines.append(
                    Line(
                        id: id + "-result", text: answer, files: row.attachments.items,
                        reply: row.reply_allowed.flag ? id : "", sources: row.source_summary,
                        created: !book && lines.isEmpty ? row.created_at.string.serverDate : nil))
            }
            return lines
        }
    }

    // A new snapshot can skip the loaded window even without a cache restore.
    // Keep the older cursor only while the two windows are connected.
    private func replaceHistory(_ rows: [Line], cursor: String) {
        let overlap = rows.last.map { last in
            timeline.rows.last?.id == last.id ||
                !Set(rows.map(\.id)).isDisjoint(with: timeline.rows.reversed().lazy.map(\.id))
        } ?? false
        if !overlap {
            if !timeline.rows.isEmpty { timeline.clear() }
            before = cursor
            historyWindow += 1
        }
        timeline.replace(rows)
    }

    func more(willPrepend: () -> Void = {}) async {
        let window = historyWindow
        let cursor = before
        guard !fetching, !cursor.isEmpty, api != nil else { return }
        fetching = true
        defer { fetching = false }
        do {
            let lines: [Line]
            let next: String
            if room.channel.agent {
                let page = try await snapshot(cursor)
                lines = Line.historyPage(try page.messages.rows())
                next = page.history.next_before.string
            } else {
                let book = room.channel == .workbook
                let path =
                    book
                    ? "/assistant/conversations/" + room.id.escaped + "/messages?"
                    : "/havi/messages?conversation_id=" + room.id.escaped + "&limit=50&"
                let rows = try await api.call(path + "before=" + cursor.escaped).rows()
                lines = Self.turns(rows, book: book)
                next = Self.cursor(rows, limit: book ? 30 : 50)
            }
            guard !Task.isCancelled, historyWindow == window, before == cursor else { return }
            if !lines.isEmpty { willPrepend() }
            before = next == cursor ? "" : next
            timeline.prepend(lines)
        } catch is CancellationError {
            return
        } catch { if !Task.isCancelled && historyWindow == window { self.warning = error.localizedDescription } }
    }

    func catalog() async throws {
        guard let api else { return }
        let value: JSON
        if let device = room.channel.device {
            value = try await api.relay(device, "models")
        } else {
            value = try await api.call(room.channel == .havi ? "/havi/models" : "/haivos/models")
        }
        try Task.checkCancellation()
        models = try value.models.rows()
        defaultModelID = value.default_model.string.or(models.first { $0.is_default.flag }?.id ?? "")
    }

    func perform(_ action: @escaping () async throws -> Void) {
        guard !sending else { return }
        sending = true
        warning = ""
        Task {
            defer {
                sending = false
                reload += 1
            }
            do { try await action() } catch {
                warning = error.localizedDescription
            }
        }
    }

    // Bind a confirmed desktop receipt before any upload or queue append.
    // A restored receipt opens the draft for review, never resends it.
    func bindComputerThread(_ operation: RemoteCreation, id: String, context: String) throws {
        guard case .conversation(let project) = operation.kind,
              room.channel.device == operation.host, room.id.isEmpty, !id.isEmpty,
              draft.createID == operation.requestID, project == (draft.computerProject ?? ""),
              draft.pending.isEmpty, !sending else { throw Failure("请核对电脑与会话回执。") }
        let destination = Room(channel: room.channel, id: id, project: project, context: context)
        try moveDraft(to: destination)
        writable = true
        loading = false
    }

    // Publish the destination only after its copy is durable. A failed move
    // keeps the source room and creation ID available for an idempotent retry.
    private func moveDraft(to destination: Room) throws {
        var moved = draft
        moved.createID = nil
        moved.computerProject = nil
        moved.computerBranch = nil
        if let account {
            let next = Draft.location(account, destination)
            guard !FileManager.default.fileExists(atPath: next.path) else {
                throw Failure("会话已有草稿，请在电脑会话列表中核对。")
            }
            do { try moved.write(next) } catch {
                throw Failure("无法保存新会话草稿，已保留原草稿，请检查本机存储后重试。")
            }
            let old = Draft.location(account, room)
            if FileManager.default.fileExists(atPath: old.path) {
                try FileManager.default.removeItem(at: old)
            }
        }
        draft = moved
        room = destination
    }

    func send() {
        guard !sending else { return }
        // An unbound desktop draft must never fall through to cloud creation.
        guard room.channel.device == nil || !room.id.isEmpty else {
            warning = "请先确认电脑会话。"
            return
        }
        let input = draft.outgoing
        let key = draft.pending.or(identifier())
        let idleCloud = room.channel == .cloud && run.isEmpty && !selectedAgent
        do {
            let labels = documents.map(\.name) + (files.isEmpty ? [] : ["图片 × \(files.count)"])
            let preview = ([input] + labels).filter { !$0.isEmpty }.joined(separator: "\n")
            let preceding = timeline.lastPrompt.map { timeline.blocks[$0].id }
            sentTurn = room.channel.agent && run.isEmpty && activeInput == nil
                ? SentTurn(input: key, previous: preceding, text: input) : nil
            arrivals.sent = (key, Date())
            submission = Line(id: key, text: preview, mine: true)
            loading = false
        }
        perform { [self] in
            defer { submission = nil }
            guard !input.isEmpty || (room.channel.agent && (!files.isEmpty || !documents.isEmpty)) else {
                throw Failure("请填写处理要求。")
            }
            if room.channel == .workbook && input.unicodeScalars.count > 4000 {
                throw Failure("工作簿要求最多 4000 字。")
            }
            if room.channel == .workbook, let (name, data) = sheet, bookID.isEmpty {
                let boot = try await api.call("/assistant/bootstrap?view=chat")
                guard boot.workbook_chat.flag,
                    let capability = boot.capabilities.items.first(where: { $0.name.string == "spreadsheet.workbook" })
                else {
                    throw Failure("当前服务未启用工作簿处理。")
                }
                guard data.count <= capability.max_file_bytes.number else { throw Failure("工作簿超过服务器大小限制。") }
                var req = try api.request("/assistant/files?filename=" + name.escaped, method: "POST")
                req.httpBody = data
                req.setValue(
                    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                    forHTTPHeaderField: "Content-Type")
                bookID = try JSON(data: await api.download(req))[dynamicMember: "id"].required()
            }
            if room.id.isEmpty {
                var destination = room
                let creation = draft.createID ?? identifier()
                draft.createID = creation
                try persistDraft(draft)
                if room.channel == .workbook {
                    let result = try await api.call(
                        "/assistant/conversations", ["title": sheet?.0 ?? String(input.prefix(80))], key: creation)
                    destination.id = try result[dynamicMember: "id"].required()
                } else {
                    let project: Any = room.project.isEmpty ? NSNull() : room.project as Any
                    let result = try await api.call(
                        "/haivos/conversations",
                        [
                            "user_id": "default", "client_conversation_id": creation, "title": NSNull(),
                            "project_id": project, "launch_mode": "local",
                        ])
                    destination.id = try result[dynamicMember: "id"].required()
                }
                destination.title = String(input.prefix(32))
                try moveDraft(to: destination)
            }
            if room.channel.agent {
                var parts = [Fields]()
                if !input.isEmpty { parts.append(["type": "text", "text": input]) }
                for (index, photo) in files.enumerated() {
                    var payload: Fields = [
                        "file_name": "image-\(index + 1).jpg", "data_base64": photo.bytes.base64EncodedString(),
                        "conversation_id": room.id,
                    ]
                    let upload: JSON
                    if let device = room.channel.device {
                        upload = try await api.relay(device, "upload-image", payload)
                    } else {
                        payload["mime_type"] = "image/jpeg"
                        upload = try await api.call("/haivos/attachments", payload)
                    }
                    parts.append([
                        "type": "image", "attachment_id": try upload[dynamicMember: "id"].required(),
                        "label": upload.file_name.string,
                    ])
                }
                var options: Fields = ["permissionMode": draft.permission]
                if !draft.model.isEmpty { options["model"] = draft.model }
                if !draft.effort.isEmpty { options["reasoningEffort"] = draft.effort }
                for file in documents {
                    let result = try await api.sendFile(file, room: room)
                    parts.append([
                        "type": file.media ? "media" : "document",
                        "attachment_id": try result[dynamicMember: "id"].required(), "label": file.name,
                    ])
                }
                if !files.isEmpty || !documents.isEmpty { options["contentParts"] = parts }
                if room.channel == .cloud {
                    if fastMode { options["fastMode"] = true }
                    if !selectedTools.isEmpty {
                        options["selectedExtensions"] = selectedTools.map {
                            ["kind": $0.kind.string, "name": $0.name.string]
                        }
                    }
                }
                let item: Fields = ["id": key, "text": input, "opts": options]
                try record(key)
                do { try await queueAction("append", extra: ["item": item]) } catch let failure as Failure
                    where (400..<500).contains(failure.status) && ![408, 429].contains(failure.status)
                {
                    draft.pending = ""
                    save()
                    throw failure
                }
            } else if room.channel == .havi {
                let prior = haviProgress
                postingHavi = true
                showHavi(.sending)
                defer {
                    postingHavi = false
                    if haviProgress == .sending { showHavi(prior.transient ? .idle : prior) }
                }
                if draft.pending.isEmpty {
                    var ids = [String]()
                    for doc in documents {
                        let result = try await api.sendFile(doc, room: room)
                        ids.append(try result[dynamicMember: "id"].required())
                    }
                    draft.haviFiles = ids.isEmpty ? nil : ids
                }
                var body: Fields = [
                    "client_request_id": key, "content": input, "conversation_id": room.id, "model": draft.model,
                ]
                if let ids = draft.haviFiles { body["attachment_ids"] = ids }
                if !draft.effort.isEmpty { body["reasoning_effort"] = draft.effort }
                if let model = draft.taskModel { body["task_model"] = model }
                let receipt = try await postMessage("/havi/messages", body, id: key)
                if !receipt.id.isEmpty {
                    arrivals.submittedHaviID = receipt.id
                    if !timeline.rows.contains(where: { $0.id == receipt.id }) { activeInput = submission }
                }
                // Havi returns the turn itself. A short request may already
                // have completed before the first event subscription starts.
                if haviProgress == .sending {
                    showHavi(.resolve(status: receipt.status.string, hasOutput: !receipt.output.string.isEmpty,
                                      needsInput: false, previousStatus: receipt.status.string))
                }
            } else {
                var body: Fields = ["content": input]
                if !draft.reply.isEmpty {
                    body["reply_to"] = draft.reply
                } else {
                    body["inputs"] = bookID.isEmpty ? [] : [["type": "file_version", "id": bookID]]
                }
                _ = try await postMessage("/assistant/conversations/" + room.id.escaped + "/messages", body, id: key)
                activeInput = submission
            }
            // The append already returned the authoritative queue of this idle room.
            // Don't fetch bootstrap and the same queue again before the first token.
            if idleCloud, !needsQueueReview, run.isEmpty, !queue.paused.flag, let first = queue.messages.items.first, first.id == key {
                readyInput = first
                activeInput = submission
            }
            accepted()
        }
    }

    private func postMessage(_ path: String, _ body: Fields, id: String) async throws -> JSON {
        try record(id)
        do {
            return try await api.call(path, body, key: room.channel == .workbook ? id : nil)
        } catch let failure as Failure where (400..<500).contains(failure.status)
            && ![408, 409, 429].contains(failure.status) && draft.pending == id {
            // Only a rejection of this POST can unlock this message.
            draft.pending = ""
            save()
            throw failure
        }
    }

    private func persistDraft(_ value: Draft) throws {
        guard let account else { return }
        do { try value.write(Draft.location(account, room)) } catch {
            throw Failure("无法保存草稿，消息尚未发送。请检查本机存储后重试。")
        }
    }

    private func record(_ id: String) throws {
        var pending = draft
        pending.pending = id
        try persistDraft(pending)
        draft = pending
    }

    func accepted() {
        draft.pending = ""
        draft.text = ""
        draft.quotation = nil
        draft.reply = ""
        files = []
        documents = []
        draft.haviFiles = nil
        selectedTools = []
        sheet = nil
        bookID = ""
        save()
    }

    func changePermission(_ value: String) async throws {
        let id = run
        let path = "/haivos/chat/permission/mode"
        let params = ["conversation_id": room.id, "expected_run_id": id, "permission_mode": value]
        do { try await api.call(path, params) } catch let e as Failure where e.status > 0 { throw e } catch {}
        let mode = try await api.call(path + "?conversation_id=" + room.id.escaped + "&expected_run_id=" + id.escaped)
        guard id == run && mode.string == value else { throw Failure("未确认当前任务的审批策略，请刷新。") }
    }

    func stop() {
        let id = run
        perform { [self] in
            if room.channel.agent {
                var pauseFailed = false
                if !selectedAgent {
                    do { try await queueAction("pause") } catch {
                        pauseFailed = true
                        needsQueueReview = true
                    }
                }
                let body = ["conversation_id": room.id, "expected_run_id": id]
                do {
                    if let device = room.channel.device {
                        _ = try await api.relay(device, "stop", body)
                    } else {
                        try await api.call("/haivos/chat/cancel", body)
                    }
                } catch {
                    guard pauseFailed else { throw error }
                    throw Failure("队列暂停和停止执行均未确认，请核对任务状态。\(error.localizedDescription)")
                }
                if pauseFailed {
                    warning = "已发送停止请求，但未确认队列暂停。后续任务仍可能启动，请核对队列。"
                }
            } else if room.channel == .havi {
                try await api.call("/havi/chat-turns/" + id.escaped + "/stop", [:])
                if run == id && !id.isEmpty { showHavi(.stopping) }
            } else {
                try await api.call("/assistant/tasks/" + currentTask.escaped + "/stop", ["run_id": id])
            }
        }
    }

    func respond(_ item: JSON, _ result: Fields) {
        let id = run
        if room.channel == .havi {
            guard requests.contains(where: { $0.decisionID == item.decisionID }) else { return }
        } else {
            guard !id.isEmpty, live?.run == id, live?.requests.contains(where: { $0.decisionID == item.decisionID }) == true else { return }
        }
        perform { [self] in
            let approve = result["decision"] != nil
            var body = result
            if room.channel == .havi {
                try await api.haviResponse(item, body)
                requests.removeAll { $0.decisionID == item.decisionID }
            } else {
                body["expected_run_id"] = id
                body["conversation_id"] = room.id
                body["call_id"] = item.data.call_id.string
                if let device = room.channel.device {
                    _ = try await api.relay(device, approve ? "permission" : "answer", body)
                } else {
                    try await api.call(approve ? "/haivos/chat/permission" : "/haivos/chat/ask-user", body)
                }
                if live?.run == id { live?.requests.removeAll { $0.data.call_id.string == item.data.call_id.string } }
            }
        }
    }
}

extension Array where Element == JSON {
    func containsID(_ id: String) -> Bool { contains { $0.id == id } }
}

extension Service {
    func haviResponse(_ item: JSON, _ result: Fields) async throws {
        var body = result
        body["client_request_id"] = identifier()
        body["expected_version"] = item.version.number
        try await call("/havi/attention/" + item.id.escaped + (body["decision"] == nil ? "/answer" : "/decision"), body)
    }
}
