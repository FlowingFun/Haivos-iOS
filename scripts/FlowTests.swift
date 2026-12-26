import Foundation

#if os(Linux)
    // FoundationNetworking does not implement URLSession.AsyncBytes.
    extension Service {
        func events(_ path: String, after: Int? = nil, consume: (JSON) async throws -> Bool) async throws {
            throw Failure("Unexpected stream")
        }
        func dispatch(_ room: Room, item: JSON) async throws { throw Failure("Unexpected dispatch") }
    }
#endif

@main struct FlowTests {
    @MainActor static func main() async throws {
        let origin = try Account.address("example.invalid")
        let owner = Account(server: origin, user: "demo", userID: "one", token: "opaque")
        let other = Account(server: origin, user: "demo", userID: "two", token: "opaque")
        let room = Room(channel: .cloud, id: "C")
        let remote = Room(channel: .computer("mac"), id: "C")
        precondition(Draft.location(owner, room) != Draft.location(other, room))
        precondition(Draft.location(owner, room) != Draft.location(owner, remote))
        precondition(Draft.location(owner, room) == Draft.location(owner, Room(channel: .cloud, id: "C", project: "P")))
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
        let model = ChatModel(room: room, initial: "原内容")
        model.configure(api, account: nil)
        try await model.agent()
        precondition(model.writable && model.before == "older")
        await model.more()
        precondition(model.timeline.rows.first?.text == "旧消息" && model.before.isEmpty)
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
