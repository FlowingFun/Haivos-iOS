import SwiftUI

struct Preferences: View {
    @Environment(Session.self) private var session
    @State private var query = ""
    @State private var searching = false
    @State private var section: SettingsSection?
    @State private var profile = false
    @ScaledMetric(relativeTo: .title2) private var nameSize: CGFloat = 22

    var body: some View {
        let term = query.trimmed
        let hits = SettingsEntry.results(for: term, name: session.displayName)
        let sections = SettingsSection.allCases.filter { term.isEmpty || $0.matches(term) }
        List {
            Group {
                if term.isEmpty || hits.contains(.profile) {
                    Button { profile = true } label: {
                        if term.isEmpty {
                            VStack(spacing: 16) {
                                AccountAvatar(size: 72)
                                Text(verbatim: session.displayName)
                                    .font(.system(size: nameSize, weight: .semibold))
                                    .lineLimit(2).multilineTextAlignment(.center).lineSpacing(3)
                            }
                            .padding(.top, 10).padding(.bottom, 26)
                            .frame(maxWidth: .infinity).contentShape(Rectangle())
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(session.displayName + "，个人资料与用量")
                        } else {
                            SettingLabel("个人资料与用量", icon: "person.crop.circle", query: term)
                        }
                    }.buttonStyle(GlassPress(radius: 16))
                }
                if !term.isEmpty {
                    SettingsControls(entries: hits.filter { item in
                        !sections.contains { $0.entries.contains(item) }
                    }, query: term)
                }
                ForEach(sections) { item in
                    Button { section = item } label: {
                        HStack {
                            SettingLabel(item.rawValue, icon: item.symbol, query: term)
                            if item == .apps {
                                Image(systemName: "chevron.forward").font(.caption.weight(.medium))
                                    .foregroundStyle(Color.quiet).accessibilityHidden(true)
                            }
                        }.padding(.vertical, 5).frame(minHeight: 58).contentShape(Rectangle())
                    }
                    .buttonStyle(GlassPress(radius: 14))
                    .accessibilityIdentifier("settings-\(item.id)")
                    .overlay(alignment: .bottom) {
                        if term.isEmpty && [.personal, .security, .general].contains(item) {
                            Divider().padding(.leading, 36)
                        }
                    }
                }
            }
            .foregroundStyle(Color.ink)
            .listRowInsets(EdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22))
            .listRowSeparator(.hidden).listRowBackground(Color.clear)
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Color.canvas)
        .overlay {
            if hits.isEmpty && sections.isEmpty { ContentUnavailableView.search(text: term) }
        }
        .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationDestination(isPresented: $profile) { ProfilePage() }
        .navigationDestination(item: $section) { page in
            switch page {
            case .apps: ExtensionCatalog()
            case .about: AboutHaivos()
            default:
                SettingsList { SettingsControls(entries: page.entries, query: "") }
                    .navigationTitle(page.rawValue)
            }
        }
        .modifier(PageSearch(query: $query, searching: $searching, title: "搜索设置", prompt: "搜索设置"))
        #if DEBUG
        .onAppear {
            let scene = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
            if scene == "preferencesSearch" { searching = true; query = "记忆" }
            if scene.hasPrefix("preferencesColors") { section = .general }
        }
        #endif
    }
}

private struct AboutHaivos: View {
    var body: some View {
        SettingsList {
            LabeledContent("应用", value: "Haivos")
            LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
            LabeledContent("构建号", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
        }.navigationTitle("关于")
    }
}

private struct SettingsControls: View {
    let entries: [SettingsEntry]
    let query: String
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
    @State private var changingPassword = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Group {
            general(entries)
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
            if entries.contains(.password) { passwordControls }
            if entries.contains(.browser) { browserControls }
            if !error.isEmpty { Notice(error) }
            if entries.contains(.logout) {
                Button(role: .destructive) { confirm = true } label: {
                    SettingLabel("退出登录", icon: "rectangle.portrait.and.arrow.right", query: query)
                        .foregroundStyle(Color.issue)
                }.disabled(busy)
                    .confirmationDialog("退出当前账号？", isPresented: $confirm) {
                        Button("退出登录", role: .destructive) { finish(change: false) }
                    }
            }
        }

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
            }.accessibilityIdentifier("settings-reading")
        }
        if entries.contains(.pinned) { PinnedSetting(query: query).accessibilityIdentifier("settings-pins") }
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
            .onChange(of: query) { resetPassword() }
            .onDisappear { resetPassword() }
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
