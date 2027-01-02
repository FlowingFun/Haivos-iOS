import SwiftUI

// Completed paragraphs remain equatable while the live edge changes.
struct FormattedReply: View, Equatable {
    let source: String
    var plain = false
    var preceding: ReplyBlock.Boundary = .start
    var writing = false
    var prepared: [ReplyBlock]?
    var assistantSources: AnswerSources?

    var body: some View { ReplyContent(reply: self) }
}

private struct ReplyContent: View {
    let reply: FormattedReply
    var preferences = ReadingPreferences()

    private func gap(_ previous: ReplyBlock.Boundary, _ next: ReplyBlock, type: ReplyTypography) -> CGFloat {
        if case .paragraph = previous, case .body = next { return 15 * type.spaceScale }
        return previous.spacing(before: next) * type.spaceScale
    }

    private func projection() -> ([ReplyBlock], AnswerSources?) {
        if let blocks = reply.prepared { return (blocks, nil) }
        guard let metadata = reply.assistantSources else { return (ReplyBlock.split(reply.source), nil) }
        var context = AnswerContext()
        let blocks = ReplyBlock.project(reply.source, context: &context, writing: reply.writing)
        context.sources.include(metadata)
        return (blocks, context.sources)
    }

    var body: some View {
        let type = preferences.typography
        let source = reply.source
        let writing = reply.writing
        let preceding = reply.preceding
        if reply.plain {
            Text(verbatim: source).modifier(type.textStyle()).textSelection(.enabled)
                .padding(.top, gap(preceding, .body(source), type: type))
        } else {
            let (blocks, sources) = projection()
            VStack(alignment: .leading, spacing: 0) {
                ForEach(blocks.indices, id: \.self) { index in
                    let previous = index == 0 ? preceding : blocks[index - 1].boundary
                    ReplyBlockView(block: blocks[index], writing: writing, type: type).equatable()
                        .padding(.top, gap(previous, blocks[index], type: type))
                }
                if let sources, !sources.isEmpty {
                    References(sources: sources).padding(.top, blocks.isEmpty ? 0 : 12)
                }
            }.textSelection(.enabled)
        }
    }
}

private struct ReplyBlockView: View, Equatable {
    let block: ReplyBlock
    let writing: Bool

    let type: ReplyTypography

    private func inline(_ value: String, compact: Bool = true, level: Int = 0, cell: Bool = false, bold: Bool = false) -> some View {
        ReplyInline(source: value, compact: compact, level: level, cell: cell, bold: bold, type: type).equatable()
    }

    @ViewBuilder var body: some View {
        switch block {
        case .body(let value):
            inline(value, compact: false).fixedSize(horizontal: false, vertical: true)
        case .heading(let value, let level):
            inline(value, level: level).accessibilityAddTraits(.isHeader)
        case .list(let items):
            VStack(alignment: .leading, spacing: (type.havi ? 4 : 8) * type.spaceScale) {
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: item.marker).modifier(type.textStyle()).frame(minWidth: type.body, alignment: .trailing)
                        inline(item.text)
                    }.padding(.leading, CGFloat(item.indent) * 16)
                        .accessibilityElement(children: .combine)
                }
            }
        case .quote(let value):
            inline(value).foregroundStyle(Color.quiet).padding(.leading, 12).overlay(alignment: .leading) {
                Capsule().fill(Color.ink.opacity(0.2)).frame(width: 3)
            }
        case .rule: Rectangle().fill(Color.ink.opacity(0.14)).frame(height: 1)
        case .answer(let card):
            AnswerWidgetView(card: card).id(card.id).textSelection(.disabled)
        case .code(let language, let value):
            ReplyCode(language: language, value: value, writing: writing)
        case .table(let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            ForEach(rows[row].indices, id: \.self) { col in
                                inline(rows[row][col], cell: true, bold: row == 0)
                                    .accessibilityAddTraits(row == 0 ? .isHeader : [])
                                    .frame(maxWidth: 240 * type.spaceScale, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 12).padding(.vertical, 10)
                            }
                        }
                        Rectangle().fill(Color.ink.opacity(row == 0 ? 0.22 : 0.11))
                            .frame(height: row == 0 ? 1 : 0.5).gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
        }
    }
}

private struct ReplyCode: View {
    let language: String
    let value: String

    let writing: Bool
    let preview: PreviewLanguage?
    @State private var collapsed = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var headerOffset: CGFloat = 0
    @ScaledMetric(relativeTo: .caption) private var labelSize: CGFloat = 12
    @ScaledMetric(relativeTo: .caption) private var labelLine: CGFloat = 16
    @State private var headerHeight: CGFloat = 52
    @State private var viewer: CodeViewerInput?
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(language: String, value: String, writing: Bool) {
        self.language = language
        self.value = value
        self.writing = writing
        // Sticky-header offsets change on every scroll frame. Classify once
        // when the fence changes, outside the offset-driven view body.
        preview = writing ? nil : PreviewLanguage(tag: language, code: value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    withAnimation(reduced ? nil : .snappy(duration: 0.2)) { collapsed.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right").font(.caption2)
                            .rotationEffect(.degrees(collapsed ? 0 : 90))
                        Text(verbatim: language.or("代码")).font(.system(size: labelSize, weight: .medium))
                            .tracking(0.2).lineLimit(1).frame(minHeight: labelLine)
                    }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(RowPress()).accessibilityLabel((collapsed ? "展开" : "折叠") + language.or("代码"))
                Spacer(minLength: 0)
                if let preview {
                    Button {
                        viewer = CodeViewerInput(language: language, source: value, kind: preview, showPreview: true)
                    } label: {
                        Image(systemName: "play").frame(width: typeSize.isAccessibilitySize ? 44 : 32, height: 44)
                    }.accessibilityLabel("预览代码")
                }
                Button {
                    viewer = CodeViewerInput(language: language, source: value, kind: preview, showPreview: false)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: typeSize.isAccessibilitySize ? 44 : 32, height: 44)
                }.accessibilityLabel("全屏查看代码")
                CopyControl(value: value, label: "复制代码", compact: true)
            }.font(.system(size: 16)).foregroundStyle(Color.quiet).buttonStyle(TranscriptActionStyle())
                .frame(minHeight: 52).padding(.leading, 16).padding(.trailing, 8)
                .background(Color.panel)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                .offset(y: collapsed ? 0 : headerOffset).zIndex(1)
            if !collapsed {
                ScrollView(.horizontal) {
                    ReplySourceText(language: language, value: value, writing: writing).equatable()
                        .padding(.horizontal, 16).padding(.bottom, 16)
                }.transition(reduced ? .identity : .opacity)
            }
        }.background(Color.panel)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .onGeometryChange(for: CGFloat.self) { proxy in
                guard let bounds = proxy.bounds(of: .scrollView(axis: .vertical)) else { return 0 }
                return max(0, min(bounds.minY, proxy.size.height - headerHeight)).rounded()
            } action: { headerOffset = $0 }
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(Color.ink.opacity(0.09), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .fullScreenCover(item: $viewer) { CodeViewer(input: $0) }
    }
}

private struct ReplySourceText: View, Equatable {
    let language: String
    let value: String
    var writing = false
    var wrap = false

    var body: some View {
        Group {
            // Keep the fence monochrome until sealed instead of flashing
            // between plain and highlighted runs on every delta.
            if writing || value.utf8.count > CodeToken.byteLimit {
                Text(verbatim: value)
            } else {
                HighlightedSource(source: self)
            }
        }.reading(code: true).fixedSize(horizontal: !wrap, vertical: true).textSelection(.enabled)
    }
}

private struct HighlightedSource: View {
    let source: ReplySourceText
    @State private var rendered: ReplySourceText?
    @State private var styled: Text?

    var body: some View {
        Group {
            if rendered == source, let styled { styled }
            else { Text(verbatim: source.value) }
        }
        .task(id: source) {
            guard rendered != source else { return }
            let value = source.value
            let language = source.language
            if value.utf8.count > 4096 {
                // Avoid a regex pass for each partial update of a large fence.
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
            let spans = await Task.detached(priority: .userInitiated) {
                CodeToken.ranges(in: value, language: language)
            }.value
            guard !Task.isCancelled else { return }
            styled = highlighted(value, spans)
            rendered = source
        }
    }

    private func highlighted(_ value: String, _ spans: [(CodeToken, NSRange)]) -> Text {
        guard !spans.isEmpty else { return Text(verbatim: value) }
        let text = NSMutableAttributedString(string: value)
        // Reuse one dynamic color per token kind across the entire block.
        let comment = UIColor(Color.quiet)
        let literal = UIColor(Color.adaptive(0x136747, 0x8cdbb1))
        let keyword = UIColor(Color.adaptive(0x823698, 0xe9a3fd))
        let number = UIColor(Color.adaptive(0x145aaa, 0x93c4ff))
        text.beginEditing()
        for (token, range) in spans {
            let color: UIColor
            switch token {
            case .comment: color = comment
            case .literal: color = literal
            case .keyword: color = keyword
            case .number: color = number
            }
            text.addAttribute(.foregroundColor, value: color, range: range)
        }
        text.endEditing()
        return Text(AttributedString(text))
    }

}

private struct CodeViewerInput: Identifiable {
    let id = UUID()
    let language: String
    let source: String
    let kind: PreviewLanguage?
    let showPreview: Bool
}

private struct CodeViewer: View {
    let input: CodeViewerInput
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var narrow = false
    private var separatePicker: Bool { narrow || typeSize.isAccessibilitySize }

    private var modePicker: some View {
        Picker("查看方式", selection: $preview) {
            Text("代码").tag(false)
            Text("预览").tag(true)
        }.pickerStyle(.segmented).frame(maxWidth: 250, minHeight: 44)
    }

    @State private var preview: Bool
    @State private var launched: Bool
    @State private var openedSource: Bool
    @State private var wrap = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var failed = false
    @State private var revision = 0
    @State private var loading = true

    init(input: CodeViewerInput) {
        self.input = input
        _preview = State(initialValue: input.showPreview)
        _launched = State(initialValue: input.showPreview)
        _openedSource = State(initialValue: !input.showPreview)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: ControlMetrics.hit, height: ControlMetrics.hit)
                }.accessibilityLabel("关闭")
                if input.kind != nil && !separatePicker {
                    modePicker
                } else {
                    Text(verbatim: input.language.or("代码")).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !preview {
                    Button {
                        wrap.toggle()
                    } label: {
                        Image(systemName: wrap ? "arrow.left.and.right" : "return")
                            .frame(width: ControlMetrics.hit, height: ControlMetrics.hit)
                    }.accessibilityLabel(wrap ? "关闭自动换行" : "开启自动换行")
                } else if input.kind != nil {
                    Button {
                        failed = false
                        loading = true
                        revision += 1
                    } label: {
                        Image(systemName: "arrow.clockwise").frame(width: ControlMetrics.hit, height: ControlMetrics.hit)
                    }.accessibilityLabel("重新运行")
                        .opacity(preview ? 1 : 0).disabled(!preview).accessibilityHidden(!preview)
                }
                CopyControl(value: input.source, label: "复制代码")
            }.buttonStyle(IconPress()).padding(.horizontal, 6)
                .glassPanel(24).padding(.horizontal, 12).padding(.vertical, 4)
                .onGeometryChange(for: Bool.self) { $0.size.width < 360 } action: { narrow = $0 }
            if separatePicker && input.kind != nil { modePicker.padding(.bottom, 4) }
            Divider()
            ZStack(alignment: .topLeading) {
                if openedSource || !preview {
                    ScrollView(wrap ? .vertical : [.vertical, .horizontal]) {
                        ReplySourceText(language: input.language, value: input.source, wrap: wrap).equatable().padding(16)
                    }.opacity(preview ? 0 : 1).allowsHitTesting(!preview).accessibilityHidden(preview)
                }
                if launched || preview, let kind = input.kind {
                    Group {
                        if failed {
                            ContentUnavailableView("预览中断", systemImage: "exclamationmark.triangle",
                                description: Text("可重新运行或切回代码查看原文。"))
                        } else {
                            OfflinePreview(kind: kind, source: input.source, failed: $failed, loading: $loading)
                                .id(revision)
                                .overlay {
                                    if loading { ProgressView().accessibilityLabel("正在准备预览").allowsHitTesting(false) }
                                }
                        }
                    }.opacity(preview ? 1 : 0).allowsHitTesting(preview).accessibilityHidden(!preview)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .animation(reduced ? nil : .easeOut(duration: 0.15), value: preview)
            if preview {
                Divider()
                Label("离线预览 · 已限制外部资源", systemImage: "lock")
                    .font(.caption).foregroundStyle(Color.quiet).padding(8)
            }
        }.background(Color.paper)
            .onChange(of: preview) {
                if preview { launched = true } else { openedSource = true }
            }
    }
}

// A growing list or table invalidates its block, but the finished cells keep
// their parsed attributed strings and formula views.
private struct ReplyInline: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.source == rhs.source && lhs.compact == rhs.compact && lhs.level == rhs.level &&
            lhs.cell == rhs.cell && lhs.bold == rhs.bold && lhs.type == rhs.type
    }
    @Environment(\.projectLinks) private var projectLinks
    let source: String
    let compact: Bool
    let level: Int
    let cell: Bool
    let bold: Bool
    let type: ReplyTypography
    @ViewBuilder var body: some View {
        let value = compact ? AnswerSources.compactInline(source) : source
        if ReplyFormula.needsTypesetting(value) {
            FormulaText(text: value, level: level, cell: cell, bold: bold, type: type)
        } else {
            markdown(value, points: type.size(level: level, cell: cell))
                .modifier(type.textStyle(level: level, cell: cell, bold: bold))
        }
    }

    private func markdown(_ value: String, points: CGFloat) -> Text {
        guard value.utf8.count <= 100_000,
              var parsed = try? AttributedString(
                markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        else { return Text(verbatim: value) }
        if value.contains("filecite") {
            // Work on parsed text so code spans and existing links stay literal.
            for run in parsed.runs.reversed() where run.link == nil && run.inlinePresentationIntent?.contains(.code) != true {
                let raw = String(parsed[run.range].characters)
                for match in raw.matches(of: #/filecite([^\n]+)/#).reversed() {
                    let target = String(match.1).trimmed
                    let start = parsed.characters.index(run.range.lowerBound, offsetBy: raw.distance(from: raw.startIndex, to: match.range.lowerBound))
                    let end = parsed.characters.index(start, offsetBy: match.0.count)
                    var label = AttributedString(target, attributes: run.attributes)
                    if projectLinks, ProjectReference(target) != nil { label.link = URL(string: target) }
                    parsed.replaceSubrange(start..<end, with: label)
                }
            }
        }
        for run in parsed.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                parsed[run.range].backgroundColor = Color.ink.opacity(0.075)
                parsed[run.range].font = Font.system(size: points * ReplyTypography.inlineRatio, design: .monospaced)
            }
            if let url = run.link {
                if AnswerLink.webURL(url) || url.scheme?.lowercased() == "mailto" ||
                    (projectLinks && url.scheme == nil && ProjectReference(url.absoluteString) != nil) {
                    parsed[run.range].foregroundColor = Color.referenceLink
                    parsed[run.range].underlineStyle = .single
                } else {
                    parsed[run.range].link = nil
                }
            }
        }
        return Text(parsed)
    }
}
