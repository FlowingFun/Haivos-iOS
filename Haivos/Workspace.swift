import SwiftUI

struct MenuGlyph: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().frame(width: 18, height: 2)
            Capsule().frame(width: 12, height: 2)
        }.foregroundStyle(.primary).frame(width: 44, height: 44).contentShape(Circle())
    }
}

struct MainTabs: View {
    @State private var selected: Int

    init(selected: Int = 0) {
        _selected = State(initialValue: selected)
    }

    @ScaledMetric(relativeTo: .title2) private var linkSize: CGFloat = 23
    @ScaledMetric(relativeTo: .body) private var historySize: CGFloat = 17
    @Environment(Session.self) var session
    @State private var index = HomeIndex()
    @State private var fetching = false
    @State private var projects = [JSON]()
    @State private var error = ""
    @State private var loading = true
    @ScaledMetric(relativeTo: .body) private var greetingSize: CGFloat = 20
    @ScaledMetric(relativeTo: .body) private var rowSize: CGFloat = 16
    @Environment(\.dynamicTypeSize) private var typeSize
    private enum Place: Hashable { case search, preferences }
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var sidebar = false
    @State private var expandedRecent = false
    @State private var place: Place?
    @State private var target: Room?
    @State private var compose = ChatModel(room: Room(channel: .cloud), initial: "")
    @State private var submitted: ChatModel?
    @State private var showNew = false
    @State private var focusOnReturn = false
    @State private var options = false
    @FocusState private var typing: Bool
    @Environment(\.scenePhase) var phase
    var active: Int { index.running.count }
    var body: some View {
        #if DEBUG
        let _ = SidebarProbe.root()
        #endif
        // Cover the tab bar instead of hiding it. Changing its visibility resizes
        // both the composer and the entire history viewport during the first frame.
        WorkspaceTabs(selected: $selected, openSidebar: {
            selected = 0
            place = nil
            target = nil
            showNew = false
            reveal(true)
        }, home: home)
        .allowsHitTesting(!sidebar)
        .accessibilityHidden(sidebar)
        .overlay {
            if selected == 0 && place == nil && target == nil && !showNew {
                SidebarLayer(sidebar: sidebar, reveal: reveal, sidebarPanel: sidebarPanel)
            }
        }
    }

    private var home: some View {
        homeContent
            .navigationDestination(item: $place) { destination($0) }
            .sensoryFeedback(.selection, trigger: session.pins)
            .onChange(of: session.pins) { index.orderHistory(session.pins) }
            .task(id: phase) {
                #if DEBUG
                    // Capture the first frame before either network response arrives.
                    if ProcessInfo.processInfo.environment["GALLERY"] == "homeLoadingDark" { return }
                #endif
                while phase == .active && !Task.isCancelled {
                    await load()
                    do { try await Task.sleep(for: .seconds(active == 0 ? 30 : 8)) } catch { break }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $target) { Chat(room: $0, newChat: returnToComposer) }
            .navigationDestination(isPresented: $showNew) {
                if let submitted { Chat(continuing: submitted, newChat: returnToComposer) }
            }
            .appSheet(isPresented: $options, onDismiss: { compose.save() }) { ModelOptions(model: compose) }
            .onAppear {
                prepare()
                if focusOnReturn {
                    focusOnReturn = false
                    typing = true
                }
            }
            #if DEBUG
                .task {
                    if ["homeOpen", "homeOpenDark"].contains(ProcessInfo.processInfo.environment["GALLERY"] ?? "") {
                        expandedRecent = true
                    } else if ["sidebar", "sidebarDark", "sidebarLarge", "sidebarAccent", "sidebarAccentDark"].contains(ProcessInfo.processInfo.environment["GALLERY"] ?? "") {
                        sidebar = true
                    } else if let page = ProcessInfo.processInfo.environment["GALLERY"], page.hasPrefix("flow") {
                        do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
                        compose.draft.text = Gallery.question
                        submit()
                        if page != "flowDone" { Gallery.settled = true }
                    } else if ["picker", "pickerDark"].contains(ProcessInfo.processInfo.environment["GALLERY"] ?? "") {
                        try? await Task.sleep(for: .milliseconds(800))
                        options = true
                        Gallery.settled = true
                    } else if ProcessInfo.processInfo.environment["GALLERY"] == "homeKeyboard" {
                        do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
                        compose.draft.text = "帮我检查这份周报"
                        typing = true
                        Gallery.settled = true
                    } else if ProcessInfo.processInfo.environment["GALLERY"] == "composeDark" {
                        compose.draft.text = "帮我检查这份周报"
                        Gallery.settled = true
                    }
                }
            #endif
            .onDisappear { if !compose.sending { compose.save() } }
            .onChange(of: phase) { if phase == .background { compose.save() } }
            .onChange(of: compose.room.id) { if !showNew { prepare() } }
            .onChange(of: showNew) {
                if !showNew {
                    prepare()
                    submitted = nil
                }
            }
            .task(id: compose.draft.text) {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                if !compose.sending && compose.room.id.isEmpty { compose.save() }
            }
    }

    @ViewBuilder private func destination(_ place: Place) -> some View {
        switch place {
        case .search: Directory(focusSearch: true, seed: index.rooms)
        case .preferences: Preferences()
        }
    }

    private func reveal(_ open: Bool) {
        if open { typing = false }
        withAnimation(reduced ? .linear(duration: 0.12) : SidebarMotion.settle) { sidebar = open }
    }

    private func visit(_ page: Place) {
        sidebar = false
        place = page
    }

    private var showWelcome: Bool {
        !typing && compose.draft.text.isEmpty && compose.files.isEmpty && compose.documents.isEmpty
            && (!index.latest.isEmpty || error.isEmpty)
    }

    private var homeContent: some View {
        VStack(spacing: 0) {
            topBar
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 14) {
                        if showWelcome { welcome.transition(.opacity) }
                        if !error.isEmpty { Notice(error) }
                    }
                    .animation(reduced ? nil : .easeOut(duration: 0.16), value: showWelcome)
                    .frame(maxWidth: 480).padding(.horizontal, 32)
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }.scrollDismissesKeyboard(.interactively)
                    .refreshable { await load() }
                    .background { Color.clear.contentShape(Rectangle()).onTapGesture { typing = false } }
            }
        }
        .background { GlassCanvas() }
        .safeAreaInset(edge: .bottom, spacing: 0) { dock.padding(.bottom, typing ? 0 : 12) }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "早上好 👋"
        case 12..<18: return "下午好 👋"
        default: return "晚上好 👋"
        }
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            VStack(spacing: 5) {
                Text(greeting)
                Text("今天想做点什么？").foregroundStyle(.secondary)
            }.font(.system(size: greetingSize)).multilineTextAlignment(.center)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            if !index.latest.isEmpty {
                Divider().padding(.top, 30).padding(.bottom, 24)
                recentRows
            }
        }.font(.system(size: rowSize)).foregroundStyle(.primary)
    }

    private var recentRows: some View {
        let items = index.latest
        return VStack(spacing: 0) {
            ForEach(items.prefix(expandedRecent ? 4 : 3)) { item in
                Button {
                    target = Room(channel: .cloud, id: item.id, title: item.title.string, context: projectName(item))
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: projectName(item).isEmpty ? "bubble.left" : "folder")
                            .font(.callout).foregroundStyle(.secondary).frame(width: 18)
                        Text(item.title.string.or("新会话")).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if item.run_active.flag {
                            ProgressView().controlSize(.small).accessibilityLabel("执行中")
                        }
                    }.frame(minHeight: 48).contentShape(Rectangle())
                }.contextMenu { PinRoomButton(id: item.id) }
                    .transition(reduced ? .identity : .opacity.combined(with: .offset(y: -6)))
            }
            if items.count > 3 {
                Button {
                    withAnimation(reduced ? nil : .easeInOut(duration: 0.22)) { expandedRecent.toggle() }
                } label: {
                    Image(systemName: "chevron.down").font(.caption.weight(.medium))
                        .rotationEffect(.degrees(expandedRecent ? 180 : 0))
                        .foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(expandedRecent ? "收起最近会话" : "展开最近会话")
            }
        }.buttonStyle(GlassPress(radius: 12))
    }

    private var topBar: some View {
        HStack {
            Button { reveal(true) } label: { MenuGlyph() }
                .glassPanel(22, interactive: true, clear: true).accessibilityLabel("打开侧栏")
            Spacer()
            Button { visit(.preferences) } label: {
                AccountAvatar(size: 28).frame(width: 44, height: 44).contentShape(Circle())
            }.glassPanel(22, interactive: true, clear: true).accessibilityLabel("设置")
        }.buttonStyle(IconPress()).padding(.horizontal, 16).padding(.vertical, 6)
    }

    private var sidebarPanel: some View {
        #if DEBUG
        SidebarProbe.panel()
        #endif
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sidebarLink("首页", tab: 0)
                sidebarLink("Havi", tab: 1)
                sidebarLink("更多", tab: 2)
                Text("聊天").font(.system(size: historySize, weight: .medium))
                    .frame(minHeight: 47.5).padding(.top, 21.5)
                    .accessibilityAddTraits(.isHeader)
                if !error.isEmpty { Notice(error) }
                if loading {
                    ProgressView().accessibilityLabel("正在加载聊天")
                } else if index.history.isEmpty && error.isEmpty {
                    Text("暂无会话").font(.callout).foregroundStyle(.secondary)
                }
                // Lay out one phone viewport while the drawer is at rest. Avoid
                // instantiating rows as the leading edge crosses the screen.
                ForEach(index.history.prefix(12)) { historyRow($0) }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(index.history.dropFirst(12)) { historyRow($0) }
                }
            }.padding(.horizontal, 25.5).padding(.top, 17).padding(.bottom, 108)
                .buttonStyle(.plain)
        }
        .refreshable { await load() }
        .scrollIndicators(.hidden)
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0.70), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 80)
            }.ignoresSafeArea(.container, edges: .bottom)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .overlay(alignment: .bottom) { sidebarActions }
    }

    private func historyRow(_ item: JSON) -> some View {
        let pinned = session.pins.ids.contains(item.id)
        return Button {
            sidebar = false
            target = Room(channel: .cloud, id: item.id, title: item.title.string, context: projectName(item))
        } label: {
            HStack(spacing: 8) {
                Text(item.title.string.or("新会话"))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                if pinned {
                    Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary)
                        .accessibilityLabel("已置顶")
                }
                if item.run_active.flag {
                    ProgressView().controlSize(.small).accessibilityLabel("执行中")
                }
            }.font(.system(size: historySize)).tracking(0.1)
                .frame(minHeight: max(47.5, historySize * 1.5)).contentShape(Rectangle())
        }.contextMenu {
            PinRoomButton(id: item.id)
            Button("复制标题", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.title.string }
        }
        .accessibilityAction(named: pinned ? "取消置顶" : "置顶会话") {
            session.togglePin(item.id)
        }
    }

    private func sidebarLink(_ title: String, tab: Int) -> some View {
        Button {
            reveal(false)
            if selected != tab { selected = tab }
        } label: {
            HStack(spacing: 16) {
                Group {
                    switch tab {
                    case 0:
                        SidebarHomeIcon().stroke(style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
                            .frame(width: 22, height: 22)
                    case 1:
                        Image("HaviMark").renderingMode(.original).resizable().scaledToFit()
                            .frame(width: 28, height: 28)
                    default:
                        Image(systemName: "circle.grid.2x2").font(.system(size: 23, weight: .semibold))
                            .symbolVariant(.none)
                    }
                }.frame(width: 28).accessibilityHidden(true)
                Text(title).font(.system(size: linkSize, weight: .medium))
            }.frame(maxWidth: .infinity, minHeight: 55.5, alignment: .leading).contentShape(Rectangle())
        }
    }

    private var sidebarActions: some View {
        HStack(spacing: 8) {
            Button {
                reveal(false)
                typing = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil").font(.system(size: 18, weight: .medium))
                    Text("新建").font(.body.weight(.medium)).lineLimit(1)
                }.padding(.horizontal, 16).frame(minWidth: 100, minHeight: 45)
                    .contentShape(Capsule())
            }.buttonStyle(GlassTile(radius: 100, prominent: true))
                .accessibilityLabel("新建聊天")
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button { visit(.search) } label: {
                    Image(systemName: "magnifyingglass").frame(width: 45, height: 45).contentShape(Circle())
                }.accessibilityLabel("搜索聊天")
                Button { visit(.preferences) } label: {
                    SidebarSettingsIcon().stroke(style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                        .frame(width: 22, height: 22).frame(width: 45, height: 45).contentShape(Circle())
                }.accessibilityLabel("设置")
            }.font(.system(size: 20, weight: .medium)).buttonStyle(GlassTile(radius: 22.5, clear: false))
        }.padding(.horizontal, typeSize.isAccessibilitySize ? 20 : 33)
    }

    private var dock: some View {
        VStack(spacing: 4) {
            if !compose.warning.isEmpty { Notice(compose.warning).padding(.horizontal) }
            if !compose.draft.pending.isEmpty && !compose.sending {
                Button("核对上次发送的消息") {
                    submitted = compose
                    showNew = true
                }.glassButton()
            }
            Composer(model: compose, typing: $typing, options: $options) { submit() }
        }.frame(maxWidth: .infinity)
    }

    private func returnToComposer() {
        focusOnReturn = true
        target = nil
        showNew = false
    }

    private func submit() {
        guard !showNew, !compose.sending, compose.draft.pending.isEmpty else { return }
        typing = false
        submitted = compose
        compose.send()
        showNew = true
    }

    private func prepare() {
        guard !showNew else { return }
        if !compose.room.id.isEmpty { compose = ChatModel(room: Room(channel: .cloud), initial: "") }
        compose.configure(session.api, account: session.account)
        compose.writable = true
    }

    func projectName(_ item: JSON) -> String {
        index.nameByProject[item.project_id.string] ?? item.project_name.string
    }
    func load() async {
        guard !fetching else { return }
        fetching = true
        defer { loading = false; fetching = false }
        do {
            let api = session.api
            async let catalog = api.call("/haivos/projects")
            let result = try await api.call("/haivos/conversations").rows()
            try Task.checkCancellation()
            let items: [JSON]
            do { items = try await catalog.rows() } catch {
                try Task.checkCancellation()
                index = HomeIndex(rooms: result, projects: projects, pins: session.pins)
                throw error
            }
            try Task.checkCancellation()
            index = HomeIndex(rooms: result, projects: items, pins: session.pins)
            projects = items
            error = ""
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

private struct SidebarHomeIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 1, y: 10))
        path.addQuadCurve(to: CGPoint(x: 2.5, y: 7), control: CGPoint(x: 1, y: 8))
        path.addLine(to: CGPoint(x: 9, y: 1.9))
        path.addQuadCurve(to: CGPoint(x: 13, y: 1.9), control: CGPoint(x: 11, y: 0.4))
        path.addLine(to: CGPoint(x: 19.5, y: 7))
        path.addQuadCurve(to: CGPoint(x: 21, y: 10), control: CGPoint(x: 21, y: 8))
        path.addLine(to: CGPoint(x: 21, y: 18.5))
        path.addQuadCurve(to: CGPoint(x: 19, y: 20.5), control: CGPoint(x: 21, y: 20.5))
        path.addLine(to: CGPoint(x: 14.5, y: 20.5))
        path.addLine(to: CGPoint(x: 14.5, y: 16.5))
        path.addCurve(to: CGPoint(x: 7.5, y: 16.5), control1: CGPoint(x: 14.5, y: 12), control2: CGPoint(x: 7.5, y: 12))
        path.addLine(to: CGPoint(x: 7.5, y: 20.5))
        path.addLine(to: CGPoint(x: 3, y: 20.5))
        path.addQuadCurve(to: CGPoint(x: 1, y: 18.5), control: CGPoint(x: 1, y: 20.5))
        path.closeSubpath()
        return path.applying(CGAffineTransform(scaleX: rect.width / 22, y: rect.height / 22))
    }
}

private struct SidebarSettingsIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2 - 1
        func point(_ turn: CGFloat, _ scale: CGFloat) -> CGPoint {
            let angle = turn * CGFloat.pi / 3 - CGFloat.pi / 2
            return CGPoint(x: center.x + cos(angle) * radius * scale,
                           y: center.y + sin(angle) * radius * scale)
        }
        var path = Path()
        path.move(to: point(-0.5, 0.78))
        for tooth in 0..<6 {
            let t = CGFloat(tooth)
            path.addCurve(to: point(t - 0.16, 1), control1: point(t - 0.22, 0.78),
                          control2: point(t - 0.26, 0.99))
            path.addQuadCurve(to: point(t + 0.16, 1), control: point(t, 1.02))
            path.addCurve(to: point(t + 0.5, 0.78), control1: point(t + 0.26, 0.99),
                          control2: point(t + 0.22, 0.78))
        }
        path.closeSubpath()
        let hole = radius * 0.36
        path.addEllipse(in: rect.insetBy(dx: rect.midX - hole, dy: rect.midY - hole))
        return path
    }
}

private enum SidebarMotion {
    #if DEBUG
        static let scale = ProcessInfo.processInfo.environment["GALLERY"] == "sidebarMotionSlow" ? 5.0 : 1.0
    #else
        static let scale = 1.0
    #endif

    // Critically damped settling, k = 440 with a unit mass. The fade animations
    // are scoped to opacity so that moving the panel never waits on a timer.
    static let settle = Animation.spring(
        response: 2 * Double.pi / sqrt(440.0) * scale, dampingFraction: 1, blendDuration: 0)
    static let enter = Animation.timingCurve(0, 0, 0.2, 1, duration: 0.21 * scale).delay(0.10 * scale)
    static let exit = Animation.timingCurve(0.4, 0, 1, 1, duration: 0.10 * scale)
    static let cover = Animation.timingCurve(0, 0, 0.2, 1, duration: 0.10 * scale)
    static let uncover = Animation.easeOut(duration: 0.19 * scale).delay(0.10 * scale)
}

// Drag updates only move the panel and fade its backdrop. Keep the live home
// controls outside the effect, and build the panel rows in the parent, not per frame.
private struct SidebarLayer<Panel: View>: View {
    let sidebar: Bool
    let reveal: (Bool) -> Void
    let sidebarPanel: Panel
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.conservePower) private var lowPower
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceTransparency) private var opaqueSidebar
    @Environment(\.colorSchemeContrast) private var contrast
    @GestureState(resetTransaction: Transaction(animation: SidebarMotion.settle)) private var drag = SidebarDrag()
    #if DEBUG
        @State private var replay: SidebarDrag?
    #endif

    private var movement: SidebarDrag {
        #if DEBUG
            if let replay { return replay }
        #endif
        return drag
    }

    var body: some View {
        GeometryReader { geometry in
            #if DEBUG
            let _ = SidebarProbe.layer()
            #endif
            let width = max(1, min(560, geometry.size.width))
            let progress = movement.progress(open: sidebar, width: width, reduced: reduced)
            let phase = SidebarPhases(progress: progress)
            let direction: CGFloat = layoutDirection == .leftToRight ? 1 : -1
            let solid = opaqueSidebar || contrast == .increased
            ZStack(alignment: .leading) {
                sidebarBackdrop(solid: solid)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea(.container)
                    .opacity(phase.backdrop)
                    .animation(reduced ? nil : (sidebar ? SidebarMotion.cover : SidebarMotion.uncover), value: sidebar)
                    .contentShape(Rectangle()).onTapGesture { reveal(false) }
                    .accessibilityHidden(true).allowsHitTesting(sidebar)
                sidebarPanel
                    .frame(width: width, height: geometry.size.height)
                    .contentShape(Rectangle())
                    .accessibilityHidden(!sidebar)
                    .accessibilityAction(.escape) { reveal(false) }
                    .opacity(phase.content)
                    .animation(reduced ? nil : (sidebar ? SidebarMotion.enter : SidebarMotion.exit), value: sidebar)
                    .offset(x: reduced ? 0 : direction * (progress - 1) * width / 3)
                    .simultaneousGesture(sidebarGesture(opening: false, width: width))
                    .allowsHitTesting(sidebar)
                if !sidebar {
                    Color.clear.frame(width: 28).contentShape(Rectangle())
                        .gesture(sidebarGesture(opening: true, width: width))
                        .accessibilityHidden(true)
                }
            }
            #if DEBUG
            .task {
                let page = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
                if page == "sidebarProbe" {
                    try? await Task.sleep(for: .seconds(4))
                    try? await SidebarProbe.shared.run(reveal: reveal) { _, fraction in
                        var swipe = SidebarDrag()
                        swipe.update(horizontal: width * fraction, vertical: 0)
                        replay = swipe
                    } release: { opening, fraction, projection in
                        var swipe = SidebarDrag()
                        swipe.update(horizontal: width * fraction, vertical: 0)
                        withAnimation(SidebarMotion.settle) {
                            replay = nil
                            finish(swipe, opening: opening, horizontal: swipe.distance, vertical: 0,
                                   projected: width * projection, width: width)
                        }
                    }
                } else if page.hasPrefix("sidebarMotion") {
                    await recordPreview(width: width)
                }
            }
            #endif
        }
    }

    @ViewBuilder private func sidebarBackdrop(solid: Bool) -> some View {
        if solid || lowPower {
            Color.paper
        } else {
            // One system backdrop. Let more of the live page show at the trailing
            // edge; the leading tint reaches zero at 60% of the viewport.
            Rectangle().fill(.ultraThinMaterial)
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: Color.primary.opacity(0.064), location: 0),
                            .init(color: Color(uiColor: .systemBackground).opacity(0.44), location: 0.60),
                            .init(color: Color(uiColor: .systemBackground).opacity(0.60), location: 1)
                        ], startPoint: .leading, endPoint: .trailing)
                }
        }
    }

    private func sidebarGesture(opening: Bool, width: CGFloat) -> some Gesture {
        let sign: CGFloat = opening == (layoutDirection == .leftToRight) ? 1 : -1
        return DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($drag) { value, state, transaction in
                transaction.disablesAnimations = true
                state.update(horizontal: value.translation.width * sign, vertical: value.translation.height)
            }.onEnded { value in
                finish(drag, opening: opening, horizontal: value.translation.width * sign,
                       vertical: value.translation.height, projected: value.predictedEndTranslation.width * sign,
                       width: width)
            }
    }

    private func finish(_ swipe: SidebarDrag, opening: Bool, horizontal: CGFloat, vertical: CGFloat,
                        projected: CGFloat, width: CGFloat) {
        if swipe.commits(horizontal: horizontal, vertical: vertical, projected: projected, width: width) {
            reveal(opening)
        }
    }

    #if DEBUG
    // Feed scripted translations through the production drag math and spring.
    // No recording or fixture code ships in the app.
    @MainActor private func recordPreview(width: CGFloat) async {
        let documents = URL.documentsDirectory
        do {
            while !FileManager.default.fileExists(atPath: documents.appendingPathComponent("motion-start").path) {
                try await Task.sleep(for: .milliseconds(100))
            }
            try await Task.sleep(for: .milliseconds(650))
            let scale = SidebarMotion.scale
            reveal(true)
            try await Task.sleep(for: .seconds(1.25 + 0.5 * scale))
            reveal(false)
            try await Task.sleep(for: .seconds(0.75 + 0.5 * scale))
            for (opening, amount, projected) in [(true, 0.64, 0.83), (false, 0.27, 0.09), (false, 0.69, 0.88)] {
                var swipe = SidebarDrag()
                let start = ProcessInfo.processInfo.systemUptime
                var t: CGFloat = 0
                repeat {
                    try await Task.sleep(for: .milliseconds(16))
                    t = min(1, CGFloat(ProcessInfo.processInfo.systemUptime - start) / (0.68 * scale))
                    swipe.update(horizontal: width * CGFloat(amount) * t * (2 - t), vertical: 0)
                    replay = swipe
                } while t < 1
                withAnimation(SidebarMotion.settle) {
                    replay = nil
                    finish(swipe, opening: opening, horizontal: swipe.distance, vertical: 0,
                           projected: CGFloat(projected) * width, width: width)
                }
                try await Task.sleep(for: .seconds(0.85 + 0.5 * scale))
            }
            try Data().write(to: documents.appendingPathComponent("sidebar-done"))
        } catch { return }
    }
    #endif

}

private struct PinRoomButton: View {
    @Environment(Session.self) private var session
    let id: String
    var body: some View {
        let pinned = session.pins.ids.contains(id)
        Button(pinned ? "取消置顶" : "置顶会话", systemImage: pinned ? "pin.slash" : "pin") {
            session.togglePin(id)
        }
    }
}

struct RoomRow: View {
    let item: JSON
    var detail = ""
    var pinned = false
    var query = ""
    var body: some View {
        HStack(spacing: 12) {
            if item.run_active.flag {
                ProgressView().tint(.positive).controlSize(.small)
                    .frame(width: 18, height: 18)
                    .accessibilityLabel("执行中")
            }
            VStack(alignment: .leading, spacing: 3) {
                SearchMatchText(text: item.title.string.or("新会话"), query: query).font(.callout).tracking(0.1).lineLimit(2).foregroundStyle(Color.ink)
                if !detail.isEmpty { SearchMatchText(text: detail, query: query).font(.footnote).foregroundStyle(Color.subtext).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if pinned {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(Color.slate).accessibilityLabel("已置顶")
            }
            let date = item.shortDate
            if !date.isEmpty {
                Text(date).font(.caption).foregroundStyle(Color.quiet).lineLimit(1)
            }
        }.frame(minHeight: 32).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

struct Directory: View {
    @Environment(Session.self) var session
    var project = ""
    var title = "所有会话"
    var device = ""
    var focusSearch = false
    var seed: [JSON] = []
    @State private var index = DirectoryIndex()
    @State private var changing = Set<String>()
    @State private var edits = 0
    @State private var generation = 0
    private var pins: RoomPins { device.isEmpty ? session.pins : RoomPins() }
    @State private var query = ""
    @State private var error = ""
    @State private var loading = true
    @State private var rename: JSON?
    @State private var move: JSON?
    @State private var remove: JSON?
    @State private var name = ""
    @State private var settings = false
    @State private var updatedName = ""
    @State private var removed = false
    @Environment(\.dismiss) private var dismiss
    private var globalSearch: Bool { device.isEmpty && project.isEmpty }
    private var term: String { query.trimmed }
    private var searchesMessages: Bool { device.isEmpty && term.unicodeScalars.count >= 2 }
    private var recent: some View {
        Section {
            ForEach(session.recentSearches.terms, id: \.self) { word in
                HStack {
                    Button { query = word } label: {
                        Label(word, systemImage: "clock").lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    Button { session.recentSearches.remove(word) } label: {
                        Image(systemName: "xmark").font(.footnote).foregroundStyle(Color.subtext)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("移除搜索“\(word)”")
                }.buttonStyle(.plain)
            }
        } header: {
            HStack {
                Text("最近搜索")
                Spacer()
                Button("清空") { session.recentSearches = RecentSearches() }
                    .accessibilityLabel("清空最近搜索")
            }
        }
    }
    var projectTitle: String { updatedName.or(title) }
    var channel: Channel { device.isEmpty ? .cloud : .computer(device) }
    var body: some View {
        let results = index.results(term)
        return GlassList(loading: loading && index.isEmpty, placeholder: true) {
            if !error.isEmpty {
                Notice(error)
                Button("重新加载", systemImage: "arrow.clockwise") { Task { await load() } }.glassButton()
            }
            if globalSearch && term.isEmpty && !session.recentSearches.terms.isEmpty { recent }
            if !device.isEmpty && !project.isEmpty { BranchPicker(device: device, project: project) }
            if device.isEmpty && !project.isEmpty && term.isEmpty {
                NavigationLink {
                    Chat(room: Room(channel: .cloud, project: project, context: project.isEmpty ? "" : projectTitle))
                } label: {
                    Label("新建会话", systemImage: "square.and.pencil").foregroundStyle(Color.brand)
                }
                NavigationLink {
                    ProjectBranches(project: project, name: projectTitle)
                } label: {
                    Label("分支与工作树", systemImage: "arrow.triangle.branch")
                }
            }
            if results.isEmpty && !loading && error.isEmpty {
                if term.isEmpty {
                    StatePanel(
                        title: "还没有会话", detail: device.isEmpty ? "新建会话后，记录会保存在这里。" : "请先在电脑端新建会话。",
                        symbol: "text.bubble")
                } else if !searchesMessages {
                    StatePanel(title: "没有匹配的会话", detail: device.isEmpty ? "输入至少两个字符可搜索消息内容。" : "换个关键词试试。", symbol: "magnifyingglass")
                }
            }
            ForEach(results) { section in
                Section(section.title) {
                    ForEach(section.rows) { row in roomLink(row) }
                }
            }
            if searchesMessages && (project.isEmpty || index.allowed != nil) {
                MessageHits(query: term, hasTitles: !results.isEmpty, allowed: index.allowed)
                    .id(edits)
            }
        }.navigationTitle(projectTitle)
        .safeAreaInset(edge: .top, spacing: 0) {
            GlassSearchField(text: $query, prompt: device.isEmpty ? "搜索标题、项目或消息内容" : "搜索会话或项目", autofocus: focusSearch) {
                if globalSearch { session.recentSearches.submit(term) }
            }
        }
        .sensoryFeedback(.selection, trigger: session.pins)
        .toolbar {
            if !project.isEmpty && device.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("项目设置", systemImage: "slider.horizontal.3") { settings = true }
                }
            }
        }
        .appSheet(isPresented: $settings, onDismiss: { if removed { dismiss() } else { Task { await load() } } }) {
            ProjectSettings(id: project, title: $updatedName, removed: $removed)
        }
        .task {
            if loading && device.isEmpty && !seed.isEmpty {
                index = DirectoryIndex(rows: seed, project: project, pins: pins)
            }
            await load()
        }
        .refreshable { await load() }
        .onChange(of: session.pins) { if device.isEmpty { index.regroup(pins) } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in index.regroup(pins) }
        .appSheet(item: $move, onDismiss: { Task { await load() } }) { MoveRoom(item: $0, device: device) }
        .alert(
            "修改会话名称", isPresented: .init(get: { rename != nil }, set: { if !$0 { rename = nil } }),
            presenting: rename
        ) { item in
            TextField("名称", text: $name)
            Button("保存") { change(item.id, name.trimmed) }.disabled(name.trimmed.isEmpty)
            Button("取消", role: .cancel) {}
        }.confirmationDialog(
            "删除“\(remove?.title.string ?? "")”及其会话记录？",
            isPresented: .init(get: { remove != nil }, set: { if !$0 { remove = nil } }), titleVisibility: .visible,
            presenting: remove
        ) { item in
            Button("删除", role: .destructive) { change(item.id, nil) }
        }
    }

    private func roomLink(_ row: JSON) -> some View {
        NavigationLink {
            Chat(
                room: Room(
                    channel: channel, id: row.id, title: row.title.string,
                    context: device.isEmpty ? row.project_name.string : title))
        } label: {
            RoomRow(
                item: row, detail: project.isEmpty ? row.project_name.string : "",
                pinned: device.isEmpty && session.pins.ids.contains(row.id), query: term
            )
        }.contextMenu {
            if device.isEmpty { PinRoomButton(id: row.id) }
            Button("复制标题", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.title.string }
            if !row.run_active.flag {
                Button("重命名", systemImage: "pencil") { name = row.title.string; rename = row }
                if row.project_id.string.isEmpty {
                    Button("加入项目", systemImage: "folder.badge.plus") { move = row }
                }
                Divider()
                Button("删除会话", systemImage: "trash", role: .destructive) { remove = row }
            }
        }.swipeActions(edge: .leading, allowsFullSwipe: false) {
            if device.isEmpty { PinRoomButton(id: row.id).tint(.slate) }
        }.swipeActions(allowsFullSwipe: false) {
            if !row.run_active.flag {
                Button("删除", role: .destructive) { remove = row }
                if row.project_id.string.isEmpty {
                    Button("加入项目") { move = row }.tint(.slate)
                }
                Button("改名") {
                    name = row.title.string
                    rename = row
                }.tint(.brand)
            }
        }
        .disabled(changing.contains(row.id))
    }

    func change(_ id: String, _ name: String?) {
        guard !id.isEmpty, changing.insert(id).inserted else { return }
        let api = session.api
        let token = session.account?.token
        Task {
            defer { changing.remove(id) }
            do {
                let path = "/haivos/conversations/" + id.escaped
                if !device.isEmpty {
                    var fields = ["conversation_id": id]
                    if let name { fields["title"] = name }
                    _ = try await api.relay(
                        device, name == nil ? "delete-conversation" : "rename-conversation", fields)
                } else if let name {
                    try await api.call(path + "/rename", ["title": name])
                } else {
                    try await api.call(path, method: "DELETE")
                }
                guard token == session.account?.token else { return }
                if name == nil {
                    session.history.remove(Room(channel: channel, id: id))
                    session.attachments = AttachmentCache()
                    if device.isEmpty && session.pins.ids.contains(id) { session.togglePin(id) }
                }
                index.applyConfirmed(id: id, title: name, pins: pins)
                edits += 1
                await load()
            } catch {
                if token == session.account?.token { self.error = error.localizedDescription }
            }
        }
    }
    func load() async {
        generation += 1
        let request = generation
        defer { if request == generation { loading = false } }
        do {
            let rows: [JSON]
            if device.isEmpty {
                rows = try await session.api.call("/haivos/conversations").rows()
            } else {
                rows = try await session.api.relay(device, "conversations").rows()
            }
            guard request == generation, !Task.isCancelled else { return }
            index = DirectoryIndex(rows: rows, project: project, pins: pins)
            error = ""
        } catch { if request == generation && !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

struct Projects: View {
    @Environment(Session.self) var session
    @Environment(\.scenePhase) private var phase
    @State var creating = false
    @State private var importing = false
    @State private var name = ""
    @State private var error = ""
    @State private var rows = [JSON]()
    @State private var query = ""
    @State private var requests = ProjectRequests()
    private var busy: Bool { requests.busy }
    var body: some View {
        let search = ListSearch(query)
        let matches = search.term.isEmpty ? rows : rows.filter {
            search.matches($0.name.string) || search.matches($0.source.full_name.string)
        }
        let polling = phase == .active && rows.contains { ["accepted", "cloning", "preparing"].contains($0.source.status.string) }
        return GlassList(loading: busy && rows.isEmpty, placeholder: true) {
            if !error.isEmpty { Notice(error) }
            Section {
                ForEach(matches) {
                    row in
                    NavigationLink {
                        Directory(project: row.id, title: row.name.string)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            FeatureRow(
                                title: row.name.string,
                                detail: row.source.missing ? "" : row.source.full_name.string,
                                icon: row.source.missing ? "folder" : "arrow.triangle.branch", query: search.term)
                            if !row.source.missing {
                                Text(
                                    row.source.branch.string + " · "
                                        + statusName(row.source.status.string)
                                ).font(.caption).foregroundStyle(Color.subtext)
                                Notice(row.source.error.string)
                            }
                        }
                    }.disabled(!row.source.missing && row.source.status.string != "ready")
                    if ["failed", "interrupted"].contains(row.source.status.string) {
                        Button("重试导入 " + row.name.string) {
                            Task { await load(retry: row) }
                        }.glassButton().disabled(busy)
                    }
                }
                if !busy && rows.isEmpty && error.isEmpty {
                    StatePanel(title: "还没有项目", detail: "点右上角的加号创建项目，或导入已有仓库。", symbol: "folder.badge.plus")
                } else if !busy && matches.isEmpty && error.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
        }.navigationTitle("项目").searchable(text: $query, prompt: "搜索项目")
            .toolbar {
                Menu {
                    Button("新建项目", systemImage: "folder.badge.plus") { creating = true }
                    Button("从 GitHub 导入", systemImage: "arrow.down.circle") { importing = true }
                } label: {
                    Label("添加项目", systemImage: "plus")
                }.disabled(busy)
            }
            .appSheet(isPresented: $importing, onDismiss: { Task { await load() } }) { ImportRepository() }
            .alert("新建云端项目", isPresented: $creating) {
                TextField("项目名称", text: $name)
                Button("新建") { Task { await load(create: true) } }.disabled(name.trimmed.isEmpty)
                Button("取消", role: .cancel) {}
            }.task(id: phase) { if phase == .active { await load() } }.refreshable { await load() }
            .task(id: polling) {
                while polling && !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(4)) } catch { break }
                    if !busy { await load() }
                }
            }
    }
    func load(create: Bool = false, retry: JSON? = nil) async {
        guard let ticket = requests.begin(write: create || retry != nil) else { return }
        defer { requests.finish(ticket) }
        do {
            if create {
                try await session.api.call(
                    "/haivos/projects", ["name": name.trimmed, "mode": "new", "user_id": "default"])
                name = ""
                query = ""
            } else if let retry {
                try await session.api.call("/haivos/projects/" + retry.id.escaped + "/source/retry",
                                           ["request_id": identifier(), "expected_revision": retry.source.revision.number])
            }
            let snapshot = try await session.api.call("/haivos/projects").rows()
            guard requests.current(ticket), !Task.isCancelled else { return }
            rows = snapshot
            error = ""
        } catch { if requests.current(ticket) && !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

private struct MessageHits: View {
    let query: String
    let hasTitles: Bool
    let allowed: Set<String>?
    @Environment(Session.self) private var session
    @State private var hits = [JSON]()
    @State private var retry = 0
    private struct SearchRequest: Hashable {
        let term: String
        let retry: Int
    }
    @State private var last = ""
    @State private var error = ""
    var body: some View {
        Section("消息内容") {
            if query.unicodeScalars.count > 200 {
                Text("全文搜索最多支持 200 个字符。").foregroundStyle(Color.subtext)
            } else if last != query {
                ProgressView().frame(maxWidth: .infinity)
            } else if !error.isEmpty {
                Notice(error)
                Button("重新搜索", systemImage: "arrow.clockwise") {
                    last = ""
                    retry += 1
                }.glassButton()
            } else {
                let matches = hits.filter { allowed?.contains($0.conversation_id.string) ?? true }
                if matches.isEmpty {
                    Text(hasTitles ? "未找到相关消息" : "没有匹配的会话或消息，换个关键词试试。").foregroundStyle(Color.subtext)
                }
                ForEach(Array(matches.enumerated()), id: \.offset) { _, hit in
                    NavigationLink {
                        Chat(
                            room: Room(channel: .cloud, id: hit.conversation_id.string, title: hit.title.string),
                            anchor: hit.message_id.string)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            SearchMatchText(text: hit.title.string.or("新会话"), query: query).font(.subheadline.weight(.semibold))
                            SearchMatchText(text: hit.excerpt.string, query: query).font(.callout).foregroundStyle(Color.subtext).lineLimit(
                                4)
                        }.padding(.vertical, 3)
                    }
                }
            }
        }.task(id: SearchRequest(term: query, retry: retry)) {
            guard (2...200).contains(query.unicodeScalars.count) else { return }
            do {
                try await Task.sleep(for: .milliseconds(380))
                let answer = try await session.api.call("/haivos/conversations/message-search?q=" + query.escaped)
                    .rows()
                try Task.checkCancellation()
                hits = answer.filter { !$0.conversation_id.string.isEmpty && !$0.message_id.string.isEmpty }
                error = ""
                last = query
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                    last = query
                }
            }
        }
    }
}
