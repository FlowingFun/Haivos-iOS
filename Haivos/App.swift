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
            .foregroundStyle(Color.ink)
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
    @Binding var moreAtRoot: Bool
    let home: Root
    let tabs: [WorkspaceTab]
    @State private var hidesTabs = false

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
                            case .more:
                                Tools(openSidebar: openSidebar, selectPinned: { selected = $0.tabID })
                                    .onAppear { moreAtRoot = true }
                                    .onDisappear { moreAtRoot = false }
                            }
                        }
                        .toolbar(.hidden, for: .tabBar)
                        .tag(tab.id)
                    }
                }
                .onPreferenceChange(HideWorkspaceTabs.self) { hidesTabs = $0 }
                // The tab host clips its children's shadows at the bottom edge.
                // Fade only the last 10 pt of clearance, without moving any controls.
                .overlay(alignment: .bottom) {
                    if !hidesTabs && proxy.safeAreaInsets.bottom < 80 {
                        LinearGradient(colors: [Color.paper.opacity(0), Color.paper],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: 10).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                if !hidesTabs && proxy.safeAreaInsets.bottom < 80 {
                    WorkspaceTabStrip(selected: $selected, tabs: tabs, width: proxy.size.width)
                        .padding(.bottom, max(-14, 20 - proxy.safeAreaInsets.bottom))
                        .layoutPriority(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper.ignoresSafeArea())
            #if DEBUG
            // The final geometry alone cannot detect a transient hide during dismissal.
            .onChange(of: hidesTabs || proxy.safeAreaInsets.bottom >= 80) { _, hidden in
                let env = ProcessInfo.processInfo.environment
                guard hidden, env["GALLERY"] == "haviThread", env["PIN_TRACE"] == "1" else { return }
                try? "hidden".write(to: URL.documentsDirectory.appendingPathComponent("action-havi-tab-flash.txt"),
                                    atomically: true, encoding: .utf8)
            }
            #endif
        }
        .sensoryFeedback(.selection, trigger: selected)
        .onChange(of: tabs) {
            if !tabs.contains(where: { $0.id == selected }) { selected = WorkspaceTab.more.id }
        }
    }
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
        let preferredStep: CGFloat = tabs.count == 3 ? 78 : (tabs.count == 4 ? 73 : 68)
        let step = min(preferredStep, max(44, (width - 48) / count))
        let position = CGFloat(tabs.firstIndex(where: { $0.id == selected }) ?? 0) - (count - 1) / 2
        ZStack {
            selection
                .frame(width: min(62, max(40, step - 8)), height: 38)
                .offset(x: position * step * (direction == .rightToLeft ? -1 : 1))
                .animation(reduced ? nil : .snappy(duration: 0.24), value: position)
                .allowsHitTesting(false).accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(tabs) { tab in
                    button(for: tab, step: step)
                }
            }
        }
        .animation(reduced ? nil : .snappy(duration: 0.24), value: tabs)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var selection: some View {
        let shade = Color.adaptive(0xabb3ce, 0xc3cae2).opacity(scheme == .dark ? 0.14 : 0.20)
        if solid || contrast == .increased {
            Capsule().fill(Color.inset)
                .overlay { Capsule().strokeBorder(Color.ink.opacity(contrast == .increased ? 0.55 : 0.15), lineWidth: 1) }
        } else if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular.tint(shade), in: Capsule())
        } else {
            Capsule().fill(.thinMaterial).overlay { Capsule().fill(shade) }
        }
    }

    @ViewBuilder private func button(for tab: WorkspaceTab, step: CGFloat) -> some View {
        let active = selected == tab.id
        let control = Button { selected = tab.id } label: {
            WorkspaceGlyph(tab: tab, active: active)
                .symbolVariant(active && tab == .more ? .fill : .none)
                .contentTransition(reduced ? .identity : .opacity)
                .animation(reduced ? nil : .easeOut(duration: 0.15), value: active)
                .foregroundStyle(active ? Color.ink : Color.subtext.opacity(contrast == .increased ? 1 : 0.86))
                .frame(width: step, height: 48)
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

    private func mark(_ image: Image) -> some View {
        let side: CGFloat = sidebar ? 25 : 22
        return image.renderingMode(.template).resizable().scaledToFit()
            .frame(width: side, height: side)
    }

    var body: some View {
        switch tab {
        case .home:
            mark(Image(active ? "HomeMarkFilled" : "HomeMark"))
        case .havi:
            Image("HaviMark").renderingMode(.original).resizable().scaledToFit()
                .frame(width: sidebar ? 28 : 24, height: sidebar ? 28 : 24)
        case .tool(let item):
            mark(item.navigationImage(active: active))
        case .more:
            Image(systemName: "circle.grid.2x2").font(.system(size: sidebar ? 23 : 19, weight: .semibold))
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
