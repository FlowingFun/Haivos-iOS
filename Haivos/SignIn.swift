import SwiftUI

/// The catalog resolves day and night artwork without redrawing it on every key press.
struct Horizon: View {
    var dashboard = false
    var body: some View {
        GeometryReader { bounds in
            Image("Horizon").resizable().scaledToFill()
                .frame(width: bounds.size.width, height: bounds.size.height)
                .clipped()
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: dashboard ? 0.57 : 0.72),
                            .init(color: Color.paper, location: dashboard ? 0.92 : 1),
                        ], startPoint: .top, endPoint: .bottom)
                }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct SignIn: View {
    private enum Field: Hashable { case username, password, invitation }
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var heightClass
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
            ScrollView {
                VStack(spacing: 0) {
                    Horizon().frame(height: artHeight(proxy.size))
                    credentials(compact: proxy.size.height < 640)
                        .frame(maxWidth: 420).padding(.horizontal, 28)
                        .padding(.top, 10).padding(.bottom, proxy.size.height < 640 ? 14 : 40)
                }.frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Color.paper.ignoresSafeArea())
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

    private func artHeight(_ size: CGSize) -> CGFloat {
        if heightClass == .compact { return 0 }
        // Reserve room for the keyboard and registration field on compact phones.
        return min(
            size.width * 0.88,
            max(74, min(size.height * (register ? 0.32 : 0.405), size.height - (register ? 414 : 350))), 490)
    }

    private func credentials(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(register ? "创建 Haivos 账号" : "登录 Haivos")
                .font(compact ? .title.bold() : .largeTitle.bold()).tracking(-0.9).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, compact ? 14 : 26)
            VStack(spacing: compact ? 10 : 14) {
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
                    if busy { ProgressView().tint(Color.paper) }
                    Text(register ? "注册并登录" : "登录").font(.headline)
                    if !busy { Image(systemName: "arrow.right").font(.body.weight(.semibold)) }
                }.frame(maxWidth: .infinity, minHeight: 43).foregroundStyle(Color.paper)
            }.glassButton(primary: true).buttonBorderShape(.capsule)
                .tint(Color.ink).controlSize(.regular).disabled(busy).padding(.top, compact ? 16 : 24)
                .accessibilityIdentifier("authenticate")
            Button {
                field = nil
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { register.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Text(register ? "已有账号？" : "还没有账号？").foregroundStyle(Color.subtext)
                    Text(register ? "返回登录" : "使用邀请码注册").fontWeight(.semibold).foregroundStyle(Color.ocean)
                }.font(.subheadline).frame(maxWidth: .infinity, minHeight: 48)
            }.disabled(busy).padding(.top, compact ? 5 : 12)
        }
    }

    private func input<Content: View>(_ key: Field, _ icon: String, @ViewBuilder content: () -> Content) -> some View {
        let selected = field == key
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return HStack(spacing: 13) {
            Image(systemName: icon).font(.body.weight(.medium)).frame(width: 22)
                .foregroundStyle(selected ? Color.ocean : Color.subtext).accessibilityHidden(true)
            content()
        }.foregroundStyle(Color.ink).padding(.leading, 17).padding(.trailing, key == .password ? 7 : 17)
            .frame(minHeight: 58).background(selected ? Color.paper : Color.panel, in: shape)
            .overlay(shape.strokeBorder(selected ? Color.ocean : Color.line, lineWidth: selected ? 1.4 : 0.6))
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
