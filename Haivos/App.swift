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
        restorePins()
        UserDefaults.standard.removeObject(forKey: "server")
    }

    let reader = ReplyReader()
    let history = HistoryCache()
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
        profile = AccountProfile<UIImage>()
        recentSearches = RecentSearches()
        account = next
        restorePins()
    }
}

@main
struct HaivosApp: App {
    @State private var session = Session()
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
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) {
                _ in session.history.clear()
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

struct MainTabs: View {
    @State var selected = 0
    @AppStorage("pinned") var pinned = Shortcut.none
    var body: some View {
        TabView(selection: $selected) {
            NavigationStack { Home() }
                .tabItem { Label("工作台", systemImage: "house") }.tag(0)
            NavigationStack { HaviHub() }
                .tabItem {
                    Label {
                        Text("Havi")
                    } icon: {
                        Image("HaviMark").renderingMode(.original)
                    }
                }.tag(1)
            if pinned != .none {
                NavigationStack { pinned.screen }.id(pinned).tabItem {
                    Label(pinned.rawValue, systemImage: pinned.symbol)
                }.tag(3)
            }
            NavigationStack { Tools() }
                .tabItem { Label("工具", systemImage: "square.grid.2x2") }.tag(2)
        }.sensoryFeedback(.selection, trigger: selected)
            .onChange(of: pinned) { if pinned == .none && selected == 3 { selected = 2 } }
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

private enum SettingsGroup: String, CaseIterable {
    case profile = "账号 个人资料与用量 头像 显示名称 昵称 模型用量"
    case appearance = "外观与布局 浅色模式 深色模式 跟随系统 主题 黑夜 白天 夜间 暗色"
    case custom = "外观与布局 底栏快捷入口 标签栏 固定工具"
    case accent = "外观与布局 强调色 颜色 配色"
    case reading = "外观与布局 阅读与排版 字体 字号 字重 行距"
    case personalization = "工作台 个性化 记忆管理 记忆库 用户与项目记忆 用户记忆 项目记忆 Havi 记忆 Havi记忆 自动记忆 长期偏好"
    case models = "工作台 可用模型 AI 模型列表"
    case browser = "Havi 网页接管 清除云端网页登录状态"
    case security = "账号安全 更改密码"
    case logout = "退出登录 注销登录 登出"
}

struct Preferences: View {
    @Environment(Session.self) var session
    @AppStorage("appearance") var appearance = 0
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
    private func matches(_ group: SettingsGroup) -> Bool {
        let term = query.trimmed
        return term.isEmpty || group.rawValue.localizedCaseInsensitiveContains(term) ||
            (group == .profile && session.displayName.localizedCaseInsensitiveContains(term))
    }

    var body: some View {
        GlassForm {
            if !SettingsGroup.allCases.contains(where: matches) {
                StatePanel(title: "没有匹配的设置", detail: "可以搜索头像、深色模式或密码。", symbol: "magnifyingglass").coverRow()
            }
            if matches(.profile) {
                Section {
                    NavigationLink {
                        ProfilePage()
                    } label: {
                        HStack(spacing: 16) {
                            AccountAvatar(size: 46)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(session.displayName).font(.headline)
                                Text("个人资料与用量").foregroundStyle(Color.subtext).font(.subheadline)
                            }
                        }.padding(.vertical, 8)
                    }
                }
            }
            if matches(.appearance) || matches(.custom) || matches(.accent) || matches(.reading) {
                Section("外观与布局") {
                    if matches(.appearance) {
                        Picker("外观", selection: $appearance) {
                            Text("跟随系统").tag(0)
                            Text("浅色").tag(1)
                            Text("深色").tag(2)
                        }.pickerStyle(.segmented).padding(.vertical, 5)
                    }
                    if matches(.custom) || matches(.accent) {
                        Customization(showPinned: matches(.custom), showAccent: matches(.accent))
                    }
                    if matches(.reading) {
                        NavigationLink {
                            ReadingSettings()
                        } label: {
                            Label("阅读与排版", systemImage: "text.alignleft")
                        }
                    }
                }
            }
            if matches(.personalization) || matches(.models) {
                Section("工作台") {
                    if matches(.personalization) {
                        NavigationLink {
                            PersonalizationSettings()
                        } label: {
                            FeatureRow(title: "个性化", detail: query.trimmed.isEmpty ? "" : "用户与项目记忆、Havi 记忆",
                                       icon: "slider.horizontal.3")
                        }
                    }
                    if matches(.models) {
                        NavigationLink {
                            ModelDirectory()
                        } label: {
                            FeatureRow(title: "可用模型", icon: "cpu")
                        }
                    }
                }
            }
            if matches(.browser) {
                Section {
                    Button("清除云端网页登录状态", role: .destructive) { clearPage = true }
                        .disabled(busy)
                        .confirmationDialog(
                            "确定清除 Havi 保存的网页登录状态？后续任务可能需要重新登录。", isPresented: $clearPage, titleVisibility: .visible
                        ) {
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
                } header: {
                    Text("Havi 网页接管")
                }
            }
            if matches(.security) {
                Section("账号安全") {
                    DetailFold(title: "更改密码", icon: "lock") {
                        VStack(spacing: 0) {
                            SecureField("当前密码", text: $original).textContentType(.password).frame(minHeight: 44)
                            Divider()
                            SecureField("新密码", text: $next).textContentType(.newPassword).frame(minHeight: 44)
                            Divider()
                            SecureField("再次输入新密码", text: $repeatPassword).textContentType(.newPassword).frame(minHeight: 44)
                        }
                        if !repeatPassword.isEmpty && next != repeatPassword { Notice("两次密码不一致") }
                        Button("保存并重新登录") { finish(change: true) }.disabled(
                            original.isEmpty || next.isEmpty || next != repeatPassword || busy)
                    }
                }
            }
            if !error.isEmpty { Notice(error) }
            if matches(.logout) {
                Button(role: .destructive) {
                    confirm = true
                } label: {
                    Text("退出登录").font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                }.disabled(busy)
                    .confirmationDialog("退出当前账号？", isPresented: $confirm) {
                        Button("退出登录", role: .destructive) { finish(change: false) }
                    }
            }
        }.navigationTitle("设置").scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        searching.toggle()
                        if !searching { query = "" }
                    } label: {
                        Image(systemName: searching ? "xmark" : "magnifyingglass")
                    }.accessibilityLabel(searching ? "退出搜索" : "搜索设置")
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if searching { GlassSearchField(text: $query, prompt: "搜索设置", autofocus: true) }
            }
    }

    func finish(change: Bool) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let api = session.api
                if change {
                    try await api.call("/account/password", ["current_password": original, "new_password": next])
                }
                try session.set(nil)
                _ = try? await api.call("/account/logout", [:])
            } catch { self.error = error.localizedDescription }
        }
    }
}
