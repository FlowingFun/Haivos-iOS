import Foundation

// Both paths start with decoded history and include the first render. Replay
// identical events and read the same visible row on every subsequent render.
@main struct Benchmark {
    // Include initial index construction. Neither path includes networking,
    // JSON parsing, SwiftUI layout or rendering.
    private static func directory() {
        let rows = (0..<5000).map { i in
            JSON(["id": String(i), "title": "项目 \(i)", "updated_at": "2026-04-18T08:15:23.123Z",
                  "project_id": String(i % 3)])
        }
        var pins = RoomPins()
        pins.toggle("4800")
        let original = HistorySection.group(rows, pinned: pins, searching: false)
        let indexed = DirectoryIndex(rows: rows, pins: pins).results("")
        precondition(original.map(\.title) == indexed.map(\.title))
        precondition(original.flatMap(\.rows).map(\.id) == indexed.flatMap(\.rows).map(\.id))
        var timings = [[Double](), [Double]()]
        for round in 0...5 {
            for mode in [round % 2, 1 - round % 2] {
                let start = DispatchTime.now().uptimeNanoseconds
                let snapshot = mode == 1 ? DirectoryIndex(rows: rows, pins: pins) : nil
                var total = 0
                for _ in 0..<20 {
                    let sections = snapshot?.results("") ?? HistorySection.group(rows, pinned: pins, searching: false)
                    total += sections.reduce(0) { $0 + $1.rows.count }
                }
                precondition(total == 100000)
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                if round > 0 { timings[mode].append(elapsed) }
            }
        }
        print(String(format: "Directory 5000 rows, 20 reads, median ms: %.3f -> %.3f",
                     timings[0].sorted()[2], timings[1].sorted()[2]))
    }

    static func main() {
        directory()
        let events = (0..<240).map { index in
            JSON(
                [
                    "conversation_id": "c", "run_id": "r", "sequence": index,
                    "type": "text_delta", "data": ["block_id": "answer", "content": "增量 \(index) "],
                ] as Fields)
        }
        for count in [100, 1000, 10000] {
            let old = (0..<(count - 40)).map { Line(id: String($0), text: "历史消息 \($0)") }
            let page = ((count - 45)..<count).map { Line(id: String($0), text: "新消息 \($0)") }
            let reference = Line.merge(old, page)
            var timeline = Timeline()
            timeline.replace(page)
            timeline.prepend(old)
            precondition(reference.map(\.id) == timeline.rows.map(\.id))
            precondition(reference.map(\.text) == timeline.rows.map(\.text))
            var times = [[Double](), [Double]()]
            for iteration in 0...5 {
                var checks = [Int]()
                for mode in [iteration % 2, 1 - iteration % 2] {
                    let start = DispatchTime.now().uptimeNanoseconds
                    let checksum = replay(cached: mode == 1, old: old, page: page, events: events)
                    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                    if iteration > 0 { times[mode].append(elapsed) }
                    checks.append(checksum)
                }
                precondition(checks[0] == checks[1])
            }
            let base = times[0].sorted()[2]
            let current = times[1].sorted()[2]
            print(
                String(
                    format: "Timeline %d rows, %d events, median ms: %.3f -> %.3f (%.1fx)", count, events.count, base,
                    current, base / current))
        }
    }

    @inline(never) static func replay(cached: Bool, old: [Line], page: [Line], events: [JSON]) -> Int {
        var timeline = Timeline()
        if cached {
            timeline.replace(page)
            timeline.prepend(old)
        }
        var state = LiveRun(conversation: "c", run: "r")
        var check = sample(cached ? timeline.rows : Line.merge(old, page), index: 0)
        for (i, event) in events.enumerated() {
            state.apply(event)
            let rows = cached ? timeline.rows : Line.merge(old, page)
            check &+= sample(rows, index: i) &+ (state.lines.last?.text.utf8.count ?? 0)
        }
        return check
    }
    @inline(never) static func sample(_ rows: [Line], index: Int) -> Int {
        let row = rows[index % rows.count]
        return rows.count &+ row.id.utf8.count &+ row.text.utf8.count
    }
}
