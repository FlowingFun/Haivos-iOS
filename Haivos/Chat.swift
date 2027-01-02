import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct HomeChat {
    let active: Bool
    let focus: FocusState<Bool>.Binding
    let welcome: () -> AnyView
    let begin: () -> Void
    let sidebar: () -> Void
    let preferences: () -> Void
}

struct Chat: View {
    @Environment(Session.self) var session
    @Environment(\.scenePhase) var phase
    @State private var model: ChatModel
    @State private var showingActivity = false
    @State private var options = false
    private var readingPreferences = ReadingPreferences()
    @AppStorage("wideChat") private var wide = false
    @State private var scrollMode = TranscriptScrollMode.following
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 17
    @Environment(\.dynamicTypeSize) private var titleType
    private let newChat: (() -> Void)?
    @State private var readingPosition = ReadingPosition()
    // Only the jump button needs to observe the end threshold. Keep the
    // changing document extent out of the chat's render dependencies.
    @State private var awayFromEnd = false
    private var viewport: TranscriptViewport? { readingPosition.viewport }
    @GestureState private var draggingTranscript = false
    @State private var lookingBack = false
    @State private var requestedPage = true
    @State private var forget = false
    @FocusState private var localTyping: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var solid
    private var haviTopics: (() -> Void)?
    private var isHavi: Bool { model.room.channel == .havi }
    private var home: HomeChat?
    private var welcoming: Bool { home?.active == false }
    private var field: FocusState<Bool>.Binding { home?.focus ?? $localTyping }
    private var typing: Bool {
        get { field.wrappedValue }
        nonmutating set { field.wrappedValue = newValue }
    }

    @State private var target: String
    @State private var locating = false
    @State private var resumeFraction: CGFloat?
    @State private var checkedPosition = false
    @State private var searching = false
    @State private var action: ConversationAction?
    @State private var matchID = ""
    @State private var highlight = ""
    @Environment(\.accessibilityReduceMotion) private var reduced
    init(room: Room, initial: String = "", anchor: String = "", newChat: (() -> Void)? = nil) {
        self.newChat = newChat
        _model = State(initialValue: ChatModel(room: room, initial: initial))
        _target = State(initialValue: anchor)
        _scrollMode = State(initialValue: anchor.isEmpty ? .following : .readingHistory)
    }

    private var tabRoot = false

    init(continuing model: ChatModel, tabRoot: Bool = false, home: HomeChat? = nil, haviTopics: (() -> Void)? = nil,
         newChat: (() -> Void)? = nil) {
        self.newChat = newChat
        self.tabRoot = tabRoot
        self.home = home
        self.haviTopics = haviTopics
        _model = State(initialValue: model)
        _target = State(initialValue: "")
    }

    private var conversationMenu: some View {
        Menu {
            Button("搜索此会话", systemImage: "magnifyingglass") {
                readingPosition.searchOrigin = scrollMode == .readingHistory
                    ? readingPosition.current() ?? readingPosition.last : nil
                typing = false
                searching = true
            }.disabled(model.timeline.rows.isEmpty || locating)
                .keyboardShortcut("f", modifiers: .command)
            if model.room.channel == .cloud && !model.room.id.isEmpty {
                Section {
                    ForEach(ConversationAction.allCases, id: \.self) { item in
                        Button(item.rawValue, systemImage: item.icon) {
                            typing = false
                            action = item
                        }
                    }
                }
            }
            Button("刷新", systemImage: "arrow.clockwise") { model.reload += 1 }
        } label: {
            Label("会话操作", systemImage: "ellipsis")
        }
    }

    private var haviHeader: some View {
        let title = model.room.title.or("Havi")
        return ZStack(alignment: .top) {
            HStack {
                if let haviTopics {
                    Button {
                        typing = false
                        haviTopics()
                    } label: {
                        MenuGlyph().overlay(alignment: .topTrailing) {
                            if model.haviAttentionCount > 0 {
                                Circle().fill(.red).frame(width: 8, height: 8).padding(4)
                            }
                        }
                    }.accessibilityLabel("话题").accessibilityIdentifier("havi-topics")
                        .accessibilityValue("待处理及未读 \(model.haviAttentionCount) 条")
                } else {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }.accessibilityLabel("返回")
                }
                Spacer()
                conversationMenu.labelStyle(.iconOnly)
            }.buttonStyle(WorkspaceHeaderButton()).padding(.horizontal, 16)
            HaviStatus(model: model, title: title, portrait: !showHaviStage, listening: typing,
                       covered: showingActivity) {
                typing = false
                showingActivity = true
            }
        }
        .background {
            Rectangle().fill(solid ? AnyShapeStyle(Color.paper) : AnyShapeStyle(.thickMaterial))
                .overlay { Color.paper.opacity(0.42) }
                .mask(LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.64),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom))
                .padding(.bottom, -12).ignoresSafeArea(edges: .top).allowsHitTesting(false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.error.isEmpty {
                HStack {
                    Notice(model.error)
                    Spacer()
                    Button("刷新") { model.reload += 1 }.glassButton()
                }.padding().padding(.top, isHavi ? 94 : 0)
            }
            if let home, !home.active {
                home.welcome()
            } else {
                transcript.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(ConversationLinks(room: model.room))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .background { GlassCanvas(context: isHavi ? .havi : (tabRoot ? .home : .reading)) }
            .overlay(alignment: .top) { if isHavi { haviHeader } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                composerDock.padding(.bottom, typing ? 0 : 4).background {
                    LinearGradient(colors: [.clear, Color.paper.opacity(0.34)],
                                   startPoint: .top, endPoint: .center).padding(.top, -14)
                        .allowsHitTesting(false)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            // The welcome screen and transcript share one navigation bar. Do
            // not change its safe area while UIKit is dismissing the keyboard.
            .toolbar(isHavi ? .hidden : .visible, for: .navigationBar)
            .preference(key: HideWorkspaceTabs.self, value: typing)
            .fullScreenCover(isPresented: $showingActivity) {
                NavigationStack { Inventory(mode: .activity) }
                    .transformPreference(HideWorkspaceTabs.self) { $0 = false }
            }
            .toolbar {
                if let home {
                    WorkspaceHeader(sidebar: home.sidebar, identifier: welcoming ? "home-sidebar" : "inline-sidebar",
                                    showAccount: !home.active, settings: home.preferences)
                }
                if !isHavi && (home == nil || home?.active == true) {
                    ToolbarItem(placement: .principal) {
                        let title = model.room.title.or(model.submission.map { String($0.text.prefix(32)) } ?? model.room.channel.label)
                        Group {
                            if model.room.channel.device != nil {
                                RemoteThreadTitle(title: title, detail: model.room.context, running: model.executing,
                                    waiting: !model.liveRequests.isEmpty || !model.requests.isEmpty)
                            } else {
                                Group {
                                    VStack(spacing: 0) {
                                        Text(verbatim: title)
                                            .font(.system(size: min(titleSize, 26), weight: .semibold)).tracking(0.1).lineLimit(1)
                                        if titleType < .xxLarge && !model.room.context.isEmpty {
                                            Text(model.room.context).font(.caption).foregroundStyle(Color.subtext).lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }.accessibilityAddTraits(.isHeader)
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if let newChat, !model.room.id.isEmpty || home?.active == true {
                            Button {
                                typing = false
                                newChat()
                            } label: {
                                Label("新会话", systemImage: "square.and.pencil")
                            }.disabled(model.sending)
                        }
                        conversationMenu
                    }
                }
            }
            .navigationDestination(item: $action) { $0.destination(model.room) }
            .task(id: "\(phase)-\(model.reload)-\(welcoming)") {
                guard phase == .active, !welcoming else { return }
                if !checkedPosition {
                    checkedPosition = true
                    if target.isEmpty, model.sentTurn == nil, model.submission == nil,
                       let mark = session.history.position(model.room) {
                        target = mark.id
                        resumeFraction = mark.fraction
                        scrollMode = .readingHistory
                    }
                }
                model.configure(session.api, account: session.account, cache: session.history)
                if home == nil && model.room.id.isEmpty && model.reload == 0 && !model.sending { typing = true }
                await model.watch()
            }
            .onDisappear {
                session.reader.stop()
                if !model.sending { model.save() }
                guard !welcoming else { return }
                if let account = model.account, session.account?.token == account.token && model.writable {
                    let mark = scrollMode == .readingHistory && viewport?.atEnd != true
                        ? readingPosition.current() ?? readingPosition.last : nil
                    session.history.remember(model.room, timeline: model.timeline, before: model.before, position: mark)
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
                .task {
                    if welcoming && ["picker", "pickerDark"].contains(ProcessInfo.processInfo.environment["GALLERY"] ?? "") {
                        try? await Task.sleep(for: .milliseconds(800))
                        options = true
                        Gallery.settled = true
                    }
                }
                .task {
                    let page = ProcessInfo.processInfo.environment["GALLERY"]
                    let arrival = page == "haviArrival" && isHavi
                    guard arrival || (page == "flowMotion" && welcoming) else { return }
                    let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    while !FileManager.default.fileExists(atPath: dir.appendingPathComponent("motion-start").path) {
                        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    }
                    typing = true
                    try? await Task.sleep(for: .milliseconds(1000))
                    model.draft.text = arrival ? "周四要验收什么？" : Gallery.question
                    try? await Task.sleep(for: .milliseconds(1500))
                    send()
                }
                .onChange(of: model.timeline.revision) {
                    guard model.run.isEmpty, model.timeline.rows.last?.id == "a" else { return }
                    switch ProcessInfo.processInfo.environment["GALLERY"] {
                    case "flowDone":
                        Gallery.settled = true
                    case "flowMotion":
                        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                        try? Data().write(to: dir.appendingPathComponent("flow-done"))
                    default: break
                    }
                }
                .task(id: model.loading) {
                    guard !model.loading else { return }
                    switch ProcessInfo.processInfo.environment["GALLERY"] {
                    case "questionsPermission", "questionsPermissionDark":
                        let data: Fields = ["tool_name": "Bash", "call_id": "preview",
                                            "arguments": ["command": "swift test"], "reason": "运行项目测试以验证这次修改。"]
                        model.requests = [JSON(["type": "permission_request", "data": data] as Fields)]
                    case "questions", "questionsDark", "questionsLarge": model.requests = Gallery.questionSamples
                    case "search": searching = true
                    case "activity", "activityOpen", "activityOpenDark", "activityDark", "activityOpenDiff", "activityEmpty", "activityLarge", "activityApproval", "agentOpen", "agent", "agentDark", "keyboard", "long": Gallery.settled = true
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
            ChatDecisions(model: model)
            if !model.warning.isEmpty {
                HStack {
                    Notice(model.warning)
                    Button("关闭") { model.warning = "" }
                }.padding(8)
            }
            if !model.draft.pending.isEmpty && !model.sending {
                VStack(alignment: .leading, spacing: 8) {
                    Label("上次发送尚未确认，请先核对会话。", systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(Color.issue)
                    HStack {
                        if model.room.channel.agent {
                            Button("查询回执") {
                                if welcoming { home?.begin() }
                                model.reload += 1
                            }.glassButton()
                        } else {
                            Button("用原编号重试") { model.send() }.glassButton()
                        }
                        Button("解除锁定", role: .destructive) { forget = true }.glassButton()
                    }
                }.padding(12).frame(maxWidth: 728, alignment: .leading)
                    .background(Color.issue.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 16)
                    .confirmationDialog("解除锁定不会撤销已提交的任务。已核对发送结果？", isPresented: $forget, titleVisibility: .visible) {
                    Button("已核对，解除锁定", role: .destructive) {
                        model.draft.pending = ""
                        model.draft.haviFiles = nil
                        model.sheet = nil
                        model.save()
                    }
                }
            }
            if model.executing && model.room.channel == .workbook {
                HStack {
                    ThinkingDots()
                    Text(model.liveRequests.isEmpty && model.requests.isEmpty ? "执行中" : "等待你确认").font(
                        .callout)
                    Spacer()
                }.frame(minHeight: 36).padding(.horizontal, 20).frame(maxWidth: 760)
            }
            if model.selectedAgent {
                HStack {
                    Text("此会话使用指定 Agent，请在电脑上继续。").font(.callout)
                    if model.executing { ComposerAction(action: .stop(model)) }
                }.padding()
            } else {
                Composer(model: model, typing: field, options: $options) {
                    lookingBack = false
                    scrollMode = .jumpingToLatest
                    send()
                }
            }
        }.frame(maxWidth: .infinity)
    }

    private func send() {
        // End editing before replacing the welcome content, so UIKit does
        // not restore focus as the conversation appears.
        if typing {
            typing = false
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        model.send()
        if model.submission != nil && welcoming { home?.begin() }
    }

    var transcript: some View {
        ScrollViewReader { reader in
            GeometryReader { bounds in
                let height = bounds.size.height - bounds.safeAreaInsets.top - bounds.safeAreaInsets.bottom
                ScrollView {
                    transcriptContent(height: height, reader: reader)
                }
                .overlay(alignment: .top) {
                    LinearGradient(colors: [Color.paper.opacity(0.86), .clear],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 8).allowsHitTesting(false)
                }
                .overlay {
                    if model.loading && model.timeline.rows.isEmpty && model.submission == nil {
                        PageLoading()
                    } else if showHaviStage {
                        HaviStage(listening: typing)
                            .transition(reduced ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
                    }
                }
                .onChange(of: model.timeline.revision) {
                    guard let anchor = readingPosition.pending else { return }
                    readingPosition.pending = nil
                    guard scrollMode == .readingHistory, !searching, !locating, target.isEmpty else { return }
                    reader.scrollTo(scrollTarget(anchor.id), anchor: anchor.point)
                }
                .scrollDismissesKeyboard(.interactively)
                .appSheet(
                    isPresented: $searching,
                    onDismiss: {
                        defer {
                            readingPosition.searchOrigin = nil
                            matchID = ""
                        }
                        if !matchID.isEmpty, let block = TranscriptBlock.target(for: matchID, in: model.timeline.rows) {
                            scrollMode = .readingHistory
                            highlight = matchID
                            reader.scrollTo(block, anchor: .center)
                        } else if let origin = readingPosition.searchOrigin,
                                  let block = TranscriptBlock.target(for: origin.id, in: model.timeline.rows) {
                            scrollMode = .readingHistory
                            reader.scrollTo(block, anchor: UnitPoint(x: 0.5, y: origin.fraction))
                        } else {
                            scrollMode = .jumpingToLatest
                            reader.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                ) {
                    ConversationSearch(model: model, matchID: $matchID, loadEarlier: loadHistory)
                }
                #if DEBUG
                .task(id: model.loading) {
                    guard !model.loading, let page = ProcessInfo.processInfo.environment["GALLERY"] else { return }
                    if page == "streamPreview" {
                        var live = LiveRun(conversation: model.room.id, run: "sample")
                        var reply = StreamingReply()
                        var content = ""
                        for chunk in ["**补充检查**\n\n", "先保存草稿。\n\n", "```swift\n", "save()\n\n", "verify()\n```\n", "正在核对附件…"] {
                            content += chunk
                            reply.append(chunk)
                            live.lines = [Line(id: "preview", text: content, stream: reply)]
                            model.live = live
                            try? await Task.sleep(for: .milliseconds(180))
                        }
                        Gallery.settled = true
                    } else if ["historyStart", "historyAdded"].contains(page) {
                        try? await Task.sleep(for: .milliseconds(650))
                        scrollMode = .readingHistory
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
                    DragGesture().updating($draggingTranscript) { _, active, _ in
                        if !active { active = true }
                    }.onChanged { value in
                        guard value.translation.height > max(10, abs(value.translation.width)), !lookingBack else { return }
                        lookingBack = true
                        if resumeFraction != nil {
                            resumeFraction = nil
                            target = ""
                        }
                        scrollMode = .readingHistory
                        requestedPage = false
                        if viewport?.nearStart == true { prefetchHistory() }
                    })
                .onChange(of: draggingTranscript) { _, dragging in
                    // GestureState also resets when a sheet or system gesture cancels the drag.
                    guard !dragging else { return }
                    lookingBack = false
                    if viewport?.atEnd == true { scrollMode = .following }
                    else { readingPosition.last = readingPosition.current() }
                }
                .task(id: model.writable) {
                    guard model.writable, !target.isEmpty else { return }
                    await locate(reader)
                }
                .onChange(of: model.submission?.id) { _, id in
                    // A send from scrollback can have the exact same extent.
                    guard id != nil, !locating, !searching, target.isEmpty,
                          viewport?.atEnd == false else { return }
                    scrollMode = .jumpingToLatest
                    reader.scrollTo("bottom", anchor: .bottom)
                }
                .overlay(alignment: .bottom) {
                    let visible = scrollMode == .readingHistory && !locating && awayFromEnd
                    ZStack {
                        if visible {
                            Button {
                                scrollMode = .jumpingToLatest
                                withAnimation(reduced ? nil : .snappy(duration: 0.25)) {
                                    reader.scrollTo("bottom", anchor: .bottom)
                                }
                            } label: {
                                Image(systemName: "arrow.down").font(.system(size: 18, weight: .medium))
                                    .frame(width: 44, height: 44).contentShape(Circle())
                                    .glassPanel(22, interactive: true)
                            }.buttonStyle(IconPress()).padding(12)
                                .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
                                .accessibilityLabel("到最新消息")
                                .transition(reduced ? .identity : .opacity.combined(with: .scale(scale: 0.9)))
                        }
                    }.animation(reduced ? nil : .easeOut(duration: 0.15), value: visible)
                }
            }
        }
    }

    private func transcriptContent(height: CGFloat, reader: ScrollViewProxy) -> some View {
        let timeline = model.timeline
        let active = model.activeInput ?? (model.run.isEmpty ? model.submission : nil)
        let confirmed = model.sentTurn?.historyStart(in: timeline)
        let split = confirmed ?? timeline.blocks.endIndex
        let pending = model.sentTurn.map { $0.input == active?.id } ?? false
        let minimum = confirmed != nil || pending ? SentTurn.minimumHeight(viewport: height) : 0
        return LazyVStack(alignment: .leading, spacing: 16) {
            if locating { Text("正在定位消息…").font(.footnote).foregroundStyle(Color.subtext) }
            if !model.before.isEmpty {
                Button {
                    scrollMode = .readingHistory
                    Task { await loadHistory() }
                } label: {
                    HStack(spacing: 6) {
                        if model.fetching { ProgressView().controlSize(.small) }
                        Text(model.fetching ? "正在加载…" : "加载更早消息")
                    }.font(.footnote).foregroundStyle(Color.subtext)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(GlassPress()).disabled(model.fetching || locating)
            }
            if isEmptyConversation && !showHaviStage { emptyRoom }
            HistoryRows(model: model, position: readingPosition, revision: timeline.revision,
                        end: split, highlight: highlight) { typing = true }.equatable()

            // Measure the prompt and reply together. Text growth consumes free
            // space in this layout pass, without writing geometry back to State.
            VStack(alignment: .leading, spacing: 16) {
                if let confirmed {
                    TranscriptRows(lines: timeline.rows, model: model, highlight: highlight,
                                   focus: { typing = true }, position: readingPosition,
                                   groups: timeline.blocks[confirmed...])
                } else if let active {
                    outgoing(active)
                }
                LiveTranscript(model: model)
                if let item = model.submission, item.id != active?.id {
                    outgoing(item)
                }
                if model.submission != nil && (!model.files.isEmpty || !model.documents.isEmpty) {
                    ProgressCaption(text: "正在发送附件")
                }
                queue
            }
            .frame(maxWidth: .infinity, minHeight: max(1, minimum), alignment: .topLeading)
            .id("bottom")
        }
        .frame(maxWidth: wide ? .infinity : readingPreferences.typography.column)
        .environment(\.haviTypography, isHavi)
        .padding(.horizontal, 22)
        .padding(.top, isHavi && model.error.isEmpty ? 100 : 8).padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: TranscriptViewport?.self) { proxy in
            guard let rect = proxy.bounds(of: .scrollView(axis: .vertical)), rect.height > 0 else { return nil }
            return TranscriptViewport(top: rect.minY, height: rect.height, content: proxy.size.height)
        } action: { next in
            guard let next else { return }
            let previous = viewport
            readingPosition.viewport = next
            if previous?.atEnd != next.atEnd { awayFromEnd = !next.atEnd }
            guard !searching, !locating, target.isEmpty else { return }
            var mode = scrollMode
            let follow = mode.moved(from: previous, to: next, draggingBack: lookingBack)
            if mode != scrollMode { scrollMode = mode }
            if follow {
                // A new easing curve per token repeatedly cancels the last scroll.
                reader.scrollTo("bottom", anchor: .bottom)
            }
            if next.nearStart && !next.atEnd && scrollMode == .readingHistory { prefetchHistory() }
        }
    }

    private func outgoing(_ item: Line) -> some View {
        MessageRow(line: item, model: model, streaming: true, canFork: false)
            .id(item.id)
    }

    private var showHaviStage: Bool {
        model.room.channel == .havi && isEmptyConversation
    }

    private var isEmptyConversation: Bool {
        model.timeline.rows.isEmpty && model.run.isEmpty && model.activeInput == nil
            && model.submission == nil && model.shownQueue.isEmpty && !model.loading && model.error.isEmpty
            && model.draft.pending.isEmpty && model.warning.isEmpty
    }

    private var emptyRoom: some View {
        VStack(spacing: 12) {
            switch model.room.channel {
            case .havi: EmptyView()
            case .computer:
                VStack(spacing: 8) {
                    Text("想在电脑上做什么？").font(.title3.weight(.medium))
                    if !model.room.context.isEmpty {
                        Label(model.room.context, systemImage: "desktopcomputer")
                            .font(.subheadline).foregroundStyle(Color.quiet).lineLimit(2)
                    }
                }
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
        TranscriptBlock.target(for: id, in: model.timeline.rows) ?? id
    }

    private func locate(_ reader: ScrollViewProxy) async {
        let anchor = target
        locating = true
        defer { locating = false }
        for _ in 0..<12 {
            guard !Task.isCancelled, target == anchor, !model.before.isEmpty, !model.timeline.rows.contains(where: { $0.id == anchor })
            else { break }
            let previous = model.before
            await model.more()
            if previous == model.before { break }
        }
        guard !Task.isCancelled, target == anchor else { return }
        if model.timeline.rows.contains(where: { $0.id == anchor }) {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard target == anchor else { return }
            scrollMode = .readingHistory
            if let resumeFraction {
                reader.scrollTo(scrollTarget(anchor), anchor: UnitPoint(x: 0.5, y: resumeFraction))
            } else {
                highlight = anchor
                reader.scrollTo(scrollTarget(anchor), anchor: .center)
            }
        } else {
            if resumeFraction == nil { model.warning = "在最近加载的记录中未定位到该消息，可以继续读取更早的记录。" }
            scrollMode = .jumpingToLatest
            reader.scrollTo("bottom")
        }
        resumeFraction = nil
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
                    .glassButton()
            } else if model.run.isEmpty && !model.sending && model.activeInput == nil {
                Button("核对状态并继续") { model.retryQueue() }.glassButton()
            }
        }
    }
}

// Observe the live run here so deltas don't rebuild the navigation bar, history or composer.
private struct ChatDecisions: View {
    let model: ChatModel

    var body: some View {
        let pending = model.requests + model.liveRequests
        if !pending.isEmpty {
            DecisionInbox(items: pending, busy: model.sending, warning: model.warning,
                          cloud: model.room.channel == .cloud, autoOpen: true, refresh: { model.reload += 1 }) { item, result in
                #if DEBUG
                if ProcessInfo.processInfo.environment["GALLERY"]?.hasPrefix("questions") == true {
                    model.requests.removeAll { $0.decisionID == item.decisionID }
                    return
                }
                #endif
                model.respond(item, result)
            }.padding(.horizontal, 20).padding(.vertical, 4)
        }
    }
}

private struct LiveTranscript: View {
    let model: ChatModel
    @AppStorage("showTools") private var showTools = true

    var body: some View {
        if let live = model.live {
            TranscriptRows(lines: live.lines, model: model, streaming: true, groups: model.liveBlocks[...],
                           activityRevision: live.activitySequence, started: live.finished ? nil : live.started,
                           runTiming: live.timing)
        }
        if !model.haviDelta.isEmpty {
            StreamingText(text: model.haviDelta).modifier(HaviReplyBubble())
                .modifier(MessageArrival(line: Line(id: model.run + "-result", text: ""), model: model))
                .id(model.run)
        } else if model.room.channel == .havi, model.haviProgress == .processing {
            ThinkingDots().frame(minHeight: 20).modifier(HaviReplyBubble()).accessibilityLabel("Havi 正在回复")
        }
        if !showTools, let live = model.live, !live.runningIDs.isEmpty, live.requests.isEmpty {
            ProgressCaption(text: "正在处理")
        } else if let status = model.processStatus {
            let delayed = status == "正在处理" && model.live?.lines.isEmpty == false
            ProcessWait(text: status, after: delayed ? model.live?.visibleSequence : nil)
                .id(model.run + status)
        }
    }
}

// SwiftUI can recycle the original first row during a prepend. Measure visible
// rows once, when the response arrives, even if the reader moved during the request.
@MainActor
final class ReadingPosition {
    final class Marker: UIView { var messageID = "" }
    let markers = NSHashTable<Marker>.weakObjects()
    var pending: (id: String, point: UnitPoint)?

    var viewport: TranscriptViewport?
    var searchOrigin: ReadingAnchor?
    var last: ReadingAnchor?

    func capture() {
        pending = current().map { ($0.id, UnitPoint(x: 0.5, y: $0.fraction)) }
    }

    func current() -> ReadingAnchor? {
        var closest = CGFloat.infinity
        var result: ReadingAnchor?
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
            result = ReadingAnchor(id: marker.messageID, fraction: fraction)
        }
        return result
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
    let end: Int
    let highlight: String
    let focus: () -> Void
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model === rhs.model && lhs.revision == rhs.revision && lhs.end == rhs.end && lhs.highlight == rhs.highlight
    }
    var body: some View {
        let history = model.timeline
        return TranscriptRows(lines: history.rows, model: model, highlight: highlight, focus: focus,
                              position: position, groups: history.blocks.prefix(end))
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
    var groups: ArraySlice<TranscriptBlock>? = nil
    var activityRevision: Int? = nil
    var started: Date? = nil
    var runTiming: ExecutionTiming? = nil
    @AppStorage("showTools") private var showTools = true

    private func startsTimeGroup(_ date: Date, at index: Int) -> Bool {
        guard let previous = lines[..<index].last(where: { $0.created != nil })?.created else { return true }
        return date.timeIntervalSince(previous) >= 1800 || !Calendar.current.isDate(previous, inSameDayAs: date)
    }

    private func timestamp(_ date: Date) -> String {
        let calendar = Calendar.current
        let day = calendar.isDateInToday(date) ? "今天" : calendar.isDateInYesterday(date) ? "昨天"
            : date.formatted(.dateTime.month().day())
        return day + " " + date.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        ForEach(groups ?? TranscriptBlock.group(lines)[...]) { block in
            if block.activity {
                let steps = lines[block.range]
                if inspection || showTools || steps.contains(where: { $0.commentary || $0.id == highlight }) {
                    ActivitySummary(lines: steps, model: model, streaming: streaming, highlight: highlight,
                                    showTools: inspection || showTools, last: block.range.upperBound == lines.count,
                                    revision: activityRevision, started: started, runTiming: runTiming)
                        .equatable()
                        .background { if let position { ReadingMarker(position: position, id: block.id) } }
                        .id(block.id)
                }
            } else {
                let line = lines[block.range.lowerBound]
                if let date = line.created, model.room.channel == .havi,
                   startsTimeGroup(date, at: block.range.lowerBound) {
                    Text(verbatim: timestamp(date)).font(.footnote)
                        .foregroundStyle(Color.quiet).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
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

private struct RemoteThreadTitle: View {
    let title: String
    let detail: String
    let running: Bool
    let waiting: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .callout) private var titleSize: CGFloat = 17

    var body: some View {
        let status = waiting ? "等待你确认" : running ? "执行中" : ""
        let subtitle = detail.or(waiting ? status : "")
        return HStack(spacing: 6) {
            Image(systemName: waiting ? "hand.raised" : "desktopcomputer")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(waiting ? Color.caution : Color.subtext)
                .overlay(alignment: .bottomTrailing) {
                    if running && !waiting { Circle().fill(Color.positive).frame(width: 6, height: 6).offset(x: 2, y: 1) }
                }
            VStack(spacing: 3) {
                Text(verbatim: title).font(.system(size: min(titleSize, 21), weight: .semibold)).lineLimit(1)
                if !subtitle.isEmpty && typeSize < .xxLarge {
                    Text(verbatim: subtitle).font(.caption).foregroundStyle(Color.quiet)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
        }.padding(.horizontal, 12).frame(minHeight: 40)
            .floatingLens(interactive: false)
            .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: title))
            .accessibilityIdentifier("computer-thread-title")
            .accessibilityValue(Text(verbatim: [detail, status].filter { !$0.isEmpty }.joined(separator: "，")))
    }
}

private struct ConversationSearch: View {
    let model: ChatModel
    @Binding var matchID: String
    let loadEarlier: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [MessageMatch] = []
    @State private var snapshot: [MessageMatch] = []
    @State private var snapshotRevision: Int?
    @State private var completedTerm = ""
    @State private var pageRequest = 0
    @State private var busy = false
    private struct SearchKey: Hashable {
        let term: String
        let revision: Int
    }

    var body: some View {
        NavigationStack {
            let term = query.trimmed
            let waiting = !term.isEmpty && term != completedTerm
            GlassList(loading: waiting, placeholder: true) {
                if term.isEmpty {
                    StatePanel(title: "输入关键词", detail: "查找已加载的消息，点按结果回到原文。", symbol: "text.magnifyingglass")
                } else if waiting {
                    EmptyView()
                } else if results.isEmpty && !busy && !model.fetching {
                    StatePanel(title: "没有找到匹配的消息", detail: "换个关键词试试。", symbol: "magnifyingglass")
                } else {
                    Section("已加载的消息中有 \(results.count)\u{00a0}条匹配") {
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
                if model.fetching || (busy && !waiting) {
                    ProgressView().frame(maxWidth: .infinity).accessibilityLabel("正在查找")
                } else if !model.before.isEmpty {
                    Button("加载更早的消息", systemImage: "clock.arrow.circlepath") {
                        pageRequest += 1
                    }.glassButton()
                }
                if !model.warning.isEmpty { Notice(model.warning) }
            }.navigationTitle("搜索此会话")
                .safeAreaInset(edge: .top, spacing: 0) { GlassSearchField(text: $query, prompt: "搜索消息内容", autofocus: true) }
                .toolbar {
                    HeaderControl(placement: .topBarTrailing) { SheetClose() }
                }
                .task(id: pageRequest) {
                    if pageRequest > 0 { await loadEarlier() }
                }
                .task(id: SearchKey(term: term, revision: model.timeline.revision)) {
                    busy = !term.isEmpty
                    guard busy else {
                        results = []
                        completedTerm = ""
                        return
                    }
                    if term != completedTerm {
                        do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                    }
                    guard !Task.isCancelled else { return }
                    let revision = model.timeline.revision
                    if snapshotRevision != revision {
                        snapshot = model.timeline.searchableMessages
                        snapshotRevision = revision
                    }
                    let matches = await MessageMatch.search(snapshot, for: term)
                    guard !Task.isCancelled, revision == model.timeline.revision else { return }
                    results = matches
                    completedTerm = term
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
    var keepExpanded = false
    var submissionAllowed = true
    var destinationBar: (() -> AnyView)? = nil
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
    private var longDraft: Bool { model.draft.needsMultilineInput }
    private var formats: [String] {
        switch model.room.channel {
        case .havi: ["txt", "md", "csv", "json"]
        case .cloud: ["docx", "pptx", "xlsx", "pdf", "txt", "mp3", "wav", "mp4", "m4a", "mov"]
        default: ["xlsx"]
        }
    }
    private var prompt: String {
        if model.draft.quotation != nil { return "接着问…" }
        if model.executing { return "跟进" }
        if !model.draft.reply.isEmpty { return "补充所需的信息…" }
        switch model.room.channel {
        case .havi: return "给 Havi 发消息"
        case .workbook: return "描述表格处理需求…"
        case .computer: return model.timeline.rows.isEmpty ? (keepExpanded ? "描述一项任务" : "开始新会话") : "跟进"
        case .cloud: return model.room.id.isEmpty ? "询问任何问题" : "跟进"
        }
    }
    private var compact: Bool {
        if model.submission != nil { return !typeSize.isAccessibilitySize }
        if keepExpanded { return false }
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
                Image(systemName: model.room.channel == .havi ? "plus" : "paperclip")
                    .font(.title3.weight(.medium)).frame(width: 44, height: 44)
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

    @ViewBuilder private var settings: some View {
        if model.room.channel != .workbook {
            let title = model.modelTitle
            let effort = model.effortTitle
            Button {
                options = true
            } label: {
                ViewThatFits(in: .horizontal) {
                    if !effort.isEmpty {
                        HStack(spacing: 5) {
                            Text(verbatim: title).interfaceText(.emphasizedRow)
                            Text(verbatim: effort).interfaceText(.row).foregroundStyle(Color.quiet)
                        }.fixedSize(horizontal: true, vertical: false)
                    }
                    Text(verbatim: title).interfaceText(.emphasizedRow)
                        .lineLimit(1).truncationMode(.middle)
                }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("选择模型，" + title)
                .accessibilityValue(effort)
                .accessibilityIdentifier("composer-model")
                .disabled(locked)
        }
    }

    private var canSend: Bool {
        submissionAllowed && !locked && model.writable && (model.room.channel.agent || model.run.isEmpty)
            && (model.draft.hasText || !model.files.isEmpty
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

    // A collapsed short draft shares one row with both 44 pt controls.
    // Do not feed temporary tab/keyboard layout measurements back into it.
    private var inputLines: Int {
        if compact { return 1 }
        return heightClass == .compact || typeSize.isAccessibilitySize ? 2 : 5
    }

    private var inputLine: some View {
        let empty = model.submission != nil || model.draft.text.isEmpty
        let centered = compact && model.room.channel == .havi && empty
        return HStack(spacing: 0) {
            // The vertical field can retain a scroll offset after a multiline
            // edit. Keep it mounted for focus and VoiceOver, and draw both
            // resting strings in the same 44 pt row as the attachment button.
            TextField("消息", text: model.submission == nil ? $model.draft.text : .constant(""),
                      prompt: compact ? Text("") : Text(prompt).foregroundColor(.quiet), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body).lineSpacing(compact ? 0 : 3)
                .foregroundStyle(compact ? Color.clear : Color.ink)
                .lineLimit(1...inputLines)
                .accessibilityLabel(prompt)
                .accessibilityIdentifier("composer-input")
                .focused(typing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: compact ? 44 : 32, maxHeight: compact ? 44 : nil)
                .clipped()
                .overlay(alignment: centered ? .center : .leading) {
                    if compact {
                        Text(verbatim: empty ? prompt : model.draft.text).interfaceText(.input)
                            .foregroundStyle(empty ? Color.quiet : Color.ink)
                            .lineLimit(1).truncationMode(.tail).allowsHitTesting(false).accessibilityHidden(true)
                            .transition(.identity)
                    }
                }
                .padding(.horizontal, compact ? 3 : 12)
                .contentShape(Rectangle()).onTapGesture { if !locked { typing.wrappedValue = true } }
                .disabled(locked)
            if !compact && longDraft {
                Button {
                    expandedEditor = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.medium)).frame(width: 44, height: 44)
                }.accessibilityLabel("展开编辑").disabled(locked)
            }
        }
    }

    private var hideIdleSend: Bool {
        compact && model.room.channel == .havi && !model.executing && !canSend
    }

    // The trailing slot never disappears or changes width. A follow-up can
    // be queued to its left without moving the stop target under the finger.
    @ViewBuilder private var actions: some View {
        if model.executing && canSend {
            ComposerAction(action: .send(send)).accessibilityLabel("发送补充消息")
        }
        ComposerAction(action: model.executing ? .stop(model) : .send(send))
        .disabled(!model.executing && !canSend)
        .opacity(hideIdleSend ? 0 : 1)
        .accessibilityHidden(hideIdleSend)
        .overlay(alignment: .topTrailing) {
            if (model.sending && model.submission == nil) || processing {
                ProgressView().controlSize(.mini).allowsHitTesting(false)
            }
        }
    }

    // Preserve the attachment and send controls across keyboard transitions.
    // Only the field's insets and the space between the controls change.
    private var editor: some View {
        let spacing: CGFloat = model.room.channel.device != nil ? 4 : 3
        let trailing: CGFloat = model.executing && canSend ? 88 : 44
        return ZStack(alignment: .bottom) {
            VStack(spacing: 5) {
                inputLine
                    .padding(.leading, compact ? 44 : 0)
                    .padding(.trailing, compact ? trailing : 0)
                if !compact {
                    HStack(spacing: spacing) {
                        settings
                        Spacer(minLength: 2)
                        permissionButton
                    }
                    .padding(.leading, 44 + spacing)
                    .padding(.trailing, trailing + spacing)
                    .frame(minHeight: 44)
                    .transition(.identity)
                }
            }
            HStack(spacing: 0) {
                attachments
                Spacer(minLength: 0)
                actions
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: canSend)
            }
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            if model.submission == nil, let quote = model.draft.quotation { quoteStrip(quote) }
            if model.submission == nil && !model.files.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(model.files.enumerated()), id: \.element.id) { index, photo in
                            SelectedPhoto(data: photo.bytes, index: index) {
                                model.files.removeAll { $0.id == photo.id }
                            }.disabled(locked)
                                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.9)))
                        }
                    }
                }.transition(reduceMotion ? .identity : .opacity)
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
            editor
            if !compact, let destinationBar {
                Divider().padding(.horizontal, 8)
                destinationBar().padding(.horizontal, 6)
            }
        }.padding(.horizontal, compact ? 2 : 6)
            .padding(.top, compact ? 2 : 12).padding(.bottom, compact ? 2 : 4)
            .modifier(ComposerGlass(compact: compact, focused: typing.wrappedValue))
            .buttonStyle(GlassPress(radius: 22))
            // UIKit already moves the safe area with the keyboard. A second
            // spring on the dock can leave it behind the returning tab strip.
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: model.files.count)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: model.documents.count)
            .sensoryFeedback(.selection, trigger: model.submission?.id) { _, next in next != nil }
            .frame(maxWidth: 760).padding(.horizontal, compact ? 22 : 12).padding(.vertical, 6)
            .task(id: typing.wrappedValue && !options) {
                // Fetch only when composing in the cloud. Opening the picker
                // still refreshes the catalog and reports any network errors.
                guard typing.wrappedValue, !options, model.room.channel == .cloud, model.models.isEmpty else { return }
                try? await model.catalog()
            }
            .appSheet(isPresented: $approval) { ApprovalPicker(model: model) }
            #if DEBUG
                .task {
                    if ["approval", "activityApproval"].contains(ProcessInfo.processInfo.environment["GALLERY"] ?? "") {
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
                        .toolbar { HeaderControl(placement: .topBarTrailing) { SheetClose() } }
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
                            model.files.append(PendingPhoto(bytes: jpeg))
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
                    model.files.append(PendingPhoto(bytes: jpeg))
                }
            } catch { model.warning = error.localizedDescription }
        }
    }
}

struct ModelOptions: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Bindable var model: ChatModel
    @State private var error = ""
    @State private var search = ""
    private func modelRow(_ id: String, title: String) -> some View {
        let selected = model.draft.model == id
        return Button {
            guard !selected else { return }
            model.draft.model = id
            model.draft.effort = ""
        } label: {
            HStack(spacing: 12) {
                SearchMatchText(text: title, query: search).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "checkmark").font(.subheadline.weight(.semibold))
                    .opacity(selected ? 1 : 0).accessibilityHidden(true)
                    .animation(reduced ? nil : .easeOut(duration: 0.15), value: selected)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(GlassPress()).accessibilityAddTraits(selected ? .isSelected : [])
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }

    var body: some View {
        let filter = ListSearch(search)
        let matches = model.models.filter { option in
            filter.matches(option.display.string) || filter.matches(option.id) || filter.matches(option.provider.string)
        }
        let showDefault = filter.matches("使用默认模型")
        return NavigationStack {
            GlassForm {
                if !error.isEmpty { Notice(error) }
                if filter.term.isEmpty, let current = model.currentModel,
                    !current.supported_reasoning_efforts.items.isEmpty {
                    Section {
                        Picker("推理强度", selection: $model.draft.effort) {
                            Text("默认").tag("")
                            ForEach(current.supported_reasoning_efforts.items, id: \.effort.string) { option in
                                Text(option.name.string.or(option.effort.string)).tag(option.effort.string)
                            }
                        }
                    }
                }
                Section {
                    if showDefault {
                        modelRow("", title: "使用默认模型")
                    }
                    ForEach(matches) { option in
                        modelRow(option.id, title: option.display.string.or(option.id))
                    }
                    if matches.isEmpty && !showDefault {
                        Text("没有匹配的模型").foregroundStyle(Color.subtext)
                    }
                }
                if filter.term.isEmpty {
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
                    }
                }
            }
            .navigationTitle("选择模型").navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top, spacing: 0) { GlassSearchField(text: $search, prompt: "查找模型或提供商") }
            .toolbar { HeaderControl(placement: .topBarTrailing) { SheetClose() } }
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
                .font(.body).lineSpacing(3).focused($focused).padding(10)
                .glassPanel(20, focused: focused).padding(12)
                .background { GlassCanvas(context: .reading) }
                .navigationTitle("编辑消息").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    HeaderControl(placement: .topBarTrailing) { SheetClose() }
                }.onAppear { focused = true }
        }
    }
}
