import Foundation

// Both the live segmenter and the finished parser must recognize the same fences.
private struct CodeFence {
    let marker: Character
    let length: Int
    let language: String

    init?(_ line: String) {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let count = line.prefix { $0 == first }.count
        guard count >= 3 else { return nil }
        marker = first
        length = count
        language = String(line.dropFirst(count)).trimmed
    }

    static func topLevel(_ raw: String) -> Bool {
        let indent = raw.prefix(while: \.isWhitespace)
        return indent.count < 4 && indent.allSatisfy { $0 == " " }
    }

    func isAnswer(_ raw: String) -> Bool {
        language == "answer-ui" && Self.topLevel(raw) && raw.trimmed == String(repeating: marker, count: length) + language
    }

    func advance(_ lines: [String], index: inout Int, widget: Bool) {
        while index < lines.count {
            let line = lines[index]
            if closes(line.trimmed) && (!widget || Self.topLevel(line)) { break }
            index += 1
        }
    }

    func attachedEnd(_ line: String) -> String? {
        guard let end = line.lastIndex(where: { !$0.isWhitespace }), line[end] == marker else { return nil }
        let body = line[...end]
        let n = body.reversed().prefix { $0 == marker }.count
        guard n >= length, let last = body.dropLast(n).last, !last.isWhitespace, last != "\\" else { return nil }
        return String(body.dropLast(n))
    }

    func closes(_ line: String) -> Bool {
        line.first == marker && line.count >= length && line.allSatisfy { $0 == marker }
    }
}

// Keep Markdown markers and blank lines inside display math out of the block parser.
private struct DisplayMath {
    var open: Bool { end != nil }
    private var end: String?

    mutating func consumes(_ line: String) -> Bool {
        if let closing = end {
            if line.contains(closing) { end = nil }
            return true
        }
        let closing: String
        if line.hasPrefix("$$") { closing = "$$" }
        else if line.hasPrefix("\\[") { closing = "\\]" }
        else { return false }
        if !line.dropFirst(2).contains(closing) { end = closing }
        return true
    }
}

struct ReplyListItem: Equatable {
    let marker: String
    let text: String
    let indent: Int

    init?(_ raw: String) {
        let line = raw.trimmed
        let number = line.prefix { $0.isASCII && $0.isNumber }
        indent = min(4, raw.prefix { $0.isWhitespace }.count / 2)
        let prefix: Int
        if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ") {
            marker = line.hasPrefix("- [ ]") ? "☐" : "☑"
            prefix = 6
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
            marker = ["•", "◦", "▸", "▹"][indent % 4]
            prefix = 2
        } else if (1...9).contains(number.count),
                  line.dropFirst(number.count).hasPrefix(". ") || line.dropFirst(number.count).hasPrefix(") ") {
            marker = String(line.prefix(number.count + 1))
            prefix = number.count + 2
        } else { return nil }
        text = String(line.dropFirst(prefix))
    }
}

struct AnswerContext {
    var sources = AnswerSources()
    var ids = Set<String>()
    private var tones: [[String]: String] = [:]
    private var used = Set<String>()

    // Only earlier charts influence the automatic tone. Reserve red for
    // explicit warnings, and keep the same metric consistent across cards.
    mutating func styled(_ widget: AnswerWidget) -> AnswerWidget {
        guard case .chart(let chart) = widget.content, chart.tone != "categorical" else { return widget }
        let metric = [chart.title, chart.unit ?? ""]
        let palette = ["blue", "teal", "purple", "amber", "indigo", "gray"]
        let tone = chart.tone ?? tones[metric] ?? palette.first { !used.contains($0) } ?? "blue"
        tones[metric] = tone
        used.insert(tone)
        if used.isSuperset(of: palette) { used.removeAll() }
        let colored = AnswerWidget.ChartData(title: chart.title, mode: chart.mode, points: chart.points,
                                            unit: chart.unit, tone: tone, layout: chart.layout)
        return AnswerWidget(id: widget.id, summary: widget.summary, content: .chart(colored))
    }

    static func readable(_ text: String) -> String {
        guard text.contains("answer-ui") else { return text }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var output = [String]()
        var display = DisplayMath()
        var i = 0
        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmed
            i += 1
            guard !display.consumes(line), let fence = CodeFence(line) else {
                output.append(raw)
                continue
            }
            let start = i
            let widget = fence.isAnswer(raw)
            fence.advance(lines, index: &i, widget: widget)
            if widget {
                let body = lines[start..<i].joined(separator: "\n")
                let summary = i < lines.count ? AnswerWidget.envelope(body)?.summary.string : nil
                output.append(summary ?? "交互内容不完整")
            } else {
                output.append(contentsOf: lines[(start - 1)..<min(i + 1, lines.count)])
            }
            i += 1
        }
        return output.joined(separator: "\n")
    }
}

enum ReplyBlock: Equatable {
    enum Boundary {
        case start, heading, paragraph, other

        func spacing(before next: ReplyBlock) -> CGFloat {
            switch (self, next) {
            case (.start, _): 0
            case (_, .heading): 24
            case (.heading, .body), (.heading, .list): 8
            case (.paragraph, .list): 10
            default: 16
            }
        }
    }

    var boundary: Boundary {
        switch self {
        case .heading: .heading
        case .body: .paragraph
        default: .other
        }
    }

    case list([ReplyListItem])
    case body(String)
    case heading(String, Int)
    case quote(String)
    case rule
    case code(String, String)
    case table([[String]])
    case answer(AnswerWidget)

    fileprivate static func cells(_ row: String) -> [String] {
        var row = row.trimmed
        if row.first == "|" { row.removeFirst() }
        var result = [String]()
        var cell = ""
        var escaped = false
        var inSpan = false
        for char in row {
            if char == "|" && !escaped && !inSpan {
                result.append(cell.trimmed)
                cell = ""
            } else {
                if char == "`" && !escaped { inSpan.toggle() }
                if char == "|" && escaped { cell.removeLast() }
                cell.append(char)
            }
            escaped = char == "\\" && !escaped
        }
        if !cell.isEmpty || row.last != "|" { result.append(cell.trimmed) }
        return result
    }

    static func split(_ input: String) -> [Self] {
        var context = AnswerContext()
        return project(input, context: &context, assistant: false)
    }

    static func project(_ input: String, context: inout AnswerContext, assistant: Bool = true,
                        writing: Bool = false) -> [Self] {
        guard input.utf8.count <= 150_000 else {
            return [.body(assistant ? AnswerContext.readable(input) : input)]
        }
        let lines = input.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var output = [Self]()
        var paragraph = [String]()
        var display = DisplayMath()
        var i = 0
        func flush() {
            if !paragraph.isEmpty {
                let text = paragraph.joined(separator: "\n")
                let value = assistant ? context.sources.extract(text) : text
                if !value.isEmpty { output.append(.body(value)) }
                paragraph.removeAll(keepingCapacity: true)
            }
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
                let rest = lines[i...].joined(separator: "\n")
                output.append(.body(assistant ? AnswerContext.readable(rest) : rest))
                break
            }
            let raw = lines[i]
            let line = raw.trimmed
            i += 1
            if display.consumes(line) {
                paragraph.append(raw)
                continue
            }
            if line.isEmpty {
                flush()
                continue
            }
            if let fence = CodeFence(line) {
                flush()
                let start = i
                let widget = assistant && fence.isAnswer(raw)
                fence.advance(lines, index: &i, widget: widget)
                // Only repair unclosed historical code. A valid closing line
                // makes earlier marker suffixes literal, even in examples.
                if !writing && !widget && i == lines.count,
                   let attached = (start..<i).first(where: { fence.attachedEnd(lines[$0]) != nil }),
                   let last = fence.attachedEnd(lines[attached]) {
                    let code = (lines[start..<attached] + [last]).joined(separator: "\n")
                    output.append(.code(fence.language, code))
                    i = attached + 1
                    continue
                }
                let value = lines[start..<i].joined(separator: "\n")
                if widget {
                    let card = AnswerWidget.parse(value, closed: i < lines.count, writing: writing, ids: &context.ids)
                    output.append(.answer(context.styled(card)))
                } else {
                    output.append(.code(fence.language, value))
                }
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
            } else if let first = ReplyListItem(raw) {
                flush()
                var items = [first]
                while i < lines.count, let next = ReplyListItem(lines[i]) {
                    items.append(next)
                    i += 1
                }
                output.append(.list(items))
            } else {
                paragraph.append(raw)
            }
        }
        flush()
        return output
    }
}

// Repair only the last displayed line. The original Markdown stays available
// for history, copying and subsequent deltas.
enum StreamingInline {
    // The same boundary is used for complete citations and partial destinations.
    static func destinationEnd(_ source: Substring) -> String.Index? {
        var depth = 1
        var quoted: Character?
        var escaped = false, space = false
        for index in source.indices {
            let c = source[index]
            if escaped { escaped = false; continue }
            if c == "\\" { escaped = true; continue }
            if let closing = quoted {
                if c == closing { quoted = nil }
            } else if c == "<" { quoted = ">" }
            else if space && (c == "\"" || c == "'") { quoted = c }
            else if c == "(" { depth += 1 }
            else if c == ")" {
                depth -= 1
                if depth == 0 { return index }
            }
            space = c.isWhitespace
        }
        return nil
    }

    static func display(_ line: Substring) -> String {
        guard !line.hasPrefix("    "), line.first != "\t", !line.hasPrefix("$$"),
              !line.hasPrefix("\\["), !line.hasPrefix("> ```"), !line.hasPrefix("> ~~~"),
              !line.hasPrefix("[") || !line.contains("]: ") else { return String(line) }
        var input = line
        var brackets: [String.Index] = []
        var markers: [String] = []
        var ticks = 0
        var end = line.endIndex
        var label: Range<String.Index>?
        var math = false
        func pending(_ open: String.Index, _ close: String.Index) {
            let image = open > line.startIndex && line[line.index(before: open)] == "!"
            end = image ? line.index(before: open) : open
            if !image { label = line.index(after: open)..<close }
        }
        while let c = input.first {
            let start = input.startIndex
            input.removeFirst()
            if c == "\\" && ticks == 0 { input = input.dropFirst(); continue }
            if c == "$" && input.first == "$" && ticks == 0 { input.removeFirst(); math.toggle(); continue }
            if math { continue }
            if c == "`" {
                let n = input.prefix { $0 == c }.count + 1
                input = input.dropFirst(n - 1)
                if ticks == n { ticks = 0 }
                else if ticks == 0 {
                    if input.isEmpty { end = start; break }
                    ticks = n
                }
                continue
            }
            if ticks != 0 { continue }
            if c == "<", let close = input.firstIndex(of: ">") {
                input = input[close...].dropFirst()
                continue
            }
            if c == "\u{e200}" {
                let prefix = "filecite\u{e202}"
                if prefix.hasPrefix(input) || (input.hasPrefix(prefix) && !input.contains("\u{e201}")) {
                    end = start
                    break
                }
            }
            if c == "[" { brackets.append(start); continue }
            if c == "]", let open = brackets.popLast() {
                if input.isEmpty { pending(open, start); break }
                if input.first == "(" {
                    guard let close = destinationEnd(input.dropFirst()) else { pending(open, start); break }
                    input = input[close...].dropFirst()
                }
                continue
            }
            guard c == "*" || c == "_" || c == "~" else { continue }
            let n = input.prefix { $0 == c }.count + 1
            input = input.dropFirst(n - 1)
            guard c == "~" ? n == 2 : n <= 3 else { continue }
            let before = start == line.startIndex ? nil : line[line.index(before: start)]
            if c == "_", let before, let after = input.first,
               before.isLetter || before.isNumber, after.isLetter || after.isNumber { continue }
            var count = n
            if before?.isWhitespace == false {
                while let last = markers.last, last.first == c, count > 0 {
                    if count < last.count {
                        if input.isEmpty { end = start }
                        count = 0
                    } else {
                        count -= last.count
                        markers.removeLast()
                    }
                }
            }
            if count > 0, input.first?.isWhitespace == false {
                markers.append(String(repeating: c, count: count))
            } else if count > 0, input.isEmpty, before?.isWhitespace != false {
                end = start
            }
        }
        if end == line.endIndex, let open = brackets.first { pending(open, end) }
        var result = String(line[..<end])
        if let label { result += line[label] }
        guard !math else { return result }
        if ticks > 0 { result += String(repeating: "`", count: ticks) }
        if !markers.isEmpty {
            let cut = result.lastIndex(where: { !$0.isWhitespace }).map { result.index(after: $0) } ?? result.startIndex
            result.insert(contentsOf: markers.reversed().joined(), at: cut)
        }
        return result
    }
}

/// Cloud events already carry deltas. Scan only the new UTF-8 bytes and keep
/// complete paragraphs immutable, even across pauses or reconnects.
struct StreamingReply {
    private(set) var sections = [String]()
    private(set) var tail = ""
    private var plainSections = Set<Int>()
    private(set) var context = AnswerContext()
    private(set) var prepared = [Int: [ReplyBlock]]()
    private var pendingPrefix: String?
    private var boundaries = [ReplyBlock.Boundary]()

    func boundary(before index: Int) -> ReplyBlock.Boundary {
        guard index > 0 else { return .start }
        return boundaries[index - 1]
    }
    private var tailHasMarkup = false
    private var lineStart = 0
    private var fence: CodeFence?
    private var codeStart: Int?

    // Only a single, still-open code fence at the start of the tail can
    // bypass the block parser. A partial closing marker can turn into code
    // again on the next keystroke.
    fileprivate func openCode(_ text: String) -> ReplyBlock? {
        guard let start = codeStart, let fence, text.utf8.count >= start,
              text.utf8.count <= 150_000, !text.utf8.contains(13) else { return nil }
        if text.utf8.count >= lineStart {
            let last = String(decoding: text.utf8.dropFirst(lineStart), as: UTF8.self)
            if fence.closes(last.trimmed) { return nil }
        }
        return .code(fence.language, String(decoding: text.utf8.dropFirst(start), as: UTF8.self))
    }
    private var display = DisplayMath()
    private var snapshot: String?

    // Havi can replace a partially rendered snapshot rather than append a delta.
    mutating func update(_ text: String) {
        if let snapshot, text.utf8.starts(with: snapshot.utf8) {
            append(String(decoding: text.utf8.dropFirst(snapshot.utf8.count), as: UTF8.self))
        } else {
            self = Self()
            append(text)
        }
        snapshot = text
    }

    // A paragraph keeps its index as it moves from the writing edge to history.
    var visibleCount: Int { sections.count + (tail.isEmpty ? 0 : 1) }

    func paragraph(_ index: Int) -> String {
        if index < sections.count { return sections[index] }
        if plainTail && tail.last?.isNewline == true { return String(tail.dropLast()) }
        guard !plainTail, fence == nil, tail.utf8.count < 32_768 else { return tail }
        // Repair only the current line, never the source used by copy, replay or storage.
        let text = tail.last?.isNewline == true ? String(tail.dropLast()) : tail
        let start = text.lastIndex(where: { $0.isNewline }).map { text.index(after: $0) } ?? text.startIndex
        let line = text[start...]
        if CodeFence(String(line).trimmed) != nil { return text }
        guard !display.open else { return text }
        let repaired = StreamingInline.display(line)
        return repaired == line ? text : String(text[..<start]) + repaired
    }

    // While a widget is still being delivered, its growing JSON payload
    // cannot affect the rendered view. Keep only the opening fence on screen.
    var projectedTail: String {
        if let pendingPrefix {
            guard let fence, tail.last == fence.marker || tail.last?.isWhitespace == true else { return pendingPrefix }
            let line = String(decoding: tail.utf8.dropFirst(lineStart), as: UTF8.self)
            if !fence.closes(line.trimmed) || !CodeFence.topLevel(line) { return pendingPrefix }
        }
        return paragraph(sections.count)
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
                case 9, 35, 36, 58, 238, 41, 42, 43, 45, 46, 60, 62, 91, 92, 95, 96, 124, 126: return true
                default: return false
                }
            }
        }
        tail += String(decoding: bytes, as: UTF8.self)
    }

    mutating func append(_ delta: String) {
        guard !delta.isEmpty else { return }
        // A directly appended delta invalidates the last whole-text baseline.
        snapshot = nil
        var bytes = delta.utf8[...]
        while let end = bytes.firstIndex(of: 10), sections.count < 250 {
            extend(bytes[...end])
            bytes = bytes[bytes.index(after: end)...]
            let raw = String(decoding: tail.utf8.dropFirst(lineStart), as: UTF8.self).trimmingCharacters(in: .newlines)
            let line = raw.trimmed
            lineStart = tail.utf8.count
            if let current = fence {
                guard current.closes(line), pendingPrefix == nil || CodeFence.topLevel(raw) else { continue }
                pendingPrefix = nil
                codeStart = nil
                fence = nil
            } else if display.consumes(line) {
                continue
            } else if let opening = CodeFence(line) {
                if opening.isAnswer(raw) { pendingPrefix = tail }
                else if lineStart == raw.utf8.count + 1 { codeStart = lineStart }
                fence = opening
                continue
            } else if !line.isEmpty {
                continue
            }
            let segment = tail.trimmingCharacters(in: .newlines)
            if !segment.trimmed.isEmpty {
                // Classify a sealed segment once. Never reparse the transcript
                // to find the predecessor of the currently streaming block.
                if plainTail {
                    plainSections.insert(sections.count)
                    boundaries.append(.paragraph)
                } else {
                    let blocks = ReplyBlock.project(segment, context: &context)
                    prepared[sections.count] = blocks
                    boundaries.append(blocks.last?.boundary ?? boundaries.last ?? .start)
                }
                sections.append(segment)
            }
            tail = ""
            tailHasMarkup = false
            lineStart = 0
        }
        if !bytes.isEmpty { extend(bytes) }
    }
}

// Highlight common tokens only in explicitly tagged source. Unknown languages
// and large output stay verbatim. Ranges refer to the original UTF-16 buffer.
enum CodeToken: Int {
    case comment = 1, literal, keyword, number

    private static let pattern = #"(?m)(//[^\n]*|/\*[\s\S]*?\*/)|("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|\b(as|async|await|break|case|catch|class|const|continue|def|do|else|enum|export|false|for|from|func|function|guard|if|import|in|interface|let|new|nil|null|private|public|return|static|struct|switch|throw|true|try|type|var|while|yield)\b|\b(\d+(?:\.\d+)?)\b"#
    private static let standard = try? NSRegularExpression(pattern: pattern)
    private static let python = try? NSRegularExpression(
        pattern: pattern.replacingOccurrences(of: #"//[^\n]*|/\*[\s\S]*?\*/"#, with: #"#[^\n]*"#)
            .replacingOccurrences(of: "nil|null", with: "None|True|False|elif|except|lambda|with"))

    private static let sql = try? NSRegularExpression(
        pattern: #"(?im)(--[^\n]*|/\*[\s\S]*?\*/)|('(?:''|[^'])*'|"[^"]*")|\b(select|as|distinct|from|where|and|or|in|is|not|null|case|when|then|else|end|join|left|right|inner|outer|on|having|group|by|order|desc|asc|limit|offset|update|set|insert|into|values|delete|create|table|with|union|all|count|sum)\b|\b(\d+(?:\.\d+)?)\b"#)
    private static let shell = try? NSRegularExpression(
        pattern: #"(?m)(#[^\n]*)|("(?:\\.|[^"\\\n])*"|'[^'\n]*')|\b(if|then|elif|else|fi|for|while|do|done|case|esac|in|function|return|export|echo|cd|exit|local|set)\b|\b(\d+)\b"#)
    private static let markup = try? NSRegularExpression(
        pattern: #"(<!--[\s\S]*?-->)|("[^"]*"|'[^']*')|(</?[\w:-]+|/?>)|\b(\d+)\b"#)
    private static let css = try? NSRegularExpression(
        pattern: #"(/\*[\s\S]*?\*/)|("[^"]*"|'[^']*')|([\w-]+(?=\s*:))|(#[a-fA-F0-9]{3,8}\b|\b\d+(?:\.\d+)?(?:px|em|rem|vh|vw|%)?)"#)

    static let byteLimit = 32_768
    static func ranges(in text: String, language: String) -> [(CodeToken, NSRange)] {
        guard text.utf8.count <= byteLimit else { return [] }
        let regex: NSRegularExpression?
        switch language.lowercased().split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? "" {
        case "sql", "sqlite", "postgresql": regex = sql
        case "bash", "sh", "zsh", "shell": regex = shell
        case "html", "xml", "svg", "xhtml": regex = markup
        case "css": regex = css
        case "py", "python": regex = python
        case "swift", "kotlin", "java", "js", "javascript", "ts", "typescript", "tsx", "jsx", "mjs", "cjs", "react", "c", "cpp", "go", "rust", "json":
            regex = standard
        default: return []
        }
        return regex?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            for i in 1..<match.numberOfRanges where match.range(at: i).location != NSNotFound {
                if let token = CodeToken(rawValue: i) { return (token, match.range(at: i)) }
            }
            return nil
        } ?? []
    }
}

// A projection and its section boundaries must come from the same snapshot.
// Keep the last complete frame visible while a newer rich tail is parsed.
struct ReplyFrame {
    let reply: StreamingReply
    let text: String
    let blocks: [ReplyBlock]?
    let sources: AnswerSources

    init(_ reply: StreamingReply, previous: Self? = nil) {
        self.reply = reply
        var context = reply.context
        text = reply.projectedTail
        if let previous, previous.text == text, previous.reply.sections == reply.sections,
           previous.reply.plainTail == reply.plainTail {
            // Hidden widget payloads and partial link destinations need no reparse.
            blocks = previous.blocks
            sources = previous.sources
            return
        }
        if reply.plainTail {
            blocks = nil
        } else if let code = reply.openCode(text) {
            blocks = [code]
        } else if let previous, previous.reply.sections.count == reply.sections.count,
                  previous.sources == context.sources,
                  let extended = previous.extendingRows(to: text) {
            blocks = [extended]
        } else {
            blocks = ReplyBlock.project(text, context: &context, writing: true)
        }
        sources = context.sources
    }

    // Reparse the last (possibly repaired) row and any new rows. Use the full
    // parser for a changed prefix, mixed blocks, new syntax or an incomplete row.
    private func extendingRows(to next: String) -> ReplyBlock? {
        guard let blocks, blocks.count == 1, next.utf8.count <= 150_000,
              let newline = text.utf8.lastIndex(of: 10) else { return nil }
        let prefix = text.utf8[...newline]
        guard next.utf8.starts(with: prefix),
              !text.utf8.dropFirst(prefix.count).allSatisfy({ $0 == 32 || $0 == 9 || $0 == 13 }) else { return nil }
        let rest = String(decoding: next.utf8.dropFirst(prefix.count), as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        switch blocks[0] {
        case .list(var items) where items.count >= 2:
            items.removeLast()
            for raw in rest {
                guard let item = ReplyListItem(raw) else { return nil }
                items.append(item)
            }
            return .list(items)
        case .table(var rows) where rows.count >= 2:
            rows.removeLast()
            for raw in rest {
                guard rows.count < 80, raw.contains("|") else { return nil }
                let cells = ReplyBlock.cells(raw)
                guard cells.count == rows[0].count else { return nil }
                rows.append(cells)
            }
            return .table(rows)
        default: return nil
        }
    }

    @concurrent static func prepare(snapshot: String, previous: Self?) async -> Self {
        var reply = previous?.reply ?? StreamingReply()
        reply.update(snapshot)
        return Self(reply, previous: previous)
    }

    @concurrent static func prepare(_ reply: StreamingReply, previous: Self? = nil) async -> Self {
        Self(reply, previous: previous)
    }
}
