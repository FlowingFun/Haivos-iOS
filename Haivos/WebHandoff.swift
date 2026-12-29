import SwiftUI

struct WebHandoff: View {
    let item: JSON
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var controller = ""
    @State private var current: BrowserFrame?
    @State private var picture: UIImage?
    @State private var typing = ""
    @State private var error = ""
    @State private var busy = false
    @State private var rejecting = false
    @State private var generation = 0
    @State private var finished = false
    @FocusState private var keyboard: Bool
    private var path: String { "/havi/attention/" + item.id.escaped + "/browser" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                if phase != .active {
                    Color.paper
                } else if finished {
                    ContentUnavailableView("请求已处理", systemImage: "checkmark.circle")
                } else {
                    if let current {
                        Label(current.host, systemImage: "globe").font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.ink).lineLimit(2).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44)
                        if let picture {
                            Image(uiImage: picture).resizable().scaledToFit()
                                .overlay {
                                    GeometryReader { proxy in
                                        Color.clear.contentShape(Rectangle())
                                            .onTapGesture(coordinateSpace: .local) { point in
                                                guard current.ownsControl, !busy, proxy.size.width > 0,
                                                    proxy.size.height > 0
                                                else { return }
                                                keyboard = false
                                                let x = Int(
                                                    point.x / proxy.size.width * CGFloat(current.frame.width.number))
                                                let y = Int(
                                                    point.y / proxy.size.height * CGFloat(current.frame.height.number))
                                                perform("click", ["x": x, "y": y])
                                            }
                                    }
                                }
                                .accessibilityLabel("云端网页画面")
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        if current.ownsControl {
                            controls
                        } else {
                            Text(current.canTake ? "这是云端网页。请核对网址，只在可信服务上操作。登录状态可能保存在云端。" : "另一台设备正在操作，请在原设备交还网页。")
                                .font(.footnote).foregroundStyle(Color.subtext)
                            if current.canTake {
                                Button("接管网页") { perform("take") }.glassButton(primary: true).disabled(busy)
                            }
                        }
                    } else {
                        Spacer()
                        if busy { PageLoading() }
                        Spacer()
                    }
                    if !error.isEmpty {
                        Notice(error)
                        Button("刷新画面") { perform("read") }.glassButton().disabled(busy)
                    }
                    Button("拒绝登录并停止任务", role: .destructive) { rejecting = true }.glassButton()
                        .font(.footnote).disabled(busy).padding(.vertical, 4)
                }
            }.padding(.horizontal, 14).background { GlassCanvas() }.navigationTitle("云端网页").navigationBarTitleDisplayMode(
                .inline
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetClose() }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView()
                    } else if !finished {
                        Button("刷新", systemImage: "arrow.clockwise") { perform("read") }
                    }
                }
            }
            .confirmationDialog("停止此任务并拒绝登录？", isPresented: $rejecting, titleVisibility: .visible) {
                Button("停止任务", role: .destructive) { perform("reject") }
            }
        }
        .privacySensitive()
        .task(id: phase) {
            guard phase == .active, let account = session.account else {
                reset()
                return
            }
            let key = "browser." + account.server.absoluteString + "." + account.userID
            let defaults = UserDefaults.standard
            controller = defaults.string(forKey: key) ?? identifier()
            defaults.set(controller, forKey: key)
            while !Task.isCancelled && !finished {
                if current?.ownsControl != true && error.isEmpty { await request("read", [:]) }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }.onDisappear { reset() }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            HStack {
                SecureField("先点网页输入框，再在这里输入", text: $typing)
                    .focused($keyboard).textFieldStyle(.plain).padding(10).frame(minHeight: 44)
                    .glassPanel(16, focused: keyboard).autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("输入") { perform("text", ["text": typing]) }.glassButton().disabled(typing.isEmpty)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    Button("回车") { perform("key", ["key": "Enter"]) }
                    Button("下一栏") { perform("key", ["key": "Tab"]) }
                    Button("退格") { perform("key", ["key": "Backspace"]) }
                    Button("向上滚动") { perform("scroll", ["delta_y": -550]) }
                    Button("向下滚动") { perform("scroll", ["delta_y": 550]) }
                }.font(.callout).glassButton().padding(.vertical, 5)
            }.scrollIndicators(.hidden)
            Button("交还网页并继续任务") { perform("return") }.glassButton(primary: true)
            Text("关闭页面不会自动交还。输入会发送至云端网页。").font(.caption).foregroundStyle(Color.subtext)
        }.disabled(busy)
    }

    private func reset() {
        generation += 1
        current = nil
        picture = nil
        typing = ""
        error = ""
        busy = false
    }

    private func perform(_ action: String, _ values: Fields = [:]) {
        guard !busy else { return }
        keyboard = false
        if action == "text" || action == "return" || action == "reject" { typing = "" }
        Task { await request(action, values) }
    }

    private func request(_ action: String, _ values: Fields) async {
        guard phase == .active, !busy, !finished, !controller.isEmpty else { return }
        let index = generation
        let api = session.api
        busy = true
        defer { if index == generation { busy = false } }
        do {
            let state: JSON
            if action == "read" {
                var req = try api.request(path)
                req.setValue(controller, forHTTPHeaderField: "X-Havi-Browser-Controller")
                state = try JSON(data: await api.download(req))
            } else if action == "reject" {
                try await api.call(path + "/reject", [:])
                guard generation == index else { return }
                finished = true
                dismiss()
                return
            } else {
                guard let current else { return }
                let body = try current.body(action, controller: controller, values: values)
                state = try await api.call(path + "/actions", body)
            }
            guard index == generation, !Task.isCancelled else { return }
            let next = try BrowserFrame(state, handoff: item.browser.id)
            if next.returned {
                finished = true
                dismiss()
                return
            }
            let data = try await next.imageData()
            guard index == generation, !Task.isCancelled else { return }
            let image = try await Photo.thumbnail(data, pixels: 1280)
            guard index == generation, !Task.isCancelled, phase == .active else { return }
            if current?.host != next.host || !next.ownsControl { typing = "" }
            current = next
            picture = image
            error = ""
        } catch {
            guard index == generation, !Task.isCancelled else { return }
            current = nil
            picture = nil
            typing = ""
            self.error = action == "read" ? "网页暂不可用，请刷新或返回查看任务。" : "未确认操作结果，请刷新核对。"
        }
    }
}
