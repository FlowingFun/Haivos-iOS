import SwiftUI

// Completed paragraphs remain equatable while the live edge changes.
struct FormattedReply: View, Equatable {
    let source: String
    var plain = false
    var preceding: ReplyBlock.Boundary = .start
    var writing = false

    var body: some View {
        if plain {
            Group {
                if writing { IncomingText(value: source) }
                else { Text(verbatim: source) }
            }.reading().textSelection(.enabled)
                .padding(.top, preceding.spacing(before: .body(source)))
        } else {
            let blocks = ReplyBlock.split(source)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(blocks.indices, id: \.self) { index in
                    let previous = index == 0 ? preceding : blocks[index - 1].boundary
                    ReplyBlockView(block: blocks[index], writing: writing).equatable()
                        .padding(.top, previous.spacing(before: blocks[index]))
                }
            }.textSelection(.enabled)
        }
    }
}

// Keep the existing line in place and lighten only the newly appended suffix.
// A replacement snapshot, selection, or completed block always uses full contrast.
private struct IncomingText: View {
    let value: String
    @State private var suffix = ""
    @State private var opacity = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.conservePower) private var lowPower
    private var animateSuffix: Bool { !reduced && !lowPower && contrast == .standard }

    var body: some View {
        let length = animateSuffix && !suffix.isEmpty && value.hasSuffix(suffix) ? suffix.count : 0
        (Text(verbatim: String(value.dropLast(length))) +
            Text(verbatim: String(value.suffix(length))).foregroundColor(.primary.opacity(opacity)))
            .onChange(of: value) { old, new in
                guard animateSuffix, new.utf8.count <= 8192, new.hasPrefix(old) else {
                    suffix = ""
                    return
                }
                suffix = String(new.dropFirst(old.count).suffix(40))
                opacity = 0.48
            }
            .task(id: value) {
                guard !suffix.isEmpty else { return }
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                withAnimation(.easeOut(duration: 0.14)) { opacity = 1 }
            }
    }
}

private struct ReplyBlockView: View, Equatable {
    let block: ReplyBlock
    let writing: Bool

    // The formula page already owns its line box. Only native text needs
    // additional vertical padding to reach the requested line height.
    @ViewBuilder private func inline(_ value: String, level: Int = 0, cell: Bool = false) -> some View {
        if ReplyFormula.needsTypesetting(value) {
            FormulaText(text: value, level: level)
        } else if cell {
            markdown(value)
        } else if level > 0 {
            markdown(value).modifier(ReplyHeading(level: level))
        } else {
            markdown(value).reading()
        }
    }

    private func markdown(_ value: String) -> Text {
        guard value.utf8.count <= 100_000,
              var parsed = try? AttributedString(
                markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        else { return Text(verbatim: value) }
        for run in parsed.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                parsed[run.range].backgroundColor = Color.primary.opacity(0.075)
                parsed[run.range].font = Font.system(.callout, design: .monospaced)
            } else if let url = run.link {
                if ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                    parsed[run.range].underlineStyle = .single
                } else {
                    parsed[run.range].link = nil
                }
            }
        }
        return Text(parsed)
    }

    @ViewBuilder var body: some View {
        switch block {
        case .body(let value):
            inline(value)
        case .heading(let value, let level):
            inline(value, level: level).accessibilityAddTraits(.isHeader)
        case .list(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: item.marker).reading().frame(minWidth: 16, alignment: .trailing)
                        inline(item.text)
                    }.padding(.leading, CGFloat(item.indent) * 16)
                        .accessibilityElement(children: .combine)
                }
            }
        case .quote(let value):
            inline(value).foregroundStyle(.secondary).padding(.leading, 12).overlay(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.2)).frame(width: 3)
            }
        case .rule: Rectangle().fill(Color.primary.opacity(0.14)).frame(height: 1)
        case .code(let language, let value):
            ReplyCode(language: language, value: value, writing: writing)
        case .table(let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            ForEach(rows[row].indices, id: \.self) { col in
                                inline(rows[row][col], cell: true).font(row == 0 ? .subheadline.weight(.semibold) : .subheadline)
                                    .accessibilityAddTraits(row == 0 ? .isHeader : [])
                                    .frame(maxWidth: 240, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 12).padding(.vertical, 10)
                            }
                        }
                        Rectangle().fill(Color.primary.opacity(row == 0 ? 0.22 : 0.11))
                            .frame(height: row == 0 ? 1 : 0.5).gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
        }
    }
}

private struct ReplyHeading: ViewModifier {
    let level: Int
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @AppStorage("textSize") private var bodySize = 16.0

    func body(content: Content) -> some View {
        let factor = scale * bodySize / 16
        let size: CGFloat = level == 1 ? 24 : level == 2 ? 22 : 16
        let height: CGFloat = level == 1 ? 32 : level == 2 ? 28 : 24
        let font = UIFont.systemFont(ofSize: size * factor, weight: .medium)
        let extra = max(0, height * factor - font.lineHeight)
        content.font(Font(font)).tracking(0.1 * factor).lineSpacing(extra).padding(.vertical, extra / 2)
    }
}

private struct ReplyCode: View {
    let language: String
    let value: String

    let preview: PreviewLanguage?
    @State private var collapsed = false
    @State private var headerOffset: CGFloat = 0
    @ScaledMetric(relativeTo: .caption) private var labelSize: CGFloat = 12
    @ScaledMetric(relativeTo: .caption) private var labelLine: CGFloat = 16
    @State private var headerHeight: CGFloat = 52
    @State private var viewer: CodeViewerInput?
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(language: String, value: String, writing: Bool) {
        self.language = language
        self.value = value
        // Sticky-header offsets change on every scroll frame. Classify once
        // when the fence changes, outside the offset-driven view body.
        preview = writing ? nil : PreviewLanguage(tag: language, code: value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(reduced ? nil : .snappy(duration: 0.2)) { collapsed.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right").font(.caption2)
                            .rotationEffect(.degrees(collapsed ? 0 : 90))
                        Text(verbatim: language.or("代码")).font(.system(size: labelSize, weight: .medium))
                            .tracking(0.2).lineLimit(1).frame(minHeight: labelLine)
                    }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel((collapsed ? "展开" : "折叠") + language.or("代码"))
                Spacer(minLength: 0)
                if let preview {
                    Button {
                        viewer = CodeViewerInput(language: language, source: value, kind: preview, showPreview: true)
                    } label: {
                        Image(systemName: "play").frame(width: 44, height: 44)
                    }.accessibilityLabel("预览代码")
                }
                Button {
                    viewer = CodeViewerInput(language: language, source: value, kind: preview, showPreview: false)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 44, height: 44)
                }.accessibilityLabel("全屏查看代码")
                CopyControl(value: value, label: "复制代码")
            }.font(.system(size: 16)).foregroundStyle(.secondary).buttonStyle(GlassPress(radius: 22))
                .frame(minHeight: 52).padding(.leading, 16).padding(.trailing, 8)
                .background(Color.adaptive(0xf7f7f7, 0x212121))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                .offset(y: collapsed ? 0 : headerOffset).zIndex(1)
            if !collapsed {
                ScrollView(.horizontal) {
                    ReplySourceText(language: language, value: value).equatable()
                        .padding(.horizontal, 16).padding(.bottom, 16)
                }.transition(reduced ? .identity : .opacity)
            }
        }.background(Color.adaptive(0xf7f7f7, 0x212121))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .onGeometryChange(for: CGFloat.self) { proxy in
                guard let bounds = proxy.bounds(of: .scrollView(axis: .vertical)) else { return 0 }
                return max(0, min(bounds.minY, proxy.size.height - headerHeight)).rounded()
            } action: { headerOffset = $0 }
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .fullScreenCover(item: $viewer) { CodeViewer(input: $0) }
    }
}

private struct ReplySourceText: View, Equatable {
    let language: String
    let value: String

    var body: some View {
        Group {
            if value.utf8.count > CodeToken.byteLimit {
                Text(verbatim: value)
            } else {
                HighlightedSource(source: self)
            }
        }.reading(code: true).fixedSize(horizontal: true, vertical: true).textSelection(.enabled)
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
                    Image(systemName: "xmark").frame(width: 48, height: 48)
                }.accessibilityLabel("关闭")
                if input.kind != nil && !separatePicker {
                    modePicker
                } else {
                    Text(verbatim: input.language.or("代码")).lineLimit(1)
                }
                Spacer(minLength: 0)
                if input.kind != nil {
                    Button {
                        failed = false
                        loading = true
                        revision += 1
                    } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 48, height: 48)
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
                    ScrollView([.vertical, .horizontal]) {
                        ReplySourceText(language: input.language, value: input.source).equatable().padding(16)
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
                    .font(.caption).foregroundStyle(.secondary).padding(8)
            }
        }.background(Color(uiColor: .systemBackground))
            .onChange(of: preview) {
                if preview { launched = true } else { openedSource = true }
            }
    }
}
