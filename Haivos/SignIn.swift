import SwiftUI

struct SignIn: View {
    private enum Field: Hashable { case username, password, invitation }
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 27
    @AppStorage("accent") private var accent = "默认"
    @FocusState private var field: Field?
    @State private var user = ""
    @State private var password = ""
    @State private var invitation = ""
    @State private var reveal = false
    @State private var register = false
    @State private var busy = false
    @State private var error = ""

    init(register: Bool = false) { _register = State(initialValue: register) }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 560
            // Both forms share an anchor. An extra field or an error only grows down.
            let top = min(300, proxy.size.height * (compact ? 0.15 : 0.36))
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 16 : 25) {
                    heading(compact: compact)
                    credentials(compact: compact)
                }
                .frame(maxWidth: 404)
                .padding(.horizontal, 28)
                .padding(.top, typeSize.isAccessibilitySize ? 12 : top)
                .padding(.bottom, compact ? 12 : 32)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            .background {
                GlassCanvas(context: compact ? .welcomeCompact : .welcome)
            }
        }
        .onChange(of: register) {
            error = ""
            invitation = ""
            reveal = false
        }
        .onChange(of: user) { error = "" }
        .onChange(of: password) { error = "" }
        .onChange(of: invitation) { error = "" }
        #if DEBUG
            .task {
                guard let scene = ProcessInfo.processInfo.environment["GALLERY"],
                    scene == "loginKeyboard" || scene == "registerKeyboard"
                else { return }
                do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
                user = "demo"
                field = register ? .invitation : .password
            }
        #endif
        .sensoryFeedback(.error, trigger: error) { _, next in !next.isEmpty }
    }

    private func heading(compact: Bool) -> some View {
        let mark: CGFloat = compact ? 33 : 37
        return HStack(spacing: 6) {
            Image("LaunchMark").renderingMode(.original).resizable().scaledToFit()
                .frame(width: mark, height: mark)
                .shadow(color: Color.cardShade.opacity(0.18), radius: 2, y: 1.5)
                .accessibilityHidden(true)
            Text(register ? "创建账号" : "欢迎回来")
                .font(.system(size: compact ? titleSize * 24 / 27 : titleSize, weight: .semibold))
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 37).padding(.leading, 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(register ? "创建 Haivos 账号" : "登录 Haivos")
        .accessibilityAddTraits(.isHeader)
    }

    private func credentials(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                input(.username, "person", compact: compact) {
                    TextField("用户名", text: $user, prompt: Text("用户名").foregroundColor(.subtext)).textContentType(
                        .username
                    )
                    .accessibilityIdentifier("auth-user")
                    .focused($field, equals: .username).submitLabel(.next)
                    .onSubmit { field = .password }
                }
                Divider().padding(.leading, 52).padding(.trailing, 17)
                input(.password, "lock", compact: compact) {
                    Group {
                        if reveal {
                            TextField("密码", text: $password, prompt: Text("密码").foregroundColor(.subtext))
                        } else {
                            SecureField("密码", text: $password, prompt: Text("密码").foregroundColor(.subtext))
                        }
                    }.textContentType(register ? .newPassword : .password)
                        .accessibilityIdentifier("auth-password")
                        .focused($field, equals: .password).submitLabel(register ? .next : .go)
                        .onSubmit { if register { field = .invitation } else { submit() } }
                    Button {
                        reveal.toggle()
                        field = .password
                    } label: {
                        Image(systemName: reveal ? "eye.slash" : "eye")
                            .foregroundStyle(Color.subtext).frame(width: 44, height: 44)
                    }.buttonStyle(IconPress()).accessibilityLabel(reveal ? "隐藏密码" : "显示密码")
                }
                if register {
                    Divider().padding(.leading, 52).padding(.trailing, 17)
                    input(.invitation, "ticket", compact: compact) {
                        TextField("邀请码", text: $invitation, prompt: Text("邀请码").foregroundColor(.subtext)).focused(
                            $field, equals: .invitation
                        )
                        .accessibilityIdentifier("auth-invitation")
                        .submitLabel(.go).onSubmit(submit)
                    }.transition(.opacity)
                }
            }.glassPanel(25, tint: Color.sheetSurface.opacity(0.42), clear: true, focused: field != nil)
            .autocorrectionDisabled().textInputAutocapitalization(.never).disabled(busy)
            if !error.isEmpty {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(Color.issue)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 5).padding(.top, 10)
                    .accessibilityIdentifier("auth-validation")
            }
            Button(action: submit) {
                HStack(spacing: 10) {
                    if busy { ProgressView().tint(Palette.foreground(accent)) }
                    Text(register ? "注册并登录" : "登录").interfaceText(.input).fontWeight(.semibold)
                }.frame(maxWidth: .infinity, minHeight: 54)
            }.buttonStyle(GlassTile(radius: 27, prominent: true))
                .disabled(busy).padding(.top, compact ? 17 : 20)
                .accessibilityIdentifier("authenticate")
            Button {
                field = nil
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { register.toggle() }
            } label: {
                Text(register ? "返回登录" : "使用邀请码注册")
                    .interfaceText(.detail).fontWeight(.medium).foregroundStyle(Color.subtext)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }.accessibilityIdentifier("auth-switch")
                .disabled(busy).padding(.top, 12)
        }
    }

    private func input<Content: View>(_ key: Field, _ icon: String, compact: Bool, @ViewBuilder content: () -> Content) -> some View {
        let selected = field == key
        let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
        return HStack(spacing: 13) {
            Image(systemName: icon).font(.body.weight(.medium)).frame(width: 22)
                .foregroundStyle(selected ? Color.graphite : Color.subtext).accessibilityHidden(true)
            content().textFieldStyle(.plain).interfaceText(.input)
        }.foregroundStyle(Color.ink).padding(.leading, 17).padding(.trailing, key == .password ? 7 : 17)
            .frame(minHeight: compact ? 54 : 58)
            .background(selected ? Color.graphite.opacity(0.05) : .clear, in: shape)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selected)
            .contentShape(shape).onTapGesture { field = key }
    }

    private func submit() {
        guard !busy else { return }
        guard !user.trimmed.isEmpty else {
            field = .username
            error = "请输入用户名"
            return
        }
        guard !password.isEmpty else {
            field = .password
            error = "请输入密码"
            return
        }
        guard !register || !invitation.trimmed.isEmpty else {
            field = .invitation
            error = "请输入邀请码"
            return
        }
        guard let origin = session.deployment else {
            error = "此版本缺少登录配置，请安装正式分发版。"
            return
        }
        field = nil
        reveal = false
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                let account = try await Service(origin).login(
                    user.trimmed, password: password,
                    invitation: register ? invitation.trimmed : nil)
                try session.set(account)
            } catch let failure as Failure where failure.status == 401 {
                error = "用户名或密码不正确，请重新输入。"
            } catch is URLError {
                error = "暂时无法连接，请检查网络后重试。"
            } catch { self.error = error.localizedDescription }
        }
    }
}
