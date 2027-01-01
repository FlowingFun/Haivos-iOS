import SwiftUI

struct PreferenceGroup<Rows: View>: View {
    let title: String
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.subtext)
                    .padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                rows()
            }
            .padding(.horizontal, 15)
            .background(Color.sheetSurface, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        }
    }
}

struct Preferences: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    @State private var query = ""
    @State private var searching = false
    @State private var section: SettingsSection?
    @State private var profile = false
    @State private var usage = false

    private var header: some View {
        Button { profile = true } label: {
            VStack(spacing: 9) {
                AccountAvatar(size: 72)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "pencil").font(.system(size: 15))
                            .frame(width: 32, height: 32).background(Color.mist, in: Circle())
                    }
                Text(verbatim: session.displayName).font(.body.weight(.semibold))
                    .lineLimit(2).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(IconPress())
            .accessibilityLabel(session.displayName + "，编辑个人资料")
            .accessibilityIdentifier("settings-profile")
    }

    private var arrow: some View {
        Image(systemName: "chevron.forward").font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.quiet).accessibilityHidden(true)
    }

    private func link(_ item: SettingsSection) -> some View {
        Button { section = item } label: {
            HStack(spacing: 8) {
                SettingLabel(item.rawValue, icon: item.symbol, query: query.trimmed)
                arrow
            }.frame(minHeight: ControlMetrics.settingsRow).contentShape(Rectangle())
        }.accessibilityIdentifier("settings-\(item.id)")
    }

    private func accountLink(_ entry: SettingsEntry) -> some View {
        let stats = entry == .usage
        return Button {
            if stats { usage = true } else { profile = true }
        } label: {
            HStack(spacing: 8) {
                SettingLabel(stats ? "模型用量" : "个人资料", icon: stats ? "chart.bar" : "person.crop.circle", query: query.trimmed)
                arrow
            }.frame(minHeight: ControlMetrics.settingsRow).contentShape(Rectangle())
        }.accessibilityIdentifier(stats ? "settings-usage" : "settings-edit-profile")
    }

    private var separator: some View {
        Divider().padding(.leading, 35)
    }

    @ViewBuilder private var groups: some View {
        header
        PreferenceGroup(title: "自定义 Haivos") {
            link(.personal)
            separator
            link(.apps)
        }
        PreferenceGroup(title: "账号") {
            if let user = session.account?.user, !user.isEmpty {
                let layout = type.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    SettingLabel(user.contains("@") ? "邮箱" : "用户名",
                                 icon: user.contains("@") ? "envelope" : "person", query: "")
                        .fixedSize(horizontal: !type.isAccessibilitySize, vertical: true)
                    if !type.isAccessibilitySize { Spacer(minLength: 4) }
                    Text(verbatim: user).foregroundStyle(Color.quiet)
                        .lineLimit(type.isAccessibilitySize ? nil : 1).truncationMode(.middle)
                        .padding(.leading, type.isAccessibilitySize ? 37 : 0)
                        .padding(.bottom, type.isAccessibilitySize ? 12 : 0)
                }.frame(maxWidth: .infinity, minHeight: ControlMetrics.settingsRow, alignment: .leading).accessibilityElement(children: .combine)
                separator
            }
            accountLink(.usage)
            separator
            link(.security)
        }
        PreferenceGroup(title: "主题") {
            SettingsControls(entries: [.appearance], query: "")
            separator
            AccentSetting(query: "")
        }
        PreferenceGroup(title: "偏好设置") {
            link(.general)
            separator
            link(.data)
            separator
            link(.about)
        }
        PreferenceGroup(title: "") {
            SettingsControls(entries: [.logout], query: "")
        }
    }

    @ViewBuilder private func results(_ term: String) -> some View {
        let sections = SettingsSection.allCases.filter { $0.matches(term) }
        let hits = SettingsEntry.results(for: term, name: session.displayName).filter { entry in
            !sections.contains { $0.entries.contains(entry) }
        }
        if hits.isEmpty && sections.isEmpty {
            ContentUnavailableView.search(text: term)
        } else {
            if !sections.isEmpty {
                PreferenceGroup(title: "") {
                    ForEach(sections) { item in
                        link(item)
                        if item != sections.last { separator }
                    }
                }
            }
            if !hits.isEmpty {
                PreferenceGroup(title: "") {
                    if hits.contains(.profile) { accountLink(.profile) }
                    if hits.contains(.profile) && hits.contains(.usage) { separator }
                    if hits.contains(.usage) { accountLink(.usage) }
                    SettingsControls(entries: hits, query: term)
                }
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if query.trimmed.isEmpty { groups } else { results(query.trimmed) }
            }.padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 24)
                .frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .buttonStyle(RowPress()).foregroundStyle(Color.ink)
        .scrollDismissesKeyboard(.interactively)
        .background(GlassCanvas(context: .grouped))
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden().toolbar(.visible, for: .navigationBar)
        .toolbar {
            HeaderControl(placement: .topBarLeading) {
                Button {
                    withAnimation(reduced ? nil : .snappy(duration: 0.2)) {
                        searching.toggle()
                        if !searching { query = "" }
                    }
                } label: {
                    Image(systemName: searching ? "chevron.backward" : "magnifyingglass")
                }.accessibilityLabel(searching ? "退出搜索" : "搜索设置")
            }
            HeaderControl(placement: .topBarTrailing) {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("关闭设置").accessibilityIdentifier("settings-close")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if searching { GlassSearchField(text: $query, prompt: "搜索设置内容", autofocus: true) }
        }
        .preference(key: HideWorkspaceTabs.self, value: true)
        .sheet(isPresented: $profile) { ProfileEditor() }
        .navigationDestination(isPresented: $usage) { UsagePage() }
        .navigationDestination(item: $section) { page in
            switch page {
            case .apps: ExtensionCatalog()
            case .about: AboutHaivos()
            default:
                SettingsList { SettingsControls(entries: page.entries, query: "") }
                    .navigationTitle(page.rawValue)
            }
        }
        #if DEBUG
        .onAppear {
            let scene = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
            if scene == "preferencesSearch" { searching = true; query = "记忆" }
            if scene == "preferencesGeneral" { section = .general }
            if scene == "preferencesAbout" { section = .about }
            if scene.hasPrefix("profile") { profile = true }
        }
        #endif
    }
}

private struct AboutHaivos: View {
    var body: some View {
        SettingsList {
            HStack(spacing: 14) {
                Image("HaviMascot").resizable().scaledToFit().frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Haivos iOS").font(.body)
                    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
                    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
                    Text(verbatim: version + " (" + build + ")").font(.footnote).foregroundStyle(Color.quiet)
                }
            }.padding(.vertical, 10).accessibilityElement(children: .combine)
        }.navigationTitle("关于")
    }
}

private struct SettingsControls: View {
    let entries: [SettingsEntry]
    let query: String
    @Environment(Session.self) var session
    @AppStorage("appearance") var appearance = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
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
            Menu {
                Picker("外观", selection: $appearance) {
                    Text("跟随系统").tag(0)
                    Text("浅色").tag(1)
                    Text("深色").tag(2)
                }
            } label: {
                let stacked = typeSize.isAccessibilitySize
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 6))
                layout {
                    SettingLabel("外观", icon: scheme == .dark ? "moon" : "sun.max", query: query)
                    HStack(spacing: 6) {
                        Text(appearance == 2 ? "深色" : appearance == 1 ? "浅色" : "跟随系统")
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 13, weight: .semibold)).accessibilityHidden(true)
                    }
                    .foregroundStyle(Color.subtext).padding(.leading, stacked ? 37 : 0)
                    .padding(.bottom, stacked ? 12 : 0)
                }.frame(minHeight: ControlMetrics.settingsRow).contentShape(Rectangle())
            }.tint(Color.ink).accessibilityIdentifier("settings-appearance")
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
