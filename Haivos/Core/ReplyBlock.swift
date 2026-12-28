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

/// Cloud events already carry deltas. Scan only the new UTF-8 bytes and keep
/// complete paragraphs immutable, even across pauses or reconnects.
struct StreamingReply {
    private(set) var sections = [String]()
    private(set) var tail = ""
    private var plainSections = Set<Int>()
    private var tailHasMarkup = false
    private var lineStart = 0
    private var inCode = false
    private var snapshot = ""

    // Havi can replace a partially rendered snapshot rather than append a delta.
    mutating func update(_ text: String) {
        if !text.utf8.starts(with: snapshot.utf8) { self = Self() }
        let delta = String(decoding: text.utf8.dropFirst(snapshot.utf8.count), as: UTF8.self)
        snapshot = text
        append(delta)
    }

    // A paragraph keeps its index as it moves from the writing edge to history.
    var visibleCount: Int { sections.count + (tail.isEmpty ? 0 : 1) }

    func paragraph(_ index: Int) -> String {
        if index < sections.count { return sections[index] }
        if plainTail && tail.last?.isNewline == true { return String(tail.dropLast()) }
        // Finish just the opening bold span for display. Keep the wire text
        // unchanged so a later closing marker, copy or replay stays exact.
        if tail.hasPrefix("**"), !tail.hasPrefix("***"), !tail.contains("\n") {
            let rest = tail.dropFirst(2)
            if rest.isEmpty { return "" }
            if !rest.contains("**"), rest.first?.isWhitespace == false {
                let core = rest.last == "*" ? rest.dropLast() : rest
                let value = String(core).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { return "**" + value + "**" + String(core.dropFirst(value.count)) }
            }
        }
        return tail
    }

    var plainTail: Bool { !tailHasMarkup }

    func isPlain(_ index: Int) -> Bool {
        index == sections.count ? plainTail : plainSections.contains(index)
    }

    private mutating func extend(_ bytes: Substring.UTF8View) {
        // Only text without Markdown delimiters can bypass block parsing.
        if !tailHasMarkup {
            tailHasMarkup = bytes.contains { byte in
                switch byte {
                case 9, 35, 42, 45, 60, 62, 91, 92, 95, 96, 124, 126: return true
                default: return false
                }
            }
        }
        tail += String(decoding: bytes, as: UTF8.self)
    }

    mutating func append(_ delta: String) {
        guard !delta.isEmpty else { return }
        var bytes = delta.utf8[...]
        while let end = bytes.firstIndex(of: 10), sections.count < 250 {
            extend(bytes[...end])
            bytes = bytes[bytes.index(after: end)...]
            let line = String(decoding: tail.utf8.dropFirst(lineStart), as: UTF8.self).trimmed
            lineStart = tail.utf8.count
            let fence = line.hasPrefix("```")
            if fence { inCode.toggle() }
            guard !inCode && (line.isEmpty || fence) else { continue }
            let segment = tail.trimmingCharacters(in: .newlines)
            if !segment.trimmed.isEmpty {
                if plainTail { plainSections.insert(sections.count) }
                sections.append(segment)
            }
            tail = ""
            tailHasMarkup = false
            lineStart = 0
        }
        if !bytes.isEmpty { extend(bytes) }
    }
}
