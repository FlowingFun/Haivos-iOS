import SwiftUI

struct MainTabs: View {
    @State private var selected: Int

    init(selected: Int = 0) {
        _selected = State(initialValue: selected)
    }

    @ScaledMetric(relativeTo: .title2) private var linkSize: CGFloat = 22
    @ScaledMetric(relativeTo: .body) private var historySize: CGFloat = 16.5
    @Environment(Session.self) var session
    @State private var index = HomeIndex()
    @State private var fetching = false
    @State private var error = ""
    @State private var loading = true
    @ScaledMetric(relativeTo: .body) private var greetingSize: CGFloat = 18
    @Environment(\.dynamicTypeSize) private var typeSize
    private enum Place: Hashable { case search, preferences }
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var sidebar = SidebarPresentation()
    @State private var moreAtRoot = false
    @State private var place: Place?
    @State private var target: Room?
    @State private var compose = ChatModel(room: Room(channel: .cloud), initial: "")
    @State private var inlineActive = false
    @State private var focusOnReturn = false
    @FocusState private var typing: Bool
    @Environment(\.scenePhase) var phase
    var active: Int { index.running.count }
    var body: some View {
        #if DEBUG
        let _ = SidebarProbe.root()
        #endif
        // Cover the tab bar instead of hiding it. Changing its visibility resizes
        // both the composer and the entire history viewport during the first frame.
        let tabs = session.shortcuts.tabs
        WorkspaceTabs(selected: $selected, openSidebar: { reveal(true) },
                      moreAtRoot: $moreAtRoot, home: home, tabs: tabs)
        .overlay {
            if (selected == WorkspaceTab.home.id && place == nil && target == nil)
                || (selected == WorkspaceTab.more.id && moreAtRoot) {
                SidebarLayer(presentation: sidebar, reveal: reveal, sidebarPanel: sidebarPanel(tabs),
                             actions: sidebarActions)
            }
        }
    }

    private var refreshHome: Bool {
        phase == .active && selected == 0 && place == nil && target == nil
    }

    private var home: some View {
        Chat(continuing: compose, tabRoot: true, home: HomeChat(
            active: inlineActive, focus: $typing, welcome: { AnyView(homeContent) },
            begin: { inlineActive = true }, sidebar: { reveal(true) }, preferences: { visit(.preferences) }
        ), newChat: returnToComposer)
            .id(ObjectIdentifier(compose))
            .navigationDestination(item: $place) { destination($0) }
            .sensoryFeedback(.selection, trigger: session.pins)
            .onChange(of: session.pins) { index.orderHistory(session.pins) }
            .task(id: refreshHome) {
                #if DEBUG
                    // Capture the first frame before either network response arrives.
                    if ProcessInfo.processInfo.environment["GALLERY"] == "homeLoadingDark" { return }
                #endif
                while refreshHome && !Task.isCancelled {
                    await load()
                    do { try await Task.sleep(for: .seconds(active == 0 ? 30 : 8)) } catch { break }
                }
            }
            .navigationDestination(item: $target) { Chat(room: $0, newChat: returnToComposer) }
            .onAppear {
                prepare()
                if focusOnReturn {
                    focusOnReturn = false
                    typing = true
                }
            }
            #if DEBUG
                .task {
                    if ["sidebar", "sidebarDark", "sidebarLarge", "sidebarAccent", "sidebarAccentDark", "sidebarPin", "sidebarFull", "sidebarFullDark", "sidebarUnpin", "sidebarReplace"].contains(ProcessInfo.processInfo.environment["GALLERY"] ?? "") {
                        sidebar.open = true
                    } else if let page = ProcessInfo.processInfo.environment["GALLERY"], page.hasPrefix("flow") {
                        if ["flowMotion", "flowTap", "flowStable"].contains(page) { Gallery.settled = true; return }
                        do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
                        compose.draft.text = Gallery.question
                        inlineActive = true
                        compose.send()
                        if page != "flowDone" { Gallery.settled = true }
                    } else if ProcessInfo.processInfo.environment["GALLERY"] == "homeKeyboard" {
                        do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
                        compose.draft.text = "帮我检查这份周报"
                        typing = true
                        Gallery.settled = true
                    } else if ProcessInfo.processInfo.environment["GALLERY"] == "inputRefold" {
                        do {
                            try await Task.sleep(for: .milliseconds(750))
                            typing = true
                            compose.draft.text = "帮我检查这份周报\n核对数字\n补上结论"
                            try await Task.sleep(for: .seconds(2))
                            compose.draft.text = "帮我检查这份周报"
                            try await Task.sleep(for: .milliseconds(500))
                            typing = false
                            Gallery.settled = true
                        } catch { return }
                    } else if ["composeDark", "typedHome"].contains(ProcessInfo.processInfo.environment["GALLERY"] ?? "") {
                        compose.draft.text = "帮我检查这份周报"
                        Gallery.settled = true
                    }
                }
            #endif
            .onChange(of: inlineActive) {
                guard !inlineActive else { return }
                prepare()
                if focusOnReturn {
                    focusOnReturn = false
                    typing = true
                }
            }
    }

    @ViewBuilder private func destination(_ place: Place) -> some View {
        switch place {
        case .search: Directory(focusSearch: true, seed: index.rooms)
        case .preferences: Preferences()
        }
    }

    private func reveal(_ open: Bool) {
        if open {
            if typing { typing = false }
            if selected == WorkspaceTab.more.id {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                // Refresh after settling. Replacing the row set mid-gesture
                // forces the scroll view to measure the visible titles again.
                Task {
                    if !reduced { try? await Task.sleep(for: .milliseconds(300)) }
                    guard sidebar.open && selected == WorkspaceTab.more.id else { return }
                    await load()
                }
            }
        }
        sidebar.open = open
    }

    private func visit(_ page: Place) {
        sidebar.open = false
        selected = WorkspaceTab.home.id
        target = nil
        place = page
    }

    private var showWelcome: Bool {
        !typing && compose.draft.text.isEmpty && compose.files.isEmpty && compose.documents.isEmpty
            && (!index.latest.isEmpty || error.isEmpty)
    }

    private var homeContent: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 14) {
                        if showWelcome { welcome.transition(.opacity) }
                        if !error.isEmpty { Notice(error) }
                    }
                    .animation(reduced ? nil : .easeOut(duration: 0.16), value: showWelcome)
                    .frame(maxWidth: 480).padding(.horizontal, 24)
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }.scrollDismissesKeyboard(.interactively)
                    .refreshable { await load() }
                    .background { Color.clear.contentShape(Rectangle()).onTapGesture { typing = false } }
            }
        }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "早上好"
        case 12..<18: return "下午好"
        default: return "晚上好"
        }
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            VStack(spacing: 5) {
                Text(greeting).fontWeight(.semibold)
                Text("今天想做些什么？").foregroundStyle(Color.subtext)
            }.font(.system(size: greetingSize)).lineSpacing(3).multilineTextAlignment(.center)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            if !index.latest.isEmpty {
                Color.clear.frame(height: 26).accessibilityHidden(true)
                RecentStack(items: index.latest, project: projectName) { item in
                    target = Room(channel: .cloud, id: item.id, title: item.title.string, context: projectName(item))
                }
            }
        }.foregroundStyle(Color.ink)
    }

    private func sidebarPanel(_ tabs: [WorkspaceTab]) -> some View {
        #if DEBUG
        SidebarProbe.panel()
        #endif
        return GeometryReader { bounds in
            // Reserve space for at least three titles and the fixed actions.
            // On short screens keep all links reachable in a single vertical list.
            let pinLinks = !typeSize.isAccessibilitySize &&
                bounds.size.height >= 340 + CGFloat(tabs.count) * max(55.5, linkSize * 1.5)
            VStack(spacing: 0) {
                if pinLinks { sidebarLinks(tabs) }
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        if !pinLinks { sidebarLinks(tabs) }
                        sidebarHistory.padding(.horizontal, 25.5).padding(.bottom, 108)
                    }
                    .background { SidebarHistoryAxisLock().allowsHitTesting(false) }
                }
                #if DEBUG
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
                    SidebarProbe.shared.historyTop($0)
                }
                #endif
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                .refreshable { await load() }
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, Color.canvas.opacity(0.64), Color.canvas.opacity(0.94)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 106).allowsHitTesting(false)
                }
            }
            .buttonStyle(RowPress())
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private func sidebarLinks(_ tabs: [WorkspaceTab]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(tabs) { tab in sidebarLink(tab) }
            Text("聊天").font(.system(size: historySize, weight: .medium))
                .frame(minHeight: 47.5).padding(.top, 21.5)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 25.5).padding(.top, 17)
    }

    private var sidebarHistory: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !error.isEmpty { Notice(error) }
            if loading {
                ProgressView().accessibilityLabel("正在加载聊天")
            } else if index.history.isEmpty && error.isEmpty {
                Text("暂无会话").font(.callout).foregroundStyle(Color.quiet)
            }
            // Lay out one phone viewport while the drawer is at rest. Avoid
            // instantiating rows as the leading edge crosses the screen.
            ForEach(index.history.prefix(12)) { historyRow($0) }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(index.history.dropFirst(12)) { historyRow($0) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func historyRow(_ item: JSON) -> some View {
        let pinned = session.pins.ids.contains(item.id)
        let running = item.run_active.flag
        // Only the title owns the action. Keep spacing, alignment and status
        // outside the button so the trailing gutter remains a drag surface.
        return HStack(spacing: 8) {
            Button {
                sidebar.open = false
                selected = WorkspaceTab.home.id
                place = nil
                target = Room(channel: .cloud, id: item.id, title: item.title.string, context: projectName(item))
            } label: {
                Text(item.title.string.or("新会话"))
                    .font(.system(size: historySize)).lineSpacing(2)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .multilineTextAlignment(.leading)
                    .contentShape(.interaction, Rectangle())
            }
            .buttonStyle(RowPress())
            #if DEBUG
            .modifier(SidebarTitleCheck(id: item.id))
            .accessibilityIdentifier("sidebar-history-" + item.id)
            #endif
            .accessibilityValue(pinned ? (running ? "已置顶，执行中" : "已置顶") : (running ? "执行中" : ""))
            .contextMenu {
                PinRoomButton(id: item.id)
                Button("复制标题", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.title.string }
            }
            .accessibilityAction(named: pinned ? "取消置顶" : "置顶会话") {
                session.togglePin(item.id)
            }
            Spacer(minLength: 0)
            if pinned {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(Color.quiet).accessibilityHidden(true)
            }
            if running {
                // Hidden sidebar rows stay mounted. A status dot needs no ongoing animation.
                Circle().fill(Color.positive).frame(width: 6, height: 6).accessibilityHidden(true)
            }
        }
        .padding(.vertical, typeSize.isAccessibilitySize ? 6 : 0)
        .frame(minHeight: max(47.5, historySize * 1.5))
    }

    private func sidebarLink(_ tab: WorkspaceTab) -> some View {
        HStack(spacing: 16) {
            WorkspaceGlyph(tab: tab, sidebar: true).symbolVariant(.none)
                .frame(width: 28).accessibilityHidden(true)
            Text(tab.title).font(.system(size: linkSize, weight: .medium)).lineSpacing(2)
                .multilineTextAlignment(.leading)
                // A newly pinned tool must not inherit the compact
                // proposal of a two-character neighbour during insertion.
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
        }
        .frame(minHeight: 48).contentShape(Rectangle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(SidebarLinkControl(tab: tab, selected: tab.id == selected) {
            reveal(false)
            if selected != tab.id { selected = tab.id }
        })
        .frame(maxWidth: .infinity, minHeight: 55.5, alignment: .leading)
    }

    private var sidebarActions: some View {
        HStack(spacing: 8) {
            Button {
                reveal(false)
                let switching = selected != WorkspaceTab.home.id
                selected = WorkspaceTab.home.id
                place = nil
                if inlineActive || switching { returnToComposer() } else { typing = true }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil").font(.system(size: 18, weight: .medium))
                    Text("新建").font(.body.weight(.medium)).lineLimit(1)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }.padding(.horizontal, 16).frame(minWidth: 100, minHeight: 45)
                    .contentShape(Capsule())
            }.buttonStyle(FloatingGlass(prominent: true))
                .accessibilityLabel("新建聊天")
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button { visit(.search) } label: {
                    Image(systemName: "magnifyingglass")
                }.accessibilityLabel("搜索聊天")
                Button { visit(.preferences) } label: {
                    SidebarSettingsIcon().stroke(style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                        .frame(width: 19, height: 19)
                }.accessibilityLabel("设置")
            }.buttonStyle(WorkspaceHeaderButton())
        }.padding(.horizontal, typeSize.isAccessibilitySize ? 20 : 33)
    }

    private func returnToComposer() {
        focusOnReturn = true
        target = nil
        if inlineActive {
            inlineActive = false
            compose = ChatModel(room: Room(channel: .cloud), initial: "")
            prepare()
        }
    }

    private func prepare() {
        guard !inlineActive else { return }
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
        defer {
            if loading { loading = false }
            fetching = false
        }
        do {
            let pins = session.pins
            let result = try await index.refresh(api: session.api, pins: pins)
            try Task.checkCancellation()
            if var replacement = result.index {
                if pins != session.pins { replacement.orderHistory(session.pins) }
                index = replacement
            }
            if error != result.warning { error = result.warning }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

// The first tap unfolds the stack. Only the front label is interactive
// when collapsed, while the next two cards expose their lower edges.
private struct RecentStack: View {
    let items: ArraySlice<JSON>
    let project: (JSON) -> String
    let open: (JSON) -> Void
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    private var stacked: Bool { items.count > 1 && !expanded }
    private var canFold: Bool { expanded && !typeSize.isAccessibilitySize }
    var body: some View {
        #if DEBUG
        let _ = SidebarProbe.stack()
        #endif
        // The home index is capped at four rows. Keep their labels, plates and
        // menus mounted so the first expansion doesn't construct them mid-spring.
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { depth, item in
                let first = depth == 0
                let hidden = !first && stacked
                Button {
                    if first && stacked { setExpanded(true) } else { open(item) }
                } label: {
                    RecentCard(item: item, name: project(item)).equatable()
                }
                .buttonStyle(CardPress())
                .contextMenu { if !first || !stacked { PinRoomButton(id: item.id) } }
                .accessibilityIdentifier(first && stacked ? "recent-expand" : "recent-room-\(item.id)")
                .accessibilityHint(first && stacked ? "展开最近会话" : "打开会话")
                .accessibilityValue(first && stacked ? "共 \(items.count) 条" : "")
                .modifier(RecentCardSlot(depth: depth, hidden: hidden))
                .zIndex(Double(items.count - depth))
            }
            if items.count > 1 {
                Button { setExpanded(false) } label: {
                    Image(systemName: "chevron.up").font(.subheadline.weight(.medium))
                        .frame(width: 44, height: 44).contentShape(Circle())
                }.buttonStyle(FloatingGlass())
                    .accessibilityLabel("收起最近会话")
                    .accessibilityIdentifier("recent-collapse")
                    .padding(.top, 20)
                    .modifier(RecentVisibility(hidden: stacked))
            }
        }
        .onChange(of: items.count) { if items.count < 2 { expanded = false } }
        .modifier(RecentStackMotion(stacked: stacked, canFold: canFold, change: setExpanded))
        #if DEBUG
        .onAppear {
            let scene = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
            if ["homeOpen", "homeOpenDark"].contains(scene) { expanded = true }
            if ["cardColors", "home", "homeLarge", "homeOpen", "dark", "homeOpenDark"].contains(scene) {
                Gallery.settled = true
            }
        }
        #endif
    }

    private func setExpanded(_ value: Bool) {
        withAnimation(reduced ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.85)) {
            expanded = value
        }
    }

}

private struct RecentVisibility: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        content.fixedSize(horizontal: false, vertical: true)
            .frame(height: hidden ? 0 : nil, alignment: .bottom)
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden).accessibilityHidden(hidden)
    }
}

private struct RecentCard: View, Equatable {
    let item: JSON
    let name: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var textSize: CGFloat = 15.5
    @ScaledMetric(relativeTo: .footnote) private var metadataSize: CGFloat = 14

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.name == rhs.name && lhs.item.title.string == rhs.item.title.string
            && lhs.item.run_active.flag == rhs.item.run_active.flag
            && lhs.item.project_id.string == rhs.item.project_id.string
            && lhs.item.updated_at.string == rhs.item.updated_at.string
            && lhs.item.created_at.string == rhs.item.created_at.string
    }

    var body: some View {
        #if DEBUG
        let _ = SidebarProbe.card()
        #endif
        let running = item.run_active.flag
        return HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: 11) {
            RecentBadge(running: running, project: !name.isEmpty || !item.project_id.string.isEmpty)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title.string.or("新会话")).fontWeight(.semibold)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : (typeSize >= .xxLarge ? 2 : 1))
                    .fixedSize(horizontal: false, vertical: true)
                let metadata = typeSize.isAccessibilitySize || (running && typeSize >= .xxLarge)
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 6))
                metadata {
                    Text(name.isEmpty ? item.shortDate.or("最近会话") : name)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    if running {
                        HStack(spacing: 6) {
                            Circle().fill(Color.positive).frame(width: 5, height: 5).accessibilityHidden(true)
                            Text("执行中").lineLimit(1)
                        }.layoutPriority(1)
                    }
                }.font(.system(size: metadataSize)).foregroundStyle(Color.subtext)
            }.font(.system(size: textSize)).lineSpacing(3).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// The icon follows conversation metadata, never the title or the row position.
private struct RecentBadge: View {
    let running: Bool
    let project: Bool

    var body: some View {
        CardGlyph(symbol: running ? "bolt" : (project ? "folder" : "ellipsis.bubble"),
                  tone: running ? .violet : (project ? .amber : .sky),
                  round: running, halo: true)
    }
}

private extension EnvironmentValues {
    @Entry var recentPull: CGFloat = 0
}

// Keep a card's own surface throughout the transition. When folded its
// label takes no space and the surface ends just below the preceding card.
// Limit the rear surface height so a long hidden title never sticks out above.
private struct RecentCardSlot: ViewModifier {
    let depth: Int
    let hidden: Bool
    @Environment(\.recentPull) private var pull

    func body(content: Content) -> some View {
        let rear = hidden && depth <= 2
        let inset: CGFloat = rear ? CGFloat(depth) * (10 - 2 * pull) : 0
        let gap: CGFloat = depth == 0 ? 0 : hidden ? (rear ? 8 + pull * 3 : 0) : 15
        content
            .modifier(RecentVisibility(hidden: hidden))
            .background(alignment: .bottom) {
                CardSurface(radius: 22, stacked: true)
                    .frame(minHeight: 54)
                    .padding(.horizontal, inset)
                    .opacity(hidden && !rear ? 0 : 1)
            }
            .padding(.top, gap)
    }
}

private struct RecentStackMotion: ViewModifier {
    let stacked: Bool
    let canFold: Bool
    let change: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.3, dampingFraction: 0.9)))
    private var gesturePull: CGFloat = 0
    #if DEBUG
    @State private var sample: CGFloat?
    private var pull: CGFloat { sample ?? gesturePull }
    #else
    private var pull: CGFloat { gesturePull }
    #endif

    func body(content: Content) -> some View {
        let distance = reduced ? 0 : pull
        content
            .environment(\.recentPull, max(0, -distance))
            .offset(y: distance * 8)
            // Only reset uses a spring. Starting and reversing track the finger.
            .highPriorityGesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .global)
                    .updating($gesturePull) { value, state, transaction in
                        guard !reduced else { return }
                        transaction.animation = nil
                        let d = value.translation
                        state = RecentStackGesture.pull(expanded: !stacked, x: d.width, y: d.height)
                    }
                    .onEnded { value in
                        let d = value.translation
                        guard stacked || canFold, RecentStackGesture.commits(expanded: !stacked,
                            x: d.width, y: d.height, velocity: value.velocity.height) else { return }
                        change(stacked)
                    },
                including: stacked || canFold ? .all : .subviews
            )
            #if DEBUG
            .task {
                let scene = ProcessInfo.processInfo.environment["GALLERY"]
                if scene == "stackProbe" {
                    try? await Task.sleep(for: .seconds(3))
                    try? await SidebarProbe.shared.runStack(pull: { sample = $0 }, change: change)
                } else if scene == "stackCardsMotion" {
                    let dir = URL.documentsDirectory
                    do {
                        while !FileManager.default.fileExists(atPath: dir.appendingPathComponent("motion-start").path) {
                            try await Task.sleep(for: .milliseconds(100))
                        }
                        try await Task.sleep(for: .milliseconds(700))
                        for expand in [true, false] {
                            change(expand)
                            try await Task.sleep(for: .seconds(1.6))
                        }
                        for expand in [true, false] {
                            for i in 1...28 {
                                sample = CGFloat(i) / 28 * (expand ? -1 : 1)
                                try await Task.sleep(for: .milliseconds(16))
                            }
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { sample = nil }
                            change(expand)
                            try await Task.sleep(for: .seconds(1.6))
                        }
                        try Data().write(to: dir.appendingPathComponent("stack-done"))
                    } catch { return }
                }
            }
            #endif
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
                SearchMatchText(text: item.title.string.or("新会话"), query: query).interfaceText(.row).lineLimit(2).foregroundStyle(Color.ink)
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
    var remoteProjects: [String: String] = [:]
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
                }.buttonStyle(RowPress())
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
                        title: "还没有会话", detail: "新建会话后，记录会保存在这里。",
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
                HeaderControl(placement: .topBarTrailing) {
                    Button("项目设置", systemImage: "slider.horizontal.3") { settings = true }
                }
            }
        }
        .appSheet(isPresented: $settings, onDismiss: { if removed { dismiss() } else { Task { await load() } } }) {
            ProjectSettings(id: project, title: $updatedName, removed: $removed)
        }
        .task {
            if loading && !seed.isEmpty {
                index = DirectoryIndex(rows: ComputerRooms.named(seed, projects: remoteProjects), project: project, pins: pins)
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
                    project: device.isEmpty ? "" : row.project_id.string,
                    context: device.isEmpty ? row.project_name.string :
                        ComputerRooms.context(host: title, project: row.project_name.string)))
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
            index = DirectoryIndex(rows: ComputerRooms.named(rows, projects: remoteProjects), project: project, pins: pins)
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
                HeaderControl(placement: .topBarTrailing) {
                    Menu {
                        Button("新建项目", systemImage: "folder.badge.plus") { creating = true }
                        Button("从 GitHub 导入", systemImage: "arrow.down.circle") { importing = true }
                    } label: {
                        Label("添加项目", systemImage: "plus")
                    }.disabled(busy)
                }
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
    private struct Hit {
        let row: JSON
        let snippet: String

        init(_ row: JSON, query: String) {
            self.row = row
            let text = row.excerpt.string
            snippet = MessageMatch.excerpt(text, match: text.range(of: query, options: ListSearch.options))
        }
    }
    @State private var hits = [Hit]()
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
                let matches = hits.filter { allowed?.contains($0.row.conversation_id.string) ?? true }
                if matches.isEmpty {
                    Text(hasTitles ? "未找到相关消息" : "没有匹配的会话或消息，换个关键词试试。").foregroundStyle(Color.subtext)
                }
                ForEach(Array(matches.enumerated()), id: \.offset) { _, result in
                    let hit = result.row
                    NavigationLink {
                        Chat(
                            room: Room(channel: .cloud, id: hit.conversation_id.string, title: hit.title.string),
                            anchor: hit.message_id.string)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            SearchMatchText(text: hit.title.string.or("新会话"), query: query).interfaceText(.emphasizedRow)
                            SearchMatchText(text: result.snippet, query: query).font(.callout).foregroundStyle(Color.subtext).lineLimit(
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
                    .map { Hit($0, query: query) }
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
