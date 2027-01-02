import Foundation
import CoreFoundation

// The v1 contract is shared with haivos/web/src/lib/{answerUi,visualModel,visualizationWidgets}.
struct AnswerWidget: Equatable {
    let id: String
    let summary: String
    let content: Content

    enum Content: Equatable {
        case pending, unavailable
        case chart(ChartData), diagram(Diagram), compare(Comparison), calculator(Calculator), interactive(Program)
    }

    struct ChartData: Equatable, Decodable {
        let title, mode: String
        let points: [Point]
        let unit, tone: String?
        let layout: Layout?
        // Layout hints reserve space. They may never clip a returned point.
        var slots: Int { max(points.count, layout?.count ?? 0) }
        var limits: ClosedRange<Double> {
            let lo = min(0, layout?.min ?? 0, points.map(\.value).min() ?? 0)
            let hi = max(0, layout?.max ?? 0, points.map(\.value).max() ?? 0)
            return lo...(hi == lo ? 1 : hi)
        }
        struct Layout: Equatable, Decodable { let count: Int; let min, max: Double }
        struct Point: Equatable, Decodable {
            let label: String
            let value: Double
            init(from decoder: Decoder) throws {
                var values = try decoder.unkeyedContainer()
                label = try values.decode(String.self)
                value = try values.decode(Double.self)
                guard values.isAtEnd, label.valid(24), abs(value) <= 1e15 else { throw Failure("图表数据无效") }
            }
        }
        var valid: Bool {
            if let layout, !(2...60).contains(layout.count) || layout.min > layout.max || abs(layout.min) > 1e15 || abs(layout.max) > 1e15 { return false }
            if let tone, !["blue", "teal", "purple", "amber", "indigo", "gray", "red"].contains(tone),
               mode != "bar" || tone != "categorical" { return false }
            return title.valid(40) && ["line", "bar"].contains(mode) && unit?.valid(12) != false && (2...60).contains(points.count)
        }
    }

    struct Diagram: Equatable, Decodable {
        let type, title: String
        let nodes: [Node]
        let edges: [Edge]
        struct Node: Equatable, Decodable, Identifiable {
            let id, label, kind: String
            let detail, outcome: String?
        }
        struct Edge: Equatable, Decodable {
            let from, to: String
            let label: String?
            let dashed: Bool?
        }
        var valid: Bool {
            guard title.valid(40), (2...16).contains(nodes.count), (1...24).contains(edges.count) else { return false }
            let kinds = type == "flow" ? ["start", "step", "decision", "end"]
                : ["client", "gateway", "service", "database", "cache", "queue", "worker", "cloud", "file"]
            var ids = Set<String>(), used = Set<String>(), pairs = Set<String>()
            for node in nodes {
                guard node.id.identifier(32, first: "[a-zA-Z]"), ids.insert(node.id).inserted,
                      node.label.valid(18), kinds.contains(node.kind), node.detail?.valid(240) != false else { return false }
                if let outcome = node.outcome, node.kind != "end" || !["success", "error"].contains(outcome) { return false }
                if node.kind == "decision" {
                    let exits = edges.filter { $0.from == node.id }
                    guard exits.count >= 2, Set(exits.compactMap { $0.label?.trimmed }).count == exits.count else { return false }
                }
            }
            for edge in edges {
                guard ids.contains(edge.from), ids.contains(edge.to), edge.from != edge.to,
                      pairs.insert(edge.from + ":" + edge.to).inserted, edge.label?.valid(10) != false else { return false }
                used.insert(edge.from)
                used.insert(edge.to)
            }
            return ids == used
        }
    }

    struct Program: Equatable, Decodable {
        let title, html, script: String
    }

    struct Field: Equatable, Decodable {
        let id, input, unit: String?
        let column: Int?
        let label: String
        let value: Double
        let min, max, step: Double?
        var valid: Bool {
            guard label.valid(), unit?.valid() != false, (step ?? 1) > 0, allows(value) else { return false }
            if input == "range" || column != nil {
                guard let min, let max, min < max, (max - min).isFinite,
                      (max - min) / (step ?? 1) <= 1e12 else { return false }
            }
            return true
        }
        func allows(_ x: Double) -> Bool { x.isFinite && x >= (min ?? x) && x <= (max ?? x) }
    }

    struct Calculator: Equatable, Decodable {
        let fields: [Field]
        let results: [Result]
        struct Result: Equatable, Decodable {
            let label, formula: String
            let digits: Int?
            let unit: String?
        }
        var valid: Bool {
            guard (1...16).contains(fields.count), (1...12).contains(results.count) else { return false }
            var values: [String: Double] = [:]
            for field in fields {
                guard let id = field.id, id.identifier(256, first: "[a-zA-Z_]", dash: false), values[id] == nil,
                      ["number", "range"].contains(field.input ?? "number"), field.column == nil, field.valid else { return false }
                values[id] = field.value
            }
            return results.allSatisfy {
                $0.label.valid() && $0.unit?.valid() != false && (0...6).contains($0.digits ?? 2)
                    && AnswerFormula.evaluate($0.formula, values: values) != nil
            }
        }
    }

    struct Comparison: Equatable, Decodable {
        let columns: [Column]
        let rows: [[Cell]]
        let budget: Field?
        let sort: [Sort]?
        let search, select: Bool?
        let selected: Int?
        struct Column: Equatable, Decodable { let label: String; let unit: String? }
        struct Sort: Equatable, Decodable { let column: Int; let direction, label: String }
        struct Cell: Equatable, Decodable {
            let text: String
            let number: Double?
            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let n = try? value.decode(Double.self), n.isFinite {
                    number = n
                    text = n.formatted(.number.precision(.fractionLength(0...6)))
                } else {
                    number = nil
                    text = try value.decode(String.self)
                    guard text.valid() else { throw Failure("空单元格") }
                }
            }
        }
        var valid: Bool {
            guard (2...10).contains(columns.count), (1...100).contains(rows.count),
                  columns.allSatisfy({ $0.label.valid() && $0.unit?.valid() != false }),
                  rows.allSatisfy({ $0.count == columns.count && $0[0].number == nil }) else { return false }
            if let selected, select != true || !rows.indices.contains(selected) { return false }
            if let budget {
                guard let col = budget.column, budget.valid, columns.indices.contains(col),
                      rows.allSatisfy({ $0[col].number != nil }) else { return false }
            }
            if let sort {
                guard (1...10).contains(sort.count) else { return false }
                for order in sort {
                    let col = order.column
                    guard columns.indices.contains(col), order.label.valid(), ["asc", "desc"].contains(order.direction),
                          rows.allSatisfy({ ($0[col].number == nil) == (rows[0][col].number == nil) }) else { return false }
                }
            }
            return true
        }

        var budgetUnit: String? {
            guard let budget, let col = budget.column else { return nil }
            return budget.unit ?? columns[col].unit
        }

        var budgetScale: Double {
            guard let budget, let col = budget.column else { return 0 }
            return max(budget.max ?? 0, rows.compactMap { $0[col].number }.max() ?? 0)
        }

        func remaining(_ index: Int, limit: Double?) -> Double? {
            guard rows.indices.contains(index), let budget, let col = budget.column,
                  let cost = rows[index][col].number else { return nil }
            let left = (limit ?? budget.value) - cost
            return left.isFinite && left >= 0 ? left : nil
        }

        func indices(query: String, budget limit: Double?, order: Sort?) -> [Int] {
            let matches = rows.indices.filter { i in
                if let col = budget?.column, let limit, let n = rows[i][col].number, n > limit { return false }
                return query.isEmpty || rows[i].contains { $0.text.localizedCaseInsensitiveContains(query) }
            }
            guard let order else { return matches }
            return matches.sorted { a, b in
                let x = rows[a][order.column], y = rows[b][order.column]
                if let l = x.number, let r = y.number { return order.direction == "asc" ? l < r : l > r }
                return x.text.localizedStandardCompare(y.text) == (order.direction == "asc" ? .orderedAscending : .orderedDescending)
            }
        }
    }

    static func envelope(_ source: String) -> JSON? {
        guard source.utf16.count <= 36_864, let json = try? JSON(data: Data(source.utf8)),
              json.summary.string.valid(2000) else { return nil }
        return json
    }

    static func parse(_ source: String, closed: Bool, writing: Bool, ids: inout Set<String>) -> Self {
        var summary = "交互内容不完整"
        func fallback() -> Self { Self(id: "", summary: summary, content: .unavailable) }
        if !closed && writing { return Self(id: "", summary: "正在生成交互内容", content: .pending) }
        guard closed, let json = envelope(source) else { return fallback() }
        summary = json.summary.string
        guard json.hasKeys("v id summary widget"), let version = json.v.raw as? NSNumber,
              CFGetTypeID(version) != CFBooleanGetTypeID(), version.doubleValue == 1,
              ids.count < 12, json.id.identifier(64), !ids.contains(json.id), json.widget.raw is Fields,
              let data = try? JSONSerialization.data(withJSONObject: json.widget.raw) else { return fallback() }
        let decoder = JSONDecoder(), item = json.widget
        let content: Content
        do {
            switch item.type.string {
            case "chart":
                let value = try decoder.decode(ChartData.self, from: data)
                guard item.hasKeys("type title points mode tone layout unit"),
                      item.layout.missing || item.layout.hasKeys("count min max"), value.valid else { return fallback() }
                content = .chart(value)
            case "architecture", "flow":
                let value = try decoder.decode(Diagram.self, from: data)
                guard item.hasKeys("type title nodes edges"),
                      item.nodes.items.allSatisfy({ $0.hasKeys("id label kind detail outcome") }),
                      item.edges.items.allSatisfy({ $0.hasKeys("from to label dashed") }), value.valid else { return fallback() }
                content = .diagram(value)
            case "calculator":
                let value = try decoder.decode(Calculator.self, from: data)
                guard item.hasKeys("type fields results"), String(decoding: data, as: UTF8.self).utf16.count <= 32_768,
                      item.fields.items.allSatisfy({ $0.hasKeys("id label input value min max step unit") }),
                      item.results.items.allSatisfy({ $0.hasKeys("label unit digits formula") }), value.valid else { return fallback() }
                content = .calculator(value)
            case "compare":
                let value = try decoder.decode(Comparison.self, from: data)
                guard item.hasKeys("type columns rows sort search select selected budget"),
                      item.columns.items.allSatisfy({ $0.hasKeys("label unit") }),
                      item.sort.items.allSatisfy({ $0.hasKeys("column direction label") }),
                      item.budget.missing || item.budget.hasKeys("column label min max value step unit"),
                      String(decoding: data, as: UTF8.self).utf16.count <= 32_768, value.valid else { return fallback() }
                content = .compare(value)
            case "interactive":
                let value = try decoder.decode(Program.self, from: data)
                guard item.hasKeys("type title html script"), value.title.valid(40), value.html.valid(16000), value.script.valid(12000) else { return fallback() }
                content = .interactive(value)
            default: return fallback()
            }
        } catch { return fallback() }
        ids.insert(json.id)
        return Self(id: json.id, summary: summary, content: content)
    }
}

private extension JSON {
    func hasKeys(_ keys: String) -> Bool {
        guard let object = raw as? Fields else { return false }
        let allowed = Set(keys.components(separatedBy: " "))
        return object.allSatisfy { allowed.contains($0.key) && !($0.value is NSNull) }
    }
}

private extension String {
    func valid(_ limit: Int = 32768) -> Bool { utf16.count <= limit && !trimmed.isEmpty }
    func identifier(_ limit: Int, first: String = "", dash: Bool = true) -> Bool {
        valid(limit) && range(of: "^" + first + "[A-Za-z0-9_" + (dash ? "-" : "") + "]" + (first.isEmpty ? "+" : "*") + "\\z", options: .regularExpression) != nil
    }
}

// A bounded arithmetic grammar. No JavaScript, key paths or NSExpression.
enum AnswerFormula {
    static func evaluate(_ formula: String, values: [String: Double]) -> Double? {
        guard formula.valid(256) else { return nil }
        var rest = formula[...]
        func take(_ symbol: Character) -> Bool {
            rest = rest.drop(while: \.isWhitespace)
            guard rest.first == symbol else { return false }
            rest.removeFirst()
            return true
        }
        func atom() -> Double? {
            if take("+") { return atom() }
            if take("-") { return atom().map { -$0 } }
            if take("(") {
                guard let x = add(), take(")") else { return nil }
                return x
            }
            guard let first = rest.first else { return nil }
            let numeric = first.isNumber || first == "."
            let term = rest.prefix { numeric ? $0.isNumber || $0 == "." : $0.isLetter || $0.isNumber || $0 == "_" }
            guard !term.isEmpty else { return nil }
            rest = rest.dropFirst(term.count)
            return numeric ? Double(term) : values[String(term)]
        }
        func multiply() -> Double? {
            guard var x = atom() else { return nil }
            while true {
                let times = take("*")
                guard times || take("/") else { return x }
                guard let y = atom(), times || y != 0 else { return nil }
                x = times ? x * y : x / y
                guard x.isFinite else { return nil }
            }
        }
        func add() -> Double? {
            guard var x = multiply() else { return nil }
            while true {
                let plus = take("+")
                guard plus || take("-") else { return x }
                guard let y = multiply() else { return nil }
                x = plus ? x + y : x - y
            }
        }
        guard let x = add(), x.isFinite, rest.drop(while: \.isWhitespace).isEmpty else { return nil }
        return x
    }
}
