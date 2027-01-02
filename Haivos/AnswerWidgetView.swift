import SwiftUI
import Charts

struct AnswerWidgetView: View {
    let card: AnswerWidget
    var body: some View {
        switch card.content {
        case .pending:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(card.summary).font(.subheadline).foregroundStyle(Color.quiet)
            }.frame(minHeight: 44)
        case .unavailable:
            Text(verbatim: card.summary).reading().textSelection(.enabled)
        default:
            VStack(alignment: .leading, spacing: 12) {
                switch card.content {
                case .chart(let data): AnswerPlot(data: data)
                case .diagram(let graph): AnswerDiagram(graph: graph)
                case .compare(let table): AnswerComparison(model: table)
                case .calculator(let calculator): AnswerCalculator(model: calculator)
                case .interactive(let program): AnswerProgram(model: program, summary: card.summary)
                default: EmptyView()
                }
            }.font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.sheetSurface, in: RoundedRectangle(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.ink.opacity(0.13), lineWidth: 0.75) }
                .accessibilityElement(children: .contain).accessibilityLabel(card.summary)
                .accessibilityIdentifier("answer-widget-" + card.id)
        }
    }
}

private func displayNumber(_ value: Double, unit: String? = nil, digits: Int = 6) -> String {
    value.formatted(.number.precision(.fractionLength(0...digits))) + (unit.map { " " + $0 } ?? "")
}

private struct AnswerPlot: View {
    let data: AnswerWidget.ChartData
    @State private var selection: Int?
    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 160
    private var ticks: [Int] {
        let n = data.points.count
        return n < 5 ? Array(0..<n) : [0, (n - 1) / 2, n - 1]
    }
    private func color(_ i: Int) -> Color {
        let palette: [Color] = [.blue, .teal, .purple, .orange, .indigo, .gray, .red]
        let index = ["blue", "teal", "purple", "amber", "indigo", "gray", "red"].firstIndex(of: data.tone ?? "")
        return palette[data.tone == "categorical" ? i % 6 : index ?? 0]
    }

    private func labels(_ proxy: ChartProxy, plot: CGRect) -> some View {
        let width = max(1, plot.width / CGFloat(ticks.count))
        return ForEach(ticks, id: \.self) { index in
            if let position = proxy.position(forX: index) {
                let mid = min(plot.width - width / 2, max(width / 2, position))
                Text(verbatim: data.points[index].label)
                    .font(.caption).foregroundStyle(Color.quiet).lineLimit(1)
                    .frame(width: width - 1).position(x: plot.minX + mid, y: plot.maxY + 15)
            }
        }
    }

    @ChartContentBuilder private func mark(_ i: Int) -> some ChartContent {
        let point = data.points[i]
        if data.mode == "bar" {
            BarMark(x: .value("序号", i), y: .value(data.title, point.value), width: .ratio(0.52))
                .cornerRadius(4).foregroundStyle(color(i)).opacity(selection == nil || selection == i ? 1 : 0.45)
                .accessibilityLabel(point.label).accessibilityValue(displayNumber(point.value, unit: data.unit))
        } else {
            LineMark(x: .value("序号", i), y: .value(data.title, point.value))
                .foregroundStyle(color(i)).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .accessibilityLabel(point.label).accessibilityValue(displayNumber(point.value, unit: data.unit))
            if data.points.count <= 12 || selection == i {
                PointMark(x: .value("序号", i), y: .value(data.title, point.value))
                    .foregroundStyle(color(i)).symbolSize(selection == i ? 70 : 30)
            }
        }
    }

    var body: some View {
        Text(verbatim: data.title).font(.body.weight(.semibold))
        let i = min(max(selection ?? (data.points.count - 1), 0), data.points.count - 1)
        let point = data.points[i]
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: point.label).foregroundStyle(Color.quiet)
            Spacer(minLength: 6)
            Text(verbatim: displayNumber(point.value, unit: data.unit)).font(.headline).monospacedDigit()
        }
        Chart {
            ForEach(data.points.indices, id: \.self) { index in mark(index) }
            if selection != nil && data.mode == "line" {
                RuleMark(x: .value("序号", i)).foregroundStyle(Color.subtext.opacity(0.4))
            }
        }.chartXAxis(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame { labels(proxy, plot: geometry[anchor]) }
            }.allowsHitTesting(false)
        }.chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
            .chartXScale(range: .plotDimension(startPadding: 18, endPadding: 18))
            .chartXSelection(value: $selection)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(height: min(height, 210)).padding(.bottom, 26)
    }
}

private struct AnswerDiagram: View {
    let graph: AnswerWidget.Diagram
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expanded = Set<String>()
    private func symbol(_ node: AnswerWidget.Diagram.Node) -> String {
        switch node.kind {
        case "start": "play.circle"
        case "end": node.outcome == "error" ? "xmark.circle" : "checkmark.circle"
        case "decision": "diamond"
        case "database": "cylinder"
        case "cloud": "cloud"
        case "file": "doc"
        case "client": "display"
        case "queue": "list.bullet"
        default: "square.stack"
        }
    }

    var body: some View {
        Text(verbatim: graph.title).font(.body.weight(.semibold))
        ForEach(graph.nodes) { node in
            VStack(alignment: .leading, spacing: 6) {
                let header = Label(node.label, systemImage: symbol(node)).font(.subheadline.weight(.medium))
                if let detail = node.detail {
                    Button {
                        if !expanded.insert(node.id).inserted { expanded.remove(node.id) }
                    } label: {
                        HStack {
                            header
                            Spacer()
                            Image(systemName: "chevron.down").font(.caption.weight(.medium))
                                .rotationEffect(.degrees(expanded.contains(node.id) ? 180 : 0))
                                .animation(reduced ? nil : .easeInOut(duration: 0.18), value: expanded.contains(node.id))
                                .accessibilityHidden(true)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(RowPress())
                    .accessibilityValue(expanded.contains(node.id) ? "已展开" : "已收起")
                    if expanded.contains(node.id) { Text(verbatim: detail).foregroundStyle(Color.quiet) }
                } else { header }
                ForEach(graph.edges.indices.filter { graph.edges[$0].from == node.id }, id: \.self) { i in
                    let edge = graph.edges[i]
                    if let target = graph.nodes.first(where: { $0.id == edge.to }) {
                        HStack(spacing: 7) {
                            Image(systemName: edge.dashed == true ? "arrow.right.dotted" : "arrow.turn.down.right")
                            Text(verbatim: [edge.label, target.label].compactMap { $0 }.joined(separator: " · "))
                        }.font(.footnote).foregroundStyle(Color.quiet).padding(.leading, 6)
                    }
                }
            }
            if node.id != graph.nodes.last?.id { Divider() }
        }
    }
}

private struct AnswerRange: View {
    let field: AnswerWidget.Field
    let value: Double
    let update: (Double) -> Void
    var body: some View {
        if let min = field.min, let max = field.max {
            VStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: field.label)
                    Spacer()
                    Text(verbatim: displayNumber(value, unit: field.unit)).font(.headline).monospacedDigit()
                }
                Slider(value: Binding(get: { value }, set: update), in: min...max, step: field.step ?? 1)
                    .accessibilityLabel(field.label).accessibilityValue(displayNumber(value, unit: field.unit))
                HStack {
                    Text(displayNumber(min))
                    Spacer()
                    Text(displayNumber(max))
                }.font(.caption).foregroundStyle(Color.quiet)
            }
        }
    }
}

private struct AnswerCalculator: View {
    let model: AnswerWidget.Calculator
    @State private var edits: [String: String] = [:]
    private func value(_ field: AnswerWidget.Field) -> Double? {
        guard let text = edits[field.id ?? ""] else { return field.value }
        guard let number = Double(text.replacingOccurrences(of: ",", with: ".")), field.allows(number) else { return nil }
        return number
    }
    private var values: [String: Double] {
        var result = [String: Double]()
        for field in model.fields { result[field.id ?? ""] = value(field) }
        return result
    }
    @ViewBuilder private func control(_ field: AnswerWidget.Field) -> some View {
        let key = field.id ?? ""
        if field.input == "range" {
            AnswerRange(field: field, value: value(field) ?? field.value) { edits[key] = String($0) }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: field.label + (field.unit.map { "（" + $0 + "）" } ?? "")).foregroundStyle(Color.quiet)
                TextField(field.label, text: Binding(get: { edits[key] ?? field.value.formatted(.number.grouping(.never).precision(.fractionLength(0...12))) }, set: { edits[key] = $0 }))
                    .glassInput().keyboardType(.numbersAndPunctuation)
                    .accessibilityIdentifier("answer-field-" + key)
                if value(field) == nil { Text("请检查数值和取值范围").font(.caption).foregroundStyle(Color.quiet) }
            }
        }
    }
    var body: some View {
        ForEach(model.fields, id: \.id) { field in control(field) }
        Divider()
        let current = values
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(model.results.indices, id: \.self) { index in
                    let result = model.results[index]
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: result.label).foregroundStyle(Color.quiet)
                        if current.count == model.fields.count, let number = AnswerFormula.evaluate(result.formula, values: current) {
                            Text(verbatim: displayNumber(number, unit: result.unit, digits: result.digits ?? 2))
                                .font(.title3.weight(.semibold)).monospacedDigit()
                        } else { Text("—") }
                    }
                }
            }
            Spacer()
            AnswerReset { edits.removeAll() }.disabled(edits.isEmpty)
        }
    }
}

private struct AnswerReset: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(IconPress()).accessibilityLabel("恢复初始值").accessibilityIdentifier("answer-reset")
    }
}

private struct AnswerComparison: View {
    let model: AnswerWidget.Comparison
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var order = 0
    @State private var limit: Double?
    @State private var selection: Int?
    @State private var expanded = false

    var body: some View {
        let sorting = model.sort ?? []
        let active = sorting.indices.contains(order) ? sorting[order] : sorting.first
        let rows = model.indices(query: query.trimmed, budget: limit ?? model.budget?.value, order: active)
        if let budget = model.budget {
            AnswerRange(field: budget, value: limit ?? budget.value) { limit = $0 }
        }
        if model.search == true {
            TextField("筛选方案", text: $query).glassInput().autocorrectionDisabled().submitLabel(.search)
        }
        if model.search == true || model.select == true || model.sort != nil || model.budget != nil {
            let stacked = typeSize.isAccessibilitySize
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: 6))
            layout {
                Text("\(rows.count) / \(model.rows.count) 项").font(.caption).foregroundStyle(Color.subtext)
                if !stacked { Spacer(minLength: 4) }
                if let active {
                    Menu {
                        Picker("排序方式", selection: $order) {
                            ForEach(sorting.indices, id: \.self) { index in Text(sorting[index].label).tag(index) }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(verbatim: active.label).lineLimit(stacked ? nil : 1)
                            Image(systemName: "chevron.down").font(.caption)
                        }.font(.footnote.weight(.medium)).frame(minHeight: 44)
                    }.accessibilityLabel("排序方式").accessibilityValue(active.label)
                }
                AnswerReset {
                    query = ""
                    order = 0
                    selection = nil
                    limit = nil
                    expanded = false
                }.disabled(query.isEmpty && order == 0 && selection == nil && limit == nil && !expanded)
            }
        }
        if rows.isEmpty { Text("没有符合条件的选项").foregroundStyle(Color.quiet) }
        // Measure the complete headings and values before using a table.
        // Narrow bubbles and accessibility sizes keep the labeled rows.
        let visible = Array(rows.prefix(expanded ? rows.count : 6))
        if model.select != true && !typeSize.isAccessibilitySize && model.columns.count <= 5 &&
            model.columns.allSatisfy({ $0.label.utf8.count < 80 && ($0.unit?.utf8.count ?? 0) < 32 }) &&
            visible.allSatisfy({ model.rows[$0][0].text.utf8.count < 80 && model.rows[$0].dropFirst().allSatisfy { $0.number != nil && $0.text.utf8.count < 64 } }) && !visible.isEmpty {
            ViewThatFits(in: .horizontal) {
                table(visible).fixedSize()
                cards(visible)
            }
        } else {
            cards(visible)
        }
        if rows.count > 6 {
            Button { expanded.toggle() } label: {
                Text(expanded ? "收起" : "查看全部 \(rows.count) 项")
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
        }
    }

    private func value(_ row: Int, _ column: Int) -> String {
        let unit = model.columns[column].unit ?? ""
        let separator = ["%", "％", "‰"].contains(unit) || unit.isEmpty ? "" : " "
        return model.rows[row][column].text + separator + unit
    }

    private func table(_ visible: [Int]) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 9) {
            GridRow {
                Text(verbatim: model.columns[0].label).foregroundStyle(Color.quiet).gridColumnAlignment(.leading)
                ForEach(1..<model.columns.count, id: \.self) { column in
                    Text(verbatim: model.columns[column].label).foregroundStyle(Color.quiet)
                }
            }.accessibilityAddTraits(.isHeader)
            ForEach(visible, id: \.self) { i in
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    Text(verbatim: model.rows[i][0].text).fontWeight(.medium)
                    ForEach(1..<model.columns.count, id: \.self) { j in
                        Text(verbatim: value(i, j)).monospacedDigit()
                            .accessibilityLabel(model.columns[j].label + " " + value(i, j))
                    }
                }.accessibilityElement(children: .combine)
            }
        }.font(.footnote)
    }

    private func cards(_ visible: [Int]) -> some View {
        VStack(spacing: 0) {
            ForEach(visible, id: \.self) { i in
                if i != visible.first { Divider() }
                if model.select == true {
                    Button { selection = i } label: {
                        row(i, selected: (selection ?? model.selected) == i)
                    }.buttonStyle(RowPress()).accessibilityIdentifier("answer-option-\(i)")
                        .accessibilityAddTraits((selection ?? model.selected) == i ? .isSelected : [])
                } else { row(i, selected: false) }
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ index: Int, selected: Bool) -> some View {
        let cells = model.rows[index]
        return HStack(spacing: 10) {
            if model.select == true {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.ink : Color.subtext)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: cells[0].text).fontWeight(.medium)
                ForEach(1..<cells.count, id: \.self) { i in
                    let column = model.columns[i]
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(verbatim: column.label).foregroundStyle(Color.quiet)
                            Spacer(minLength: 4)
                            Text(verbatim: value(index, i)).monospacedDigit()
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: column.label).foregroundStyle(Color.quiet)
                            Text(verbatim: value(index, i)).monospacedDigit()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.vertical, 10).contentShape(Rectangle())
    }
}

private struct AnswerProgram: View {
    let model: AnswerWidget.Program
    let summary: String
    @State private var opened = false
    @State private var loading = true
    @State private var failed = false
    var body: some View {
        Text(verbatim: model.title).font(.body.weight(.semibold))
        Text(verbatim: summary).foregroundStyle(Color.quiet)
        Button {
            loading = true
            failed = false
            opened = true
        } label: {
            Label("打开交互预览", systemImage: "play.circle").frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(RowPress()).accessibilityIdentifier("answer-preview")
        .task { OfflinePreview.prepareRules() }
        .sheet(isPresented: $opened) {
            NavigationStack {
                ZStack {
                    if failed {
                        ContentUnavailableView {
                            Label("暂时无法打开交互预览", systemImage: "exclamationmark.circle")
                        } description: {
                            Text(verbatim: summary)
                        } actions: {
                            Button("重试") { loading = true; failed = false }
                        }
                    } else {
                        OfflinePreview(kind: .html, source: "", failed: $failed, loading: $loading, program: model)
                            .task(id: loading) {
                                guard loading else { return }
                                do { try await Task.sleep(for: .seconds(45)) } catch { return }
                                if loading { failed = true }
                            }
                        if loading {
                            VStack(spacing: 12) {
                                ProgressView("正在打开离线预览")
                                Text(verbatim: summary).font(.subheadline).foregroundStyle(Color.quiet)
                            }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.paper)
                        }
                    }
                }.navigationTitle(model.title).navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        HeaderControl(placement: .topBarTrailing, text: true) {
                            Button("完成") { opened = false }
                        }
                    }
            }
        }
    }
}
