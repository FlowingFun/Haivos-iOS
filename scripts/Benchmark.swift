import Foundation

@main struct Benchmark {
    static func main() {
        for count in [100, 1000, 10000] {
            let lines = (0..<count).map { Line(id: String($0), text: "消息") }
            let start = Date()
            for _ in 0..<30 {
                let merged = Line.merge(lines, Array(lines.suffix(40)))
                precondition(merged.count == count && merged.last?.id == lines.last?.id)
            }
            print("History rows:", count, "Mean merge ms:", Date().timeIntervalSince(start) * 1000 / 30)
        }
    }
}
