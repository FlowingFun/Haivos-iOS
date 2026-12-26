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
    var account = Vault.load()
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
        try Vault.save(next)
        history.clear()
        account = next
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
    static let brand = Color.ink
    static let paper = Color(uiColor: .systemBackground)
    static let mist = Color(uiColor: .secondarySystemBackground)
}

struct Emblem: View {
    var size: CGFloat
    var body: some View {
        Image("Emblem").resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct MainTabs: View {
    @State var selected = 0
    @AppStorage("pinned") var pinned = Shortcut.none
    var body: some View {
        TabView(selection: $selected) {
            NavigationStack { Home() }
                .tabItem { Label("工作台", systemImage: "square.grid.2x2") }.tag(0)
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
                .tabItem { Label("工具", systemImage: "square.stack.3d.up") }.tag(2)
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
                Text(text).foregroundStyle(Color.subtext)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.caution)
            }.font(.callout)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isStaticText)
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
                if busy { ProgressView().tint(.white) }
                Text(title).font(.headline)
            }.frame(maxWidth: .infinity).padding(.vertical, 7)
        }.glassButton(primary: true).tint(Palette.color(accent)).buttonBorderShape(.roundedRectangle(radius: 17))
            .controlSize(.large).disabled(busy)
    }
}

struct SignIn: View {
    @Environment(Session.self) private var session
    @AppStorage("server") var server = Bundle.main.object(forInfoDictionaryKey: "Server") as? String ?? ""
    @State private var user = ""
    @State private var password = ""
    @State private var invitation = ""
    @State private var register = false
    @State private var busy = false
    @State private var error = ""
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Emblem(size: 94).padding(.bottom, -16)
                VStack(spacing: 7) {
                    Text("Haivos").font(.system(size: 38, weight: .bold, design: .rounded))
                    Text(register ? "使用邀请码创建账号" : "登录后继续你的工作").foregroundStyle(Color.subtext)
                }
                VStack(spacing: 0) {
                    HStack {
                        Image(systemName: "server.rack").frame(width: 26).foregroundStyle(Color.subtext)
                        TextField("HTTPS 服务地址", text: $server).keyboardType(.URL).textContentType(.URL)
                    }.frame(minHeight: 58)
                    Divider()
                    HStack {
                        Image(systemName: "person").frame(width: 26).foregroundStyle(Color.subtext)
                        TextField("用户名", text: $user).textContentType(.username)
                    }.frame(minHeight: 58)
                    Divider()
                    HStack {
                        Image(systemName: "lock").frame(width: 26).foregroundStyle(Color.subtext)
                        SecureField("密码", text: $password).textContentType(register ? .newPassword : .password)
                    }.frame(minHeight: 58)
                    if register {
                        Divider()
                        HStack {
                            Image(systemName: "ticket").frame(width: 26).foregroundStyle(Color.subtext)
                            TextField("邀请码", text: $invitation)
                        }.frame(minHeight: 58)
                    }
                }.textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 18).glassPanel(22)
                    .disabled(busy)
                if !error.isEmpty { Notice(error) }
                ActionButton(title: register ? "注册并登录" : "登录", busy: busy) {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            let url = try Account.address(server)
                            let result = try await Service(url).login(
                                user.trimmed, password: password, invitation: register ? invitation.trimmed : nil)
                            try session.set(result)
                            server = url.absoluteString
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(
                    user.trimmed.isEmpty || server.trimmed.isEmpty || password.isEmpty
                        || (register && invitation.trimmed.isEmpty))
                Button(register ? "已有账号，返回登录" : "使用邀请码注册") {
                    register.toggle()
                    error = ""
                }.disabled(busy)
            }.frame(maxWidth: 410).padding(.horizontal, 26).padding(.top, 50).padding(.bottom, 36).frame(
                maxWidth: .infinity)
        }.scrollDismissesKeyboard(.interactively)
            .background(
                LinearGradient(
                    colors: [.indigo.opacity(0.10), .paper, .blue.opacity(0.035)], startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ).ignoresSafeArea())
    }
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
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Glyph(symbol: "person.fill", color: .indigo, size: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.account?.user ?? "Haivos").font(.headline)
                        Text(session.account?.server.host ?? "账号").foregroundStyle(Color.subtext).font(.caption)
                    }
                }.padding(.vertical, 6)

                Picker("外观", selection: $appearance) {
                    Text("跟随系统").tag(0)
                    Text("浅色").tag(1)
                    Text("深色").tag(2)
                }
            }
            Section("个性化") {
                Customization()
                NavigationLink {
                    ReadingSettings()
                } label: {
                    Label("阅读与排版", systemImage: "textformat.size")
                }
            }
            Section("工作台") {
                NavigationLink {
                    ProfilePage()
                } label: {
                    Label("个人资料与用量", systemImage: "chart.bar")
                }
                NavigationLink {
                    MemoryList()
                } label: {
                    Label("记忆管理", systemImage: "brain")
                }
                NavigationLink {
                    ModelDirectory()
                } label: {
                    Label("可用模型", systemImage: "slider.horizontal.3")
                }
            }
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
                Text("Havi")
            }
            Section("账号安全") {
                DisclosureGroup("更改密码") {
                    SecureField("当前密码", text: $original).textContentType(.password)
                    SecureField("新密码", text: $next).textContentType(.newPassword)
                    SecureField("再次输入新密码", text: $repeatPassword).textContentType(.newPassword)
                    if !repeatPassword.isEmpty && next != repeatPassword { Notice("两次密码不一致") }
                    Button("保存并重新登录") { finish(change: true) }.disabled(
                        original.isEmpty || next.isEmpty || next != repeatPassword || busy)
                }
            }
            if !error.isEmpty { Notice(error) }
            Button("退出登录", role: .destructive) { confirm = true }.disabled(busy)
                .confirmationDialog("退出当前账号？", isPresented: $confirm) {
                    Button("退出登录", role: .destructive) { finish(change: false) }
                }
        }.navigationTitle("设置").scrollDismissesKeyboard(.interactively)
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
