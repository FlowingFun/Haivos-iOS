import SwiftUI

struct SignIn: View {
    private enum Field: Hashable { case username, password, invitation }
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var wordmark: CGFloat = 37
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
            ScrollView {
                VStack(spacing: compact ? 18 : 43) {
                    heading(height: proxy.size.height, compact: compact)
                    credentials(compact: compact)
                }
                .frame(maxWidth: 404)
                .padding(.horizontal, 28)
                .padding(.top, compact ? 8 : 20)
                .padding(.bottom, compact ? 8 : 54)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .background { GlassCanvas(context: .welcome) }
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

    private func heading(height: CGFloat, compact: Bool) -> some View {
        let inline = height < (register ? 485 : 410)
        let stack = inline ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: compact ? 6 : 14))
        let size: CGFloat = inline ? 48 : compact ? 64 : min(96, height * 0.136)
        return stack {
            ChannelMark(channel: .cloud, size: size)
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                        .strokeBorder(.white.opacity(0.54), lineWidth: 1)
                }.shadow(color: .black.opacity(0.14), radius: 14, y: 7)
            Text(register ? "创建 Haivos 账号" : "Haivos")
                .font(
                    register
                        ? (compact ? .title3.bold() : .title.bold())
                        : .system(size: compact ? wordmark * 0.76 : wordmark, weight: .semibold, design: .default)
                )
                .tracking(register ? -0.6 : -1.2)
                .foregroundStyle(Color.ink).multilineTextAlignment(.center)
                .accessibilityLabel(register ? "创建 Haivos 账号" : "登录 Haivos")
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func credentials(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: compact ? 10 : 12) {
                input(.username, "person") {
                    TextField("用户名", text: $user, prompt: Text("用户名").foregroundColor(.quiet)).textContentType(
                        .username
                    )
                    .focused($field, equals: .username).submitLabel(.next)
                    .onSubmit { field = .password }
                }
                input(.password, "lock") {
                    Group {
                        if reveal {
                            TextField("密码", text: $password, prompt: Text("密码").foregroundColor(.quiet))
                        } else {
                            SecureField("密码", text: $password, prompt: Text("密码").foregroundColor(.quiet))
                        }
                    }.textContentType(register ? .newPassword : .password)
                        .focused($field, equals: .password).submitLabel(register ? .next : .go)
                        .onSubmit { if register { field = .invitation } else { submit() } }
                    Button {
                        reveal.toggle()
                        field = .password
                    } label: {
                        Image(systemName: reveal ? "eye.slash" : "eye")
                            .foregroundStyle(Color.subtext).frame(width: 44, height: 44)
                    }.accessibilityLabel(reveal ? "隐藏密码" : "显示密码")
                }
                if register {
                    input(.invitation, "ticket") {
                        TextField("邀请码", text: $invitation, prompt: Text("邀请码").foregroundColor(.quiet)).focused(
                            $field, equals: .invitation
                        )
                        .submitLabel(.go).onSubmit(submit)
                    }.transition(.opacity)
                }
            }.autocorrectionDisabled().textInputAutocapitalization(.never).disabled(busy)
            if !error.isEmpty { Notice(error).padding(.top, 12) }
            Button(action: submit) {
                HStack(spacing: 10) {
                    if busy { ProgressView().tint(Palette.foreground(accent)) }
                    Text(register ? "注册并登录" : "登录").font(.headline)
                }.frame(maxWidth: .infinity, minHeight: 56)
            }.buttonStyle(GlassTile(radius: 28, prominent: true))
                .disabled(busy).padding(.top, compact ? 16 : 21)
                .accessibilityIdentifier("authenticate")
            Button {
                field = nil
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { register.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Text(register ? "已有账号？" : "没有账号？").foregroundStyle(Color.subtext)
                    Text(register ? "返回登录" : "使用邀请码注册").fontWeight(.semibold).foregroundStyle(Color.graphite)
                }.font(.subheadline).frame(maxWidth: .infinity, minHeight: 48)
            }.disabled(busy).padding(.top, compact ? 5 : 12)
        }
    }

    private func input<Content: View>(_ key: Field, _ icon: String, @ViewBuilder content: () -> Content) -> some View {
        let selected = field == key
        let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
        return HStack(spacing: 13) {
            Image(systemName: icon).font(.body.weight(.medium)).frame(width: 22)
                .foregroundStyle(selected ? Color.graphite : Color.subtext).accessibilityHidden(true)
            content()
        }.foregroundStyle(Color.ink).padding(.leading, 17).padding(.trailing, key == .password ? 7 : 17)
            .frame(minHeight: 58)
            .glassPanel(25, tint: selected ? Color.graphite.opacity(0.055) : .clear, clear: true)
            .overlay(
                shape.strokeBorder(selected ? Color.graphite.opacity(0.65) : .clear, lineWidth: 1.3).allowsHitTesting(
                    false)
            )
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
