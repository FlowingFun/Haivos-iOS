import Foundation
#if canImport(CoreGraphics)
    import CoreGraphics
#endif

#if os(Linux)
    // FoundationNetworking does not implement URLSession.AsyncBytes.
    extension Service {
        func events(_ path: String, after: Int? = nil, body: Fields? = nil, started: ((String) async -> Void)? = nil, consume: (JSON) async throws -> Bool) async throws {
            if let body { return try await previewStream(body, started: started, consume: consume) }
            throw Failure("Unexpected stream")
        }
    }
#endif

@main struct FlowTests {
    private static func testComputerDocument(_ origin: URL) async throws {
        let room = Room(channel: .computer("mac"), id: "thread")
        let path = "Sources/中文.swift"
        let text = String(repeating: "x", count: ComputerDocument.chunk - 1) + "中文\r\n"
        let data = Data(text.utf8)
        let revision = String(repeating: "a", count: 64)
        var api = Service(origin)
        var requests = [String]()
        var consumed = [String]()
        api.sampleWrite = { route, fields in
            let command = JSON(fields)
            precondition(route == "/remote/devices/mac/commands" && command.operation.string == "project-document")
            let input = command.payload
            let offset = input.offset.number
            precondition(input.path.string == path && input.conversation_id.string == room.id)
            precondition(offset == requests.count * ComputerDocument.chunk)
            precondition(offset == 0 ? input.version.missing : input.version.string == revision)
            requests.append(route + "/" + command.request_id.string)
            let value: Fields = ["conversation_id": room.id, "path": path, "offset": offset, "total": data.count,
                "version": revision, "data_base64": data.dropFirst(offset).prefix(ComputerDocument.chunk).base64EncodedString()]
            return JSON(["request_id": command.request_id.string, "state": "completed",
                         "result": ["ok": true, "value": value] as Fields] as Fields)
        }
        api.sample = { route in consumed.append(route); return JSON() }
        let loaded = try await ComputerDocument.read(room: room, path: path, api: api)
        precondition(loaded == text.replacingOccurrences(of: "\r\n", with: "\n") && requests.count == 2 && requests == consumed)
        for key in ["conversation_id", "path", "total", "offset", "version", "data_base64"] {
            var index = 0
            api.sampleRelay = { operation in
                precondition(index <= 1 && operation == "project-document")
                let offset = index * ComputerDocument.chunk
                var part: Fields = ["conversation_id": room.id, "path": path, "offset": offset, "total": data.count,
                    "version": revision, "data_base64": data.dropFirst(offset).prefix(ComputerDocument.chunk).base64EncodedString()]
                if index == 1 { part[key] = key == "version" ? String(repeating: "b", count: 64) : "" }
                index += 1
                return JSON(part)
            }
            do {
                _ = try await ComputerDocument.read(room: room, path: path, api: api)
                preconditionFailure("Accepted a mismatched document part")
            } catch is Failure { precondition(index == 2) }
        }
        let payload = Data([0, 255, 3, 255])
        api.sampleRelay = { _ in
            JSON(["conversation_id": room.id, "path": "project.PDF", "offset": 0, "total": payload.count,
                  "version": revision, "data_base64": payload.base64EncodedString()] as Fields)
        }
        let binary = try await ComputerDocument.bytes(room: room, path: "project.PDF", api: api)
        precondition(binary == payload && ComputerDocument.isMedia("project.PDF") && !ComputerDocument.isMedia("file.swift"))
        print("Computer document binding, UTF-8 chunks, receipt cleanup and revision checks passed")
    }

    @MainActor private static func testComputerDraft(_ origin: URL) async throws {
        let operation = RemoteCreation(host: "mac", kind: .conversation(project: "mobile"))
        var commands = [String]()
        var api = Service(origin)
        api.sample = { _ in JSON() }
        api.sampleWrite = { path, body in
            precondition(path == "/remote/devices/mac/commands")
            let call = JSON(body)
            let command = call.operation.string
            commands.append(command)
            let value: Fields
            switch command {
            case "project-branches":
                precondition(call.payload.project_id.string == "mobile")
                value = ["is_git": true, "current_branch": "main", "branches": ["main", "feature/drafts"]]
            case "switch-project-branch":
                precondition(call.payload.confirm_commit.flag && call.payload.branch.string == "feature/drafts")
                precondition(call.payload.project_id.string == "mobile")
                value = ["current_branch": "feature/drafts"]
            case "queue":
                precondition(call.payload.conversation_id.string == "thread")
                value = ["messages": [], "revision": 0]
            case "queue-action":
                let item = call.payload.item
                precondition(call.payload.conversation_id.string == "thread")
                precondition(item.text.string == "检查草稿" && item.opts.permissionMode.string == "ask")
                precondition(item.id == call.request_id.string)
                value = ["messages": [item.raw], "revision": 1]
            default: preconditionFailure("Unexpected command: " + command)
            }
            return JSON(["state": "completed", "request_id": call.request_id.string,
                         "result": ["ok": true, "value": value] as Fields] as Fields)
        }
        let model = ChatModel(room: Room(channel: .computer("mac")), initial: "检查草稿")
        model.configure(api, account: nil)
        model.draft.computerProject = "mobile"
        model.draft.computerBranch = "feature/drafts"
        model.send()
        precondition(commands.isEmpty && !model.sending && model.submission == nil)
        let branches = try await ComputerBranches.read(api, host: "mac", project: "mobile")
        let duplicate = try ComputerBranches(project: "mobile", data: JSON([
            "is_git": true, "current_branch": "main",
            "branches": ["main", "review", "main", "", "-invalid", "review", "Release"]
        ] as Fields))
        precondition(duplicate.names == ["main", "review", "Release"])
        let unchanged = try branches.check("main")
        let changes = try branches.check("feature/drafts")
        precondition(!unchanged && changes)
        precondition((try? branches.check("missing")) == nil)
        try await branches.confirmSwitch("main", service: api, host: "mac")
        precondition(commands == ["project-branches"])
        try await branches.confirmSwitch("feature/drafts", service: api, host: "mac")
        precondition(commands == ["project-branches", "switch-project-branch"])
        model.draft.createID = operation.requestID
        let wrong = RemoteCreation(host: "pc", kind: .conversation(project: "mobile"))
        do {
            try model.bindComputerThread(wrong, id: "thread", context: "PC")
            preconditionFailure("Unexpected cross-device draft")
        } catch {}
        try model.bindComputerThread(operation, id: "thread", context: "Mac · 移动端")
        precondition(model.room.project == "mobile" && model.draft.text == "检查草稿" && model.draft.computerBranch == nil)
        precondition(commands.count == 2 && !model.sending)
        model.send()
        model.send()
        precondition(model.submission?.text == "检查草稿")
        while model.sending { await Task.yield() }
        precondition(commands == ["project-branches", "switch-project-branch", "queue", "queue-action"])
        precondition(model.draft.text.isEmpty && model.draft.pending.isEmpty)
        print("Desktop first message, project isolation, branch validation and single append passed")
    }

    @MainActor private static func testRemoteCreation(_ origin: URL) async throws {
        var ledger = DeviceWrites()
        let operation = RemoteCreation(host: "mac", kind: .conversation(project: "work"))
        let other = RemoteCreation(host: "pc", kind: .project(name: "草稿"))
        precondition(ledger.begin(operation) && ledger.begin(other))
        precondition(!ledger.begin(operation) && ledger.check("mac") == nil)
        var writes = 0
        var api = Service(origin)
        api.sampleWrite = { path, body in
            precondition(path == "/remote/devices/mac/commands")
            let command = JSON(body)
            precondition(command.request_id.string == operation.requestID)
            precondition(command.payload.project_id.string == "work")
            precondition(command.payload.client_conversation_id.string == operation.conversationID)
            writes += 1
            throw Failure("回复丢失")
        }
        api.sample = { path in
            precondition(path == "/remote/devices/mac/commands/" + operation.requestID)
            return JSON(["request_id": operation.requestID, "state": "completed",
                         "result": ["ok": true, "value": ["id": operation.conversationID]] as Fields] as Fields)
        }
        do {
            _ = try await operation.perform(api, recover: false)
            preconditionFailure("Expected lost response")
        } catch {
            precondition(ledger.finish(operation, resolved: false))
        }
        precondition(!ledger.begin(operation))
        let pending = ledger.check("mac")!
        let confirmed = try await pending.perform(api, recover: true)
        precondition(writes == 1 && confirmed == operation.conversationID)
        precondition(ledger.finish(pending, resolved: true) && ledger.operation("mac") == nil)
        precondition(ledger.busy("pc"))
        ledger.forget("pc")
        precondition(!ledger.finish(other, resolved: true))
        // Simulate process termination after POST but before its receipt arrived.
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(identifier())
        defer { try? FileManager.default.removeItem(at: temp) }
        let url = temp.appendingPathComponent("pending.json")
        var cold = DeviceWrites(file: url)
        precondition(cold.begin(operation) && cold.begin(other))
        let saved = try Data(contentsOf: url)
        let body = String(decoding: saved, as: UTF8.self)
        precondition(!body.contains("草稿") && !body.contains(operation.conversationID))
        var restarted = DeviceWrites(file: url)
        precondition(!restarted.busy("mac") && !restarted.begin(operation))
        let restored = restarted.check("mac")!
        precondition(restored.receipt.project == "work" && restored.requestID == operation.requestID)
        // A restored operation must be incapable of issuing a new POST.
        let original = try await restored.perform(api, recover: false)
        precondition(original == operation.conversationID && writes == 1)
        precondition(restarted.finish(restored, resolved: true))
        var remaining = DeviceWrites(file: url)
        precondition(remaining.operation("mac") == nil)
        let recoveredProject = remaining.check("pc")!
        precondition(recoveredProject.requestID == other.requestID && recoveredProject.receipt.project == nil)
        precondition(remaining.finish(recoveredProject, resolved: false))
        remaining.forget("pc")
        precondition(!FileManager.default.fileExists(atPath: url.path))
        let noProject = RemoteCreation(host: "mac", kind: .conversation(project: ""))
        precondition(remaining.begin(noProject))
        var reopened = DeviceWrites(file: url)
        precondition(reopened.operation("mac")?.receipt.project == "")
        reopened.clear()
        precondition(!FileManager.default.fileExists(atPath: url.path))
        let malformed = Data("invalid".utf8)
        try malformed.write(to: url)
        let damaged = DeviceWrites(file: url)
        precondition(!damaged.storageError.isEmpty && damaged.operation("mac") == nil)
        print("Receipt restoration, read-only recovery, data minimization and cleanup passed")
        let project = RemoteCreation(host: "pc", kind: .project(name: "周报"))
        api.sampleWrite = { _, body in
            precondition(JSON(body).payload.name.string == "周报")
            return JSON(["request_id": project.requestID, "state": "completed",
                         "result": ["ok": true, "value": Fields()] as Fields] as Fields)
        }
        let invalid = try? await project.perform(api, recover: false)
        precondition(invalid == nil)
        print("Remote creation receipt recovery, host isolation and malformed results passed")
    }

    @MainActor static func testCloudTurn(_ origin: URL) async throws {
        let question = "第一条消息"
        let chat = ChatModel(room: Room(channel: .cloud), initial: question)
        var trace: [String] = []
        var api = Service(origin)
        api.sampleWrite = { path, body in
            if path == "/haivos/conversations" {
                trace.append("create")
                return JSON(["id": "created"])
            }
            guard path.hasSuffix("/queue/actions"), let input = body["item"] as? Fields else {
                throw Failure("unexpected write")
            }
            precondition(input["text"] as? String == question)
            trace.append("append")
            return JSON(["revision": 1, "messages": [input]] as Fields)
        }
        api.sample = { path in
            if path.hasSuffix("/queue") {
                trace.append("queue")
                return JSON(["revision": 0, "messages": [Fields]()] as Fields)
            }
            guard path.contains("/bootstrap?") else { throw Failure("unexpected read") }
            trace.append("history")
            let rows: [Fields] = [
                ["message_id": "q", "display_type": "user", "data": ["content": question]],
                ["message_id": "a", "display_type": "assistant", "data": ["content": "第一段\n\n第二段", "run_id": "r"]],
            ]
            return JSON(["messages": rows, "run": ["active": false]] as Fields)
        }
        api.sampleRun = { fields in
            trace.append("start")
            precondition(fields["conversation_id"] as? String == "created")
            precondition(fields["message"] as? String == question)
            func event(_ seq: Int, _ content: String, _ type: String = "text_delta", run: String = "r") -> JSON {
                JSON(["conversation_id": "created", "run_id": run, "sequence": seq, "type": type,
                      "data": ["block_id": "a", "content": content]] as Fields)
            }
            return ("r", [event(1, "第一段"), event(1, "重复"), event(2, "\n\n"),
                          event(3, "第二段"), event(4, "", "agent_done")])
        }
        api.sampleDelay = 15
        chat.configure(api, account: nil)
        chat.writable = true
        chat.send()
        chat.send()
        precondition(chat.submission?.text == question && chat.sending && !chat.loading)
        let outgoing = chat.submission!
        precondition(chat.arriving(outgoing))
        chat.didPresent(outgoing)
        precondition(!chat.arriving(outgoing))
        while chat.sending { await Task.yield() }
        precondition(chat.submission == nil && chat.activeInput?.text == question && chat.draft.text.isEmpty)
        precondition(chat.shownQueue.isEmpty && chat.processStatus == "正在处理")
        let work = Task { try await chat.agent() }
        for _ in 0..<200 {
            if chat.run == "r" { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        precondition(chat.run == "r" && chat.shownQueue.isEmpty)
        try await work.value
        precondition(trace == ["create", "queue", "append", "start"])
        precondition(chat.live?.finished == true && chat.processStatus == nil && !chat.executing)
        precondition(chat.live?.lines.first?.text == "第一段\n\n第二段")
        precondition(chat.live?.lines.first?.stream?.sections == ["第一段"])
        precondition(chat.live?.lines.first?.stream?.tail == "第二段")
        precondition(chat.liveBlocks == TranscriptBlock.group(chat.live!.lines))
        precondition(chat.arriving(chat.live!.lines[0]))
        chat.didPresent(chat.live!.lines[0])
        try await chat.agent()
        precondition(chat.activeInput == nil && chat.run.isEmpty && chat.live == nil)
        precondition(chat.timeline.rows.map(\.id) == ["q", "a"])
        precondition(chat.sentTurn?.historyStart(in: chat.timeline) == 0)
        precondition(chat.justCompleted("a") && !chat.justCompleted("q"))
        precondition(!chat.arriving(chat.timeline.rows.last!) && chat.liveBlocks.isEmpty)
        var failing = api
        failing.sampleWrite = { _, _ in throw Failure("创建失败") }
        let retry = ChatModel(room: Room(channel: .cloud), initial: question)
        retry.configure(failing, account: nil)
        retry.send()
        while retry.sending { await Task.yield() }
        precondition(retry.draft.text == question && retry.submission == nil && !retry.warning.isEmpty)
        print("Cloud submission, first stream, duplicate events, terminal handoff and draft rollback passed")
    }

    private static func testPageDetails() {
        for value in ["", "  ", "\u{3000}\n", "\t\r\n", "草稿", String(repeating: "长文本", count: 5000)] {
            precondition(Draft(text: value).hasText == !value.trimmed.isEmpty)
        }
        for separator in ["\n", "\r\n", "\r", "\u{2028}"] {
            precondition(Draft(text: "行一" + separator + "行二").needsMultilineInput)
        }
        precondition(!Draft(text: String(repeating: "a", count: 112)).needsMultilineInput)
        precondition(Draft(text: String(repeating: "a", count: 113)).needsMultilineInput)
        let local = "2026-12-01T09:15:00+08:00".serverDate
        precondition(local != nil && local == "2026-12-01T01:15:00.000Z".serverDate)
        precondition("".serverDate == nil && "尚未安排".serverDate == nil)
        func taskSummary(_ enabled: Bool, _ date: String) -> String {
            JSON(["enabled": enabled, "next_fire_at": date] as Fields).scheduleSummary
        }
        precondition(taskSummary(false, "2026-12-01T09:15:00+08:00") == "已暂停")
        precondition(taskSummary(true, " ") == "已启用")
        precondition(taskSummary(true, " 尚未安排 ") == "已启用 · 下次执行 尚未安排")
        precondition(taskSummary(true, "2026-12-01T09:15:00+08:00")
                     == taskSummary(true, "2026-12-01T01:15:00.000Z"))
        precondition(ListSearch(" cafe ").matches("CAFÉ"))
        precondition(ListSearch("Havi").matches("Ｈａｖｉ"))
        precondition(ListSearch(" \n ").matches(""))
        precondition(!ListSearch("活动").matches("项目"))
        precondition(SettingsEntry.results(for: "ＴＯＫＥＮ", name: "测试") == [.usage])
        for step in -1...101 {
            let phase = SidebarPhases(progress: CGFloat(step) / 100)
            precondition((0...1).contains(phase.content) && (0...1).contains(phase.backdrop))
            precondition(phase.content <= phase.backdrop && (-32...0).contains(phase.leadingOffset))
            if (1..<100).contains(step) { precondition(phase.content == Double(step) / 100) }
            if step <= 0 { precondition(phase.backdrop == 0) }
            if step >= 100 { precondition(phase.content == 1) }
        }
        var vertical = SidebarDrag()
        vertical.update(horizontal: 8, vertical: 15)
        vertical.update(horizontal: 170, vertical: 22)
        precondition(vertical.distance == 0)
        precondition(!vertical.commits(horizontal: 170, vertical: 22, projected: 230, width: 390))
        precondition(!vertical.horizontalLocked)
        var diagonal = SidebarDrag()
        diagonal.update(horizontal: 11, vertical: 10)
        diagonal.update(horizontal: 160, vertical: 20)
        precondition(!diagonal.horizontalLocked)
        precondition(!diagonal.commits(horizontal: 160, vertical: 20, projected: 230, width: 402))
        var backward = SidebarDrag()
        backward.update(horizontal: -20, vertical: 1)
        backward.update(horizontal: 158, vertical: 2)
        precondition(backward.horizontalLocked && backward.distance == 0)
        precondition(!backward.commits(horizontal: 158, vertical: 2, projected: 200, width: 402))
        var swipe = SidebarDrag()
        swipe.update(horizontal: 17, vertical: 2)
        precondition(swipe.distance == 17)
        precondition(!swipe.commits(horizontal: 20, vertical: 1, projected: 23, width: 390))
        precondition(swipe.commits(horizontal: 20, vertical: 1, projected: 200, width: 390))
        precondition(swipe.commits(horizontal: 145, vertical: 1, projected: 150, width: 390))
        precondition(!swipe.commits(horizontal: 145, vertical: 1, projected: 30, width: 390))
        precondition(!swipe.commits(horizontal: 220, vertical: 6, projected: 110, width: 390))
        precondition(swipe.commits(horizontal: 42, vertical: 3, projected: 195, width: 390))
        for width: CGFloat in [320, 375, 402, 430, 560] {
            let travel = SidebarDrag.travel(width: width)
            for distance in stride(from: CGFloat(0), to: travel * 1.4, by: 1) {
                swipe.update(horizontal: distance, vertical: 0)
                let opening = swipe.preview(opening: true, width: width, reduced: false)!
                let closing = swipe.preview(opening: false, width: width, reduced: false)
                precondition(abs(opening * travel - min(distance, travel)) < 0.001)
                precondition(swipe.horizontalLocked && closing == 1 - opening)
                let panel = SidebarPhases(progress: closing!)
                precondition(abs(panel.leadingOffset + 32 * opening) < 0.001)
                let committed = swipe.commits(horizontal: distance, vertical: 0, projected: distance, width: width)
                precondition(committed == (distance >= width / 6))
            }
            swipe.update(horizontal: 36, vertical: 0)
            let initial = SidebarPhases(progress: swipe.preview(opening: true, width: width, reduced: false)!)
            precondition(initial.backdrop > initial.content && initial.backdrop < 1)
            let partial = swipe.preview(opening: false, width: width, reduced: false)!
            swipe.update(horizontal: 8, vertical: 1)
            precondition(swipe.preview(opening: false, width: width, reduced: false)! > partial)
            swipe.update(horizontal: 0, vertical: 1)
            precondition(swipe.preview(opening: false, width: width, reduced: false) == 1)
            precondition(!swipe.commits(horizontal: width * 0.27, vertical: 0, projected: width * 0.09, width: width))
        }
        swipe.update(horizontal: 100, vertical: 5)
        precondition(swipe.preview(opening: false, width: 400, reduced: true) == nil)
        precondition(swipe.preview(opening: true, width: 400, reduced: true) == nil)
        swipe.update(horizontal: 600, vertical: 5)
        precondition(swipe.preview(opening: false, width: 400, reduced: false) == 0)
        precondition(swipe.preview(opening: true, width: 400, reduced: false) == 1)
        swipe.update(horizontal: -5, vertical: 1)
        precondition(swipe.distance == 0)

        var timeline = Timeline()
        let older = Line(id: "older", text: "first", tool: "read", runID: "r")
        let step = Line(id: "step", text: "work", tool: "search", runID: "r")
        let answer = Line(id: "answer", text: "result")
        timeline.replace([step, answer])
        timeline.prepend([older])
        precondition(timeline.blocks.map(\.range) == [0..<2, 2..<3])
        let previous = timeline
        for n in 0..<48 {
            var update = step
            update.failed = n.isMultiple(of: 3)
            update.photos = n.isMultiple(of: 5) ? ["image"] : []
            update.runID = n.isMultiple(of: 7) ? "different" : "r"
            update.text = "step \(n)"
            timeline.replace([update, answer])
            let split = !update.photos.isEmpty || update.runID != "r"
            let ids = split ? ["older", "step", "answer"] : ["older", "answer"]
            precondition(timeline.blocks.map(\.id) == ids)
            precondition(timeline.blocks.flatMap(\.range) == Array(timeline.rows.indices))
            precondition(timeline.blocks == TranscriptBlock.group(timeline.rows))
        }
        precondition(previous.blocks.map(\.range) == [0..<2, 2..<3])
        timeline.replace([answer, Line(id: "new", text: "last")])
        precondition(timeline.blocks == TranscriptBlock.group(timeline.rows))
        timeline.clear()
        precondition(timeline.blocks.isEmpty)
        print("Page search, swipe direction, interrupted swipes and transcript grouping boundaries passed")
    }

    private static func testRefreshedContent() {
        let focus = PhotoFocus(offset: CGPoint(x: 550, y: -100), viewport: CGSize(width: 400, height: 800),
                               image: CGSize(width: 1000, height: 600))
        let rotated = focus.offset(viewport: CGSize(width: 800, height: 400), image: CGSize(width: 2000, height: 1200))
        precondition(rotated == CGPoint(x: 1100, y: 400))
        let edges = focus.offset(viewport: CGSize(width: 800, height: 400), image: CGSize(width: 850, height: 300))
        precondition(edges == CGPoint(x: 50, y: -50))
        let first = PhotoFocus(offset: .zero, viewport: .zero, image: .zero)
        precondition(first.x == 0.5 && first.y == 0.5)
        let page = ["p", "a", "b", "b", "c"].map { JSON(["id": $0]) }
        let additions = HaviPages.additions(page, after: [page[1]], excluding: ["p"])
        precondition(additions.map(\.id) == ["b", "c"])
        print("Image zoom focus, bounds and overlapping Havi pages passed")
        var directory = ComputerDirectory()
        let idle = JSON(["id": "one", "project_id": "p"] as Fields)
        let live = JSON(["id": "two", "project_id": "p", "run_active": true] as Fields)
        let third = JSON(["id": "three"] as Fields)
        directory.replaceRooms([idle, live, third])
        precondition(directory.groups.recent.map(\.id) == ["two", "one", "three"])
        directory.replaceProjects([JSON(["id": "p", "name": "移动端"] as Fields)])
        let namedRooms = ComputerRooms.named(directory.rooms, projects: directory.projectNames)
        precondition(namedRooms.first?.project_name.string == "移动端" && namedRooms.last?.project_name.string == "")
        precondition(DirectoryIndex(rows: namedRooms).results("移动端").flatMap { $0.rows }.count == 2)
        precondition(ComputerRooms.context(host: "Mac", project: "") == "Mac")
        precondition(ComputerRooms.context(host: "Mac", project: "移动端") == "Mac · 移动端")
        precondition(directory.groups.recent.map(\.id) == ["three"])
        precondition(directory.groups.byProject["p"]?.map(\.id) == ["two", "one"])
        directory.replaceRooms([idle])
        precondition(directory.groups.byProject["p"]?.first?.id == "one")
        directory.replaceProjects([])
        precondition(directory.projectNames.isEmpty)
        precondition(directory.groups.recent.map(\.id) == ["one"] && directory.groups.byProject.isEmpty)

        var loaded = false
        let offsets: [CGFloat] = [641, 321, 320, 321, 640, 641, 325, 0]
        let sequence = offsets.map { distance in
            let rect = CGRect(x: 0, y: 100 + distance, width: 375, height: 800)
            loaded = MediaProximity.measure(viewport: rect, height: 100).shouldLoad(previous: loaded)
            return loaded
        }
        precondition(sequence == [false, false, true, true, true, false, false, true])
        let below = CGRect(x: 0, y: -1200, width: 375, height: 800)
        precondition(MediaProximity.measure(viewport: below, height: 90) == .buffer)
        precondition(MediaProximity.measure(viewport: nil, height: 0) == .near)

        var feed = Timeline()
        feed.replace([Line(id: "b", text: "old"), Line(id: "c", text: "same")])
        feed.prepend([Line(id: "a", text: "first")])
        let snapshot = feed.rows
        feed.replace([Line(id: "b", text: "new"), Line(id: "c", text: "same", photos: ["x"])])
        precondition(snapshot[1].text == "old" && snapshot[2].photos.isEmpty)
        precondition(feed.rows[1].text == "new" && feed.rows[2].photos == ["x"])
        feed.replace([Line(id: "c", text: "changed"), Line(id: "d", text: "tail")])
        precondition(feed.rows.map(\.id) == ["a", "b", "c", "d"])
        feed.replace([Line(id: "c", text: "stale"), Line(id: "c", text: "fresh")])
        precondition(feed.rows.map(\.text) == ["first", "new", "fresh"])
        feed.replace([Line(id: "a", text: "start")])
        precondition(feed.rows.map(\.text) == ["start"])
        print("Late project groups, media loading thresholds and changed or overlapping history pages passed")
    }

    @MainActor private static func testDraftFailures(_ origin: URL) async throws {
        let account = Account(server: origin, user: "test", userID: identifier(), token: "")
        let empty = Room(channel: .cloud)
        let room = Room(channel: .cloud, id: "created")
        let old = Draft.location(account, empty)
        let next = Draft.location(account, room)
        let manager = FileManager.default
        defer {
            try? manager.removeItem(at: old)
            try? manager.removeItem(at: next)
        }
        // A directory at the target path fails writes even under privileged CI users.
        try manager.createDirectory(at: next, withIntermediateDirectories: true)
        var api = Service(origin)
        var creations = [String]()
        var appends = 0
        api.sample = { path in
            precondition(path.hasSuffix("/queue"))
            return JSON(["revision": 0, "messages": []] as Fields)
        }
        api.sampleWrite = { path, body in
            if path == "/haivos/conversations" {
                creations.append(try JSON(body).client_conversation_id.required())
                return JSON(["id": room.id])
            }
            precondition(path.hasSuffix("/queue/actions"))
            appends += 1
            return JSON(["revision": 1, "messages": [JSON(body).item.raw]] as Fields)
        }
        let disk = ChatModel(room: room, initial: "existing")
        disk.configure(api, account: account)
        disk.send()
        while disk.sending { await Task.yield() }
        precondition(appends == 0 && disk.draft.pending.isEmpty && !disk.warning.isEmpty)
        precondition(disk.draft.text == "existing")

        let moving = ChatModel(room: empty, initial: "first")
        moving.configure(api, account: account)
        moving.send()
        while moving.sending { await Task.yield() }
        let saved = try JSONDecoder().decode(Draft.self, from: Data(contentsOf: old))
        precondition(moving.room == empty && saved.text == "first" && !moving.warning.isEmpty)
        precondition(creations.count == 1 && saved.createID == creations.first && appends == 0)
        try manager.removeItem(at: next)
        let restored = ChatModel(room: empty, initial: "")
        restored.configure(api, account: account)
        restored.send()
        while restored.sending { await Task.yield() }
        precondition(creations.count == 2 && creations[0] == creations[1] && appends == 1)
        precondition(restored.room.id == room.id && restored.draft.createID == nil)
        precondition(!manager.fileExists(atPath: old.path) && manager.fileExists(atPath: next.path))

        let parent = manager.temporaryDirectory.appendingPathComponent(identifier())
        defer { try? manager.removeItem(at: parent) }
        try Data("blocked".utf8).write(to: parent)
        let file = parent.appendingPathComponent("receipts.json")
        var ledger = DeviceWrites(file: file)
        let operations = [RemoteCreation(host: "pc", kind: .project(name: "sample")),
                          RemoteCreation(host: "mac", kind: .conversation(project: "p"))]
        for operation in operations {
            precondition(!ledger.begin(operation) && !ledger.storageError.isEmpty)
            precondition(!ledger.busy(operation.host) && ledger.operation(operation.host) == nil)
        }
        try manager.removeItem(at: parent)
        for operation in operations {
            precondition(ledger.begin(operation) && ledger.storageError.isEmpty)
            precondition(DeviceWrites(file: file).operation(operation.host)?.requestID == operation.requestID)
        }
        print("Atomic draft migration, retry identity and failed receipt writes passed")
    }

    @MainActor private static func testStopAndHistory(_ origin: URL) async throws {
        var api = Service(origin)
        let room = Room(channel: .cloud, id: "test")
        var ids = ["A", "B"]
        var cursor = ""
        var queueOffline = false
        var queued = [Fields]()
        var cancellations = 0
        var started = 0
        api.sample = { path in
            if path.hasSuffix("/queue") {
                if queueOffline { throw Failure("offline", 503) }
                return JSON(["revision": 1, "messages": queued] as Fields)
            }
            let older = path == room.history("E")
            let rows = (older ? ["A", "B", "C", "D", "E"] : ids).map {
                ["message_id": $0, "display_type": "user", "data": ["content": $0]] as Fields
            }
            return JSON(["messages": rows, "history": ["next_before": older ? "" : cursor],
                         "run": ["active": false]] as Fields)
        }
        api.sampleWrite = { path, body in
            precondition(path == "/haivos/chat/cancel" && JSON(body).expected_run_id.string == "running")
            cancellations += 1
            return JSON()
        }
        api.sampleRun = { _ in
            started += 1
            return ("next", [])
        }
        let chat = ChatModel(room: room, initial: "")
        chat.configure(api, account: nil)
        try await chat.agent()
        ids = ["B", "C"]
        try await chat.agent()
        precondition(chat.timeline.rows.map(\.id) == ["A", "B", "C"])
        ids = ["E", "F"]
        cursor = "E"
        try await chat.agent()
        precondition(chat.timeline.rows.map(\.id) == ids && chat.before == "E")
        await chat.more()
        precondition(chat.timeline.rows.map(\.id) == ["A", "B", "C", "D", "E", "F"] && chat.before.isEmpty)
        chat.run = "running"
        queueOffline = true
        chat.stop()
        while chat.sending { await Task.yield() }
        precondition(cancellations == 1 && chat.warning.contains("队列"))
        queueOffline = false
        queued = [["id": "q", "text": "next"]]
        try await chat.agent()
        precondition(started == 0 && chat.shownQueue.count == 1)
        chat.retryQueue()
        try await chat.agent()
        precondition(started == 1)

        var havi = Service(origin)
        var requestIDs = [String]()
        havi.sampleWrite = { path, body in
            if path.hasSuffix("/stop") { throw Failure("stop rejected", 422) }
            requestIDs.append(try JSON(body).client_request_id.required())
            if requestIDs.count == 1 { throw Failure("lost response") }
            throw Failure("message rejected", 422)
        }
        let assistant = ChatModel(room: Room(channel: .havi, id: "h"), initial: "task")
        assistant.configure(havi, account: nil)
        assistant.send()
        while assistant.sending { await Task.yield() }
        let pending = assistant.draft.pending
        assistant.run = "h1"
        assistant.stop()
        while assistant.sending { await Task.yield() }
        precondition(!pending.isEmpty && assistant.draft.pending == pending)
        assistant.run = ""
        assistant.send()
        while assistant.sending { await Task.yield() }
        precondition(requestIDs == [pending, pending] && assistant.draft.pending.isEmpty)
        precondition(assistant.draft.text == "task")
        print("Disjoint history, queue outages, explicit resume and Havi receipt ownership passed")
    }

    @MainActor private static func testComposerCatalog(_ origin: URL) async throws {
        var api = Service(origin)
        var advertised = false
        api.sample = { path in
            precondition(path == "/haivos/models")
            let item: Fields = [
                "id": "m", "display": "标准助手", "default_reasoning_effort": "normal",
                "supported_reasoning_efforts": [["name": "标准", "effort": "normal"], ["name": "深入", "effort": "high"]]
            ]
            return JSON(["default_model": advertised ? "m" : "", "models": [item]] as Fields)
        }
        let chat = ChatModel(room: Room(channel: .cloud), initial: "")
        chat.configure(api, account: nil)
        try await chat.catalog()
        precondition(chat.modelTitle == "默认模型" && chat.effortTitle.isEmpty)
        advertised = true
        try await chat.catalog()
        precondition(chat.modelTitle == "标准助手" && chat.effortTitle == "标准")
        precondition(chat.draft.model.isEmpty && chat.draft.effort.isEmpty)
        chat.draft.effort = "high"
        precondition(chat.effortTitle == "深入")
        chat.draft.model = "custom"
        chat.draft.effort = ""
        precondition(chat.modelTitle == "custom" && chat.effortTitle.isEmpty)
        print("Composer default labels and explicit overrides passed")
    }

    @MainActor private static func testHaviProgress(_ origin: URL) async throws {
        let model = ChatModel(room: Room(channel: .havi, id: "main"), initial: "")
        var api = Service(origin)
        var status = "completed"
        var output = ""
        var pending = ""
        var id = "a"
        api.sample = { path in
            if path.hasPrefix("/havi/messages?") {
                return JSON([["id": id, "status": status, "output": output, "content": "核对清单"]])
            }
            if path == "/havi/bootstrap" {
                return JSON(["attention": [["status": "pending", "kind": "approval", "run_id": pending]]])
            }
            return JSON(Fields())
        }
        model.configure(api, account: nil)
        func verify(_ expected: HaviProgress) async throws {
            try await model.havi()
            precondition(model.haviProgress == expected, "Expected \(expected), got \(model.haviProgress)")
        }
        try await verify(.idle) // Opening finished history must never flash completion.
        status = "queued"
        try await verify(.queued)
        status = "running"
        pending = "different-topic"
        try await verify(.processing)
        output = "先核对"
        try await verify(.replying)
        pending = id
        try await verify(.waiting)
        pending = ""
        status = "waiting"
        try await verify(.waiting)
        status = "stopping"
        try await verify(.stopping)
        status = "interrupted"
        try await verify(.stopped)
        try await verify(.idle)
        status = "running"
        try await verify(.replying)
        status = "completed"
        try await verify(.finished)
        try await verify(.idle)
        status = "running"
        try await verify(.replying)
        status = "failed"
        try await verify(.failed)
        status = "running"
        try await verify(.replying)
        id = "unrelated"
        status = "completed"
        try await verify(.idle)
        for (receipt, expected) in [("queued", HaviProgress.queued), ("running", .processing), ("completed", .finished)] {
            api.sampleWrite = { _, _ in JSON(["id": "posted", "status": receipt]) }
            let posted = ChatModel(room: Room(channel: .havi, id: "main"), initial: "验收")
            posted.configure(api, account: nil)
            posted.send()
            while posted.sending { await Task.yield() }
            precondition(posted.haviProgress == expected)
            if receipt == "completed" {
                id = "posted"
                try await posted.havi()
                let reply = posted.timeline.rows.last!
                precondition(posted.activeInput == nil && posted.arriving(reply))
                posted.didPresent(reply)
                try await posted.havi()
                precondition(!posted.arriving(reply))
            }
        }
        print("Havi status, interruption, completion, attention and conversation isolation passed")
    }

    @MainActor private static func testRenderFrames() async {
        var run = LiveRun(conversation: "c", run: "render")
        func event(_ seq: Int, _ kind: String, _ data: Fields) -> JSON {
            JSON(["conversation_id": "c", "run_id": "render", "sequence": seq, "type": kind, "data": data] as Fields)
        }
        run.apply(event(1, "tool_call", ["tool_name": "WebSearch", "call_id": "a"]))
        run.apply(event(2, "tool_result", ["call_id": "a", "result": "完成"]))
        run.apply(event(3, "text_delta", ["block_id": "b", "content": "摘要\n\n**进度"]))
        let revision = run.activitySequence
        let before = await ReplyFrame.prepare(run.lines.last!.stream!)
        run.apply(event(4, "text_delta", ["block_id": "b", "content": "**\n\n最后一段"]))
        let after = await ReplyFrame.prepare(run.lines.last!.stream!)
        precondition(before.text == "**进度**" && before.reply.sections == ["摘要"])
        precondition(after.text == "最后一段" && after.reply.sections == ["摘要", "**进度**"])
        precondition(after.blocks == nil && before.blocks != nil && run.activitySequence == revision)
        run.apply(event(5, "text_phase", ["block_id": "b", "phase": "commentary"]))
        precondition(run.activitySequence == 5 && TranscriptBlock.group(run.lines).count == 1)
        for sample in ["- **第一项**\n- 第二项\n- [x] 已确认\n1. 文件\n普通正文",
                       "| 日期 | 天气 |\n| --- | --- |\n| 今天 | 晴 |\n| 明天 | 多云 |\n正文",
                       "1. 列表\r\n2. 文字\r\n3. 结束\n\n下一段"] {
            var previous: ReplyFrame?
            var reply = StreamingReply()
            for ch in sample {
                reply.append(String(ch))
                let next = ReplyFrame(reply, previous: previous)
                precondition(next.blocks == ReplyFrame(reply).blocks)
                previous = next
            }
        }
        // The optimized open fence must agree with the complete renderer
        // even when a closing delimiter arrives one character at a time.
        for sample in ["```swift\nlet emoji = \"🐈\"\n\nlet a = 2\n  ```x\n```\n正文",
                       "~~~js\n\n\nconst x = 1\n~~~~\n\n**结束**",
                       "```python\r\nprint(123)\r\n```",
                       "标题\n```sh\necho 1\n```",
                       "```answer-ui\n{}\n```"] {
            var reply = StreamingReply()
            for ch in sample {
                reply.append(String(ch))
                let frame = ReplyFrame(reply)
                if let blocks = frame.blocks {
                    var context = reply.context
                    precondition(blocks == ReplyBlock.project(frame.text, context: &context, writing: true))
                }
            }
        }
        var snapshot: ReplyFrame?
        for text in ["第一段\n\n- A\n- B", "第一段\n\n- A\n- BC", "回退", "", "新的\n\n**内容**"] {
            let frame = await ReplyFrame.prepare(snapshot: text, previous: snapshot)
            var fresh = StreamingReply()
            fresh.append(text)
            let full = ReplyFrame(fresh)
            precondition(frame.reply.sections == fresh.sections && frame.text == full.text &&
                         frame.blocks == full.blocks && frame.sources == full.sources)
            snapshot = frame
        }
        print("Stream frame snapshots, Markdown boundaries and execution revision isolation passed")
    }

    private static func testApprovalsAndBatch() {
        func choices(_ tool: String, _ action: String = "", cloud: Bool = false, call: String = "c") -> [ApprovalChoice] {
            let args = ["action": action, "grant_scope": action]
            let data: Fields = ["tool_name": tool, "call_id": call, "arguments": args]
            return ApprovalChoice.options(JSON(["type":"permission_request", "data":data] as Fields), cloud: cloud)
        }
        let review = ApprovalReview(JSON(["tool_name":"Bash", "arguments":["command":"swift test","timeout":30] as Fields,
                                          "reason":"command looks dangerous and needs approval: swift test"] as Fields))
        precondition(review.detail == "swift test" && review.reason.contains("风险") && review.showArguments)
        let paths = ApprovalReview(JSON(["tool_name":"RequestPermissions","arguments":["read_paths":["/a","/b"]]] as Fields))
        precondition(paths.detail == "/a\n/b" && !paths.showArguments)
        let deletion = ApprovalReview(JSON(["tool_name":"Extension","arguments":["reviewed":["delete_data":true]]] as Fields))
        precondition(deletion.deletesData && deletion.showArguments)
        let single: [ApprovalChoice] = [.once, .deny]
        precondition(choices("Bash", cloud: true) == [.once, .session, .deny])
        precondition(choices("Edit") == [.once, .session, .deny])
        precondition(choices("Bash", call: "external:1") == single)
        precondition(choices("Conversation", "delete") == single && choices("Loop") == single)
        precondition(choices("Extension") == single && choices("Computer", "batch") == single)
        precondition(choices("Browser", "webmcp_call") == single && choices("Browser", cloud: true) == single)
        precondition(choices("RequestPermissions", "next_bash") == single && choices("RequestPermissions", cloud: true) == single)
        let task = JSON(["kind":"permission", "approval":["allow_task":true]] as Fields)
        precondition(ApprovalChoice.options(task, cloud:false) == [.once, .task, .deny])
        func frame(_ n: Int, _ type: String, _ data: Fields) -> JSON {
            JSON(["sequence":n, "run_id":"r", "conversation_id":"c", "type":type, "data":data] as Fields)
        }
        var run = LiveRun(conversation:"c", run:"r")
        let events = [frame(1,"text_delta",["content":"你好"]), frame(2,"text_delta",["content":"，"]),
                      frame(2,"text_delta",["content":"重复"]), frame(3,"text_delta",["content":"世界"]),
                      frame(4,"text_delta",["content":"下一段", "block_id":"next", "phase":"commentary"]),
                      frame(5,"tool_call",["call_id":"x", "tool_name":"Computer", "arguments":["action":"batch"]]),
                      frame(6,"permission_request",["call_id":"y", "parent_call_id":"x"])]
        run.applyBatch(events)
        precondition(run.lines[0].text == "你好，世界" && run.lines[1].commentary && run.sequence == 6)
        precondition(run.requests[0].data.tool_name.string == "Computer")
        precondition(ApprovalChoice.options(run.requests[0], cloud:false) == single)
        print("Permission scopes, parent tools and streaming batch boundaries passed")
    }

    private static func testQuestions() {
        let questions: [Fields] = [["question": "范围"], ["question": "渠道", "multi_select": true]]
        let request = JSON(["data": ["questions": questions], "questions": questions] as Fields)
        precondition(request.prompts.count == 2)
        let single = request.prompts[0], multi = request.prompts[1]
        var draft = AnswerDraft()
        draft.write("   ", for: single)
        precondition(draft.answers(for: request.prompts).isEmpty)
        draft.toggle("全量", for: single)
        draft.write("  灰度 ", for: single)
        precondition(draft.choices["范围"] == nil && draft.answers(for: [single])["范围"] as? String == "灰度")
        draft.toggle("内测", for: single)
        draft.toggle("内测", for: single)
        precondition(draft.answers(for: [single])["范围"] as? String == "内测")
        draft.toggleOther(for: single)
        precondition(draft.answers(for: [single])["范围"] as? String == "灰度")
        let option = JSON(["label":"内测 (Recommended)"])
        precondition(option.presentedOption.title == "内测" && option.presentedOption.recommended)
        draft.toggle(option.label.string, for: single)
        precondition(draft.answers(for: [single])["范围"] as? String == option.label.string)
        draft.toggle("内测", for: single)
        draft.toggle("邮件", for: multi)
        draft.toggle("聊天", for: multi)
        draft.toggle("邮件", for: multi)
        draft.write("群组", for: multi)
        draft.toggleOther(for: multi)
        precondition(draft.answers(for: [multi])["渠道"] as? [String] == ["聊天"])
        draft.toggleOther(for: multi)
        let answers = draft.answers(for: request.prompts)
        precondition(answers["范围"] as? String == "内测" && answers["渠道"] as? [String] == ["聊天", "群组"])
        precondition(JSON(["questions": questions]).prompts.count == 2)
        var stream = LiveRun(conversation: "chat", run: "run")
        for (i, call) in ["a", "b", "a"].enumerated() {
            stream.apply(JSON(["conversation_id": "chat", "run_id": "run", "sequence": i + 1,
                               "type": "ask_user_request", "data": ["call_id": call]] as Fields))
        }
        precondition(stream.requests.map { $0.data.call_id.string } == ["a", "b"])
        precondition(stream.requests[0].sequence.number == 3)
        print("Question draft and queue passed")
    }

    @MainActor private static func testResponses(_ origin: URL) async {
        for channel: Channel in [.cloud, .computer("mac"), .havi] {
            let model = ChatModel(room: Room(channel: channel, id: "testroom"), initial: "")
            var api = Service(origin)
            var writes = 0
            api.sampleWrite = { path, body in
                writes += 1
                let value = JSON(body)
                switch channel {
                case .cloud:
                    precondition(value.conversation_id.string == "testroom" && value.expected_run_id.string == "new")
                    precondition(path == "/haivos/chat/ask-user" && value.call_id.string == "a")
                case .computer:
                    precondition(path == "/remote/devices/mac/commands")
                    precondition(value.operation.string == "answer" && value.payload.call_id.string == "a")
                case .havi:
                    precondition(path == "/havi/attention/a/answer" && value.expected_version.number == 2)
                default: preconditionFailure()
                }
                if writes == 1 { throw Failure("模拟网络中断") }
                return JSON(["request_id": value.request_id.string, "state": "completed", "result": ["ok": true]] as Fields)
            }
            api.sample = { _ in preconditionFailure() }
            model.configure(api, account: nil)
            model.run = "new"
            func request(_ call: String, old: Bool = false) -> JSON {
                if channel == .havi { return JSON(["id": call, "version": old ? 1 : 2] as Fields) }
                return JSON(["run_id": old ? "old" : "new", "data": ["call_id": call]] as Fields)
            }
            let pending = [request("a"), request("b")]
            if channel == .havi { model.requests = pending }
            else {
                model.live = LiveRun(conversation: "testroom", run: "new")
                model.live?.requests = pending
            }
            let answer: Fields = ["answers": ["选择": "A"], "cancelled": false]
            model.respond(request("a", old: true), answer)
            precondition(!model.sending)
            for i in 1...2 {
                model.respond(pending[0], answer)
                model.respond(pending[0], answer)
                while model.sending { await Task.yield() }
                precondition(writes == i)
                precondition(model.warning.isEmpty == (i == 2))
                let actual = model.live?.requests ?? model.requests
                let expected = i == 1 ? pending : [pending[1]]
                precondition(actual.map(\.decisionID) == expected.map(\.decisionID))
            }
            model.respond(pending[0], answer)
            precondition(!model.sending)
            print(channel, "stale, duplicate, retry and request isolation passed")
        }
    }

    private static func testAccentContrast() {
        func linear(_ channel: UInt32) -> Double {
            let value = Double(channel & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        func luminance(_ rgb: UInt32) -> Double {
            0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
        }
        func contrast(_ a: UInt32, _ b: UInt32) -> Double {
            let x = luminance(a) + 0.05
            let y = luminance(b) + 0.05
            return max(x, y) / min(x, y)
        }
        for (name, rgb) in Palette.choices where name != "默认" {
            precondition(contrast(0xffffff, rgb) >= 4.5, "Low button contrast for \(name)")
        }
        for text in [Palette.ink, Palette.subtext, Palette.graphite, Palette.link] {
            for surface in [Palette.paper, Palette.panel] {
                precondition(contrast(text.light, surface.light) >= 4.5)
                precondition(contrast(text.dark, surface.dark) >= 4.5)
            }
        }
        precondition(Palette.embeddedStyle.contains("--ink:#202129"))
        precondition(Palette.embeddedStyle.contains("--ink:#f2f3f7"))
    }

    static func testTokenUsage() throws {
        let data: Fields = [
            "range_start": "2025-03-05", "range_end": "2026-03-04",
            "total_tokens": 1150162, "active_days": 9, "cache_read_tokens": 751407,
            "days": [
                ["date": "2026-03-04", "total_tokens": 130] as Fields,
                ["date": "2026-02-26", "total_tokens": 20],
                ["date": "2026-02-25", "total_tokens": 300],
                ["date": "2026-02-03", "total_tokens": 5],
                ["date": "2026-02-02", "total_tokens": 80],
                ["date": "2025-03-05", "total_tokens": 6],
            ],
        ]
        let stats = try TokenUsage(JSON(data))
        precondition(stats.total == 1150162 && stats.activeDays == 9 && stats.cached == 751407)
        precondition(stats.week.total == 150 && stats.week.bars.count == 7)
        precondition(stats.week.bars[1].tokens == 0 && stats.week.bars.last?.label == "03/04")
        precondition(stats.month.total == 455 && stats.month.bars.count == 30)
        precondition(stats.year.total == 541 && stats.year.bars.count == 13)
        precondition(stats.year.bars.last?.tokens == 130 && stats.year.bars.first?.tokens == 6)
        let empty = try TokenUsage(JSON(["days": [Fields](), "range_start": "2024-02-29", "range_end": "2024-03-06"] as Fields))
        precondition(empty.week.total == 0 && empty.cached == nil && empty.week.bars.first?.id == "2024-02-29")
        do { _ = try TokenUsage(JSON()); preconditionFailure() } catch is Failure {}
        print("Separate cumulative and recent totals, sparse days, leap year and calendar months passed")
    }

    private static func testAnswerUI() {
        let json = #"{"v":1,"id":"bj3d","summary":"三天气温","widget":{"type":"chart","title":"天气","mode":"line","unit":"°C","points":[["今天",-3],["明天",-1],["后天",2]]}}"#
        let card = "~~~answer-ui\n" + json + "\n~~~"
        let a = "[天气](https://www.example.org/a_(b))", b = "[北京](https://b.org)"
        let message = "正文中\(a)保留。\n\n\(card)\n\n来源：\(a)、\(b)\n\n注意保暖。 \(a) \(b)"
        var context = AnswerContext()
        let parts = ReplyBlock.project(message, context: &context)
        guard parts.count == 3, parts[0] == .body("正文中\(a)保留。"), parts[2] == .body("注意保暖。"),
              case .answer(let widget) = parts[1], case .chart(let chart) = widget.content else { preconditionFailure() }
        precondition(chart.points.map(\.value) == [-3, -1, 2] && context.sources.links.map(\.site) == ["example.org", "b.org"])
        context.sources.merge(JSON(["sources": [["items": [["url": "https://b.org"], ["url": "https://c.org"]]],
                                               ["scope": "附件", "status": "failed"]]]))
        precondition(context.sources.links.count == 3 && context.sources.notes.first?.incomplete == true)
        precondition(AnswerContext.readable("前文\n\(card)\n后文") == "前文\n三天气温\n后文")
        precondition(ReplyBlock.split(card) == [.code("answer-ui", json)])
        let example = "~~~~markdown\n\(card)\n~~~~"
        precondition(AnswerContext.readable(example) == example)
        precondition(AnswerContext.readable(card.replacingOccurrences(of: "answer-ui", with: "answer-ui sample")).contains(json))
        precondition(AnswerContext.readable(card.replacingOccurrences(of: "answer-ui", with: " answer-ui")).contains(json))
        var stream = StreamingReply()
        stream.append("~~~answer-ui\n" + json)
        precondition(stream.projectedTail == "~~~answer-ui\n")
        var active = stream.context
        guard case .answer(let pending) = ReplyBlock.project(stream.projectedTail, context: &active, writing: true).first,
              pending.content == .pending else { preconditionFailure() }
        stream.append("\n~~~")
        precondition(stream.projectedTail == card)
        stream.append("\n\n来源：\(a)\n\n")
        precondition(stream.prepared[0] == [.answer(widget)] && stream.context.sources.links.count == 1)
        stream.append(card + "\n")
        guard case .answer(let duplicate) = stream.prepared[2]?.first, duplicate.content == .unavailable,
              duplicate.summary == "三天气温" else { preconditionFailure() }
        stream.update("普通消息")
        precondition(stream.context.ids.isEmpty && stream.context.sources.isEmpty && stream.prepared.isEmpty)
        var links = AnswerSources()
        precondition(links.extract("来源： https://example.com/abc 、 https://news.test/2").isEmpty)
        precondition(links.extract("看 https://github.com/org/repo?version=1 后继续。") ==
                     "看 [GitHub / org / repo](https://github.com/org/repo?version=1) 后继续。")
        precondition(links.extract("结论。 [文档](https://support.apple.com/zh-cn/123)") ==
                     "结论。 [Apple 支持](https://support.apple.com/zh-cn/123)")
        let title = String(repeating: "国民经济和社会发展统计公报", count: 8)
        let address = "https://www.stats.gov.cn/sj/" + String(repeating: "x", count: 128) + "?year=2025#results"
        let report = "[\(title)](\(address))"
        let citations = "正常修订。\n**来源：**\(report)、\(a)。 \(b) \(report)"
        var grouped = AnswerSources()
        precondition(grouped.extract(citations) == "正常修订。")
        precondition(grouped.links.map(\.id) == [address, "https://www.example.org/a_(b)", "https://b.org"])
        precondition(grouped.extract("数据来源：\(report)").isEmpty && grouped.count == 3)
        precondition(grouped.extract("正文。来源：\(a)") == "正文。")
        precondition(grouped.extract("见\(report)了解详情") == "见[stats.gov.cn](\(address))了解详情")
        precondition(AnswerSources.compactInline("读 \(address) 了解") == "读 [stats.gov.cn](\(address)) 了解")
        precondition(AnswerSources.compactInline("假设 \(a) \(b)") == "假设 \(a) \(b)")
        var growing = StreamingReply()
        growing.append(citations)
        let visible = ReplyFrame(growing)
        precondition(visible.blocks == [.body("正常修订。")] && visible.sources.links == grouped.links)
        growing.append("\n\n")
        precondition(growing.context.sources.links == grouped.links && growing.prepared[0] == visible.blocks)
        let longText = String(repeating: "文", count: 50_001)
        precondition(ReplyBlock.project(longText + "\n" + card, context: &context) == [.body(longText + "\n三天气温")])
        precondition(links.extract("详情见\(a)。 \(b) \(b)") == "详情见\(a)。")
        precondition(links.extract("正文 \(a) \(b)") == "正文 \(a) \(b)")
        precondition(links.extract("正文 \(a) \(b) \(a)") == "正文")
        precondition(links.extract("说明（\(b)）") == "说明（[b.org](https://b.org)）")
        for literal in ["!\(b)", "来源：\u{60}\(b)\u{60}", "来源：[a](javascript:bad)", "来源：[a](https://me:pw@site.org)"] {
            precondition(links.extract(literal) == literal)
        }
        precondition(AnswerFormula.evaluate(" -(.5 + x) * 2 / 3 ", values: ["x": 1]) == -1)
        for bad in ["x.y", "call(2)", "2+3*", "1/0", "1 2", "1e3", "((x)", String(repeating: "-", count: 257)] {
            precondition(AnswerFormula.evaluate(bad, values: ["x": 2]) == nil)
        }
        func parse(_ item: String) -> AnswerWidget.Content {
            var ids = Set<String>()
            return AnswerWidget.parse(#"{"v":1,"id":"abc","summary":"摘要","widget":\#(item)}"#,
                                      closed: true, writing: false, ids: &ids).content
        }
        let compare = #"{"type":"compare","columns":[{"label":"城市"},{"label":"价格"}],"rows":[["北京",36],["上海",18]],"sort":[{"column":1,"label":"升序","direction":"asc"}]}"#
        guard case .compare(let table) = parse(compare) else { preconditionFailure() }
        precondition(table.indices(query: "", budget: nil, order: table.sort?.first) == [1, 0])
        precondition(table.indices(query: "京", budget: nil, order: nil) == [0])
        precondition(parse(compare.replacingOccurrences(of: "36", with: "true")) == .unavailable)
        precondition(parse(compare.replacingOccurrences(of: "column\":1", with: "column\":3")) == .unavailable)
        let budget = #"{"type":"compare","columns":[{"label":"城市"},{"label":"价格","unit":"元"}],"rows":[["北京",36],["上海",18]],"budget":{"column":1,"label":"预算","min":0,"max":30,"value":20}}"#
        guard case .compare(let priced) = parse(budget) else { preconditionFailure() }
        precondition(priced.budgetScale == 36 && priced.budgetUnit == "元")
        precondition(priced.remaining(0, limit: 20) == nil && priced.remaining(1, limit: nil) == 2)
        precondition(priced.indices(query: "", budget: 10, order: nil).isEmpty)
        precondition(priced.indices(query: "", budget: 30, order: nil) == [1])
        let plotted = #"{"type":"chart","title":"变化","mode":"line","layout":{"count":4,"min":-1,"max":5},"points":[["甲",-3],["乙",6]]}"#
        guard case .chart(let plot) = parse(plotted) else { preconditionFailure() }
        precondition(plot.slots == 4 && plot.limits == -3...6)
        var palette = AnswerContext()
        let firstChart = palette.styled(widget)
        let nextChart = palette.styled(AnswerWidget(id: "next", summary: "变化", content: .chart(plot)))
        guard case .chart(let firstPlot) = firstChart.content, case .chart(let nextPlot) = nextChart.content else {
            preconditionFailure()
        }
        precondition(firstPlot.tone == "blue" && nextPlot.tone == "teal" && palette.styled(widget) == firstChart)
        let calc = #"{"type":"calculator","fields":[{"id":"n","label":"数量","value":5}],"results":[{"label":"费用","formula":"n*20"}]}"#
        guard case .calculator = parse(calc) else { preconditionFailure() }
        precondition(parse(calc.replacingOccurrences(of: "n*20", with: "m/0")) == .unavailable)
        let flow = #"{"type":"flow","title":"流程","nodes":[{"id":"a","label":"开始","kind":"start"},{"id":"b","label":"完成","kind":"end"}],"edges":[{"from":"a","to":"b"}]}"#
        guard case .diagram = parse(flow),
              case .diagram = parse(flow.replacingOccurrences(of: "flow", with: "architecture")
                .replacingOccurrences(of: "start", with: "client").replacingOccurrences(of: "end", with: "service"))
        else { preconditionFailure() }
        precondition(parse(flow.replacingOccurrences(of: "to\":\"b", with: "to\":\"z")) == .unavailable)
        let program = #"{"type":"interactive","title":"计算","html":"<output id='sum'></output>","script":"return {text:{sum:6}}"}"#
        guard case .interactive(let embedded) = parse(program) else { preconditionFailure() }
        let document = embedded.document()
        precondition(document.contains("--ink:#202129") && document.contains("--ink:#f2f3f7"))
        precondition(document.contains("sandbox=\"allow-scripts\"") && document.contains("worker-src blob:")
                     && !document.contains(embedded.script) && !document.contains(embedded.html))
        print("Answer widgets, streaming, replay, citation folding, validation and offline isolation passed")
    }


    @MainActor static func main() async throws {
        testAnswerUI()
        await testRenderFrames()
        testApprovalsAndBatch()
        testQuestions()
        testPageDetails()
        testRefreshedContent()
        let origin = try Account.address("example.invalid")
        await testResponses(origin)
        try await testDraftFailures(origin)
        try await testStopAndHistory(origin)
        try await testComposerCatalog(origin)
        func settings(_ query: String) -> [SettingsEntry] {
            SettingsEntry.results(for: query, name: "小林")
        }
        precondition(settings("头像") == [.profile] && settings("用量") == [.usage])
        testAccentContrast()
        try testTokenUsage()
        precondition(settings(" ") == SettingsEntry.allCases)
        precondition(settings(" 个性化 ") == [.memories, .havi])
        precondition(settings("自动记忆") == [.havi])
        precondition(settings("项目记忆") == [.memories])
        precondition(settings("小林") == [.profile] && settings("token") == [.usage])
        precondition(settings("密码") == [.password] && settings("登出") == [.logout])
        precondition(settings("云端网页") == [.browser] && settings("可用模型").isEmpty)
        precondition(settings("强调色") == [.accent] && settings("固定") == [.pinned])
        let actions = SettingsSection.inlineEntries + SettingsSection.allCases.flatMap(\.entries)
        precondition(Set(actions) == Set(SettingsEntry.allCases))
        precondition(actions.count == Set(actions).count)
        precondition(SettingsSection.apps.matches("扩展") && SettingsSection.about.matches("版本"))
        for distance in stride(from: CGFloat(0), through: 150, by: 2) {
            let up = RecentStackGesture.pull(expanded: false, x: 0, y: -distance)
            precondition(up == -min(1, distance / 60))
            precondition(RecentStackGesture.pull(expanded: true, x: 0, y: distance) == -up)
            precondition(RecentStackGesture.pull(expanded: false, x: 0, y: distance) == 0)
            precondition(RecentStackGesture.pull(expanded: true, x: distance, y: distance) == 0)
        }
        precondition(!RecentStackGesture.commits(expanded: false, x: 0, y: -55, velocity: 320))
        precondition(RecentStackGesture.commits(expanded: false, x: 2, y: -14, velocity: -220))
        precondition(!RecentStackGesture.commits(expanded: false, x: 0, y: -10, velocity: 0))
        precondition(RecentStackGesture.commits(expanded: true, x: 0, y: 60, velocity: 0))
        precondition(!RecentStackGesture.commits(expanded: true, x: 90, y: 60, velocity: 500))
        precondition(!RecentStackGesture.commits(expanded: false, x: 0, y: 50, velocity: 200))
        var pinnedTools = PinnedShortcuts(rawValue: "电脑会话")
        precondition(pinnedTools.items == [.computers])
        precondition(pinnedTools.tabs == [.home, .havi, .tool(.computers), .more])
        pinnedTools.toggle(.library)
        precondition(pinnedTools.tabs.map(\.title) == ["首页", "Havi", "电脑会话", "知识库", "更多"])
        precondition(pinnedTools.full && pinnedTools.items == [.computers, .library])
        pinnedTools.toggle(.models)
        precondition(pinnedTools.items == [.computers, .library])
        pinnedTools.replace(.computers, with: .models)
        precondition(PinnedShortcuts(rawValue: pinnedTools.rawValue).items == [.models, .library])
        precondition(pinnedTools.tabs == [.home, .havi, .tool(.models), .tool(.library), .more])
        pinnedTools.toggle(.models)
        precondition(pinnedTools.tabs.map(\.id) == [0, 1, Shortcut.library.tabID, 2])
        precondition(pinnedTools.items == [.library])
        pinnedTools.toggle(.none)
        precondition(pinnedTools.items.isEmpty && pinnedTools.tabs == [.home, .havi, .more])
        precondition(PinnedShortcuts(rawValue: "不固定|项目|未知|项目|模型|电脑会话").items == [.projects, .models])
        let tabs = Shortcut.allCases.filter { $0 != .none }.map(\.tabID)
        precondition(Set(tabs).count == tabs.count && tabs.allSatisfy { $0 > 2 })
        print("Settings search, account actions and memory destinations passed")
        let laptop = JSON(["id": "laptop", "online": true] as Fields)
        let desktop = JSON(["id": "desktop", "online": true] as Fields)
        let offline = JSON(["id": "desktop", "online": false] as Fields)
        precondition(ComputerRooms.host(in: [offline], selected: "") == nil)
        precondition(ComputerRooms.host(in: [offline, laptop], selected: "")?.id == "laptop")
        precondition(ComputerRooms.host(in: [laptop, desktop], selected: "") == nil)
        precondition(ComputerRooms.host(in: [laptop, desktop], selected: "desktop")?.id == "desktop")
        precondition(ComputerRooms.host(in: [laptop, offline], selected: "desktop") == nil)
        precondition(ActivityState(rawStatus: "failed").filter != ActivityState.completed.filter)
        precondition(ActivityState(rawStatus: "pending_approval") == .attention)
        precondition(ActivityState(rawStatus: "in_progress") == .running)
        let haviHome = ChatModel(room: Room(channel: .havi, id: "main"), initial: "")
        var homeAPI = Service(origin)
        homeAPI.sample = { path in
            if path.hasPrefix("/havi/messages?") { return JSON([Fields]()) }
            if path.hasPrefix("/havi/updates?") { return JSON(["items": [Fields]()]) }
            if path == "/havi/bootstrap" { return JSON(Fields()) }
            throw Failure("Unexpected Havi read")
        }
        haviHome.configure(homeAPI, account: nil)
        haviHome.initialHaviBoot = JSON([
            "attention": [["status": "pending", "kind": "memory"], ["status": "pending", "kind": "approval"]],
            "read_states": [["unread_count": 2]]
        ] as Fields)
        try await haviHome.havi()
        precondition(haviHome.writable && haviHome.haviAttentionCount == 3 && haviHome.initialHaviBoot == nil)
        try await haviHome.havi()
        precondition(haviHome.haviAttentionCount == 0)
        let pending = HaviActivity(JSON(["status": "waiting", "content": "核对清单。等你确认"]), source: .work)
        precondition(pending.section == .active && pending.state == .attention)
        precondition(pending.title == "核对清单" && pending.detail == "等你确认")
        let stopped = HaviActivity(JSON(["status": "interrupted", "error": "已中断"]), source: .work)
        precondition(stopped.section == .stopped && stopped.detail == "已中断")
        let workbook = HaviActivity(JSON(["message_id": "a", "question": "分组吗？"]), source: .request)
        precondition(workbook.id == "request-a" && workbook.state == .attention)
        let reminder = HaviActivity(JSON(["commitment_id": "c", "status": "completed"]), source: .work)
        precondition(reminder.scheduled && reminder.section == .completed)
        let note = ChatModel.haviLines([JSON(["id": "n", "created_at": "2026-12-30T09:40:00Z", "output": "提醒"])], updates: [])
        precondition(note.count == 1 && note[0].created != nil)
        homeAPI.sample = { path in
            if path.hasPrefix("/havi/messages?") {
                return JSON([["id": "h", "status": "running", "output": "原始"]])
            }
            return JSON(Fields())
        }
        let streamHome = ChatModel(room: Room(channel: .havi, id: "main"), initial: "")
        streamHome.configure(homeAPI, account: nil)
        try await streamHome.havi()
        streamHome.haviDelta += "内容"
        try await streamHome.havi()
        precondition(streamHome.haviDelta == "原始内容" && streamHome.haviProgress == .replying)
        try await testHaviProgress(origin)
        print("Computer selection, Havi bootstrap, stream continuity, badges and activity groups passed")
        try await testRemoteCreation(origin)
        try await testComputerDocument(origin)
        try await testComputerDraft(origin)
        try await testCloudTurn(origin)
        let profile = AccountProfile<String>()
        var profileAPI = Service(origin)
        profileAPI.sample = { _ in JSON(["display_name": "小林", "avatar_url": "/avatar?v=1"]) }
        try await profile.refresh(api: profileAPI) { route in
            precondition(route == "/haivos/profile/avatar?v=1")
            return "first"
        }
        precondition(profile.name == "小林" && profile.avatar == "first")
        try await profile.refresh(api: profileAPI) { _ in fatalError("Unchanged avatar downloaded twice") }
        profileAPI.sample = { _ in JSON(["display_name": "小林", "avatar_url": "https://example.invalid/a?v=2"]) }
        try await profile.refresh(api: profileAPI) { route in
            precondition(route == "/haivos/profile/avatar?v=2")
            profile.uploaded("new", url: "/avatar?v=3")
            return "stale"
        }
        profile.rename("阿林")
        precondition(profile.avatar == "new" && profile.name == "阿林")
        let otherProfile = AccountProfile<String>()
        precondition(otherProfile.avatar == nil && otherProfile.name.isEmpty)
        profileAPI.sample = { _ in JSON(["display_name": "阿林"]) }
        try await profile.refresh(api: profileAPI) { _ in fatalError("No avatar expected") }
        precondition(profile.avatar == nil)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try Date("2026-12-28T06:00:00Z", strategy: .iso8601)
        var favorites = RoomPins()
        favorites.toggle("p")
        let records = [JSON(["id": "p"]), JSON(["id": "a", "updated_at": "2026-12-28T01:12:00Z"]),
                       JSON(["id": "b", "created_at": "2026-12-27T13:20:00.123Z"]),
                       JSON(["id": "c", "updated_at": "2026-12-22T20:12:00Z"]), JSON(["id": "d"])]
        let grouped = HistorySection.group(records, pinned: favorites, searching: false, now: now, calendar: utc)
        precondition(grouped.map(\.title) == ["已置顶", "今天", "昨天", "过去 7 天", "其他会话"])
        precondition(grouped.flatMap(\.rows).map(\.id) == records.map(\.id))
        precondition(HistorySection.group(records, pinned: favorites, searching: true).count == 1)
        var projectRequests = ProjectRequests()
        let poll = projectRequests.begin(write: false)!
        let create = projectRequests.begin(write: true)!
        precondition(!projectRequests.current(poll) && projectRequests.current(create))
        precondition(projectRequests.begin(write: false) == nil)
        precondition(projectRequests.begin(write: true) == nil)
        projectRequests.finish(poll)
        precondition(projectRequests.busy)
        projectRequests.finish(create)
        precondition(!projectRequests.busy && projectRequests.begin(write: false) != nil)
        print("Project creation, late polls and duplicate mutation guards passed")
        let catalog = [
            JSON(["id": "1", "project_id": "p", "project_name": "计划", "title": "Swift 模型"]),
            JSON(["id": "2", "project_id": "q", "project_name": "其他", "title": "Swift 资料"]),
            JSON(["id": "3", "project_id": "p", "project_name": "计划", "title": "发布"])
        ]
        var directory = DirectoryIndex(rows: catalog, project: "p")
        precondition(directory.allowed == Set(["1", "3"]))
        precondition(directory.results("swift").flatMap(\.rows).map(\.id) == ["1"])
        precondition(directory.results("计划").flatMap(\.rows).map(\.id) == ["1", "3"])
        precondition(directory.results("其他").isEmpty)
        var projectPins = RoomPins()
        projectPins.toggle("3")
        directory.regroup(projectPins)
        precondition(directory.results("").first?.rows.first?.id == "3")
        precondition(DirectoryIndex(rows: catalog).allowed == nil)
        directory.applyConfirmed(id: "1", title: "Café 笔记", pins: projectPins)
        precondition(directory.results("swift").isEmpty)
        let renamed = directory.results(" Ｃａｆｅ ").flatMap(\.rows).first
        precondition(renamed?.id == "1" && renamed?.title.string == "Café 笔记" && renamed?.project_id.string == "p")
        directory.applyConfirmed(id: "3", title: nil, pins: projectPins)
        precondition(directory.allowed == Set(["1"]) && directory.results("").flatMap(\.rows).map(\.id) == ["1"])
        directory.applyConfirmed(id: "1", title: nil, pins: projectPins)
        precondition(directory.allowed == Set<String>() && directory.isEmpty)
        let imageKeys = [
            AttachmentKey.make(room: Room(channel: .cloud, id: "a:b"), id: "c", pixels: 432),
            AttachmentKey.make(room: Room(channel: .cloud, id: "a"), id: "b:c", pixels: 432),
            AttachmentKey.make(room: Room(channel: .cloud, id: "a"), id: "b:c", pixels: 780),
            AttachmentKey.make(room: Room(channel: .computer("x"), id: "a"), id: "b:c", pixels: 432),
            AttachmentKey.make(room: Room(channel: .computer("y"), id: "a"), id: "b:c", pixels: 432)
        ]
        precondition(Set(imageKeys).count == imageKeys.count)
        print("History snapshot, scoped search, pin refresh and thumbnail keys passed")
        var pins = RoomPins()
        let rooms = (1...20).map { JSON(["id": String($0)]) }
        pins.toggle("14")
        pins.toggle("18")
        pins.toggle("deleted")
        var catalogAPI = Service(origin)
        catalogAPI.sample = { path in
            if path == "/haivos/projects" { throw Failure("项目暂不可用") }
            return JSON([["id": "1"], ["id": "14"]])
        }
        let initialHome = HomeIndex(projects: [JSON(["id": "p", "name": "移动端"])])
        let partial = try await initialHome.refresh(api: catalogAPI, pins: pins)
        guard let fallback = partial.index else { preconditionFailure("Missing changed conversation list") }
        precondition(fallback.history.map(\.id) == ["14", "1"] && partial.warning == "项目暂不可用")
        precondition(fallback.nameByProject == ["p": "移动端"])
        let retry = try await fallback.refresh(api: catalogAPI, pins: pins)
        precondition(retry.index == nil && retry.warning == "项目暂不可用")
        catalogAPI.sample = { path in
            if path == "/haivos/projects" { return JSON([["id": "p", "name": "新项目"]]) }
            return JSON([["id": "1", "project_id": "p", "run_active": true] as Fields])
        }
        let refreshed = try await fallback.refresh(api: catalogAPI, pins: pins)
        guard let updated = refreshed.index else { preconditionFailure("Missing changed project") }
        precondition(updated.nameByProject == ["p": "新项目"] && refreshed.warning.isEmpty)
        precondition(updated.running.first?.id == "1")
        let same = try await updated.refresh(api: catalogAPI, pins: pins)
        precondition(same.index == nil && same.warning.isEmpty)
        catalogAPI.sample = { path in
            if path == "/haivos/projects" { return JSON([["id": "p", "name": "新项目"]]) }
            return JSON([["id": "1", "project_id": "p", "run_active": false] as Fields])
        }
        let finished = try await updated.refresh(api: catalogAPI, pins: pins)
        precondition(finished.index?.running.isEmpty == true)
        var home = HomeIndex(rooms: rooms, pins: pins)
        let pinned = home.history
        precondition(pinned.count == rooms.count && pinned.prefix(3).map(\.id) == ["18", "14", "1"])
        pins.toggle("18")
        precondition(pins.ordered(rooms).map(\.id) == ["14"] + rooms.filter { $0.id != "14" }.map(\.id))
        for id in 1...13 { pins.toggle(String(id)) }
        home.orderHistory(pins)
        let allPinned = home.history
        precondition(allPinned.prefix(14).map(\.id) == pins.ids.filter { $0 != "deleted" } && Set(allPinned.map(\.id)).count == rooms.count)
        home.orderHistory(RoomPins())
        precondition(home.history.map(\.id) == rooms.map(\.id))
        let restoredPins = try JSONDecoder().decode(RoomPins.self, from: JSONEncoder().encode(pins))
        precondition(restoredPins == pins)

        var draft = Draft()
        draft.text = "我想继续"
        draft.insert("第一行\n第二行", quoting: true)
        precondition(draft.text == "我想继续" && draft.quotation == "第一行\n第二行")
        precondition(draft.outgoing == "> 第一行\n> 第二行\n\n我想继续")
        draft.insert("补充", quoting: false)
        precondition(draft.text.hasSuffix("我想继续\n\n补充"))
        let copy = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(draft))
        precondition(copy.quotation == draft.quotation && copy.outgoing == draft.outgoing)
        var restoredDraft = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(Draft()))
        precondition(restoredDraft.quotation == nil)
        restoredDraft.insert("标题\r\n内容", quoting: true)
        restoredDraft.insert("补充", quoting: true)
        precondition(restoredDraft.outgoing == "> 标题\n> 内容\n> \n> 补充")
        restoredDraft.quotation = nil
        precondition(restoredDraft.outgoing.isEmpty)
        let savedText = draft.text
        draft.pending = "in-flight"
        draft.insert("不要覆盖", quoting: true)
        precondition(draft.text == savedText && draft.quotation == copy.quotation)
        let steps = [
            Line(id: "plain", text: "hello"),
            Line(id: "start", text: "one", commentary: true, runID: "r"),
            Line(id: "second", text: "two", tool: "test", runID: "r"),
            Line(id: "third", text: "three", commentary: true, runID: "s"),
            Line(id: "error", text: "four", commentary: true, runID: "s", failed: true)
        ]
        for block in TranscriptBlock.group(steps) {
            for line in steps[block.range] {
                precondition(TranscriptBlock.target(for: line.id, in: steps) == block.id)
            }
        }
        precondition(TranscriptBlock.target(for: "unknown", in: steps) == nil)
        let jpeg = Data([1, 2, 3])
        let one = PendingPhoto(bytes: jpeg)
        let two = PendingPhoto(bytes: jpeg)
        var items = [one, two]
        items.removeAll { $0.id == one.id }
        precondition(items.count == 1 && items[0].id == two.id && items[0].bytes == jpeg)
        var refresh = Timeline()
        let finalPage = [Line(id: "answer", text: "Café")]
        refresh.replace(finalPage)
        refresh.prepend([Line(id: "first", text: "earlier")])
        let stableRevision = refresh.revision
        refresh.replace(finalPage)
        refresh.prepend([])
        precondition(refresh.revision == stableRevision && refresh.rows.count == 2)
        refresh.replace([Line(id: "answer", text: "Cafe\u{301}")])
        precondition(refresh.revision > stableRevision)
        refresh.replace([Line(id: "answer", text: "Café", photos: ["photo"])])
        precondition(refresh.rows.last?.photos == ["photo"])
        refresh.replace(finalPage)
        precondition(refresh.rows.last?.photos.isEmpty == true)
        let oldRevision = refresh.revision
        refresh.clear()
        refresh.replace(finalPage)
        precondition(refresh.revision > oldRevision && refresh.rows.count == 1)
        print("Stable history refresh, changed attachments and grouped scroll destinations passed")
        var sample = Timeline()
        sample.replace([
            Line(id: "a", text: "Café 发布", mine: true),
            Line(id: "b", text: "cafe 发布", tool: "code"),
            Line(id: "c", text: String(repeating: "👨‍👩‍👧‍👦", count: 50) + "CAFE 发布" + String(repeating: "好", count: 90)),
        ])
        let search = await MessageMatch.search(sample.searchableMessages, for: " cafe 发布 ")
        precondition(search.map(\.id) == ["c", "a"] && search[1].mine)
        precondition(
            search[0].text.hasPrefix("…") && search[0].text.hasSuffix("…") && search[0].text.contains("CAFE 发布"))
        precondition(search[0].text.hasPrefix("…👨‍👩‍👧‍👦CAFE 发布"))
        let multi = "第一段\r\n\n检查草稿\u{2028}下一行"
        precondition(MessageMatch.excerpt(multi, match: multi.range(of: "草稿")) == "第一段 检查草稿 下一行")
        let longTitle = String(repeating: "前", count: 48) + "命中词"
        precondition(MessageMatch.excerpt(longTitle, match: longTitle.range(of: "命中词")) == "…前前前前前前前前命中词")
        let shortTitle = String(longTitle.dropFirst())
        precondition(MessageMatch.excerpt(shortTitle, match: shortTitle.range(of: "命中词")) == shortTitle)
        let formatted = [
            MessageMatch(id: "answer", mine: false, text: "两项更新，**离线草稿**和**文件预览**。"),
            MessageMatch(id: "question", mine: true, text: "保留**草稿**"),
            MessageMatch(id: "source", mine: false, text: "`**草稿**`"),
            MessageMatch(id: "cut", mine: false, text: "**草稿"),
            MessageMatch(id: "math", mine: false, text: "草稿 2 ** 3 ** 4"),
        ]
        let previews = await MessageMatch.search(formatted, for: "草稿")
        precondition(previews.last?.text == "两项更新，离线草稿和文件预览。")
        precondition(previews.dropLast().map(\.text) == formatted.dropFirst().reversed().map(\.text))
        let literal = await MessageMatch.search(formatted, for: "**草稿**")
        precondition(literal.map(\.text) == ["`**草稿**`", "保留**草稿**"])
        // The 56-character right edge falls inside the Thursday heading.
        let releasePlan = MessageMatch(id: "plan", mine: false, text:
            "本周有两项更新准备上线，分别是**离线草稿**和**文件预览**。\n\n**周三 · 联调**\n验证断网后重新打开会话，确认草稿能恢复。\n\n**周四 · 验收**\n用实际文档检查预览效果，补齐深色模式截图。\n\n**周五 · 发布**\n确认签名和版本号后，分批开放更新。")
        let matchedPlan = await MessageMatch.search([releasePlan], for: "草稿")
        precondition(matchedPlan.first?.id == "plan")
        precondition(matchedPlan.first?.text.contains("分别是离线草稿和文件预览。 周三 · 联调") == true)
        precondition(matchedPlan.first?.text.contains("*") == false)
        let originalPlan = await MessageMatch.search([releasePlan], for: "**离线草稿**")
        precondition(originalPlan.first?.text.contains("**离线草稿**") == true)
        let blank = await MessageMatch.search(sample.searchableMessages, for: " ")
        precondition(blank.isEmpty)

        var auth = Service(origin)
        var authPaths = [String]()
        auth.sample = { path in
            authPaths.append(path)
            if path == "/account/register" { return JSON() }
            return JSON(["account": ["username": "demo", "id": "1"], "token": "session"] as Fields)
        }
        let signedIn = try await auth.login("demo", password: "test", invitation: nil)
        precondition(signedIn.matches(origin) && authPaths == ["/account/login"])
        authPaths.removeAll()
        let created = try await auth.login("demo", password: "test", invitation: "welcome")
        precondition(created.matches(origin) && authPaths == ["/account/register", "/account/login"])
        let owner = Account(server: origin, user: "demo", userID: "one", token: "opaque")
        let other = Account(server: origin, user: "demo", userID: "two", token: "opaque")
        let room = Room(channel: .cloud, id: "C")
        let word = OfficeOutput(specification: "name=张三\ncode=a=b")
        let filled = JSON(try OfficeOutput.request([word], ext: "docx"))
        precondition(filled.fields.items.last?.value.string == "a=b")
        let duplicate = OfficeOutput(specification: "a=1\na=2")
        precondition((try? duplicate.operation("docx")) == nil)
        let slides = JSON(try OfficeOutput(specification: "总结|交付|验证").operation("pptx"))
        precondition(slides.slides.items.first?.bullets.items.count == 2)
        var sheet = OfficeOutput(sheet: "Sheet1", cells: "a1:c25", column: "b", descending: true)
        let sorted = JSON(try sheet.operation("xlsx"))
        precondition(sorted.key_column.string == "B" && sorted.descending.flag)
        sheet.group = true
        sheet.value = "c"
        let batch = JSON(try OfficeOutput.request([sheet, sheet], ext: "xlsx"))
        precondition(
            batch.action.string == "publish_batch" && batch.itemsFromPage.last?.operation.value_column.string == "C")
        precondition((try? OfficeOutput.request(Array(repeating: sheet, count: 5), ext: "xlsx")) == nil)
        let parts = [["type": "document", "attachment_id": "doc"]]
        let data: Fields = ["content_parts": parts, "content": "test"]
        let message = JSON(["message_id": "one", "data": data, "display_type": "user"] as Fields)
        precondition(Line.history(message)?.documents.first?.attachment_id.string == "doc")
        let options: Fields = ["fastMode": true, "selectedExtensions": [["id": "tool"]], "contentParts": parts]
        let post = JSON(try Service.dispatchBody(room, item: JSON(["id": "one", "opts": options] as Fields)))
        precondition(
            post.fast_mode.flag && post.selected_extensions.items.first?.id == "tool"
                && post.content_parts.items.count == 1)
        let foreign = JSON(["id": "one", "opts": ["targetAgentId": "agent"]] as Fields)
        precondition((try? Service.dispatchBody(room, item: foreign)) == nil)
        print("Office operations, batch limits, document history and tool selection passed")
        precondition(TranscriptViewport.anchor(top: 125, row: 100, height: 600) == 0.25)
        precondition(TranscriptViewport.anchor(top: -300, row: 1200, height: 600) == 0.5)
        precondition(TranscriptViewport.anchor(top: 1, row: 600, height: 600) == 0)
        let near = TranscriptViewport(top: 199, height: 600, content: 1300)
        precondition(near.nearStart && !near.atEnd)
        precondition(near == TranscriptViewport(top: 107, height: 600, content: 1300))
        precondition(!TranscriptViewport(top: 300, height: 600, content: 1300).nearStart)
        precondition(TranscriptViewport(top: 690, height: 600, content: 1300).atEnd)
        precondition(!TranscriptViewport(top: 690, height: 600, content: 1400).atEnd)
        precondition(TranscriptViewport(top: 0, height: 600, content: 200).atEnd)
        let endView = TranscriptViewport(top: 700, height: 600, content: 1300)
        let grown = TranscriptViewport(top: 700, height: 600, content: 1400)
        var mode = TranscriptScrollMode.following
        precondition(mode.moved(from: endView, to: grown, draggingBack: false))
        precondition(!mode.moved(from: grown, to: near, draggingBack: true) && mode == .readingHistory)
        precondition(!mode.moved(from: near, to: grown, draggingBack: false) && mode == .readingHistory)
        precondition(!mode.moved(from: grown, to: endView, draggingBack: false) && mode == .following)
        mode = .jumpingToLatest
        precondition(!mode.moved(from: near, to: endView, draggingBack: true) && mode == .readingHistory)
        mode = .jumpingToLatest
        precondition(mode.moved(from: near, to: grown, draggingBack: false) && mode == .jumpingToLatest)
        precondition(mode.moved(from: grown, to: endView, draggingBack: false) && mode == .following)
        var stream = StreamingReply()
        let prefix = "**先检查** 🧭\r\n\r\n"
        let code = "```swift\nlet x = 1\n\nprint(x)\n```"
        var incoming = ""
        for character in prefix + code {
            incoming.append(character)
            stream.update(incoming)
        }
        precondition(stream.sections == ["**先检查** 🧭"] && stream.tail == code)
        stream.update(incoming + "\n\n最后一段")
        precondition(stream.sections == ["**先检查** 🧭", code] && stream.tail == "最后一段")
        func displayed(_ text: String) -> String {
            var reply = StreamingReply()
            reply.append(text)
            precondition(reply.tail == text)
            return reply.projectedTail
        }
        for (text, expected) in [
            ("**重要*", "**重要**"), ("**加粗 *斜体", "**加粗 *斜体***"), ("~~删除", "~~删除~~"),
            ("__强调 ", "__强调__ "), ("说明 `", "说明 "), ("**内容 `value", "**内容 `value`**"),
            ("参考 [**文档**](https://exa", "参考 **文档**"), ("图片 ![说明](https://example.com", "图片 "),
            ("参考 [文档](<https://a.org/a)b> \"标题 )", "参考 文档"),
            ("路径 \u{e200}filecite\u{e202}file", "路径 ")
        ] { precondition(displayed(text) == expected, text) }
        for literal in ["`[文档](https://a.org`", "\\[示例](https://a.org", "    **literal", "a_b_c", "$$x_*",
                        "~~~text\n[原文](url", "[文档](https://a.org/a(b))", "2 * 3 = 6", "**完整**",
                        "[文档](<https://example.com/a)b> \"title )\")", "- [x] 完成\n- [ ] 待办"] {
            precondition(displayed(literal) == literal, literal)
        }
        for destination in ["https://a.org/q(a)?index=1", "/workspace/a.swift:19", "https://a.org/foo\\)bar"] {
            let link = "见 [文档](" + destination + ")"
            for end in link.indices {
                let preview = displayed(String(link[..<end]))
                precondition(!preview.contains("/") && !preview.contains("[") && !preview.contains("]"), preview)
            }
            precondition(displayed(link) == link)
        }
        precondition(ReplyBlock.split("~~~swift\r\nx~~~\r\n\r\n## 后文") == [.code("swift","x"),.heading("后文",2)])
        precondition(ReplyBlock.split("~~~swift\nx~~~\n~~~") == [.code("swift","x~~~")])
        var heading = StreamingReply()
        heading.append("**先检查")
        precondition(heading.paragraph(0) == "**先检查**" && heading.tail == "**先检查")
        heading.append("*")
        precondition(heading.paragraph(0) == "**先检查**")
        heading.append("* 后续")
        precondition(heading.paragraph(0) == heading.tail)
        var draftReply = StreamingReply()
        draftReply.append("这段话")
        draftReply.append("还在继续。")
        precondition(draftReply.plainTail && draftReply.visibleCount == 1)
        let firstParagraph = draftReply.paragraph(0)
        draftReply.append("\n")
        precondition(draftReply.paragraph(0) == firstParagraph && draftReply.isPlain(0))
        draftReply.append("\n")
        precondition(draftReply.visibleCount == 1 && draftReply.paragraph(0) == firstParagraph)
        draftReply.append("看看")
        draftReply.append("**重点**")
        precondition(!draftReply.plainTail && draftReply.visibleCount == 2)
        draftReply.append("\n\n纯文本")
        precondition(draftReply.isPlain(0) && !draftReply.isPlain(1) && draftReply.isPlain(2) && draftReply.paragraph(2) == "纯文本")
        stream.update("替换后的内容\n\n新段落")
        precondition(stream.sections == ["替换后的内容"] && stream.tail == "新段落")
        stream.update("")
        precondition(stream.sections.isEmpty && stream.tail.isEmpty)
        print("Transcript edge thresholds and streaming Markdown boundaries passed")
        let partsMD = ReplyBlock.split(
            "# 标题\n\n> 引用\n- [x] 任务\n```swift\nlet a = 2\n```\n| a | b |\n| --- | --- |\n| 1 | 2 |")
        guard partsMD.count == 5, case .code("swift", "let a = 2") = partsMD[3], case .table(let rows) = partsMD.last,
            rows.last == ["1", "2"]
        else { fatalError("Markdown parsing failed") }
        // Deliver every possible byte-aligned character boundary, including CRLF, as a separate event.
        let fenced = "~~~~swift\r\nlet x = 1\r\n\r\n```\r\n~~~\r\n~~~~"
        var replay = StreamingReply()
        for ch in fenced + "\r\n\r\n下一段" { replay.append(String(ch)) }
        precondition(replay.sections == [fenced] && replay.tail == "下一段")
        precondition(ReplyBlock.split(fenced) == [.code("swift", "let x = 1\n\n```\n~~~")])
        var emphasis = StreamingReply()
        emphasis.append("先看 **重点**，再看 **附录")
        precondition(emphasis.paragraph(0) == "先看 **重点**，再看 **附录**")
        emphasis.append("** 和 `foo")
        precondition(emphasis.paragraph(0).hasSuffix("`foo`") && emphasis.tail.hasSuffix("`foo"))
        emphasis.append("`。")
        precondition(emphasis.paragraph(0) == emphasis.tail)
        emphasis.update("前言\n\n```swift\n**not bold")
        precondition(emphasis.paragraph(1) == "```swift\n**not bold")
        let listSource = "开头\n1. first\n  - nested\n2) next\n- [X] done\n结尾"
        let listBlocks = ReplyBlock.split(listSource)
        guard listBlocks.count == 3, case .list(let items) = listBlocks[1] else { fatalError("list") }
        precondition(items.map(\.marker) == ["1.", "◦", "2)", "☑"] && items[1].indent == 1)
        let table = "| A | B |\n| --- | --- |\n| a\\|b | `x|y` |"
        precondition(ReplyBlock.split(table) == [.table([["A", "B"], ["a|b", "`x|y`"]])])
        let snippet = "let emoji = \"你好 🌍\" // 12\nreturn 42"
        let boundary = "let " + String(repeating: "x", count: CodeToken.byteLimit - 4)
        precondition(!CodeToken.ranges(in: boundary, language: "swift").isEmpty)
        precondition(CodeToken.ranges(in: boundary + "x", language: "swift").isEmpty)
        let spans = CodeToken.ranges(in: snippet, language: "swift")
        precondition(spans.map { $0.0 } == [.keyword, .literal, .comment, .keyword, .number])
        precondition(spans.map { (snippet as NSString).substring(with: $0.1) } == ["let", "\"你好 🌍\"", "// 12", "return", "42"])
        precondition(CodeToken.ranges(in: "n = 5 // 2 # value", language: "python").map { $0.0 } == [.number, .number, .comment])
        precondition(CodeToken.ranges(in: snippet, language: "text").isEmpty)
        precondition(CodeToken.ranges(in: "SELECT '你好' FROM t -- 3", language: "SQL").map(\.0) == [.keyword, .literal, .keyword, .comment])
        precondition(CodeToken.ranges(in: "echo '👍' # ok", language: "sh").map(\.0) == [.keyword, .literal, .comment])
        precondition(CodeToken.ranges(in: "<a>hi</a>", language: "html").count == 4)
        precondition(CodeToken.ranges(in: "color: #abc", language: "css").map(\.0) == [.keyword, .number])
        precondition(SentTurn.minimumHeight(viewport: 640) == 628)
        precondition(SentTurn.minimumHeight(viewport: 0) == 0)
        var turns = Timeline()
        let turn = SentTurn(input: "request", previous: "q1", text: "重复")
        turns.replace([Line(id: "q1", text: "重复", mine: true)])
        precondition(turn.historyStart(in: turns) == nil)
        turns.replace([Line(id: "q1", text: "重复", mine: true), Line(id: "q2", text: "重复", mine: true),
                       Line(id: "a2", text: "完成")])
        precondition(turn.historyStart(in: turns) == 1)
        turns.prepend([Line(id: "earlier", text: "更早")])
        precondition(turn.historyStart(in: turns) == 2)
        turns.replace([Line(id: "q2", text: "重复", mine: true, inputID: "different")])
        precondition(turn.historyStart(in: turns) == nil)
        turns.replace([Line(id: "q2", text: "带附件", mine: true, inputID: "request")])
        precondition(turn.historyStart(in: turns) != nil)
        var spacingSample = StreamingReply()
        spacingSample.append("# 标题\n\n正文\n\n## 细节\n\n```swift\nfoo()")
        precondition(spacingSample.boundary(before: 0).spacing(before: .heading("标题", 1)) == 0)
        precondition(spacingSample.boundary(before: 1).spacing(before: .body("正文")) == 8)
        precondition(spacingSample.boundary(before: 2).spacing(before: .heading("细节", 2)) == 24)
        precondition(spacingSample.boundary(before: 3).spacing(before: .code("swift", "foo()")) == 16)
        spacingSample.update("普通段落\n\n正文")
        precondition(spacingSample.boundary(before: 1) == .paragraph)
        let spacingFixture = "**先检查 `Haivos` 的版本。**\n\n- 打开 iOS 26\n- 核对 128 GB\n\n继续。\n\n## 细节\n\n正文"
        let parsedSpacing = ReplyBlock.split(spacingFixture)
        precondition(parsedSpacing.count == 5)
        var streamSpacing = StreamingReply()
        for ch in spacingFixture { streamSpacing.append(String(ch)) }
        for i in 1..<parsedSpacing.count {
            let gap = streamSpacing.boundary(before: i).spacing(before: parsedSpacing[i])
            precondition(gap == parsedSpacing[i - 1].boundary.spacing(before: parsedSpacing[i]))
            precondition(gap == [10, 16, 24, 8][i - 1])
        }
        streamSpacing.update("替换文本\n\n- 新清单")
        precondition(streamSpacing.boundary(before: 1).spacing(before: .list([])) == 10)
        let regular = ReplyTypography(bodySize: 16, scale: 1, spacing: 5)
        precondition(regular.lineHeight(level: 0, natural: 19) == 24 && regular.column == 656)
        let standard = ReplyTypography(bodySize: ReplyTypography.defaultBody, scale: 1, spacing: 5)
        precondition(standard.size(level: 0) == 17 && standard.size(level: 1) == 22)
        precondition(standard.size(level: 2) == 20 && standard.size(level: 3) == 18)
        precondition(standard.lineHeight(level: 0, natural: 20) == 25.5 && standard.spaceScale == 1)
        var compact = standard
        compact.havi = true
        precondition(compact.lineHeight(level: 0, natural: 20) < standard.lineHeight(level: 0, natural: 20))
        precondition(compact.lineHeight(level: 0, natural: 26) == 26)
        for points: CGFloat in [14,16,22,25] {
            for scale: CGFloat in [0.9,1,1.65,2.8] {
                var last: CGFloat = 0
                for step in 0...12 {
                    let type = ReplyTypography(bodySize: points, scale: scale, spacing: CGFloat(step))
                    let natural = 1.2 * type.body
                    let line = type.lineHeight(level: 0, natural: natural)
                    precondition(line >= natural && line >= last)
                    precondition(type.secondary <= type.body && type.column <= 740)
                    last = line
                }
            }
        }
        let formulaPage = ReplyFormula.document(runtime: "")
        precondition(formulaPage.contains("font-size:0.92em") && formulaPage.contains(Palette.embeddedStyle))
        print("Streaming and replay spacing, inline code, line heights and dynamic sizes passed")
        let matrix = "\\[\n\\begin{matrix}\n1 & 2 \\\\\n\n3 & 4\n\\end{matrix}\n\\]"
        let math = "正文 $a^2$\n\n" + matrix + "\n\n末尾"
        var mathStream = StreamingReply()
        for char in math { mathStream.append(String(char)) }
        precondition(!mathStream.isPlain(0) && mathStream.sections == ["正文 $a^2$", matrix])
        precondition(ReplyBlock.split(math) == [.body("正文 $a^2$"), .body(matrix), .body("末尾")])
        precondition(ReplyFormula.needsTypesetting(matrix) && ReplyFormula.needsTypesetting("行内 $a^2$"))
        for literal in ["单价 $12", "价格 $20 和 $30。", "`$abc$`", "[文档](https://a.com/$x$)", "\\$x\\$"] {
            precondition(!ReplyFormula.needsTypesetting(literal))
        }
        precondition(ReplyFormula.needsTypesetting("单价 $20，公式 $a^2$"))
        precondition(PreviewLanguage(tag: "TSX title", code: "export default App") == .tsx)
        precondition(PreviewLanguage(tag: "xml", code: "<svg></svg>") == .svg)
        precondition(PreviewLanguage(tag: "xml", code: "<doc/>") == nil)
        precondition(PreviewLanguage(tag: "sh", code: "ls") == nil)
        precondition(PreviewLanguage(tag: "html", code: "") == nil)
        let html = PreviewLanguage.html.document(code: #""</iframe><script>test()</script>"#)
        precondition(html.contains("sandbox=\"allow-scripts\"") && !html.contains("allow-same-origin"))
        precondition(!html.contains("<script>test()") && html.contains("connect-src 'none'"))
        let svgText = #"<svg data-a="&<你好">✨</svg>"#
        let svgPage = PreviewLanguage.svg.document(code: svgText)
        precondition(svgPage.contains("&lt;svg data-a=&quot;&amp;&lt;你好&quot;>✨&lt;/svg>"))
        let jsPage = PreviewLanguage.js.document(code: "1", runtime: "let a='</ScRiPt>';")
        precondition(jsPage.contains(#"&lt;\/ScRiPt>"#) && !jsPage.contains("</ScRiPt>"))
        print("Math stream boundaries, preview language dispatch and isolated document checks passed")
        let markdownSample = [listSource, fenced, table, "**结束**"].joined(separator: "\n\n")
        var segmented = StreamingReply()
        for ch in markdownSample { segmented.append(String(ch)) }
        let rendered = (0..<segmented.visibleCount).flatMap { ReplyBlock.split(segmented.paragraph($0)) }
        precondition(rendered == ReplyBlock.split(markdownSample))
        print("Streaming fences, inline repairs, lists, tables and source token ranges passed")
        let snapshot: Fields = [
            "workspace_key": "abc", "version": "one", "path": "a.txt", "text": "\u{feff}a\r\nb", "newline": "crlf",
        ]
        let projectLink = ProjectReference("./Sources/Foo%20Bar.swift#L13C2-L15")
        precondition(projectLink?.path == "Sources/Foo Bar.swift" && projectLink?.line == 13 && projectLink?.end == 15)
        precondition(ProjectReference("/work/a.swift:2:4")?.relative(to: "/work") == "a.swift")
        precondition(ProjectReference("/work-other/a.swift")?.relative(to: "/work") == nil)
        precondition(ProjectReference("a.md#中文-标题")?.location(in: ["# 其他", "## 中文 标题！"]) == 2)
        for invalid in ["//host/path", "https://host", "file:///tmp/x", "./%2e%2e/a", "x%00", "a#L0", "a#L9-L3", "#top", "javascript:run"] {
            precondition(ProjectReference(invalid) == nil)
        }
        let source = try SourceFile(JSON(snapshot), path: "a.txt")
        precondition(source.text == "a\nb")
        let change = JSON(try source.save(source.text + "\nc"))
        precondition(change.expected_version.string == "one" && change.workspace_key.string == "abc")
        precondition(change.text.string == "\u{feff}a\r\nb\r\nc")
        precondition((try? SourceFile(JSON(snapshot), path: "b.txt")) == nil)
        var readOnly = snapshot
        readOnly["readonly_reason"] = "只读"
        let locked = try SourceFile(JSON(readOnly), path: "a.txt")
        precondition((try? locked.save("c")) == nil)
        let unknown = JSON(["index": "?", "worktree": "?"])
        precondition(FileChange.allCases.filter { $0.contains(unknown) } == [.untracked])
        let both = JSON(["index": "A", "worktree": "M"])
        precondition(FileChange.allCases.filter { $0.contains(both) } == [.unstaged, .staged])
        let recorded = ReviewLine.recorded([
            JSON(["lines": [["type": "del", "text": "    old", "old": 15] as Fields]]),
            JSON(["lines": [["type": "add", "text": "", "new": 32] as Fields]])
        ])
        precondition(recorded.map(\.number) == [15, 0, 32] && recorded.map(\.sign) == ["−", "⋯", "+"])
        precondition(recorded[0].content == "    old" && recorded[2].content.isEmpty)
        let comparison = await ReviewLine.comparison("a\nb\nc", "a\nd\nc\ne")
        precondition(comparison?.filter { $0.sign == "−" }.map(\.content) == ["b"])
        precondition(comparison?.filter { $0.sign == "+" }.map(\.content) == ["d", "e"])
        let massive = await ReviewLine.comparison(String(repeating: "a\n", count: 1600), "")
        precondition(massive == nil)
        print("Source identity, version, read-only mode, BOM, CRLF and bounded Git review passed")
        let remote = Room(channel: .computer("mac"), id: "C")
        precondition(DeviceWrites.location(owner) != DeviceWrites.location(other))
        let rotated = Account(server: origin, user: "other", userID: "one", token: "rotated")
        precondition(DeviceWrites.location(owner) == DeviceWrites.location(rotated))
        precondition(Draft.location(owner, room) != Draft.location(other, room))
        precondition(Draft.location(owner, room) != Draft.location(owner, remote))
        precondition(Draft.location(owner, room) == Draft.location(owner, Room(channel: .cloud, id: "C", project: "P")))
        let longRoom = Room(
            channel: .computer(String(repeating: "x", count: 108)), id: String(repeating: "Y", count: 120))
        let url = Draft.location(owner, longRoom)
        precondition(url.pathComponents.allSatisfy { $0.utf8.count < 255 })
        let cache = HistoryCache(capacity: 1)
        var history = Timeline()
        history.replace([Line(id: "old", text: "cached")])
        let mark = ReadingAnchor(id: "old", fraction: 0.35)
        cache.remember(room, timeline: history, before: "previous", position: mark)
        precondition(cache.position(room) == mark && cache.position(remote) == nil)
        cache.remember(remote, timeline: history, before: "", position: mark)
        precondition(cache.position(remote) == mark)
        precondition(cache.lookup(room)?.before == "previous" && cache.lookup(remote) != nil)
        cache.forget("mac")
        precondition(cache.position(remote) == nil && cache.position(room) == mark)
        let positionCache = HistoryCache()
        var big = Timeline()
        big.replace((0..<300).map { Line(id: "item-\($0)", text: "row") })
        let deep = ReadingAnchor(id: "item-32", fraction: 0.5)
        positionCache.remember(room, timeline: big, before: "", position: deep)
        precondition(positionCache.lookup(room) == nil && positionCache.position(room) == deep)
        positionCache.remember(room, timeline: history, before: "", position: deep)
        precondition(positionCache.position(room) == nil)
        positionCache.remember(room, timeline: history, before: "", position: mark)
        positionCache.clear()
        precondition(positionCache.position(room) == nil)
        print("Stream growth, reading positions, large history and device isolation passed")
        precondition(cache.lookup(remote) == nil && cache.lookup(room) != nil)
        var api = Service(origin)
        var calls = [String]()
        var writes = 0
        var receipt = ""
        api.sample = { path in
            calls.append(path)
            if path == room.history(nil) {
                return JSON(["run": ["active": false], "messages": [], "history": ["next_before": "older"]] as Fields)
            }
            if path == room.history("older") {
                let old = ["message_id": "A", "display_type": "user", "data": ["content": "旧消息"]] as Fields
                return JSON(["run": ["active": false], "messages": [old]] as Fields)
            }
            if path == room.base + "/queue" { return JSON(["messages": [], "revision": 1, "paused": false] as Fields) }
            if path == room.base + "/queue/actions" {
                writes += 1
                throw Failure("断线")
            }
            if path == room.base + "/inputs/" + receipt { return JSON(["client_input_id": receipt]) }
            throw Failure("Unexpected call " + path)
        }
        let returning = ChatModel(room: room, initial: "")
        returning.configure(api, account: nil, cache: cache)
        precondition(returning.timeline.rows.first?.text == "cached" && !returning.loading && !returning.writable)
        precondition(returning.run.isEmpty && returning.live == nil && returning.queue.missing)
        try await returning.agent()
        precondition(returning.timeline.rows.isEmpty && returning.before == "older" && returning.writable)
        let second = Room(channel: .cloud, id: "second")
        cache.remember(second, timeline: history, before: "")
        precondition(cache.lookup(room) == nil && cache.lookup(second) != nil)
        cache.clear()
        precondition(cache.lookup(second) == nil)
        print("Bounded session cache, cold refresh, device invalidation and long draft keys passed")
        let model = ChatModel(room: room, initial: "原内容")
        model.configure(api, account: nil)
        try await model.agent()
        precondition(model.writable && model.before == "older")
        var captured = false
        await model.more {
            precondition(model.timeline.rows.isEmpty && model.fetching)
            captured = true
        }
        precondition(captured)
        precondition(model.timeline.rows.first?.text == "旧消息" && model.before.isEmpty)
        var stalled = api
        stalled.sample = { _ in JSON(["messages": [Fields](), "history": ["next_before": "same"]] as Fields) }
        let repeated = ChatModel(room: room, initial: "")
        repeated.configure(stalled, account: nil)
        repeated.before = "same"
        await repeated.more()
        precondition(!repeated.fetching && repeated.before.isEmpty)
        model.send()
        model.send()
        while model.sending { await Task.yield() }
        precondition(writes == 1 && !model.draft.pending.isEmpty && model.draft.text == "原内容")
        receipt = model.draft.pending
        try await model.agent()
        precondition(model.draft.pending.isEmpty && model.draft.text.isEmpty && writes == 1)
        precondition(calls.last == room.base + "/inputs/" + receipt)
        let result = ChatModel.turns(
            [
                JSON(["sequence": 2, "id": "2", "content": "问题", "output": "答案"] as Fields),
                JSON(["sequence": 1, "id": "1", "content": "上一条"] as Fields),
            ], book: false)
        precondition(result.map(\.text) == ["上一条", "问题", "答案"])
        let book = ChatModel.turns(
            [JSON(["message_id": "req", "question": "选择工作表", "reply_allowed": true] as Fields)], book: true)
        precondition(book.first?.reply == "req")
        print("Draft isolation, history, lost receipts, duplicate taps, Havi and workbook tests passed")
    }
}
