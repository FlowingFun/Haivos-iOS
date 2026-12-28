import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct Chat: View {
    @Environment(Session.self) var session
    @Environment(\.scenePhase) var phase
    @State private var model: ChatModel
    @State private var options = false
    @AppStorage("wideChat") private var wide = false
    @State private var follow = true
    @State private var readingPosition = ReadingPosition()
    @State private var viewport: TranscriptViewport?
    @State private var lookingBack = false
    @State private var requestedPage = true
    @State private var forget = false
    @FocusState private var typing: Bool

    @State private var target: String
    @State private var locating = false
    @State private var searching = false
    @State private var matchID = ""
    @State private var highlight = ""
    @Environment(\.accessibilityReduceMotion) private var reduced
    init(room: Room, initial: String = "", anchor: String = "") {
        _model = State(initialValue: ChatModel(room: room, initial: initial))
        _target = State(initialValue: anchor)
        _follow = State(initialValue: anchor.isEmpty)
    }

    init(continuing model: ChatModel) {
        _model = State(initialValue: model)
        _target = State(initialValue: "")
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.error.isEmpty {
                HStack {
                    Notice(model.error)
                    Spacer()
                    Button("刷新") { model.reload += 1 }
                }.padding()
            }
            transcript
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .background { GlassCanvas(context: .reading) }
            .safeAreaInset(edge: .bottom, spacing: 0) { composerDock }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 7) {
                        if model.room.channel == .havi {
                            HaviPortrait(size: 34, listening: typing || !model.run.isEmpty)
                        }
                        VStack {
                            Text(model.room.title.or(model.submission.map { String($0.text.prefix(32)) } ?? model.room.channel.label)).font(.headline).lineLimit(1)
                            if !model.room.context.isEmpty {
                                Text(model.room.context).font(.caption).foregroundStyle(Color.subtext).lineLimit(1)
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("搜索此会话", systemImage: "magnifyingglass") {
                            typing = false
                            searching = true
                        }.disabled(model.timeline.rows.isEmpty || locating)
                            .keyboardShortcut("f", modifiers: .command)
                        if model.room.channel == .cloud && !model.room.id.isEmpty {
                            NavigationLink { ConversationDesk(room: model.room) } label: {
                                Label("工作台", systemImage: "sidebar.right")
                            }
                        }
                        Button("刷新", systemImage: "arrow.clockwise") { model.reload += 1 }
                    } label: {
                        Label("会话操作", systemImage: "ellipsis")
                    }
                }
            }
            .task(id: "\(phase)-\(model.reload)") {
                guard phase == .active else { return }
                model.configure(session.api, account: session.account, cache: session.history)
                if model.room.id.isEmpty && model.reload == 0 && !model.sending { typing = true }
                await model.watch()
            }
            .onDisappear {
                session.reader.stop()
                model.save()
                if let account = model.account, session.account?.token == account.token && model.writable {
                    session.history.remember(model.room, timeline: model.timeline, before: model.before)
                }
            }
            .task(id: model.draft.text) {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                if !model.sending { model.save() }
            }
            .onChange(of: phase) {
                if phase == .background {
                    session.reader.stop()
                    model.save()
                }
            }
            .onChange(of: model.draft.quotation) { if !model.sending { model.save() } }
            #if DEBUG
                .onChange(of: model.timeline.revision) {
                    if ProcessInfo.processInfo.environment["GALLERY"] == "flowDone",
                       model.run.isEmpty, model.timeline.rows.last?.id == "a" { Gallery.settled = true }
                }
                .task(id: model.loading) {
                    guard !model.loading else { return }
                    switch ProcessInfo.processInfo.environment["GALLERY"] {
                    case "search": searching = true
                    case "activity", "activityOpen", "activityOpenDark", "activityDark", "agent", "agentDark", "keyboard", "long": Gallery.settled = true
                    case "stopping", "stopExpanded":
                        typing = ProcessInfo.processInfo.environment["GALLERY"] == "stopExpanded"
                        Gallery.settled = true
                    case "emptyExpanded":
                        typing = true
                        Gallery.settled = true
                    case "compactDraft":
                        typing = false
                        model.draft.text = "整理一下这份清单"
                        Gallery.settled = true
                    case "send", "sendDark", "sendAccent", "access":
                        model.draft.text = "帮我整理一下本周的工作安排"
                        if ProcessInfo.processInfo.environment["GALLERY"] == "sendDark" {
                            model.draft.permission = "auto"
                        } else if ProcessInfo.processInfo.environment["GALLERY"] == "access" {
                            model.draft.permission = "bypass"
                        }
                        typing = true
                        Gallery.settled = true
                    case "quote":
                        model.draft.insert("周四用实际文档检查预览效果，补齐深色模式截图。", quoting: true)
                        model.draft.text = "把这一项展开成验收清单"
                        typing = true
                        Gallery.settled = true
                    default: break
                    }
                }
            #endif
            .appSheet(isPresented: $options, onDismiss: { model.save() }) { ModelOptions(model: model) }
            .navigationDestination(item: $model.forked) { Chat(room: $0) }
    }

    private var composerDock: some View {
        VStack(spacing: 0) {
            if !model.warning.isEmpty {
                HStack {
                    Notice(model.warning)
                    Button("关闭") { model.warning = "" }
                }.padding(8)
            }
            if !model.draft.pending.isEmpty && !model.sending {
                VStack {
                    Text("上次发送尚未确认，请先核对会话。").font(.callout)
                    HStack {
                        if model.room.channel.agent {
                            Button("查询回执") { model.reload += 1 }
                        } else {
                            Button("用原编号重试") { model.send() }
                        }
                        Button("解除锁定", role: .destructive) { forget = true }
                    }
                }.confirmationDialog("解除锁定不会撤销已提交的任务。已核对发送结果？", isPresented: $forget, titleVisibility: .visible) {
                    Button("已核对，解除锁定", role: .destructive) {
                        model.draft.pending = ""
                        model.draft.haviFiles = nil
                        model.sheet = nil
                        model.save()
                    }
                }
            }
            if model.executing && (model.room.channel != .cloud || model.selectedAgent) {
                HStack {
                    ThinkingDots()
                    Text((model.live?.requests.isEmpty ?? true) && model.requests.isEmpty ? "执行中" : "等待你确认").font(
                        .callout)
                    Spacer()
                    if model.selectedAgent { StopButton(model: model) }
                }.frame(minHeight: 36).padding(.horizontal, 20).frame(maxWidth: 760)
            }
            if model.selectedAgent {
                Text("此会话使用指定 Agent，请在电脑上继续。").font(.callout).padding()
            } else {
                Composer(model: model, typing: $typing, options: $options) {
                    follow = true
                    typing = false
                    model.send()
                }
            }
        }.frame(maxWidth: .infinity)
    }

    var transcript: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if locating { Text("正在定位消息…").font(.footnote).foregroundStyle(Color.subtext) }
                    if !model.before.isEmpty {
                        Button {
                            follow = false
                            Task { await loadHistory() }
                        } label: {
                            HStack(spacing: 6) {
                                if model.fetching { ProgressView().controlSize(.small) }
                                Text(model.fetching ? "正在加载…" : "加载更早消息")
                            }.font(.footnote).foregroundStyle(Color.subtext)
                                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(GlassPress()).disabled(model.fetching || locating)
                    }
                    if model.timeline.rows.isEmpty && model.run.isEmpty && model.activeInput == nil
                        && model.submission == nil && model.shownQueue.isEmpty && !model.loading && model.error.isEmpty
                        && model.draft.pending.isEmpty && model.warning.isEmpty {
                        emptyRoom
                    }
                    HistoryRows(model: model, position: readingPosition, revision: model.timeline.revision, highlight: highlight) {
                        typing = true
                    }.equatable()
                    if let item = model.activeInput {
                        MessageRow(line: item, model: model, streaming: true, canFork: false)
                    }
                    LiveTranscript(model: model)
                    if let item = model.submission {
                        MessageRow(line: item, model: model, streaming: true, canFork: false)
                        HStack(spacing: 7) {
                            ProgressView().controlSize(.small)
                            Text(model.files.isEmpty && model.documents.isEmpty ? "发送中" : "正在发送附件")
                        }.font(.footnote).foregroundStyle(Color.subtext)
                    }
                    queue
                    ForEach(model.requests) { item in
                        Decision(item: item, busy: model.sending, refresh: { model.reload += 1 }) {
                            model.respond(item, $0)
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }.frame(maxWidth: wide ? .infinity : 740).padding(.horizontal, 20).padding(.top, 17).padding(.bottom, 5)
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: TranscriptViewport?.self) { proxy in
                        guard let rect = proxy.bounds(of: .scrollView(axis: .vertical)), rect.height > 0 else { return nil }
                        return TranscriptViewport(top: rect.minY, height: rect.height, content: proxy.size.height)
                    } action: { next in
                        guard let next else { return }
                        let previous = viewport
                        viewport = next
                        guard !searching, !locating, target.isEmpty else { return }
                        if next.atEnd && previous?.atEnd == false && !lookingBack {
                            follow = true
                        }
                        if follow && next.extent > 0 && previous?.extent != next.extent {
                            reader.scrollTo("bottom", anchor: .bottom)
                        }
                        if next.nearStart && !next.atEnd && !follow { prefetchHistory() }
                    }
            }
                .overlay { if model.loading && model.timeline.rows.isEmpty && model.submission == nil { PageLoading() } }
                .onChange(of: model.timeline.revision) {
                    guard let anchor = readingPosition.pending else { return }
                    readingPosition.pending = nil
                    guard !follow, !locating, target.isEmpty else { return }
                    reader.scrollTo(scrollTarget(anchor.id), anchor: anchor.point)
                }
                .scrollDismissesKeyboard(.interactively)
                .appSheet(
                    isPresented: $searching,
                    onDismiss: {
                        guard !matchID.isEmpty else { return }
                        follow = false
                        highlight = matchID
                        reader.scrollTo(scrollTarget(matchID), anchor: .center)
                        matchID = ""
                    }
                ) {
                    ConversationSearch(model: model, matchID: $matchID)
                }
                #if DEBUG
                .task(id: model.loading) {
                    guard !model.loading, let page = ProcessInfo.processInfo.environment["GALLERY"] else { return }
                    if page == "streamPreview" {
                        var live = LiveRun(conversation: model.room.id, run: "sample")
                        var content = ""
                        for chunk in ["**补充检查**\n\n", "先保存草稿。\n\n", "```swift\n", "save()\n\n", "verify()\n```\n", "正在核对附件…"] {
                            content += chunk
                            live.lines = [Line(id: "preview", text: content)]
                            model.live = live
                            try? await Task.sleep(for: .milliseconds(180))
                        }
                        Gallery.settled = true
                    } else if ["historyStart", "historyAdded"].contains(page) {
                        try? await Task.sleep(for: .milliseconds(650))
                        follow = false
                        reader.scrollTo("history-1", anchor: .top)
                        try? await Task.sleep(for: .milliseconds(700))
                        if page == "historyAdded" { await loadHistory() }
                        Gallery.settled = true
                    }
                }
                #endif
                .task(id: highlight) {
                    guard !highlight.isEmpty else { return }
                    do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
                    withAnimation(reduced ? nil : .easeOut(duration: 0.3)) { highlight = "" }
                }
                .simultaneousGesture(
                    DragGesture().onChanged { value in
                        guard value.translation.height > max(10, abs(value.translation.width)), !lookingBack else { return }
                        lookingBack = true
                        follow = false
                        requestedPage = false
                        if viewport?.nearStart == true { prefetchHistory() }
                    }.onEnded { _ in
                        lookingBack = false
                        if viewport?.atEnd == true { follow = true }
                    })
                .task(id: model.writable) {
                    guard model.writable, !target.isEmpty else { return }
                    await locate(reader)
                }
                .onChange(of: model.timeline.rows.last?.id, initial: true) {
                    if follow && !model.timeline.rows.isEmpty { reader.scrollTo("bottom", anchor: .bottom) }
                }
                .overlay(alignment: .bottom) {
                    if !follow && !locating && viewport?.atEnd == false {
                        Button {
                            follow = true
                            withAnimation(reduced ? nil : .snappy(duration: 0.25)) {
                                reader.scrollTo("bottom", anchor: .bottom)
                            }
                        } label: {
                            Image(systemName: "arrow.down").font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                        }.buttonStyle(GlassTile(radius: 22)).padding(.bottom, 5)
                            .accessibilityLabel("到最新消息")
                    }
                }
        }
    }

    private var emptyRoom: some View {
        VStack(spacing: 12) {
            switch model.room.channel {
            case .havi:
                HaviStage(size: 106, listening: typing)
                Text("今天想聊点什么？").font(.title2.bold())
                HaviSuggestions { example in
                    model.draft.text = example
                    typing = true
                }.disabled(!model.draft.text.isEmpty || model.sending || !model.draft.pending.isEmpty)
            case .workbook:
                Glyph(symbol: "tablecells", color: .positive, size: 64)
                Text("处理工作簿").font(.title2.bold())
                Text("点下方回形针选择表格，再告诉我如何处理。").font(.subheadline).foregroundStyle(Color.subtext)
            default:
                if !typing { ChannelMark(channel: model.room.channel, size: 58) }
                Text("有什么可以帮你？").font(.title2.weight(.semibold)).foregroundStyle(Color.ink)
                if !model.room.context.isEmpty {
                    Text(model.room.context).font(.subheadline).foregroundStyle(Color.subtext)
                }
            }
        }.frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(
            .top, model.room.channel == .cloud ? (typing ? 64 : 108) : (typing ? 5 : 48))
    }

    private func loadHistory() async {
        await model.more { readingPosition.capture() }
    }

    private func prefetchHistory() {
        guard !requestedPage, model.writable, !model.fetching, !model.loading, !model.before.isEmpty,
            !searching, !locating, target.isEmpty else { return }
        requestedPage = true
        Task { await loadHistory() }
    }

    private func scrollTarget(_ id: String) -> String {
        TranscriptBlock.group(model.timeline.rows).first { block in
            block.lines.contains { $0.id == id }
        }?.id ?? id
    }

    private func locate(_ reader: ScrollViewProxy) async {
        let anchor = target
        locating = true
        defer { locating = false }
        for _ in 0..<12 {
            guard !Task.isCancelled, !model.before.isEmpty, !model.timeline.rows.contains(where: { $0.id == anchor })
            else { break }
            let previous = model.before
            await model.more()
            if previous == model.before { break }
        }
        guard !Task.isCancelled else { return }
        if model.timeline.rows.contains(where: { $0.id == anchor }) {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            follow = false
            highlight = anchor
            reader.scrollTo(scrollTarget(anchor), anchor: .center)
        } else {
            model.warning = "在最近加载的记录中未定位到该消息，可以继续读取更早的记录。"
            follow = true
            reader.scrollTo("bottom")
        }
        target = ""
    }

    @ViewBuilder var queue: some View {
        let items = model.shownQueue
        if !items.isEmpty {
            ForEach(items) { item in
                QueueRow(model: model, item: item)
            }
            if model.queue.paused.flag {
                Button("继续队列") { model.perform { try await model.queueAction("resume") } }
            } else if model.run.isEmpty && !model.sending && model.activeInput == nil {
                Button("核对状态并继续") { model.retryQueue() }
            }
        }
    }
}

// Observe the live run here so deltas don't rebuild the navigation bar, history or composer.
private struct LiveTranscript: View {
    let model: ChatModel

    var body: some View {
        if let live = model.live {
            TranscriptRows(lines: live.lines, model: model, streaming: true)
        }
        if !model.haviDelta.isEmpty { StreamingText(text: model.haviDelta) }
        if let status = model.cloudProgress {
            HStack(spacing: 8) {
                ThinkingDots()
                Text(status).font(.subheadline)
            }.foregroundStyle(Color.subtext).accessibilityElement(children: .combine)
        }
        ForEach(model.live?.requests ?? [], id: \.data.call_id.string) { item in
            Decision(item: item, busy: model.sending, refresh: { model.reload += 1 }) {
                model.respond(item, $0)
            }
        }
    }
}

private struct HaviSuggestions: View {
    let choose: (String) -> Void
    private let examples = [("规划周末行程", "map"), ("整理今天的待办", "checklist"), ("帮我比较几种方案", "rectangle.split.2x1")]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(examples.indices, id: \.self) { index in
                let item = examples[index]
                Button {
                    choose(item.0)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.1).foregroundStyle(Color.graphite).frame(width: 22)
                        Text(item.0).font(.subheadline.weight(.medium))
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.left").font(.footnote).foregroundStyle(Color.quiet)
                    }.padding(.horizontal, 12).frame(minHeight: 48)
                }.buttonStyle(GlassPress())
            }
        }.frame(maxWidth: 330).padding(.top, 11)
    }
}

// SwiftUI can recycle the original first row during a prepend. Measure visible
// rows once, when the response arrives, even if the reader moved during the request.
@MainActor
final class ReadingPosition {
    final class Marker: UIView { var messageID = "" }
    let markers = NSHashTable<Marker>.weakObjects()
    var pending: (id: String, point: UnitPoint)?

    func capture() {
        var closest = CGFloat.infinity
        pending = nil
        for marker in markers.allObjects {
            guard marker.window != nil, !marker.messageID.isEmpty else { continue }
            var parent = marker.superview
            while let view = parent, !(view is UIScrollView) { parent = view.superview }
            guard let scroll = parent as? UIScrollView else { continue }
            let frame = marker.convert(marker.bounds, to: scroll)
            let visible = scroll.bounds.inset(by: scroll.adjustedContentInset)
            guard frame.intersects(visible) else { continue }
            let top = frame.minY - visible.minY
            let distance = abs(top) + (top < -1 && frame.height < visible.height ? visible.height : 0)
            guard distance < closest else { continue }
            closest = distance
            let fraction = TranscriptViewport.anchor(top: top, row: frame.height, height: visible.height)
            pending = (marker.messageID, UnitPoint(x: 0.5, y: fraction))
        }
    }
}

private struct ReadingMarker: UIViewRepresentable {
    let position: ReadingPosition
    let id: String

    func makeUIView(context: Context) -> ReadingPosition.Marker {
        let view = ReadingPosition.Marker()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        position.markers.add(view)
        return view
    }
    func updateUIView(_ view: ReadingPosition.Marker, context: Context) {
        view.messageID = id
    }
}

private struct HistoryRows: View, Equatable {
    let model: ChatModel
    let position: ReadingPosition
    let revision: Int
    let highlight: String
    let focus: () -> Void
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model === rhs.model && lhs.revision == rhs.revision && lhs.highlight == rhs.highlight
    }
    var body: some View {
        TranscriptRows(lines: model.timeline.rows, model: model, highlight: highlight, focus: focus, position: position)
    }
}

struct TranscriptRows: View {
    let lines: [Line]
    let model: ChatModel
    var streaming = false
    var inspection = false
    var highlight = ""
    var focus: (() -> Void)?
    var position: ReadingPosition? = nil
    @AppStorage("showTools") private var showTools = true

    var body: some View {
        ForEach(TranscriptBlock.group(lines)) { block in
            if block.activity {
                if inspection || showTools || block.lines.contains(where: { $0.id == highlight || $0.commentary }) {
                    ActivitySummary(block: block, model: model, streaming: streaming, highlight: highlight,
                                    showTools: inspection || showTools)
                        .background { if let position { ReadingMarker(position: position, id: block.id) } }
                        .id(block.id)
                }
            } else if let line = block.lines.first {
                MessageRow(line: line, model: model, streaming: streaming, canFork: !inspection, focus: focus)
                    .background {
                        if highlight == line.id {
                            RoundedRectangle(cornerRadius: 19, style: .continuous)
                                .fill(Color.slate.opacity(0.14)).padding(-6)
                        }
                    }.background { if let position { ReadingMarker(position: position, id: line.id) } }
                    .id(line.id)
            }
        }
    }
}

private struct ActivitySummary: View {
    let block: TranscriptBlock
    let model: ChatModel
    let streaming: Bool
    let highlight: String
    let showTools: Bool
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let steps = showTools ? block.lines : block.lines.filter { $0.commentary || $0.id == highlight }
        let selected = !highlight.isEmpty && steps.contains { $0.id == highlight }
        let count = steps.filter { !$0.tool.isEmpty }.count
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduced ? nil : .snappy(duration: 0.22)) { expanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "list.bullet.indent")
                    DetailTitle(title: count == 0 ? "执行过程" : "执行过程 · \(count) 项操作", expanded: expanded)
                }.font(.subheadline).foregroundStyle(Color.subtext)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? "已展开" : "已收起")
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(steps) { step in
                        MessageRow(line: step, model: model, streaming: streaming, canFork: false)
                            .background(step.id == highlight ? Color.slate.opacity(0.17) : .clear)
                    }
                }.padding(.leading, 14)
                    .overlay(alignment: .leading) { Capsule().fill(Color.slate.opacity(0.23)).frame(width: 2) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: selected, initial: true) { _, reveal in
            if reveal { expanded = true }
            #if DEBUG
                if ProcessInfo.processInfo.environment["GALLERY"]?.hasPrefix("activityOpen") == true { expanded = true }
            #endif
        }
    }
}

private struct ConversationSearch: View {
    let model: ChatModel
    @Binding var matchID: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [MessageMatch] = []
    @State private var busy = false
    private struct SearchKey: Hashable {
        let term: String
        let revision: Int
    }

    var body: some View {
        NavigationStack {
            GlassList(loading: busy || model.fetching) {
                if busy || model.fetching {
                    EmptyView()
                } else if query.trimmed.isEmpty {
                    StatePanel(title: "输入关键词", detail: "查找已加载的消息，点按结果回到原文。", symbol: "text.magnifyingglass")
                } else if results.isEmpty {
                    StatePanel(title: "没有找到匹配的消息", detail: "换个关键词试试。", symbol: "magnifyingglass")
                } else {
                    Section("已加载的消息中有 \(results.count) 条匹配") {
                        ForEach(results) { result in
                            Button {
                                matchID = result.id
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(result.mine ? "我" : model.room.channel.label)
                                        .font(.footnote.weight(.semibold)).foregroundStyle(Color.subtext)
                                    SearchMatchText(text: result.text, query: query).lineLimit(4)
                                }.padding(.vertical, 3).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                if !model.before.isEmpty {
                    Button("加载更早的消息", systemImage: "clock.arrow.circlepath") {
                        Task { await model.more() }
                    }.disabled(model.fetching || busy)
                }
                if !model.warning.isEmpty { Notice(model.warning) }
            }.navigationTitle("搜索此会话")
                .safeAreaInset(edge: .top, spacing: 0) { GlassSearchField(text: $query, prompt: "搜索消息内容", autofocus: true) }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { SheetClose() }
                }
                .task(id: SearchKey(term: query, revision: model.timeline.revision)) {
                    let term = query.trimmed
                    busy = !term.isEmpty
                    guard busy else {
                        results = []
                        return
                    }
                    do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                    let matches = await MessageMatch.search(model.timeline.searchableMessages, for: term)
                    guard !Task.isCancelled else { return }
                    results = matches
                    busy = false
                    #if DEBUG
                        if !matches.isEmpty && ProcessInfo.processInfo.environment["GALLERY"] == "search" {
                            Gallery.settled = true
                        }
                    #endif
                }
                #if DEBUG
                    .onAppear {
                        if ProcessInfo.processInfo.environment["GALLERY"] == "search" { query = "草稿" }
                    }
                #endif
        }
    }
}

struct Composer: View {
    @Bindable var model: ChatModel
    var typing: FocusState<Bool>.Binding
    @Binding var options: Bool
    let send: () -> Void
    @State private var photos = [PhotosPickerItem]()
    @State private var picking = false
    @State private var camera = false
    @State private var processing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picker = false
    @State private var expandedEditor = false
    @State private var readingQuote = false
    @State private var approval = false
    private var longDraft: Bool { model.draft.text.utf8.count > 112 || model.draft.text.contains("\n") }
    private var formats: [String] {
        switch model.room.channel {
        case .havi: ["txt", "md", "csv", "json"]
        case .cloud: ["docx", "pptx", "xlsx", "pdf", "txt", "mp3", "wav", "mp4", "m4a", "mov"]
        default: ["xlsx"]
        }
    }
    private var prompt: String {
        if model.draft.quotation != nil { return "接着问…" }
        if model.executing { return "补充说明…" }
        if !model.draft.reply.isEmpty { return "补充所需的信息…" }
        switch model.room.channel {
        case .havi: return "给 Havi 发消息"
        case .workbook: return "描述表格处理需求…"
        case .computer: return "输入电脑任务…"
        case .cloud: return "询问 Haivos"
        }
    }
    private var compact: Bool {
        if model.submission != nil { return true }
        return !typing.wrappedValue && model.draft.quotation == nil && !longDraft && model.files.isEmpty
            && model.sheet == nil
            && model.documents.isEmpty && model.selectedTools.isEmpty && model.draft.reply.isEmpty
            && !typeSize.isAccessibilitySize
    }
    @ViewBuilder private var attachments: some View {
        if model.room.channel.agent {
            Menu {
                if model.room.channel == .cloud {
                    Button("从文件选择", systemImage: "folder") { picking = true }.disabled(model.documents.count >= 4)
                }
                Button("从相册选择", systemImage: "photo.on.rectangle") { picker = true }.disabled(model.files.count >= 6)
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("拍照", systemImage: "camera") { camera = true }.disabled(model.files.count >= 6)
                }
            } label: {
                Image(systemName: "plus").font(.title3.weight(.medium)).foregroundStyle(Color.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }.disabled(locked || (model.files.count >= 6 && model.room.channel != .cloud)).accessibilityLabel("添加附件")
        } else {
            Button {
                picking = true
            } label: {
                Image(systemName: "paperclip").font(.title3).frame(width: 44, height: 44)
            }.disabled(!model.draft.reply.isEmpty || locked || model.documents.count >= 4).accessibilityLabel("选择文件")
        }
    }
    @ViewBuilder private var permissionButton: some View {
        if model.room.channel.agent {
            let mode = ApprovalMode(rawValue: model.draft.permission) ?? .ask
            Button { approval = true } label: {
                mode.icon.font(.system(size: 21, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Circle())
            }.accessibilityLabel("审批模式").accessibilityValue(mode.title).disabled(locked)
        }
    }

    private var modelTitle: String {
        model.models.first { $0.id == model.draft.model }?.display.string.or(model.draft.model)
            ?? model.draft.model.or("默认模型")
    }

    private var effortTitle: String {
        let options = model.models.first { $0.id == model.draft.model }?.supported_reasoning_efforts.items ?? []
        return options.first { $0.effort.string == model.draft.effort }?.name.string.or(model.draft.effort)
            ?? model.draft.effort
    }

    @ViewBuilder private var settings: some View {
        if model.room.channel != .workbook {
            Button {
                options = true
            } label: {
                HStack(spacing: 6) {
                    Text(modelTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                        .truncationMode(.middle)
                    if !model.draft.effort.isEmpty {
                        Text(effortTitle).font(.caption).foregroundStyle(Color.quiet).lineLimit(1)
                    }
                }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("选择模型，" + modelTitle).disabled(locked)
        }
    }
    private var canSend: Bool {
        !locked && model.writable && (model.room.channel.agent || model.run.isEmpty)
            && (!model.draft.text.trimmed.isEmpty || !model.files.isEmpty
                || (model.room.channel.agent && !model.documents.isEmpty))
    }
    private var locked: Bool {
        model.sending || processing || !model.draft.pending.isEmpty || (model.activeInput != nil && model.run.isEmpty)
    }

    private func quoteStrip(_ value: String) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(Color.slate.opacity(0.70)).frame(width: 3, height: 29)
            Button {
                readingQuote = true
            } label: {
                Text(verbatim: String(value.prefix(160))).font(.subheadline)
                    .foregroundStyle(Color.subtext).lineLimit(2).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }.accessibilityHint("查看完整引用")
            Button {
                model.draft.quotation = nil
            } label: {
                Image(systemName: "xmark").font(.footnote.weight(.semibold))
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("移除引用").disabled(locked)
        }.padding(.leading, 12).padding(.vertical, 3)
            .background(Color.slate.opacity(0.09), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var inputLine: some View {
        HStack(spacing: 0) {
            if compact { attachments }
            TextField("消息", text: model.submission == nil ? $model.draft.text : .constant(""), prompt: Text(prompt).foregroundColor(.quiet), axis: .vertical)
                .foregroundStyle(Color.ink)
                .lineLimit(1...(heightClass == .compact || typeSize.isAccessibilitySize ? 2 : 5))
                .focused(typing)
                .multilineTextAlignment(compact && (model.draft.text.isEmpty || model.submission != nil) ? .center : .leading)
                .padding(.horizontal, compact ? 1 : 12).frame(minHeight: compact ? 44 : 32)
                .contentShape(Rectangle()).onTapGesture { if !locked { typing.wrappedValue = true } }
                .disabled(locked)
            if compact {
                actions
            } else if longDraft {
                Button {
                    expandedEditor = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.medium)).frame(width: 44, height: 44)
                }.accessibilityLabel("展开编辑").disabled(locked)
            }
        }
    }

    // The trailing slot never disappears or changes width. A follow-up can
    // be queued to its left without moving the stop target under the finger.
    @ViewBuilder private var actions: some View {
        if model.executing && canSend {
            SendButton(send: send).accessibilityLabel("发送补充消息")
        }
        Group {
            if !model.executing {
                SendButton(send: send).disabled(!canSend)
            } else {
                StopButton(model: model)
            }
        }
        .frame(width: 44, height: 44)
        .overlay(alignment: .topTrailing) {
            if (model.sending && model.submission == nil) || processing {
                ProgressView().controlSize(.mini).allowsHitTesting(false)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 3) {
            attachments
            settings
            Spacer(minLength: 2)
            permissionButton
            actions
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            if model.submission == nil, let quote = model.draft.quotation { quoteStrip(quote) }
            if model.submission == nil && !model.files.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(model.files.indices, id: \.self) { index in
                            SelectedPhoto(data: model.files[index], index: index) {
                                if model.files.indices.contains(index) { model.files.remove(at: index) }
                            }.disabled(locked)
                        }
                    }
                }
            }
            if model.submission == nil && (!model.documents.isEmpty || !model.selectedTools.isEmpty) {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(model.documents) { file in
                            Button(file.name, systemImage: "xmark.circle") {
                                model.documents.removeAll { $0.id == file.id }
                            }
                        }
                        ForEach(model.selectedTools) { tool in
                            Button(tool.displayTitle, systemImage: "xmark.circle") {
                                model.selectedTools.removeAll { $0.id == tool.id }
                            }
                        }
                    }.font(.caption).glassButton().disabled(locked)
                }.scrollIndicators(.hidden)
            }
            if let sheet = model.sheet {
                Button(sheet.0, systemImage: "xmark.circle") { model.sheet = nil }.disabled(locked)
            }
            if !model.draft.reply.isEmpty { Button("正在补充信息，点此取消") { model.draft.reply = "" }.disabled(locked) }
            inputLine
            if !compact { controls }
        }.padding(.horizontal, 6).padding(.top, compact ? 5 : 10).padding(.bottom, 5)
            .glassPanel(
                compact ? 27 : 29, tint: Color.silver.opacity(typing.wrappedValue ? 0.16 : 0.06),
                focused: typing.wrappedValue
            )
            .buttonStyle(GlassPress(radius: 22))
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: compact)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: canSend)
            .frame(maxWidth: 760).padding(.horizontal, 14).padding(.vertical, 6)
            .appSheet(isPresented: $approval) { ApprovalPicker(model: model) }
            #if DEBUG
                .task {
                    if ProcessInfo.processInfo.environment["GALLERY"] == "approval" {
                        try? await Task.sleep(for: .milliseconds(850))
                        approval = true
                    }
                }
            #endif
            .appSheet(isPresented: $expandedEditor, onDismiss: { typing.wrappedValue = true }) {
                DraftEditor(text: $model.draft.text)
            }
            .appSheet(isPresented: $readingQuote) {
                NavigationStack {
                    ScrollView {
                        Text(verbatim: model.draft.quotation ?? "").reading().textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                    }.background { GlassCanvas(context: .reading) }
                        .navigationTitle("引用内容").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetClose() } }
                }.presentationDetents([.medium, .large])
            }
            .sensoryFeedback(.selection, trigger: model.files.count)
            .photosPicker(
                isPresented: $picker, selection: $photos, maxSelectionCount: max(1, 6 - model.files.count),
                matching: .images
            )
            .onChange(of: photos) { loadPhotos() }
            .fullScreenCover(isPresented: $camera) {
                Camera { image in
                    processing = true
                    Task {
                        defer { processing = false }
                        do {
                            guard
                                let data = await Task.detached(operation: { image.jpegData(compressionQuality: 0.93) })
                                    .value
                            else { throw Failure("拍照失败。") }
                            let jpeg = try await Photo.prepare(data)
                            model.files.append(jpeg)
                        } catch { model.warning = error.localizedDescription }
                    }
                }.ignoresSafeArea()
            }
            .fileImporter(
                isPresented: $picking, allowedContentTypes: formats.compactMap { UTType(filenameExtension: $0) }
            ) { result in
                guard case .success(let url) = result else { return }
                processing = true
                Task {
                    defer { processing = false }
                    do {
                        let file = try await LocalFile.read(
                            url, formats: formats, maxBytes: model.room.channel == .havi ? 262144 : 100_000_000)
                        if model.room.channel == .workbook {
                            model.sheet = (file.name, file.bytes)
                        } else {
                            model.documents.append(file)
                        }
                    } catch { model.warning = error.localizedDescription }
                }
            }
    }

    func loadPhotos() {
        guard !photos.isEmpty else { return }
        processing = true
        Task {
            defer {
                photos = []
                processing = false
            }
            do {
                for item in photos {
                    guard let data = try await item.loadTransferable(type: Data.self)
                    else { throw Failure("无法读取这张图片。") }
                    let jpeg = try await Photo.prepare(data)
                    model.files.append(jpeg)
                }
            } catch { model.warning = error.localizedDescription }
        }
    }
}

struct ModelOptions: View {
    @Bindable var model: ChatModel
    @State private var error = ""
    @State private var search = ""
    private var matches: [JSON] {
        model.models.filter { option in
            search.trimmed.isEmpty
                || (option.display.string + " " + option.id + " " + option.provider.string)
                    .localizedCaseInsensitiveContains(search.trimmed)
        }
    }
    private func modelRow(_ id: String, title: String) -> some View {
        let selected = model.draft.model == id
        return Button {
            guard !selected else { return }
            model.draft.model = id
            model.draft.effort = ""
        } label: {
            HStack(spacing: 12) {
                Text(title).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).accessibilityHidden(true) }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(GlassPress()).accessibilityAddTraits(selected ? .isSelected : [])
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }

    var body: some View {
        NavigationStack {
            GlassForm {
                if !error.isEmpty { Notice(error) }
                Section {
                    if search.trimmed.isEmpty || "使用默认模型".contains(search.trimmed) {
                        modelRow("", title: "使用默认模型")
                    }
                    ForEach(matches) { option in
                        modelRow(option.id, title: option.display.string.or(option.id))
                    }
                    if matches.isEmpty && !search.trimmed.isEmpty && !"使用默认模型".contains(search.trimmed) {
                        Text("没有匹配的模型").foregroundStyle(Color.subtext)
                    }
                }
                if search.trimmed.isEmpty {
                    Section("本次会话") {
                        if model.room.channel == .havi {
                            Picker("任务模型", selection: $model.draft.taskModel) {
                                Text("跟随聊天").tag(nil as String?)
                                ForEach(model.models) { Text($0.display.string.or($0.id)).tag(Optional($0.id)) }
                            }
                        }
                        if model.room.channel == .cloud {
                            NavigationLink {
                                ToolSelection(model: model)
                            } label: {
                                LabeledContent("本次使用的扩展", value: String(model.selectedTools.count))
                            }
                            Toggle("快速模式", isOn: $model.fastMode)
                        }
                        if model.room.channel != .workbook {
                            let efforts =
                                model.models.first { $0.id == model.draft.model }?.supported_reasoning_efforts.items ?? []
                            if !efforts.isEmpty {
                                Picker("推理强度", selection: $model.draft.effort) {
                                    Text("默认").tag("")
                                    ForEach(efforts, id: \.effort.string) { Text($0.name.string).tag($0.effort.string) }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择模型").navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top, spacing: 0) { GlassSearchField(text: $search, prompt: "查找模型或提供商") }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetClose() } }
            .task { do { try await model.catalog() } catch { self.error = error.localizedDescription } }
        }.presentationDetents([.medium, .large])
    }
}

private struct DraftEditor: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            TextEditor(text: $text).scrollContentBackground(.hidden)
                .font(.body).lineSpacing(5).focused($focused).padding(.horizontal, 17)
                .background { GlassCanvas(context: .reading) }
                .navigationTitle("编辑消息").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { SheetClose() }
                }.onAppear { focused = true }
        }
    }
}
