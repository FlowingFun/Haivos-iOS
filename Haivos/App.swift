import Security
import SwiftUI

private enum Vault {
    static var query: Fields {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier ?? "Haivos",
            kSecAttrAccount as String: "session",
        ]
    }
    static func load() -> Account? {
        var q = query
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(Account.self, from: data)
    }
    static func save(_ account: Account?) throws {
        guard let account else {
            let code = SecItemDelete(query as CFDictionary)
            guard code == errSecSuccess || code == errSecItemNotFound else { throw Failure("无法清除钥匙串。") }
            return
        }
        let values: Fields = [
            kSecValueData as String: try JSONEncoder().encode(account),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var code = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if code == errSecItemNotFound {
            code = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard code == errSecSuccess else { throw Failure("无法保存登录信息，请解锁后再试。") }
    }
}

@MainActor @Observable
final class Session {
    let deployment: URL?
    var account: Account?
    private(set) var profile = AccountProfile<UIImage>()
    var displayName: String { profile.name.trimmed.or(account?.user ?? "我") }

    func refreshProfile() async throws {
        let service = api
        try await profile.refresh(api: service) { route in
            let bytes = try await service.download(service.request(route))
            return try await Photo.avatar(bytes)
        }
    }

    var recentSearches = RecentSearches()
    // The tabs, drawer, settings and context menu all observe one value.
    // Keep the original device preference, including its single-pin format.
    var shortcuts = PinnedShortcuts(rawValue: UserDefaults.standard.string(forKey: "pinned") ?? "") {
        didSet {
            #if DEBUG
            if demo != nil { return }
            #endif
            if shortcuts != oldValue { UserDefaults.standard.set(shortcuts.rawValue, forKey: "pinned") }
        }
    }
    private(set) var pins = RoomPins()
    private var pinsKey: String? {
        guard let account else { return nil }
        let identity = account.server.absoluteString + "\n" + account.userID.or(account.user)
        return "cloudPins." + Data(identity.utf8).base64EncodedString()
    }
    private func restorePins() {
        guard let pinsKey, let data = UserDefaults.standard.data(forKey: pinsKey),
            let saved = try? JSONDecoder().decode(RoomPins.self, from: data)
        else {
            pins = RoomPins()
            return
        }
        pins = saved
    }
    func togglePin(_ id: String) {
        guard let pinsKey else { return }
        pins.toggle(id)
        if let data = try? JSONEncoder().encode(pins) { UserDefaults.standard.set(data, forKey: pinsKey) }
    }

    init() {
        let origin = Account.deployment(Bundle.main.object(forInfoDictionaryKey: "Server") as? String)
        deployment = origin
        if let origin, let saved = Vault.load(), saved.matches(origin) {
            account = Account(server: origin, user: saved.user, userID: saved.userID, token: saved.token)
        }
        deviceWrites = DeviceWrites(file: account.map(DeviceWrites.location))
        restorePins()
        UserDefaults.standard.removeObject(forKey: "server")
    }

    let reader = ReplyReader()
    let history = HistoryCache()
    var deviceWrites = DeviceWrites()
    var attachments = AttachmentCache()
    var api: Service {
        #if DEBUG
            if let demo { return demo }
        #endif
        guard let account else { return Service(URL(string: "https://invalid.invalid")!) }
        return Service(account.server, token: account.token)
    }
    #if DEBUG
        var demo: Service?
    #endif
    func set(_ next: Account?) throws {
        if let next, !next.matches(deployment) { throw Failure("请使用当前版本重新登录。") }
        try Vault.save(next)
        reader.stop()
        history.clear()
        if next == nil || account.map(DeviceWrites.location) != next.map(DeviceWrites.location) {
            deviceWrites.clear()
        }
        deviceWrites = DeviceWrites(file: next.map(DeviceWrites.location))
        attachments = AttachmentCache()
        profile = AccountProfile<UIImage>()
        recentSearches = RecentSearches()
        account = next
        restorePins()
    }
}

@main
struct HaivosApp: App {
    @State private var session = Session()
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @AppStorage("accent") private var accent = "默认"
    @Environment(\.scenePhase) var phase
    @AppStorage("appearance") private var appearance = 0
    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                    if let page = ProcessInfo.processInfo.environment["GALLERY"] {
                        Gallery(page: page)
                    } else {
                        root
                    }
                #else
                    root
                #endif
            }
            .environment(session)
            .environment(\.conservePower, lowPower)
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) {
                _ in
                session.history.clear()
                session.attachments = AttachmentCache()
            }
            .environment(\.defaultMinListRowHeight, 46)
            .buttonStyle(GlassPress())
            .tint(Palette.color(accent))
            .environment(
                \.openURL,
                OpenURLAction { url in
                    guard ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") else {
                        return .discarded
                    }
                    return .systemAction
                }
            )
            .preferredColorScheme(appearance == 0 ? nil : (appearance == 1 ? .light : .dark))
        }
    }
    @ViewBuilder var root: some View {
        if let user = session.account {
            MainTabs().id(user.token).task(id: phase) {
                guard phase == .active else { return }
                do {
                    try await session.api.call("/account/session")
                    guard !Task.isCancelled, session.account?.token == user.token else { return }
                    try? await session.refreshProfile()
                } catch let failure as Failure where failure.status == 401 {
                    if !Task.isCancelled && session.account?.token == user.token { try? session.set(nil) }
                } catch { /* Keep the account during transient outages. */  }
            }
        } else {
            SignIn()
        }
    }
}

extension Color {
    static let brand = Color.graphite
}

// Navigation stacks remain mounted while the selection moves. Only the
// selected icon has a glass surface, so no native bar is drawn behind it.
struct WorkspaceTabs<Root: View>: View {
    @Binding var selected: Int
    let openSidebar: () -> Void
    let home: Root
    let tabs: [WorkspaceTab]
    @State private var hidesTabs = false
    @State private var reading = false

    var body: some View {
        GeometryReader { proxy in
            // TabView does not forward an outer safeAreaInset to its navigation
            // stacks on iOS 26. Give the buttons their own measured row.
            VStack(spacing: 0) {
                TabView(selection: $selected) {
                    ForEach(tabs) { tab in
                        NavigationStack {
                            switch tab {
                            case .home: home
                            case .havi: HaviHub()
                            case .tool(let item): item.screen
                            case .more: Tools(openSidebar: openSidebar)
                            }
                        }
                        .toolbar(.hidden, for: .tabBar)
                        .tag(tab.id)
                    }
                }
                .onPreferenceChange(HideWorkspaceTabs.self) { hidesTabs = $0 }
                .onPreferenceChange(ReadingPage.self) { reading = $0 }
                if !hidesTabs && proxy.safeAreaInsets.bottom < 80 {
                    WorkspaceTabStrip(selected: $selected, tabs: tabs, width: proxy.size.width)
                        .padding(.bottom, max(-14, 20 - proxy.safeAreaInsets.bottom))
                        .layoutPriority(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background((reading ? Color.paper : Color.canvas).ignoresSafeArea())
        }
        .sensoryFeedback(.selection, trigger: selected)
        .onChange(of: tabs) {
            if !tabs.contains(where: { $0.id == selected }) { selected = WorkspaceTab.more.id }
        }
    }
}

struct ReadingPage: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct HideWorkspaceTabs: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct WorkspaceTabStrip: View {
    @Environment(Session.self) private var session
    @Binding var selected: Int
    let tabs: [WorkspaceTab]
    let width: CGFloat
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let count = CGFloat(tabs.count)
        let step = min(78, max(44, (width - 32) / count))
        let position = CGFloat(tabs.firstIndex(where: { $0.id == selected }) ?? 0) - (count - 1) / 2
        ZStack {
            selection
                .frame(width: min(60, step - 4), height: 37)
                .offset(x: position * step * (direction == .rightToLeft ? -1 : 1))
                .animation(reduced ? nil : .snappy(duration: 0.24), value: position)
                .allowsHitTesting(false).accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(tabs) { tab in
                    button(for: tab, step: step)
                }
            }
        }
        .animation(reduced ? nil : .snappy(duration: 0.22), value: tabs)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var selection: some View {
        let shade = Color.ink.opacity(scheme == .dark ? 0.14 : 0.085)
        if solid || contrast == .increased {
            Capsule().fill(Color.inset)
        } else if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular.tint(shade), in: Capsule()).clipShape(Capsule())
        } else {
            Capsule().fill(.thinMaterial).overlay { Capsule().fill(shade) }
        }
    }

    @ViewBuilder private func button(for tab: WorkspaceTab, step: CGFloat) -> some View {
        let active = selected == tab.id
        let control = Button { selected = tab.id } label: {
            WorkspaceGlyph(tab: tab, active: active)
                .symbolVariant(active ? .fill : .none)
                .contentTransition(reduced ? .identity : .opacity)
                .animation(reduced ? nil : .easeOut(duration: 0.15), value: active)
                .foregroundStyle(active ? Color.ink : Color.ink.opacity(contrast == .increased ? 0.76 : 0.56))
                .frame(width: step, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(IconPress())
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("workspace-tab-\(tab.id)")

        if case .tool(let item) = tab {
            control
                .contextMenu {
                    Button("从底部导航移除", systemImage: "pin.slash") { unpin(item) }
                }
                .accessibilityAction(named: "从底部导航移除") { unpin(item) }
        } else {
            control
        }
    }

    private func unpin(_ item: Shortcut) {
        guard session.shortcuts.items.contains(item) else { return }
        if selected == item.tabID { selected = WorkspaceTab.more.id }
        session.shortcuts.toggle(item)
    }
}

struct WorkspaceGlyph: View {
    let tab: WorkspaceTab
    var sidebar = false
    var active = false

    var body: some View {
        switch tab {
        case .home:
            Image(active ? "HomeMarkFilled" : "HomeMark").renderingMode(.template).resizable().scaledToFit()
                .frame(width: sidebar ? 24 : 20, height: sidebar ? 24 : 20)
        case .havi:
            Image("HaviMark").renderingMode(.original).resizable().scaledToFit()
                .frame(width: sidebar ? 28 : 23, height: sidebar ? 28 : 23)
        case .tool(let item):
            Image(systemName: item.symbol).font(.system(size: sidebar ? 22 : 18, weight: .medium))
        case .more:
            Image(systemName: "circle.grid.2x2").font(.system(size: sidebar ? 23 : 18, weight: .semibold))
        }
    }
}

struct Notice: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        if !text.isEmpty {
            Label {
                Text(text).foregroundStyle(Color.ink)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.issue)
            }.font(.callout)
                .fixedSize(horizontal: false, vertical: true).padding(12)
                .background(Color.issue.opacity(0.075), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityAddTraits(.isStaticText)
        }
    }
}

struct ActionButton: View {
    @AppStorage("accent") private var accent = "默认"
    var title: String
    var busy: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                if busy { ProgressView().tint(Palette.foreground(accent)) }
                Text(title).font(.headline)
            }.frame(maxWidth: .infinity).padding(.vertical, 7)
        }.glassButton(primary: true).tint(Palette.color(accent)).buttonBorderShape(.roundedRectangle(radius: 17))
            .controlSize(.large).disabled(busy)
    }
}

struct Preferences: View {
    @Environment(Session.self) var session
    @AppStorage("appearance") var appearance = 0
    private enum PasswordStep: Hashable { case current, new, confirmation }
    @FocusState private var passwordStep: PasswordStep?
    @State private var original = ""
    @State private var next = ""
    @State private var repeatPassword = ""
    @State private var busy = false
    @State private var confirm = false
    @State private var clearPage = false
    @State private var cleared = false
    @State private var error = ""
    @State private var searching = false
    @State private var query = ""
    @State private var showingProfile = false
    @State private var changingPassword = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let entries = SettingsEntry.results(for: query, name: session.displayName)
        List {
            Group {
                if entries.contains(.profile) { profile }
                if entries.contains(where: { [SettingsEntry.appearance, .accent, .reading, .pinned].contains($0) }) {
                    heading("通用")
                    general(entries)
                }
                if entries.contains(.memories) || entries.contains(.havi) {
                    heading("个性化")
                    if entries.contains(.memories) {
                        NavigationLink { MemoryList() } label: {
                            SettingLabel("用户与项目记忆", icon: "brain", query: query)
                        }
                    }
                    if entries.contains(.havi) {
                        NavigationLink { MemoryList(havi: true) } label: {
                            SettingLabel("Havi 记忆", icon: "bubble.left.and.text.bubble.right", query: query)
                        }
                    }
                }
                if entries.contains(.browser) || entries.contains(.password) {
                    heading("安全与数据")
                    if entries.contains(.password) { passwordControls }
                    if entries.contains(.browser) { browserControls }
                }
                if !error.isEmpty { Notice(error) }
                if entries.contains(.logout) {
                    Button(role: .destructive) { confirm = true } label: {
                        SettingLabel("退出登录", icon: "rectangle.portrait.and.arrow.right", query: query)
                            .foregroundStyle(.red)
                    }.padding(.top, 16).disabled(busy)
                        .confirmationDialog("退出当前账号？", isPresented: $confirm) {
                            Button("退出登录", role: .destructive) { finish(change: false) }
                        }
                }
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .overlay {
            if entries.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationDestination(isPresented: $showingProfile) { ProfilePage() }
        .modifier(PageSearch(query: $query, searching: $searching, title: "搜索设置", prompt: "搜索设置"))
        .onChange(of: searching) { resetPassword() }
        .onChange(of: query) {
            if changingPassword && !entries.contains(.password) { resetPassword() }
        }
        .onDisappear { resetPassword() }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["GALLERY"] == "preferencesSearch" {
                searching = true
                query = "记忆"
            }
        }
        #endif
    }

    private var profile: some View {
        Button { showingProfile = true } label: {
            if query.trimmed.isEmpty {
                VStack(spacing: 12) {
                    AccountAvatar(size: 72)
                    VStack(spacing: 4) {
                        Text(session.displayName).font(.title3.weight(.semibold))
                            .multilineTextAlignment(.center).lineLimit(2)
                        Text("个人资料与用量").font(.footnote).foregroundStyle(Color.subtext)
                    }
                }.padding(.top, 12).padding(.bottom, 4)
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
            } else {
                SettingLabel("个人资料与用量", icon: "person.crop.circle", query: query)
            }
        }.buttonStyle(GlassPress(radius: 16)).foregroundStyle(Color.ink)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.footnote.weight(.medium)).foregroundStyle(Color.subtext)
            .padding(.top, query.trimmed.isEmpty ? 24 : 8).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func general(_ entries: [SettingsEntry]) -> some View {
        if entries.contains(.appearance) {
            Picker(selection: $appearance) {
                Text("跟随系统").tag(0)
                Text("浅色").tag(1)
                Text("深色").tag(2)
            } label: { SettingLabel("外观", icon: "circle.lefthalf.filled", query: query) }
                .pickerStyle(.menu)
        }
        if entries.contains(.accent) { AccentSetting(query: query) }
        if entries.contains(.reading) {
            NavigationLink { ReadingSettings() } label: {
                SettingLabel("阅读与排版", icon: "text.alignleft", query: query)
            }
        }
        if entries.contains(.pinned) { PinnedSetting(query: query) }
    }

    @ViewBuilder private var passwordControls: some View {
        Button {
            withAnimation(reduced ? nil : .snappy(duration: 0.2)) {
                if changingPassword { resetPassword() } else { changingPassword = true }
            }
        } label: {
            HStack {
                SettingLabel("更改密码", icon: "lock", query: query)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(Color.subtext).rotationEffect(.degrees(changingPassword ? 90 : 0))
            }.foregroundStyle(Color.ink)
        }.disabled(busy).accessibilityValue(changingPassword ? "已展开" : "已收起")
        if changingPassword {
            VStack(spacing: 12) {
                SecureField("当前密码", text: $original).textContentType(.password)
                    .focused($passwordStep, equals: .current).submitLabel(.next)
                    .onSubmit { passwordStep = .new }.glassInput(focused: passwordStep == .current)
                SecureField("新密码", text: $next).textContentType(.newPassword)
                    .focused($passwordStep, equals: .new).submitLabel(.next)
                    .onSubmit { passwordStep = .confirmation }.glassInput(focused: passwordStep == .new)
                SecureField("再次输入新密码", text: $repeatPassword).textContentType(.newPassword)
                    .focused($passwordStep, equals: .confirmation).submitLabel(.done)
                    .onSubmit { passwordStep = nil }.glassInput(focused: passwordStep == .confirmation)
            }.disabled(busy)
            if !repeatPassword.isEmpty && next != repeatPassword { Notice("两次密码不一致") }
            Button("保存并重新登录") { finish(change: true) }.glassButton(primary: true).disabled(
                original.isEmpty || next.isEmpty || next != repeatPassword || busy)
        }
    }

    private func resetPassword() {
        passwordStep = nil
        changingPassword = false
        original = ""
        next = ""
        repeatPassword = ""
    }

    @ViewBuilder private var browserControls: some View {
        Button {
            clearPage = true
        } label: {
            SettingLabel("清除云端网页登录状态", icon: "globe", query: query).foregroundStyle(Color.ink)
        }
        .disabled(busy)
        .confirmationDialog("确定清除 Havi 保存的网页登录状态？后续任务可能需要重新登录。",
                            isPresented: $clearPage, titleVisibility: .visible) {
            Button("确定清除", role: .destructive) {
                busy = true
                cleared = false
                error = ""
                Task {
                    defer { busy = false }
                    do {
                        try await session.api.call("/havi/browser/state", method: "DELETE")
                        cleared = true
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
        if cleared { Label("已清除", systemImage: "checkmark").foregroundStyle(Color.subtext) }
    }

    func finish(change: Bool) {
        let currentPassword = original
        let newPassword = next
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                let api = session.api
                if change {
                    try await api.call("/account/password", ["current_password": currentPassword, "new_password": newPassword])
                }
                try session.set(nil)
                _ = try? await api.call("/account/logout", [:])
            } catch { self.error = error.localizedDescription }
        }
    }
}
