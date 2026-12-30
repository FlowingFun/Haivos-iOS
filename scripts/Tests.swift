import Foundation

@main struct Tests {
    static func main() throws {
        var recent = RecentSearches()
        for term in ["  ", "一", "二", "三", "四", "五", "Haivos", "  HAIVOS  ", String(repeating: "a", count: 201)] {
            recent.submit(term)
        }
        precondition(recent.terms == ["HAIVOS", "五", "四", "三", "二"])
        recent.remove("四")
        precondition(recent.terms == ["HAIVOS", "五", "三", "二"])
        for address in [
            "", "http://example.org", "https://user:pass@example.org", "example.org?token=123",
            "https://example.org/#secret", "https://example.org/../x",
        ] {
            precondition((try? Account.address(address)) == nil)
        }
        let origin = try Account.address("example.org/app/api/v1/")
        precondition(origin.absoluteString == "https://example.org/app")
        let deployed = Account.deployment("https://example.org/app/api/v1/")
        precondition(deployed == origin)
        for unsafe in [nil, "", "http://example.org", "other.org", "https://example.org?token=x", "$(SERVER)"] {
            precondition(Account.deployment(unsafe) == nil)
        }
        let saved = Account(server: origin, user: "name", userID: "1", token: "test")
        precondition(saved.matches(deployed) && !saved.matches(nil))
        precondition(!saved.matches(Account.deployment("https://example.org")))
        precondition(!saved.matches(Account.deployment("https://another.example.org/app")))
        let api = Service(origin, token: "fake")
        let room = Room(channel: .cloud, id: "conversation")
        let request = try api.request(room.history("abc/def?"))
        precondition(request.url!.absoluteString.contains("/app/api/v1/haivos/chat/completions/conversation/bootstrap"))
        precondition(request.url!.absoluteString.hasSuffix("abc%2Fdef%3F"))
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fake")
        let ok = try Service.decode(Data(#"{"code":0,"data":[{"id":"A"}]}"#.utf8), cloud: true)
        precondition(ok.items.first?.id == "A")
        precondition((try? Service.decode(Data("{}".utf8), cloud: true)) == nil)
        let message = JSON(
            [
                "message_id": "m", "display_type": "user",
                "data": [
                    "content": "你好", "images": [["attachment_id": "a"]],
                    "content_parts": [["type": "image", "attachment_id": "a"]],
                ] as Fields,
            ] as Fields)
        let line = Line.history(message)!
        precondition(line.mine && line.text == "你好" && line.photos == ["a"])
        let merged = Line.merge([line], [Line(id: "m", text: "new")])
        precondition(merged.count == 1 && merged.first?.text == "new")
        let body = try Service.dispatchBody(
            room,
            item: JSON(
                ["id": "orig", "text": "x", "opts": ["permissionMode": "ask", "reasoningEffort": "high"]] as Fields))
        precondition(body["queued_input_id"] as? String == "orig" && body["permission_mode"] as? String == "ask")
        var run = LiveRun(conversation: room.id, run: "r")
        func event(_ n: Int, _ type: String, conversation: String = "conversation", id: String = "r") -> JSON {
            JSON(
                [
                    "conversation_id": conversation, "run_id": id, "sequence": n, "type": type,
                    "data": ["content": "好", "call_id": "t"],
                ] as Fields)
        }
        run.apply(event(0, "text_delta"))
        run.apply(event(0, "text_delta"))
        run.apply(event(1, "text_delta", id: "other"))
        run.apply(event(1, "text_delta", conversation: "other"))
        run.apply(event(1, "text_delta"))
        precondition(run.lines.count == 1 && run.lines[0].text == "好好")
        run.apply(event(2, "permission_request"))
        precondition(run.requests.count == 1)
        run.apply(event(3, "tool_result"))
        precondition(run.requests.isEmpty)
        run.apply(event(4, "agent_done"))
        run.apply(event(5, "text_delta"))
        precondition(run.finished && run.sequence == 4)
        let progress = Line.history(JSON(["message_id": "p", "display_type": "commentary",
                                          "data": ["content": "checking", "run_id": "a"]] as Fields))!
        let tool = Line(id: "t", text: "ok", tool: "read", runID: "a")
        var other = tool
        other.id = "other"
        other.runID = "b"
        let answer = Line(id: "answer", text: "done")
        let groupedLines = [line, progress, tool, other, answer]
        let blocks = TranscriptBlock.group(groupedLines)
        precondition(blocks.map(\.id) == ["m", "p", "other", "answer"])
        precondition(blocks[1].activity && blocks[1].range == 1..<3 && blocks[2].range == 3..<4)
        var changed = tool
        changed.changes = JSON(["path": "file"])
        var photo = tool
        photo.photos = ["a"]
        precondition(!changed.isActivity && !photo.isActivity)
        var live = LiveRun(conversation: room.id, run: "r")
        func frame(_ n: Int, _ kind: String, _ payload: Fields) -> JSON {
            JSON(["conversation_id": room.id, "run_id": "r", "sequence": n, "type": kind, "data": payload] as Fields)
        }
        live.apply(frame(0, "text_phase", ["block_id": "p", "phase": "commentary"]))
        live.apply(frame(1, "text_delta", ["block_id": "p", "content": "checking"]))
        live.apply(frame(2, "tool_call", ["call_id": "c", "tool_name": "read"]))
        live.apply(frame(3, "permission_request", ["call_id": "c"]))
        precondition(TranscriptBlock.group(live.lines).map(\.activity) == [true] && live.requests.count == 1 && live.waiting == nil)
        live.apply(frame(4, "tool_result", ["call_id": "c", "status": "failed"]))
        live.apply(frame(5, "text_delta", ["block_id": "a", "content": "done", "phase": "final_answer"]))
        precondition(TranscriptBlock.group(live.lines).map(\.activity) == [true, false] && live.waiting == nil)
        live.apply(frame(6, "text_phase", ["block_id": "p", "phase": "final_answer"]))
        precondition(!live.lines[0].isActivity && live.requests.isEmpty)
        live.apply(frame(7, "heartbeat", [:]))
        live.apply(frame(8, "text_delta", ["block_id": "a", "content": ""]))
        precondition(live.sequence == 8 && live.visibleSequence == 6)
        live.apply(frame(9, "agent_done", [:]))
        precondition(live.finished && live.visibleSequence == 9)
        var execution = LiveRun(conversation: room.id, run: "r")
        precondition(execution.waiting == "正在处理")
        execution.apply(frame(1, "thinking_start", [:]))
        precondition(execution.waiting == "正在思考")
        execution.apply(frame(2, "thinking_end", [:]))
        execution.apply(frame(3, "status", ["event_type": "llm.retry", "detail": ["attempt": 2, "max_attempts": 4]]))
        precondition(execution.waiting == "正在重试 1/3")
        for i in 4...5 {
            execution.apply(frame(i, "tool_call", ["call_id": String(i), "tool_name": "Bash"]))
        }
        execution.apply(frame(6, "tool_result", ["call_id": "5", "status": "failed"]))
        precondition(execution.waiting == nil && execution.lines[1].failed)
        execution.apply(frame(7, "tool_result", ["call_id": "4"]))
        precondition(ToolOperation.summary(execution.lines[...]) == "运行多个命令" && execution.waiting == "正在处理")
        execution.apply(frame(8, "text_delta", ["block_id": "x", "content": "done", "phase": "final_answer"]))
        precondition(execution.waiting == nil)
        execution.apply(frame(9, "agent_done", ["execution_time_ms": 61500]))
        precondition(execution.timing?.label == "用时 1m 2s")
        let history = Line.historyPage([
            JSON(["message_id":"p", "display_type":"commentary", "data":["content":"说明"]] as Fields),
            JSON(["message_id":"t", "display_type":"tool_call", "data":["tool_name":"Read"]] as Fields),
            JSON(["message_id":"a", "display_type":"assistant", "data":["content":"完成"]] as Fields),
            JSON(["display_type":"agent_done","data":["execution_time_ms":4200]] as Fields)
        ])
        precondition(history.count == 3 && history.first?.execution?.label == "用时 4s")
        precondition(TranscriptBlock.target(for: "t", in: history) == "p")
        precondition(ExecutionTiming(JSON(["status":"cancelled", "execution_time_ms":500] as Fields)).label == "你在 不足1秒后停止了")
        let errorSnapshot = Line.historyPage([
            JSON(["message_id":"read", "display_type":"tool_call", "data":["tool_name":"Read"]] as Fields),
            JSON(["message_id":"error", "display_type":"error", "data":["message":"服务中断"]] as Fields)
        ])
        precondition(errorSnapshot.first?.execution?.failed == true && errorSnapshot.last?.text == "服务中断")
        precondition(execution.runningIDs.isEmpty)
        let clock = Line.history(JSON(["message_id": "time", "display_type": "assistant",
            "created_at": "2026-11-09T07:05:00Z", "data": ["content": "完成"]] as Fields))!
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        precondition(clock.messageTime(now: clock.created!, calendar: utc) == "07:05")
        precondition(clock.messageTime(now: clock.created!.addingTimeInterval(86400), calendar: utc) == "11/09 07:05")
        precondition(clock.messageTime(now: clock.created!.addingTimeInterval(86400 * 90), calendar: utc) == "2026/11/09 07:05")
        precondition(Line(id: "undated", text: "无日期").messageTime() == nil)
        print("Shared execution states, overlapping tools, retry and elapsed labels passed")
        let grouped = ComputerRooms(projects: [JSON(["id": "p"])], rooms: [
            JSON(["id": "a", "project_id": "p"]), JSON(["id": "b", "project_id": "unknown"]),
            JSON(["id": "c", "project_id": "p", "run_active": true] as Fields), JSON(["id": "d"])
        ])
        precondition(grouped.byProject["p"]?.map(\.id) == ["c", "a"])
        precondition(grouped.recent.map(\.id) == ["b", "d"])
        var timeline = Timeline()
        timeline.replace([Line(id: "2", text: "旧版本"), Line(id: "3", text: "末尾")])
        timeline.prepend([Line(id: "1", text: "历史"), Line(id: "2", text: "分页重复")])
        precondition(timeline.rows.map(\.id) == ["1", "2", "3"] && timeline.rows[1].text == "旧版本")
        timeline.replace([Line(id: "3", text: "已更新"), Line(id: "4", text: "最新")])
        precondition(timeline.rows.map(\.text) == ["历史", "旧版本", "已更新", "最新"])
        var index = HomeIndex(
            rooms: [
                JSON(["id": "A", "project_id": "P", "run_active": true] as Fields),
                JSON(["id": "B", "project_id": "P"]),
            ], projects: [JSON(["id": "P", "name": "示例"])])
        precondition(
            index.running.map(\.id) == ["A"] && index.countByProject["P"] == 2 && index.nameByProject["P"] == "示例")
        var pinsForHome = RoomPins()
        pinsForHome.toggle("B")
        index.orderHistory(pinsForHome)
        precondition(index.history.first?.id == "B" && index.latest.first?.id == "A")
        precondition(HomeIndex().latest.isEmpty)
        let many = HomeIndex(rooms: (0..<10).map { JSON(["id": String($0)]) })
        precondition(many.latest.map(\.id) == ["0", "1", "2", "3"])
        var frame: Fields = [
            "handoff": ["id": "sample", "url": "https://example.org/auth?private=hidden"], "version": 3,
            "mode": "waiting", "controlled": false, "width": 390, "height": 844, "frame_id": "f",
        ]
        let preview = try BrowserFrame(JSON(frame), handoff: "sample")
        precondition(preview.host == "https://example.org")
        precondition((try? BrowserFrame(JSON(frame), handoff: "other")) == nil)
        let take = try preview.body("take", controller: "device")
        precondition(take["frame_id"] == nil && take["expected_version"] as? Int == 3)
        precondition((try? preview.body("text", controller: "device", values: ["text": "x"])) == nil)
        frame["mode"] = "human"
        let observer = try BrowserFrame(JSON(frame), handoff: "sample")
        precondition((try? observer.body("return", controller: "device")) == nil)
        frame["controlled"] = true
        let owner = try BrowserFrame(JSON(frame), handoff: "sample")
        let click = try owner.body("click", controller: "device", values: ["x": 389, "y": 843, "expected_version": 4])
        precondition(click["frame_id"] as? String == "f" && click["expected_version"] as? Int == 3)
        precondition((try? owner.body("click", controller: "device", values: ["x": 390, "y": 0])) == nil)
        precondition(
            (try? owner.body("text", controller: "device", values: ["text": String(repeating: "x", count: 4097)]))
                == nil)
        let returned = try owner.body("return", controller: "device")
        precondition(returned["frame_id"] == nil && returned["action"] as? String == "return")
        print("Web handoff ownership, stale frames, coordinate bounds and return tests passed")
        print("Service, history, input, tool and stream tests passed")
    }
}
