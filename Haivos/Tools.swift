import SwiftUI
import UniformTypeIdentifiers

struct Tools: View {
    @Environment(Session.self) private var session
    @State private var query = ""
    var openSidebar: () -> Void = {}
    var selectPinned: ((Shortcut) -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var replacing: Shortcut?
    @State private var destination: Shortcut?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let features: [Shortcut] = [.projects, .library, .schedule, .computers, .extensions, .models]

    var body: some View {
        let search = ListSearch(query)
        let matches = features.filter { search.matches($0.rawValue) || search.matches($0.detail) }
        let columns = typeSize >= .xxxLarge || (!search.term.isEmpty && typeSize >= .xxLarge)
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 20), GridItem(.flexible(), spacing: 20)]
        return ScrollView {
            if matches.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                    ForEach(matches, id: \.self) { item in
                        // A single native menu owns both gestures. A separate
                        // contextMenu on the glass button lost taps before the
                        // action handler ran when returning from another tab.
                        Menu {
                            pinAction(item)
                        } label: {
                            card(item, search: search)
                                .glassPanel(24, interactive: true)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.5)
                                        .allowsHitTesting(false)
                                }
                        } primaryAction: {
                            if let selectPinned, session.shortcuts.items.contains(item) {
                                selectPinned(item)
                            } else {
                                destination = item
                            }
                        }
                            .menuIndicator(.hidden)
                            .buttonStyle(.plain)
                            .transition(reduced ? .identity : .opacity)
                            .accessibilityIdentifier("tool-\(item.tabID)")
                            .accessibilityHint(item.detail + "。长按可管理底部导航")
                            .accessibilityActions { pinAction(item) }
                    }
                }.frame(maxWidth: 448).padding(.horizontal, 20).padding(.vertical, 16)
                    .animation(reduced ? nil : .easeOut(duration: 0.16), value: matches)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background { GlassCanvas() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GlassSearchField(text: $query, prompt: "搜索").padding(.bottom, 4)
        }
        .navigationDestination(item: $destination) { $0.screen }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: openSidebar) { MenuGlyph() }.accessibilityLabel("打开侧栏")
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { Preferences() } label: { AccountAvatar(size: 26) }
                    .accessibilityLabel("设置")
            }
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["GALLERY"] == "toolsSearch" { query = "项目" }
        }
        #if targetEnvironment(simulator)
        .task {
            let scene = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
            guard ["toolsPin", "toolsFull", "toolsReplace", "toolsUnpin"].contains(scene) else { return }
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            switch scene {
            case "toolsFull": updatePin(.projects)
            case "toolsReplace": updatePin(.library)
            default: updatePin(.computers)
            }
        }
        #endif
        #endif
            .sensoryFeedback(.selection, trigger: session.shortcuts)
            .confirmationDialog(
                "选择要替换的底部导航项",
                isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }),
                titleVisibility: .visible, presenting: replacing
            ) { entry in
                ForEach(session.shortcuts.items, id: \.self) { old in
                    Button("将“\(old.rawValue)”替换为“\(entry.rawValue)”") {
                        session.shortcuts.replace(old, with: entry)
                    }
                }
                Button("取消", role: .cancel) {}
            }
    }

    private func card(_ item: Shortcut, search: ListSearch) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SearchMatchText(text: item.rawValue, query: search.term)
                    .interfaceText(.emphasizedRow).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if session.shortcuts.items.contains(item) {
                    Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("已固定")
                }
            }
            if !search.term.isEmpty {
                SearchMatchText(text: item.detail, query: search.term)
                    .interfaceText(.metadata).foregroundStyle(Color.subtext).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Image(systemName: item.cardIcon)
                .font(.system(size: 24, weight: .semibold)).symbolRenderingMode(.hierarchical)
                .foregroundStyle(item.cardColor.gradient).frame(width: 28, height: 28)
                .accessibilityHidden(true)
        }.padding(16).frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .foregroundStyle(.primary).multilineTextAlignment(.leading)
            .contentShape(shape)
    }

    private func pinAction(_ item: Shortcut) -> some View {
        let added = session.shortcuts.items.contains(item)
        return Button {
            #if DEBUG
            if ProcessInfo.processInfo.environment["PIN_TRACE"] == "1" {
                let page = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
                let name = "action-\(page)-\(added ? "remove" : "add").txt"
                let state = "remove=\(added) pinned=\(session.shortcuts.items.contains(item))"
                try? state.write(to: URL.documentsDirectory.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
            #endif
            guard session.shortcuts.items.contains(item) == added else { return }
            updatePin(item)
        } label: {
            Label(added ? "从底部导航移除" : "添加到底部导航", systemImage: added ? "pin.slash" : "pin")
        }.accessibilityIdentifier(added ? "unpin-tool" : "pin-tool")
    }

    private func updatePin(_ item: Shortcut) {
        if session.shortcuts.full && !session.shortcuts.items.contains(item) { replacing = item }
        else { session.shortcuts.toggle(item) }
    }
}

extension Shortcut {
    fileprivate var cardIcon: String {
        switch self {
        case .library: "books.vertical.fill"
        case .schedule: "clock.fill"
        case .computers: "terminal.fill"
        case .extensions: "puzzlepiece.extension.fill"
        case .models: "cpu.fill"
        default: symbol
        }
    }

    fileprivate var cardColor: Color {
        switch self {
        case .projects: .adaptive(0x02adeb, 0x35c9ff)
        case .library: .adaptive(0xf39a09, 0xffb139)
        case .schedule: .adaptive(0x8849e6, 0xb083ff)
        case .computers: .adaptive(0x2369fa, 0x588dff)
        case .extensions: .adaptive(0x00aca1, 0x2ed4b7)
        case .models: .adaptive(0xf33c70, 0xff6895)
        default: .primary
        }
    }

    fileprivate var detail: String {
        switch self {
        case .projects: "管理项目、仓库和分支"
        case .computers: "配对电脑，接续桌面会话"
        case .extensions: "管理会话可用的扩展"
        case .library: "导入资料，查阅文档关联"
        case .schedule: "安排自动执行的任务"
        case .models: "查看模型与推理选项"
        case .memories: "查看和修改长期偏好"
        case .none: ""
        }
    }
}

struct Devices: View {
    @Environment(Session.self) var session
    @State private var rows = [JSON]()
    @State private var error = ""
    @State private var busy = false
    @State private var confirm: JSON?
    @State private var pairing = false
    @State private var waiting = false
    @State private var loaded = false
    @State private var selected = ""
    @State private var managing = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let current = ComputerRooms.host(in: rows, selected: selected) {
                DeviceSpace(device: current, hosts: rows.filter { $0.online.flag && !$0.id.isEmpty },
                            selectHost: { selected = $0 }, manageHosts: { managing = true })
                    .id(current.id)
            } else {
                manager
            }
        }
        .task(id: phase) { if phase == .active { await update() } }
        .appSheet(isPresented: $managing) {
            NavigationStack {
                manager.toolbar { ToolbarItem(placement: .topBarLeading) { SheetClose() } }
            }
        }
    }

    private var manager: some View {
        GlassList(loading: busy && rows.isEmpty, placeholder: true) {
            if waiting {
                Label("请在电脑上确认连接，然后下拉刷新。", systemImage: "clock")
                    .font(.callout).foregroundStyle(Color.subtext).coverRow()
            }
            if !error.isEmpty {
                Notice(error)
                Button("重试", systemImage: "arrow.clockwise") { Task { await update() } }.glassButton()
            }
            if !busy && loaded && rows.isEmpty && !waiting && error.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "laptopcomputer.and.iphone").font(.system(size: 38, weight: .light))
                        .foregroundStyle(.secondary).padding(.bottom, 8).accessibilityHidden(true)
                    Text("连接你的电脑").font(.title3.weight(.medium))
                    Text("在这里继续电脑上的项目和会话。").font(.callout).foregroundStyle(.secondary)
                    Button { pairing = true } label: {
                        Text("连接电脑").font(.callout.weight(.medium))
                            .padding(.horizontal, 20).frame(minHeight: 46)
                    }.buttonStyle(FloatingGlass(prominent: true)).padding(.top, 16)
                }.multilineTextAlignment(.center).padding(.horizontal, 20)
                    .padding(.top, 72).frame(maxWidth: .infinity).coverRow()
            }
            ForEach([true, false], id: \.self) { online in
                let devices = rows.filter { $0.online.flag == online }
                if !devices.isEmpty {
                    Section {
                        ForEach(devices) { device in
                            Group {
                                if online {
                                    Button {
                                        selected = device.id
                                        managing = false
                                    } label: { row(device).contentShape(Rectangle()) }
                                } else {
                                    row(device)
                                }
                            }.swipeActions(allowsFullSwipe: false) {
                                Button("解除绑定", role: .destructive) { confirm = device }.disabled(busy)
                            }.contextMenu {
                                Button("解除绑定", systemImage: "link.badge.minus", role: .destructive) { confirm = device }.disabled(busy)
                            }
                        }
                    } header: { Text(online ? "在线" : "离线") }
                    footer: {
                        if !online { Text("在电脑上打开 Haivos 并保持联网，然后下拉刷新。") }
                    }
                }
            }
        }.navigationTitle("电脑会话")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !rows.isEmpty || waiting || !error.isEmpty {
                        Button("添加电脑", systemImage: "plus") { pairing = true }.disabled(busy)
                    }
                }
            }
            .refreshable { await update() }
            .appSheet(isPresented: $pairing, onDismiss: {
                if waiting { Task { await update() } }
            }) {
                PairComputer { waiting = true }
            }
            .confirmationDialog(
                "解除与“\(confirm?.name.string ?? "")”的绑定？",
                isPresented: .init(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                titleVisibility: .visible, presenting: confirm
            ) { item in
                Button("解除绑定", role: .destructive) { Task { await update(remove: item.id) } }.disabled(busy)
            }
    }

    private func row(_ device: JSON) -> some View {
        let selectedHost = selected == device.id && device.online.flag
        return HStack(spacing: 12) {
            ComputerIcon(online: device.online.flag)
            Text(device.name.string.or("电脑")).font(.callout).lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            if selectedHost {
                Image(systemName: "checkmark").font(.callout.weight(.semibold))
            } else if device.online.flag {
                Image(systemName: "chevron.forward").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
        }.frame(minHeight: 44).foregroundStyle(device.online.flag ? Color.ink : Color.subtext)
            .accessibilityElement(children: .combine).accessibilityValue(device.online.flag ? "在线" : "离线")
            .accessibilityAddTraits(selectedHost ? .isSelected : [])
    }

    func update(remove: String = "") async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let token = session.account?.token
        let api = session.api
        do {
            if !remove.isEmpty {
                try await api.call("/remote/devices/" + remove.escaped, method: "DELETE")
                guard token == session.account?.token else { return }
                rows.removeAll { $0.id == remove }
                if selected == remove { managing = false }
                session.deviceWrites.forget(remove)
                session.history.forget(remove)
                session.attachments = AttachmentCache()
            }
            let next = try await api.call("/remote/devices").rows()
            guard token == session.account?.token, !Task.isCancelled else { return }
            if next.contains(where: { item in !rows.contains(where: { $0.id == item.id }) }) { waiting = false }
            if selected.isEmpty, let only = ComputerRooms.host(in: next, selected: "") {
                selected = only.id
            }
            rows = next
            #if DEBUG
            if !loaded && ProcessInfo.processInfo.environment["GALLERY"] == "computerPair" { pairing = true }
            #endif
            if ComputerRooms.host(in: next, selected: selected) == nil { managing = false }
            loaded = true
            error = ""
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

private struct ComputerIcon: View {
    let online: Bool
    var body: some View {
        Image(systemName: "desktopcomputer").symbolVariant(.none)
            .font(.system(size: 16, weight: .medium)).frame(width: 24, height: 24)
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(online ? Color.positive : Color.quiet)
                    .frame(width: 6, height: 6).padding(1.5)
                    .background(Color.paper, in: Circle())
            }.accessibilityHidden(true)
    }
}

private struct PairComputer: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var busy = false
    @State private var error = ""
    @FocusState private var focused: Bool
    let paired: () -> Void
    private var normalized: String { code.filter { !$0.isWhitespace && $0 != "-" }.uppercased() }

    var body: some View {
        NavigationStack {
            GlassForm {
                Section {
                    TextField("八位配对码", text: $code).textContentType(.oneTimeCode).textInputAutocapitalization(.characters)
                        .autocorrectionDisabled().multilineTextAlignment(.center).font(.title2.monospaced()).tracking(2)
                        .submitLabel(.go).accessibilityLabel("八位配对码")
                        .focused($focused).disabled(busy).onSubmit { connect() }
                        .padding(12).frame(minHeight: 48).glassPanel(16, focused: focused)
                } header: { Text("在同一账号的电脑上打开 Haivos 设置，进入「手机接入」获取配对码。") }
                if !error.isEmpty { Notice(error) }
                Button { connect() } label: {
                    Text(busy ? "正在连接…" : "连接电脑").font(.callout.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 46)
                }.buttonStyle(FloatingGlass(prominent: true))
                    .disabled(normalized.count != 8 || busy)
                    .opacity(normalized.count == 8 || busy ? 1 : 0.45)
            }.navigationTitle("连接电脑")
                .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetClose().disabled(busy) } }
                .onAppear { focused = true }
        }.interactiveDismissDisabled(busy).presentationDetents([.medium, .large])
    }

    private func connect() {
        let value = normalized
        guard value.count == 8, !busy else { return }
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                try await session.api.call("/remote/pairings/approve", ["code": value])
                paired()
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct DeviceSpace: View {
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Session.self) var session
    let device: JSON
    var hosts: [JSON] = []
    var selectHost: ((String) -> Void)?
    var manageHosts: (() -> Void)?
    @State private var directory = ComputerDirectory()
    @State private var roomError = ""
    @State private var error = ""
    @State private var name = ""
    @State private var create = false
    @State private var target: Room?
    @State private var projectRevision = 0
    @State private var roomRevision = 0
    @State private var visible = false
    @State private var discard: RemoteCreation?
    @State private var writeError = ""
    private var pending: RemoteCreation? { session.deviceWrites.operation(device.id) }
    @State private var compose: ChatModel?
    @State private var submitted: ChatModel?
    @State private var checking = false
    @FocusState private var typing: Bool
    // A menu or sheet can take keyboard focus without ending the new task.
    @State private var composing = false
    private var busy: Bool { pending != nil || checking }
    @State private var loadingRooms = true
    @State private var loadingProjects = true
    @Environment(\.scenePhase) private var phase

    @State private var expanded = Set<String>()
    @State private var limits = [String: Int]()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var management: Area?
    @ScaledMetric(relativeTo: .callout) private var lineHeight: CGFloat = 24

    var body: some View {
        let projects = directory.projects
        let rooms = directory.rooms
        let groups = directory.groups
        let waiting = (loadingRooms || loadingProjects) && rooms.isEmpty && projects.isEmpty
            && error.isEmpty && roomError.isEmpty
        return ScrollView {
            if !waiting {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !error.isEmpty {
                        Notice(error)
                        Button("重新加载项目") { Task { await loadProjects() } }
                            .glassButton().frame(minHeight: 44)
                    }
                    if !roomError.isEmpty {
                        Notice(roomError)
                        Button("重新加载会话") { Task { await loadRooms() } }
                            .glassButton().frame(minHeight: 44)
                    }
                    hostSelector.padding(.bottom, 14)
                    sectionTitle("项目").padding(.bottom, 2)
                    if projects.isEmpty && error.isEmpty && !loadingProjects {
                        Text("还没有项目").font(.subheadline)
                            .foregroundStyle(.secondary).frame(minHeight: 40)
                    }
                    ForEach(projects) { project in
                        projectRows(project, items: groups.byProject[project.id] ?? [])
                    }
                    if !groups.recent.isEmpty || (!loadingRooms && roomError.isEmpty && rooms.isEmpty) {
                        sectionTitle("最近会话").padding(.top, 22).padding(.bottom, 2)
                        if groups.recent.isEmpty {
                            Text("还没有会话").font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 40)
                        }
                        conversationRows(groups.recent, project: "")
                    }
                }.buttonStyle(GlassPress(radius: 14))
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 32)
                    .frame(maxWidth: 740).frame(maxWidth: .infinity)
            }
        }
        // An empty ScrollView can be narrower than the placeholder during cold start.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { GlassCanvas(context: .reading) }
        .overlay { if waiting { ListPlaceholder() } }
        .allowsHitTesting(!composing)
        .accessibilityHidden(composing)
        .overlay { composerBackdrop }
        .preference(key: HideWorkspaceTabs.self, value: composing)
        .navigationTitle("电脑会话")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { Directory(title: device.name.string, device: device.id, focusSearch: true,
                                   seed: rooms, remoteProjects: directory.projectNames) } label: {
                    Label("搜索电脑会话", systemImage: "magnifyingglass")
                }.disabled(composing)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { creationFooter }
            .onChange(of: typing) {
                if typing && pending == nil { composing = true }
            }
            .onAppear {
                visible = true
                if compose == nil { compose = newDraft() }
            }
            .onDisappear {
                visible = false
                typing = false
                composing = false
                compose?.save()
            }
            .onChange(of: phase) { if phase == .background { compose?.save() } }
            .navigationDestination(isPresented: Binding(
                get: { submitted != nil }, set: { if !$0 { submitted = nil } }
            )) {
                if let submitted { Chat(continuing: submitted) }
            }
            .navigationDestination(item: $management) { Management(kind: $0, device: device.id) }
            .task(id: phase) { if phase == .active { await refresh() } }
            .refreshable { await refresh() }
            .navigationDestination(item: $target) { Chat(room: $0) }
            .alert("新建电脑项目", isPresented: $create) {
                TextField("项目名", text: $name)
                Button("新建") { createProject() }.disabled(name.trimmed.isEmpty || busy)
                Button("取消", role: .cancel) {}
            }
    }

    private func dismissComposer() {
        guard !checking else { return }
        typing = false
        composing = false
        compose?.save()
    }

    private var composerBackdrop: some View {
        ZStack {
            if composing {
                Rectangle().fill(Color.black.opacity(0.24))
                    .contentShape(Rectangle())
                    .onTapGesture { dismissComposer() }
                    .gesture(DragGesture(minimumDistance: 16).onEnded { value in
                        let delta = value.translation
                        if delta.height > 32 && delta.height > abs(delta.width) { dismissComposer() }
                    })
                    .accessibilityElement()
                    .accessibilityLabel("收起新任务输入框")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { dismissComposer() }
                    .accessibilityAction(.escape) { dismissComposer() }
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(composing)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: composing)
    }

    private var hostSelector: some View {
        Menu {
            if let selectHost, hosts.count > 1 {
                Section("在线电脑") {
                    ForEach(hosts) { host in
                        Button {
                            selectHost(host.id)
                        } label: {
                            Label(host.name.string.or("电脑"), systemImage: host.id == device.id
                                ? "checkmark" : "desktopcomputer")
                        }
                    }
                }
            }
            if let manageHosts {
                Button("管理电脑", systemImage: "desktopcomputer", action: manageHosts)
                Divider()
            }
            Button("新建项目", systemImage: "folder.badge.plus") { create = true }.disabled(busy)
            Button("知识库", systemImage: "books.vertical") { management = .library }
            Button("定时任务", systemImage: "clock") { management = .schedule }
        } label: {
            HStack(spacing: 8) {
                ComputerIcon(online: true)
                Text(device.name.string.or("电脑")).interfaceText(.emphasizedRow)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Color.subtext)
            }.foregroundStyle(Color.ink).frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel(device.name.string + "，更多操作")
            .disabled(checking || session.deviceWrites.busy(device.id))
    }

    private var creationFooter: some View {
        VStack(spacing: 4) {
            if !session.deviceWrites.storageError.isEmpty {
                Notice(session.deviceWrites.storageError).padding(.horizontal)
            }
            if !writeError.isEmpty { Notice(writeError).lineLimit(3).padding(.horizontal) }
            if let pending {
                if session.deviceWrites.busy(device.id) {
                    ProgressView(pending.title + "中…").frame(minHeight: 48)
                } else {
                    Text(pending.title + "的结果尚未确认").font(.callout).multilineTextAlignment(.center)
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0))
                        : AnyLayout(HStackLayout(spacing: 20))
                    layout {
                        Button {
                            if let operation = session.deviceWrites.check(device.id) {
                                Task { await execute(operation, recover: true) }
                            }
                        } label: { Text("查询结果").frame(minHeight: 44) }
                        Button { discard = pending } label: { Text("解除锁定").frame(minHeight: 44) }
                    }.glassButton().padding(.horizontal)
                }
            } else if let compose {
                ComputerInput(model: compose, projects: directory.projects, names: directory.projectNames,
                              loadingProjects: loadingProjects, composing: composing,
                              typing: $typing, checking: $checking) { operation in
                    guard session.deviceWrites.begin(operation) else { return }
                    typing = false
                    composing = false
                    compose.draft.createID = operation.requestID
                    compose.save()
                    Task { await execute(operation, recover: false) }
                }
            }
        }
        .confirmationDialog("解除锁定不会撤销电脑上的操作。已核对结果？",
            isPresented: .init(get: { discard != nil }, set: { if !$0 { discard = nil } }),
            titleVisibility: .visible, presenting: discard
        ) { item in
            Button("已核对，解除锁定", role: .destructive) {
                guard pending?.requestID == item.requestID, !session.deviceWrites.busy(device.id) else { return }
                session.deviceWrites.forget(device.id)
                writeError = ""
            }
        }
        .padding(.bottom, composing ? 10 : 8).frame(maxWidth: .infinity)
        .background {
            if composing {
                // The scroll view draws under the safe-area inset. Continue the
                // scrim on an opaque backing so a half row cannot peek through.
                Color.paper.overlay(Color.black.opacity(0.24)).allowsHitTesting(false)
            } else {
                let base = Color.paper
                let clearTop = pending == nil && writeError.isEmpty && session.deviceWrites.storageError.isEmpty
                LinearGradient(colors: [clearTop ? .clear : base, base],
                               startPoint: .top, endPoint: .center).padding(.top, -20).allowsHitTesting(false)
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).interfaceText(.section).foregroundStyle(Color.ink)
            .frame(minHeight: max(32, lineHeight)).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func projectRows(_ project: JSON, items: [JSON]) -> some View {
        let open = expanded.contains(project.id)
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                if open { expanded.remove(project.id) } else { expanded.insert(project.id) }
            }
        } label: {
            HStack(spacing: 12) {
                Image(open ? "ProjectOpen" : "ProjectClosed")
                    .renderingMode(.template).resizable().scaledToFit()
                    .foregroundStyle(Color.graphite).frame(width: 24, height: 24)
                    .contentTransition(reduceMotion ? .identity : .opacity)
                    .accessibilityHidden(true)
                HStack(spacing: 6) {
                    Text(project.name.string.or("未命名项目")).interfaceText(.emphasizedRow).foregroundStyle(Color.ink)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true).frame(minHeight: lineHeight)
                    Image(systemName: "chevron.forward").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary).fixedSize()
                        .rotationEffect(.degrees(open ? (layoutDirection == .rightToLeft ? -90 : 90) : 0))
                        .frame(minWidth: 14, minHeight: 24).accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                if !open && items.first?.run_active.flag == true { runningMark }
            }.frame(minHeight: 48).contentShape(Rectangle())
        }.accessibilityValue(open ? "已展开" : "已收起")
            .accessibilityIdentifier("computer-project-\(project.id)")
        if open {
            conversationRows(items, project: project.id)
            if items.isEmpty && !loadingRooms {
                Text("暂无会话").font(.subheadline).foregroundStyle(Color.quiet)
                    .padding(.leading, 36).frame(minHeight: 40)
            }
        }
    }

    private var runningMark: some View {
        Circle().fill(Color.positive).frame(width: 7, height: 7)
            .frame(width: 16, height: 16).accessibilityLabel("执行中")
    }

    @ViewBuilder private func conversationRows(_ items: [JSON], project: String) -> some View {
        let limit = limits[project] ?? 12
        ForEach(items.prefix(limit)) { item in
            Button {
                target = Room(channel: .computer(device.id), id: item.id, title: item.title.string,
                              project: item.project_id.string.or(project),
                              context: ComputerRooms.context(host: device.name.string,
                                  project: directory.projectNames[project] ?? item.project_name.string))
            } label: {
                let stacked = typeSize.isAccessibilitySize
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    HStack(spacing: 8) {
                        Text(item.title.string.or("新会话")).interfaceText(.row).foregroundStyle(Color.ink)
                            .multilineTextAlignment(.leading).lineLimit(stacked ? 3 : 2).frame(minHeight: lineHeight)
                        Spacer(minLength: 0)
                        if item.run_active.flag { runningMark }
                    }
                    let date = item.shortDate
                    if !date.isEmpty {
                        Text(date).interfaceText(.time).foregroundStyle(Color.quiet).lineLimit(1).layoutPriority(1)
                    }
                }.padding(.vertical, 6).frame(minHeight: 44)
                    .padding(.leading, project.isEmpty ? 0 : 36).contentShape(Rectangle())
            }.accessibilityIdentifier("computer-thread-\(item.id)")
        }
        if items.count > limit {
            Button { limits[project] = limit + 24 } label: {
                Text("显示更多").font(.subheadline).foregroundStyle(Color.subtext)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .padding(.leading, project.isEmpty ? 0 : 36)
        }
    }

    private func refresh() async {
        #if DEBUG
            if ProcessInfo.processInfo.environment["GALLERY"] == "computerLoading" {
                Gallery.settled = true
                try? await Task.sleep(for: .seconds(30))
                return
            }
        #endif
        async let recent: Void = loadRooms()
        await loadProjects()
        await recent
        #if DEBUG
            let scene = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
            if ["computerOpen", "computerOpenDark", "computerLarge"].contains(scene) { expanded.insert("p") }
            if ["computerFocus", "computerDraft", "computerLongDraft", "computerDraftDark", "computerDismissed"].contains(scene) {
                do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
                typing = true
                for _ in 0..<40 {
                    if composing { break }
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
                if scene == "computerDismissed" {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    dismissComposer()
                }
            }
            if scene.hasPrefix("computer") { Gallery.settled = true }
        #endif
    }

    private func loadRooms() async {
        roomRevision += 1
        let ticket = roomRevision
        loadingRooms = true
        defer { if ticket == roomRevision { loadingRooms = false } }
        do {
            let items = try await session.api.relay(device.id, "conversations").rows()
            guard ticket == roomRevision, !Task.isCancelled else { return }
            directory.replaceRooms(items)
            roomError = ""
        } catch { if ticket == roomRevision && !Task.isCancelled { roomError = error.localizedDescription } }
    }

    private func loadProjects() async {
        projectRevision += 1
        let ticket = projectRevision
        loadingProjects = true
        defer { if ticket == projectRevision { loadingProjects = false } }
        do {
            let items = try await session.api.relay(device.id, "projects").rows()
            guard ticket == projectRevision, !Task.isCancelled else { return }
            directory.replaceProjects(items)
            error = ""
        } catch { if ticket == projectRevision && !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func newDraft() -> ChatModel {
        let model = ChatModel(room: Room(channel: .computer(device.id), context: device.name.string), initial: "")
        model.configure(session.api, account: session.account)
        model.writable = true
        #if DEBUG
        let scene = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
        if ["computerOpen", "computerLarge", "computerOpenDark", "computerDraft", "computerLongDraft", "computerDraftDark", "computerDismissed"].contains(scene) {
            model.draft.computerProject = "p"
        }
        if ["computerDraft", "computerLongDraft", "computerDraftDark", "computerDismissed"].contains(scene) {
            model.draft.text = "检查离线草稿的恢复逻辑"
            model.draft.computerBranch = scene == "computerLongDraft" ? "feature/sync-offline-drafts-on-ios" : "feature/drafts"
        }
        #endif
        return model
    }

    private func createProject() {
        let operation = RemoteCreation(host: device.id, kind: .project(name: name.trimmed))
        guard session.deviceWrites.begin(operation) else { return }
        Task { await execute(operation, recover: false) }
    }

    private func execute(_ operation: RemoteCreation, recover: Bool) async {
        guard pending?.requestID == operation.requestID else { return }
        writeError = ""
        do {
            let id = try await operation.perform(session.api, recover: recover)
            guard pending?.requestID == operation.requestID else { return }
            switch operation.kind {
            case .conversation(let project):
                // Never dispatch a first prompt after leaving the host. Preserve
                // its receipt so the next visit can review the created thread.
                guard visible, phase == .active, target == nil, submitted == nil, management == nil else {
                    session.deviceWrites.finish(operation, resolved: false)
                    return
                }
                let context = ComputerRooms.context(host: device.name.string, project: directory.projectNames[project] ?? "")
                if let compose, compose.draft.createID == operation.requestID {
                    try compose.bindComputerThread(operation, id: id, context: context)
                    guard session.deviceWrites.finish(operation, resolved: true) else { return }
                    submitted = compose
                    self.compose = nil
                    if !recover { compose.send() }
                } else if session.deviceWrites.finish(operation, resolved: true) {
                    target = Room(channel: .computer(operation.host), id: id, project: project, context: context)
                }
            case .project:
                guard session.deviceWrites.finish(operation, resolved: true), visible else { return }
                name = ""
                await loadProjects()
            }
        } catch {
            // The relay reports an explicitly failed command as 422.
            let rejected = (error as? Failure)?.status == 422
            if session.deviceWrites.finish(operation, resolved: rejected) {
                writeError = error.localizedDescription
            }
        }
    }
}

enum Area: String {
    case library = "知识库"
    case schedule = "定时任务"
}

struct Manager {
    let api: Service
    let device: String
    @discardableResult func request(
        _ op: String, _ path: String, id: String = "", params: Fields = [:], post: Bool = false
    ) async throws -> JSON {
        var body = params
        if !device.isEmpty {
            if !id.isEmpty { body["id"] = id }
            return try await api.relay(device, op, body)
        }
        if op == "create-knowledge" { body["user_id"] = "default" }
        if op == "task-action" { body.removeValue(forKey: "action") }
        if op == "knowledge-import" { body.removeValue(forKey: "id") }
        return try await api.call("/haivos" + path, post ? body : nil)
    }
}

struct Management: View {
    @Environment(Session.self) var session
    let kind: Area
    var device = ""
    @State private var rows = [JSON]()
    @State private var query = ""
    @State private var archived = false
    @State private var generation = 0
    @State private var error = ""
    @State private var creating = false
    @State private var loading = true
    var manager: Manager { Manager(api: session.api, device: device) }
    var body: some View {
        GlassList(loading: loading && rows.isEmpty, placeholder: true) {
            if !error.isEmpty { Notice(error) }
            if archived || rows.contains(where: { !$0.archived_at.missing }) {
                Picker("状态", selection: $archived) {
                    Text("当前").tag(false)
                    Text("已归档").tag(true)
                }.pickerStyle(.segmented).coverRow()
            }
            let search = ListSearch(query)
            let visible = rows.filter {
                $0.archived_at.missing != archived && search.matches($0.name.string)
            }
            if visible.isEmpty && !loading && error.isEmpty {
                StatePanel(
                    title: search.term.isEmpty ? (archived ? "暂无已归档记录" : "暂无" + kind.rawValue) : "没有匹配的记录",
                    detail: search.term.isEmpty && !archived ? "点右上角新建" + kind.rawValue : "",
                    symbol: kind == .library ? "books.vertical" : "calendar")
            }
            ForEach(visible) { item in
                NavigationLink {
                    if kind == .library {
                        LibraryPage(manager: manager, item: item)
                    } else {
                        SchedulePage(manager: manager, item: item)
                    }
                } label: {
                    if kind == .library {
                        FeatureRow(
                            title: item.name.string,
                            detail: "\(item.wiki_page_count.number) 篇文档 · \(item.raw_file_count.number) 份资料",
                            icon: "books.vertical", tint: .graphite, query: search.term)
                    } else {
                        FeatureRow(
                            title: item.name.string,
                            detail: item.scheduleSummary,
                            icon: item.enabled.flag ? "calendar" : "pause.circle",
                            tint: item.enabled.flag ? .graphite : .quiet, query: search.term)
                    }
                }
            }
        }.navigationTitle(kind.rawValue).searchable(text: $query, prompt: kind == .library ? "搜索知识库" : "搜索定时任务")
            .toolbar { Button("新建", systemImage: "plus") { creating = true } }
            .task { await load() }.refreshable { await load() }
            .appSheet(isPresented: $creating, onDismiss: { Task { await load() } }) {
                Editor(manager: manager, kind: kind)
            }
    }
    func load() async {
        generation += 1
        let request = generation
        defer { if generation == request { loading = false } }
        do {
            let library = kind == .library
            let snapshot = try await manager.request(
                library ? "knowledge-bases" : "tasks",
                library ? "/knowledge-bases?include_archived=true" : "/loops?include_archived=true"
            ).rows()
            guard generation == request && !Task.isCancelled else { return }
            rows = snapshot
            error = ""
        } catch { if generation == request && !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

struct Editor: View {
    @Environment(\.dismiss) var dismiss
    let manager: Manager
    let kind: Area
    var item = JSON()
    var importing = false
    @State private var name = ""
    @State private var text = ""
    @State private var time = Date()
    @State private var rule = 0
    @State private var project = ""
    @State private var projects = [JSON]()
    @State private var error = ""
    @State private var busy = false
    @State private var key = identifier()
    @State private var original = [Fields]()
    @State private var picker = false
    var body: some View {
        NavigationStack {
            GlassForm {
                TextField(importing ? "文件名，如 notes.md" : "名称", text: $name).glassInput()
                TextField(kind == .schedule ? "任务要求" : (importing ? "资料内容" : "简介"), text: $text, axis: .vertical)
                    .lineLimit(4...12).glassInput()
                if importing { Button("从文件导入") { picker = true }.glassButton() }
                if kind == .schedule {
                    Picker("项目", selection: $project) {
                        Text("无项目").tag("")
                        ForEach(projects) { Text($0.name.string).tag($0.id) }
                    }
                    Picker("重复", selection: $rule) {
                        if !original.isEmpty { Text("保持原计划").tag(-1) }
                        Text("每天").tag(0)
                        Text("工作日").tag(1)
                        Text("每周").tag(2)
                        Text("每月").tag(3)
                    }
                    if rule >= 0 {
                        DatePicker(
                            "运行时间", selection: $time,
                            displayedComponents: rule < 2 ? [.hourAndMinute] : [.date, .hourAndMinute])
                        Text(TimeZone.current.identifier).foregroundStyle(Color.subtext)
                    }
                }
                if !error.isEmpty { Notice(error) }
                ActionButton(title: "保存", busy: busy) { save() }.disabled(
                    name.trimmed.isEmpty || ((kind == .schedule || importing) && text.trimmed.isEmpty))
            }.navigationTitle(importing ? "导入资料" : (item.id.isEmpty ? "新建" : "编辑") + kind.rawValue)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetClose().disabled(busy) } }
                .task {
                    if !importing {
                        name = item.name.string
                        text = kind == .schedule ? item.config.goal.objective.string : item.description.string
                        project = item.project_id.string
                    }
                    if kind == .schedule {
                        original = item.config.triggers.items.filter { $0.type.string == "cron" }.map {
                            ["cron": $0.cron.string, "timezone": $0.timezone.string]
                        }
                        if !original.isEmpty { rule = -1 }
                        do { projects = try await manager.request("projects", "/projects").rows() } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
                .fileImporter(isPresented: $picker, allowedContentTypes: [.plainText, .html, .text]) { result in
                    do {
                        let url = try result.get()
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        let data = try Data(contentsOf: url)
                        guard data.count <= 64000, let value = String(data: data, encoding: .utf8) else {
                            throw Failure("请选择 64 KB 内的 UTF-8 文件。")
                        }
                        name = url.lastPathComponent
                        text = value
                    } catch { self.error = error.localizedDescription }
                }
        }
    }

    func save() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let new = item.id.isEmpty
                let suffix = new ? "" : "/" + item.id.escaped + "/edit"
                if importing {
                    guard !name.contains("/"), !name.contains("\\"),
                        ["txt", "md", "html"].contains((name.trimmed as NSString).pathExtension.lowercased()),
                        text.utf8.count <= 64000
                    else { throw Failure("支持 64 KB 内的 md、txt、html 文件。") }
                    try await manager.request(
                        "knowledge-import", "/knowledge-bases/" + item.id.escaped + "/raw-text", id: item.id,
                        params: ["file_name": name.trimmed, "content": text], post: true)
                } else if kind == .library {
                    var body: Fields = ["name": name.trimmed, "description": text.trimmed]
                    if new { body["client_base_id"] = key }
                    try await manager.request(
                        new ? "create-knowledge" : "update-knowledge", "/knowledge-bases" + suffix, id: item.id,
                        params: body, post: true)
                } else {
                    let c = Calendar(identifier: .gregorian).dateComponents(
                        [.hour, .minute, .weekday, .day], from: time)
                    let day = rule == 3 ? String(c.day ?? 1) : "*"
                    let week = rule == 1 ? "1-5" : (rule == 2 ? String((c.weekday ?? 1) - 1) : "*")
                    let cron = "\(c.minute ?? 0) \(c.hour ?? 0) \(day) * \(week)"
                    let schedule: [Fields] =
                        rule == -1 ? original : [["cron": cron, "timezone": TimeZone.current.identifier]]
                    var body: Fields = ["name": name.trimmed, "instruction": text.trimmed, "schedule": schedule]
                    body["project_id"] = project.isEmpty ? NSNull() : project as Any
                    if new {
                        body["client_task_id"] = key
                    } else {
                        body["expected_activation_version"] = item.activation_version.number
                    }
                    try await manager.request(
                        new ? "create-task" : "update-task", "/loops" + suffix, id: item.id, params: body, post: true)
                }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct SchedulePage: View {
    let manager: Manager
    @State var item: JSON
    @State private var runs = [JSON]()
    @State private var error = ""
    @State private var edit = false
    @State private var archive = false
    @State private var busy = false
    var path: String { "/loops/" + item.id.escaped }
    var body: some View {
        GlassList {
            if !error.isEmpty { Notice(error) }
            Text(item.config.goal.objective.string.or(item.description.string))
            ForEach(item.config.triggers.items.filter { $0.type.string == "cron" }, id: \.cron.string) { row in
                LabeledContent(row.timezone.string, value: row.cron.string)
            }
            if !item.archived_at.missing {
                Text("已归档")
            } else {
                Button("编辑计划") { edit = true }.glassButton().disabled(item.config.missing)
                Button(item.enabled.flag ? "暂停任务" : "启用任务") { update(item.enabled.flag ? "disable" : "enable") }.glassButton()
                Button("立即执行") { update("run") }.glassButton(primary: true)
                if !item.enabled.flag { Button("完成并归档", role: .destructive) { archive = true }.glassButton() }
            }
            if manager.device.isEmpty {
                NavigationLink {
                    RunMetrics(id: item.id)
                } label: {
                    Label("运行统计", systemImage: "chart.bar")
                }
            }
            Section("最近执行") {
                if runs.isEmpty && !busy { Text("还没有执行记录").foregroundStyle(Color.subtext) }
                ForEach(runs) { row in
                    if manager.device.isEmpty {
                        NavigationLink {
                            RunDetails(id: row.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    StatusPill(status: row.status.string)
                                    Spacer()
                                    Text(row.shortDate).font(.caption).foregroundStyle(Color.subtext)
                                }
                                let summary = row.result_summary.string.or(
                                    row.failure_reason.string.or(row.human_reason.string))
                                if !summary.isEmpty { Text(summary).font(.subheadline).lineLimit(2) }
                            }
                        }
                    } else {
                        let summary = row.result_summary.string.or(row.failure_reason.string.or(row.human_reason.string))
                        DetailFold(title: statusName(row.status.string), detail: row.created_at.string,
                                   available: !summary.isEmpty) {
                            RichText(summary)
                        }
                    }
                }
            }
        }.disabled(busy).navigationTitle(item.name.string).task { await load() }.refreshable {
            await load()
        }
        .appSheet(isPresented: $edit, onDismiss: { update("") }) {
            Editor(manager: manager, kind: .schedule, item: item)
        }
        .confirmationDialog("归档后不能恢复，保留历史记录。", isPresented: $archive, titleVisibility: .visible) {
            Button("确认归档", role: .destructive) { update("archive") }
        }
    }
    func update(_ action: String) { Task { await load(action) } }
    func load(_ action: String = "") async {
        busy = true
        defer { busy = false }
        do {
            if !action.isEmpty {
                var body: Fields = ["action": action]
                if action == "run" { body["idempotency_key"] = identifier() }
                try await manager.request(
                    "task-action", path + "/" + (action == "run" ? "runs" : action), id: item.id, params: body,
                    post: true)
            }
            var detail = try await manager.request("task-detail", path, id: item.id)
            if manager.device.isEmpty {
                let revisions = try await manager.request("", path + "/revisions")
                if let config = revisions.items.first(where: { $0.id == detail.current_revision_id.string })?.config,
                    var json = detail.raw as? Fields
                {
                    json["config"] = config.raw
                    detail = JSON(json)
                }
            }
            item = detail
            runs = try await manager.request("task-runs", path + "/runs?limit=30", id: item.id).rows()
            error = ""
        } catch { self.error = error.localizedDescription }
    }
}

struct LibraryPage: View {
    let manager: Manager
    @State var item: JSON
    @State private var wiki = [JSON]()
    @State private var files = [JSON]()
    @State private var error = ""
    @State private var editor = false
    @State private var importing = false
    @State private var confirmArchive = false
    @State private var active = JSON()
    @State private var query = ""
    var root: String { "/knowledge-bases/" + item.id.escaped }
    var body: some View {
        GlassList {
            if !error.isEmpty { Notice(error) }
            if !item.description.string.isEmpty { Text(item.description.string) }
            if item.archived_at.missing {
                Button("导入资料", systemImage: "square.and.arrow.down") {
                    importing = true
                    editor = true
                }.glassButton(primary: true)
                Button("编辑知识库", systemImage: "pencil") {
                    importing = false
                    editor = true
                }.glassButton()
            }
            Button(item.archived_at.missing ? "收起知识库" : "恢复知识库") { confirmArchive = true }.glassButton()
            if active.status.string == "running" { Label("整理中", systemImage: "clock") }
            Section("知识库") {
                if manager.device.isEmpty {
                    NavigationLink {
                        KnowledgeCare(id: item.id, files: files, archived: !item.archived_at.missing)
                    } label: {
                        FeatureRow(title: "知识维护", icon: "books.vertical", tint: .graphite)
                    }
                    NavigationLink {
                        KnowledgeLinks(manager: manager, id: item.id)
                    } label: {
                        FeatureRow(title: "文档关联", icon: "link")
                    }
                    NavigationLink {
                        document("schema", "整理规则", "")
                    } label: {
                        Label("整理规则", systemImage: "list.bullet.rectangle")
                    }
                }
                NavigationLink {
                    document("index", "索引", "")
                } label: {
                    Label("索引", systemImage: "list.bullet")
                }
                NavigationLink {
                    document("log", "日志", "")
                } label: {
                    Label("日志", systemImage: "clock.arrow.circlepath")
                }
            }
            let term = ListSearch(query)
            Section("知识文档") {
                ForEach(
                    wiki.filter { term.matches($0.path.string) },
                    id: \.path.string
                ) { file in
                    NavigationLink(file.path.string) { document("wiki", file.name.string, file.path.string) }
                }
            }
            Section("原始资料") {
                ForEach(
                    files.filter { term.matches($0.name.string) },
                    id: \.path.string
                ) { file in
                    NavigationLink(file.name.string) { document("source", file.name.string, file.path.string) }
                }
            }
        }.navigationTitle(item.name.string).searchable(text: $query)
            .task { await load() }.refreshable { await load() }
            .confirmationDialog("更新知识库显示状态？资料和文档都会保留。", isPresented: $confirmArchive, titleVisibility: .visible) {
                Button("确认") {
                    Task {
                        do {
                            try await manager.request(
                                "update-knowledge", root + "/edit", id: item.id,
                                params: ["archived": item.archived_at.missing], post: true)
                            await load()
                        } catch { self.error = error.localizedDescription }
                    }
                }
            }
            .appSheet(isPresented: $editor, onDismiss: { Task { await load() } }) {
                Editor(manager: manager, kind: .library, item: item, importing: importing)
            }
    }
    func document(_ kind: String, _ name: String, _ path: String) -> some View {
        DocumentPage(manager: manager, base: item.id, kind: kind, name: name, path: path)
    }
    func flatten(_ nodes: [JSON]) -> [JSON] {
        nodes.flatMap { $0.kind.string == "file" ? [$0] : flatten($0.children.items) }
    }
    func load() async {
        do {
            item = try await manager.request("knowledge-base", root, id: item.id)
            let tree = try await manager.request("knowledge-tree", root + "/wiki/tree", id: item.id)
            wiki = flatten(tree.entries.items)
            files = try await manager.request("knowledge-sources", root + "/raw-files", id: item.id).files.items
            active = try await manager.request("knowledge-active", root + "/runs/active", id: item.id)
            error = ""
        } catch { self.error = error.localizedDescription }
    }
}

struct DocumentPage: View {
    let manager: Manager
    let base: String
    let kind: String
    let name: String
    let path: String
    @State private var text = ""
    @State private var error = ""
    @State private var loading = true
    var body: some View {
        ScrollView {
            if !error.isEmpty { Notice(error) }
            RichText(text).frame(maxWidth: 720, alignment: .leading).padding(22)
        }.overlay { if loading { PageLoading() } }.background { GlassCanvas(context: .reading) }.navigationBarTitleDisplayMode(.inline).navigationTitle(name)
            .toolbar {
                ShareLink(item: text)
            }.task {
                defer { loading = false }
                do {
                    let end =
                        path.isEmpty ? kind : (kind == "source" ? "raw-text" : "wiki/file") + "?path=" + path.escaped
                    var body: Fields = ["kind": kind]
                    if !path.isEmpty { body["path"] = path }
                    text = try await manager.request(
                        "knowledge-document", "/knowledge-bases/" + base.escaped + "/" + end, id: base, params: body
                    ).content.string
                } catch { self.error = error.localizedDescription }
            }
    }
}
