import Foundation

enum ReplyBlock {
    case body(String)
    case heading(String, Int)
    case quote(String)
    case rule
    case code(String, String)
    case table([[String]])
    static func split(_ input: String) -> [Self] {
        guard input.utf8.count <= 150_000 else { return [.body(input)] }
        let lines = input.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var output = [Self]()
        var paragraph = [String]()
        var i = 0
        func flush() {
            if !paragraph.isEmpty {
                output.append(.body(paragraph.joined(separator: "\n")))
                paragraph.removeAll(keepingCapacity: true)
            }
        }
        func cells(_ row: String) -> [String] {
            var row = row.trimmed
            if row.first == "|" { row.removeFirst() }
            if row.last == "|" { row.removeLast() }
            return row.components(separatedBy: "|").map(\.trimmed)
        }
        func separator(_ row: String) -> Bool {
            guard row.contains("|") else { return false }
            let parts = cells(row)
            return (2...12).contains(parts.count)
                && parts.allSatisfy {
                    let rule = $0.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
                    return rule.count >= 3 && rule.allSatisfy { $0 == "-" }
                }
        }
        while i < lines.count {
            if output.count > 250 {
                flush()
                output.append(.body(lines[i...].joined(separator: "\n")))
                break
            }
            let raw = lines[i]
            let line = raw.trimmed
            i += 1
            if line.isEmpty {
                flush()
                continue
            }
            if line.hasPrefix("```") {
                flush()
                let start = i
                while i < lines.count && !lines[i].trimmed.hasPrefix("```") { i += 1 }
                output.append(.code(String(line.dropFirst(3)).trimmed, lines[start..<i].joined(separator: "\n")))
                i += 1
            } else if line.hasPrefix("#"), let space = line.firstIndex(of: " "),
                line[..<space].allSatisfy({ $0 == "#" }), line[..<space].count <= 6
            {
                flush()
                output.append(.heading(String(line[space...]).trimmed, line[..<space].count))
            } else if line == "---" || line == "***" {
                flush()
                output.append(.rule)
            } else if line.hasPrefix("> ") {
                flush()
                var content = [String(line.dropFirst(2))]
                while i < lines.count && lines[i].trimmed.hasPrefix("> ") {
                    content.append(String(lines[i].trimmed.dropFirst(2)))
                    i += 1
                }
                output.append(.quote(content.joined(separator: "\n")))
            } else if line.contains("|"), i < lines.count, separator(lines[i]),
                cells(line).count == cells(lines[i]).count
            {
                flush()
                var table = [cells(line)]
                i += 1
                while i < lines.count && table.count < 80 && lines[i].contains("|") {
                    let row = cells(lines[i])
                    guard row.count == table[0].count else { break }
                    table.append(row)
                    i += 1
                }
                output.append(.table(table))
            } else if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ") {
                paragraph.append((line.hasPrefix("- [ ]") ? "☐  " : "☑  ") + String(line.dropFirst(6)))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                paragraph.append(String(raw.prefix(while: { $0.isWhitespace })) + "•  " + String(line.dropFirst(2)))
            } else {
                paragraph.append(raw)
            }
        }
        flush()
        return output
    }
}

/// Seal complete paragraphs as separate views. Only the open paragraph changes
/// between frames. Blank lines inside fenced code must stay in the same block.
struct StreamingReply {
    private(set) var sections = [String]()
    private(set) var tail = ""
    private var source = ""
    private var lineStart = 0
    private var sectionStart = 0
    private var inCode = false

    mutating func update(_ text: String) {
        let bytes = text.utf8
        if !bytes.starts(with: source.utf8) { self = Self() }
        var offset = source.utf8.count
        source = text
        for byte in bytes.dropFirst(offset) {
            offset += 1
            guard byte == 10 else { continue }
            let line = String(decoding: bytes.dropFirst(lineStart).prefix(offset - lineStart - 1), as: UTF8.self).trimmed
            lineStart = offset
            let fence = line.hasPrefix("```")
            if fence { inCode.toggle() }
            guard !inCode, (line.isEmpty || fence), sections.count < 250 else { continue }
            let segment = String(decoding: bytes.dropFirst(sectionStart).prefix(offset - sectionStart), as: UTF8.self)
                .trimmingCharacters(in: .newlines)
            if !segment.trimmed.isEmpty { sections.append(segment) }
            sectionStart = offset
        }
        tail = String(decoding: bytes.dropFirst(sectionStart), as: UTF8.self)
    }
}
