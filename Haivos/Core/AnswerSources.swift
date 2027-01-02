import Foundation

struct AnswerLink: Equatable, Identifiable {
    let url: URL
    let title: String
    var id: String { url.absoluteString }
    var site: String {
        let host = url.host ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var siteLabel: String {
        switch site {
        case "github.com": "GitHub"
        case "support.apple.com": "Apple 支持"
        case "raw.githubusercontent.com": "GitHub 源码"
        default: site
        }
    }
    var bare: Bool {
        title.isEmpty || title == id || title == id.components(separatedBy: "://").last || title.lowercased() == site
    }
    var shortened: String {
        let label = ([siteLabel] + url.pathComponents.filter { $0 != "/" }.suffix(2)).joined(separator: " / ")
        return label.prefix(49).count > 48 ? siteLabel : label
    }
    static func webURL(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") &&
            url.host?.isEmpty == false && url.user == nil && url.password == nil
    }
    init?(_ address: String, title: String) {
        guard !address.contains(where: \.isWhitespace), let url = URL(string: address), Self.webURL(url) else { return nil }
        self.url = url
        self.title = title.trimmed
    }
}

struct AnswerSources: Equatable {
    private(set) var links: [AnswerLink] = []
    private var seen = Set<String>()
    private(set) var notes = [Note]()
    struct Note: Equatable {
        let label: String
        let incomplete: Bool
        let hasLink: Bool
    }
    var count: Int { links.count + notes.filter { !$0.hasLink }.count }

    private mutating func insert(_ link: AnswerLink) {
        if seen.insert(link.id).inserted { links.append(link) }
    }

    var isEmpty: Bool { links.isEmpty && notes.isEmpty }

    mutating func include(_ other: Self) {
        for link in other.links { insert(link) }
        notes += other.notes
    }

    mutating func merge(_ summary: JSON) {
        for item in summary.sources.items {
            var hasLink = false
            for entry in item.itemsFromPage + [item] {
                if let link = AnswerLink(entry.url.string, title: entry.title.string) {
                    hasLink = true
                    insert(link)
                }
            }
            let incomplete = (!item.status.string.isEmpty && item.status.string != "success")
                || (item.kind.string == "webpage" && (!item.read_complete.flag || item.error_code.string == "partial_read"))
            if !hasLink || incomplete {
                notes.append(Note(label: item.scope.string.or(item.label.string.or("参考来源")), incomplete: incomplete, hasLink: hasLink))
            }
        }
    }

    // Unlike the desktop React renderer we receive raw Markdown, including
    // emphasis around the heading and soft breaks within the same paragraph.
    private static func sourceHeading(_ prefix: String) -> Range<String.Index>? {
        let start = prefix.lastIndex { $0.isNewline || "。！？!?".contains($0) }
            .map { prefix.index(after: $0) } ?? prefix.startIndex
        let label = String(prefix[start...]).trimmed
        guard label.utf8.count <= 80, label.range(
            of: #"(?i)^(?:\*\*|__)?(?:来源|资料来源|数据来源|参考(?:资料|来源|链接|文献)?|sources?|references?)(?:\*\*|__)?\s*[：:]?\s*(?:\*\*|__)?$"#,
            options: .regularExpression) != nil else { return nil }
        return start..<prefix.endIndex
    }

    // Mirror client-protocol/markdownSources.ts. Never move an ordinary link
    // out of a sentence, or interpret the contents of an inline code span.
    mutating func extract(_ text: String) -> String {
        guard text.contains("://") else { return text }
        let tokens = Self.scan(text)
        guard !tokens.isEmpty else { return text }
        var end = text.endIndex
        var first = tokens.count
        var sentenceBreak: Int?
        for i in tokens.indices.reversed() {
            let between = text[tokens[i].range.upperBound..<end]
            if !between.allSatisfy({ $0.isWhitespace || ",，、;；。.·|".contains($0) }) { break }
            if sentenceBreak == nil, tokens.count - first >= 2, between.count > 1, let mark = between.first,
               "。.".contains(mark), between.dropFirst().allSatisfy(\.isWhitespace) { sentenceBreak = first }
            first = i
            end = tokens[i].range.lowerBound
        }
        if first < tokens.count {
            let before = String(text[..<end]).trimmed
            if let heading = Self.sourceHeading(before) {
                for token in tokens[first...] { insert(token.link) }
                return Self.compactInline(String(before[..<heading.lowerBound]).trimmed)
            }
            if let sentenceBreak {
                first = sentenceBreak
                end = tokens[first].range.lowerBound
            }
        }
        let stops = "。！？.!?"
        let prefix = String(text[..<end]).trimmed
        let afterSentence = prefix.last.map { stops.contains($0) } ?? true
        if first < tokens.count && tokens.count - first >= (afterSentence ? 2 : 3) {
            for token in tokens[first...] { insert(token.link) }
            return Self.compactInline(prefix)
        }

        return Self.render(text, tokens: tokens, compactCitations: true)
    }

    static func compactInline(_ text: String) -> String {
        guard text.contains("://") else { return text }
        return render(text, tokens: scan(text), compactCitations: false)
    }

    private static func render(_ text: String, tokens: [Token], compactCitations: Bool) -> String {
        let stops = "。！？.!?"
        var output = ""
        var cursor = text.startIndex
        for (i, token) in tokens.enumerated() {
            let next = i + 1 < tokens.count ? tokens[i + 1].range.lowerBound : text.endIndex
            let before = text[cursor..<token.range.lowerBound]
            let after = text[token.range.upperBound..<next]
            let left = before.last(where: { !$0.isWhitespace })
            let right = after.first(where: { !$0.isWhitespace })
            let wrapped = (left == "(" || left == "（") && (right == ")" || right == "）")
            let isolated = (left.map { stops.contains($0) } ?? (i == 0))
                && after.allSatisfy { $0.isWhitespace || stops.contains($0) }
            output += before
            let citation = compactCitations && (wrapped || isolated)
            let oversized = token.link.title.prefix(49).count > 48
            if citation || token.link.bare || oversized {
                let target = token.link.id
                let name = (citation || (oversized && !token.link.bare) ? token.link.siteLabel : token.link.shortened)
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
                let destination = target.contains("(") || target.contains(")") ? "<" + target + ">" : target
                output += "[\(name)](\(destination))"
            } else {
                output += text[token.range]
            }
            cursor = token.range.upperBound
        }
        output += text[cursor...]
        return output
    }

    private struct Token {
        let link: AnswerLink
        let range: Range<String.Index>
    }

    private static func scan(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var input = text[...]
        var ticks = 0
        var labels: [String.Index] = []
        while let c = input.first {
            let start = input.startIndex
            input.removeFirst()
            if c == "\\" && ticks == 0 { input = input.dropFirst(); continue }
            if c == "`" {
                let run = input.prefix { $0 == c }.count + 1
                input = input.dropFirst(run - 1)
                if ticks == 0 { ticks = run } else if ticks == run { ticks = 0 }
                continue
            }
            if ticks != 0 { continue }
            var title: String, target: String, lower: String.Index
            if c == "[" {
                labels.append(start)
                continue
            } else if c == "]", let open = labels.popLast(), input.first == "(" {
                lower = open
                var rest = input.dropFirst()
                var depth = 1
                var address = ""
                while let next = rest.first, address.utf8.count < 8192 {
                    rest.removeFirst()
                    if next == "\\", let literal = rest.first {
                        address.append(literal)
                        rest.removeFirst()
                        continue
                    }
                    if next == "(" { depth += 1 }
                    if next == ")" { depth -= 1 }
                    if depth == 0 { break }
                    address.append(next)
                }
                guard depth == 0 else { continue }
                input = rest
                if open != text.startIndex && text[text.index(before: open)] == "!" { continue }
                title = String(text[text.index(after: open)..<start])
                guard !title.trimmed.isEmpty else { continue }
                target = address.trimmed
                if target.hasPrefix("<"), let close = target.firstIndex(of: ">") {
                    target = String(target.dropFirst().prefix(upTo: close))
                } else if let space = target.firstIndex(where: \.isWhitespace) {
                    let suffix = String(target[space...]).trimmed
                    guard suffix.hasPrefix("\"") && suffix.hasSuffix("\"") else { continue }
                    target = String(target[..<space])
                }
            } else if c == "<", input.hasPrefix("http"), let close = input.firstIndex(of: ">") {
                lower = start
                target = String(input[..<close])
                title = target
                input = input[close...].dropFirst()
            } else if c == "h", input.hasPrefix("ttps://") || input.hasPrefix("ttp://"),
                      start == text.startIndex || !text[text.index(before: start)].isASCII ||
                          text[text.index(before: start)].isWhitespace || "(:;".contains(text[text.index(before: start)]) {
                lower = start
                var token = text[start...].prefix { !$0.isWhitespace && !"<>「」【】。，、！？；（）".contains($0) }
                // Preserve prose punctuation while retaining balanced path parentheses.
                var excess = token.reduce(0) { $0 + ($1 == ")" ? 1 : $1 == "(" ? -1 : 0) }
                while let last = token.last {
                    if last == ")", excess > 0 { excess -= 1 }
                    else if !",;.!?".contains(last) { break }
                    token = token.dropLast()
                }
                target = String(token)
                title = target
                input = text[token.endIndex...]
            } else { continue }
            guard let link = AnswerLink(target, title: title) else { continue }
            if let previous = tokens.last, previous.range.upperBound > lower { continue }
            tokens.append(Token(link: link, range: lower..<input.startIndex))
        }
        return tokens
    }
}
