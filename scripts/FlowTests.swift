import Foundation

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
                ["message_id": "a", "display_type": "assistant", "data": ["content": "第一段\n\n第二段"]],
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
        while chat.sending { await Task.yield() }
        precondition(chat.submission == nil && chat.activeInput?.text == question && chat.draft.text.isEmpty)
        precondition(chat.shownQueue.isEmpty && chat.cloudProgress == "正在启动")
        let work = Task { try await chat.agent() }
        for _ in 0..<200 {
            if chat.run == "r" { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        precondition(chat.run == "r" && chat.shownQueue.isEmpty)
        try await work.value
        precondition(trace == ["create", "queue", "append", "start"])
        precondition(chat.live?.finished == true && chat.cloudProgress == nil && !chat.executing)
        precondition(chat.live?.lines.first?.text == "第一段\n\n第二段")
        precondition(chat.live?.lines.first?.stream?.sections == ["第一段"])
        precondition(chat.live?.lines.first?.stream?.tail == "第二段")
        try await chat.agent()
        precondition(chat.activeInput == nil && chat.run.isEmpty && chat.live == nil)
        precondition(chat.timeline.rows.map(\.id) == ["q", "a"])
        var failing = api
        failing.sampleWrite = { _, _ in throw Failure("创建失败") }
        let retry = ChatModel(room: Room(channel: .cloud), initial: question)
        retry.configure(failing, account: nil)
        retry.send()
        while retry.sending { await Task.yield() }
        precondition(retry.draft.text == question && retry.submission == nil && !retry.warning.isEmpty)
        print("Cloud submission, first stream, duplicate events, terminal handoff and draft rollback passed")
    }

    @MainActor static func main() async throws {
        let origin = try Account.address("example.invalid")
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
        var pins = RoomPins()
        let rooms = (1...20).map { JSON(["id": String($0)]) }
        pins.toggle("14")
        pins.toggle("18")
        pins.toggle("deleted")
        let home = HomeIndex(rooms: rooms)
        let pinned = home.recent(pins)
        precondition(pinned.count == 12 && pinned.prefix(3).map(\.id) == ["18", "14", "1"])
        pins.toggle("18")
        precondition(pins.ordered(rooms).map(\.id) == ["14"] + rooms.filter { $0.id != "14" }.map(\.id))
        for id in 1...13 { pins.toggle(String(id)) }
        let allPinned = home.recent(pins)
        precondition(allPinned.count == 14 && Set(allPinned.map(\.id)).count == 14)
        precondition(home.recent(RoomPins()).map(\.id) == rooms.prefix(12).map(\.id))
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
        let snapshot: Fields = [
            "workspace_key": "abc", "version": "one", "path": "a.txt", "text": "\u{feff}a\r\nb", "newline": "crlf",
        ]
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
        let comparison = await ReviewLine.comparison("a\nb\nc", "a\nd\nc\ne")
        precondition(comparison?.filter { $0.sign == "−" }.map(\.content) == ["b"])
        precondition(comparison?.filter { $0.sign == "+" }.map(\.content) == ["d", "e"])
        let massive = await ReviewLine.comparison(String(repeating: "a\n", count: 1600), "")
        precondition(massive == nil)
        print("Source identity, version, read-only mode, BOM, CRLF and bounded Git review passed")
        let remote = Room(channel: .computer("mac"), id: "C")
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
        cache.remember(room, timeline: history, before: "previous")
        cache.remember(remote, timeline: history, before: "")
        precondition(cache.lookup(room)?.before == "previous" && cache.lookup(remote) != nil)
        cache.forget("mac")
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
