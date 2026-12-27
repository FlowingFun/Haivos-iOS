import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct Chat: View {
    @Environment(Session.self) var session
    @Environment(\.scenePhase) var phase
    @State private var model: ChatModel
    @State private var options = false
    @AppStorage("wideChat") private var wide = false
    @State private var follow = true
    @State private var forget = false
    @FocusState private var typing: Bool

    @State private var target: String
    @State private var locating = false
    init(room: Room, initial: String = "", anchor: String = "") {
        _model = State(initialValue: ChatModel(room: room, initial: initial))
        _target = State(initialValue: anchor)
        _follow = State(initialValue: anchor.isEmpty)
    }

    init(continuing model: ChatModel) {
        _model = State(initialValue: model)
        _target = State(initialValue: "")
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.error.isEmpty {
                HStack {
                    Notice(model.error)
                    Spacer()
                    Button("刷新") { model.reload += 1 }
                }.padding()
            }
            transcript
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .background(Color.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { composerDock }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 7) {
                        if model.room.channel == .havi {
                            HaviPortrait(size: 34, listening: typing || !model.run.isEmpty)
                        }
                        VStack {
                            Text(model.room.title.or(model.room.channel.label)).font(.headline).lineLimit(1)
                            if !model.room.context.isEmpty {
                                Text(model.room.context).font(.caption).foregroundStyle(Color.subtext).lineLimit(1)
                            }
                        }
                    }
                }
                if model.room.channel == .cloud && !model.room.id.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            ConversationDesk(room: model.room)
                        } label: {
                            Label("工作台", systemImage: "sidebar.right")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("刷新", systemImage: "arrow.clockwise") { model.reload += 1 }
                }
            }
            .task(id: "\(phase)-\(model.reload)") {
                guard phase == .active else { return }
                model.configure(session.api, account: session.account, cache: session.history)
                if model.room.id.isEmpty && model.reload == 0 && !model.sending { typing = true }
                await model.watch()
            }
            .onDisappear {
                model.save()
                if let account = model.account, session.account?.token == account.token && model.writable {
                    session.history.remember(model.room, timeline: model.timeline, before: model.before)
                }
            }
            .task(id: model.draft.text) {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                if !model.sending { model.save() }
            }
            .onChange(of: phase) { if phase == .background { model.save() } }
            .sheet(isPresented: $options) { ModelOptions(model: model) }
            .navigationDestination(item: $model.forked) { Chat(room: $0) }
    }

    private var composerDock: some View {
        VStack(spacing: 0) {
            if !model.warning.isEmpty {
                HStack {
                    Notice(model.warning)
                    Button("关闭") { model.warning = "" }
                }.padding(8)
            }
            if !model.draft.pending.isEmpty && !model.sending {
                VStack {
                    Text("上次发送尚未确认，请先核对会话。").font(.callout)
                    HStack {
                        if model.room.channel.agent {
                            Button("查询回执") { model.reload += 1 }
                        } else {
                            Button("用原编号重试") { model.send() }
                        }
                        Button("解除锁定", role: .destructive) { forget = true }
                    }
                }.confirmationDialog("解除锁定不会撤销已提交的任务。已核对发送结果？", isPresented: $forget, titleVisibility: .visible) {
                    Button("已核对，解除锁定", role: .destructive) {
                        model.draft.pending = ""
                        model.draft.haviFiles = nil
                        model.sheet = nil
                        model.save()
                    }
                }
            }
            if !model.run.isEmpty {
                HStack {
                    ThinkingDots()
                    Text((model.live?.requests.isEmpty ?? true) && model.requests.isEmpty ? "执行中" : "等待你确认").font(
                        .callout)
                    Spacer()
                    Button("停止", systemImage: "stop.circle") { model.stop() }.disabled(model.sending)
                }.padding(.horizontal, 22).padding(.vertical, 6)
            }
            if model.selectedAgent {
                Text("此会话使用指定 Agent，请在电脑上继续。").font(.callout).padding()
            } else {
                Composer(model: model, typing: $typing, options: $options) {
                    follow = true
                    typing = false
                    model.send()
                }
            }
        }.frame(maxWidth: .infinity)
    }

    var transcript: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 23) {
                    if locating { Text("正在定位消息…").font(.footnote).foregroundStyle(Color.subtext) }
                    if model.loading { ProgressView().frame(maxWidth: .infinity) }
                    if !model.before.isEmpty {
                        Button(model.fetching ? "正在读取" : "更早的记录") {
                            follow = false
                            let anchor = model.timeline.rows.first?.id
                            Task {
                                await model.more()
                                if let anchor { reader.scrollTo(anchor, anchor: .top) }
                            }
                        }.frame(maxWidth: .infinity).disabled(model.fetching)
                    }
                    if model.timeline.rows.isEmpty && model.haviDelta.isEmpty && model.live == nil && !model.loading {
                        emptyRoom
                    }
                    HistoryRows(model: model, revision: model.timeline.revision).equatable()
                    ForEach(model.live?.lines ?? []) { line in MessageRow(line: line, model: model, streaming: true) }
                    if !model.haviDelta.isEmpty { StreamingText(text: model.haviDelta) }
                    queue
                    ForEach(model.live?.requests ?? [], id: \.data.call_id.string) { item in
                        Decision(item: item, busy: model.sending, refresh: { model.reload += 1 }) {
                            model.respond(item, $0)
                        }
                    }
                    ForEach(model.requests) { item in
                        Decision(item: item, busy: model.sending, refresh: { model.reload += 1 }) {
                            model.respond(item, $0)
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { if target.isEmpty { follow = true } }
                }.frame(maxWidth: wide ? .infinity : 760).padding(18).frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(DragGesture().onChanged { if $0.translation.height > 10 { follow = false } })
                .task(id: model.writable) {
                    guard model.writable, !target.isEmpty else { return }
                    await locate(reader)
                }
                .onChange(of: model.haviDelta.utf8.count) { if follow { reader.scrollTo("bottom") } }
                .onChange(of: model.queue.messages.items.last?.id) { if follow { reader.scrollTo("bottom") } }
                .onChange(of: model.timeline.rows.last?.id) { if follow { reader.scrollTo("bottom") } }
                .onChange(of: model.live?.sequence) { if follow { reader.scrollTo("bottom") } }
                .onChange(of: typing) { if typing && follow { reader.scrollTo("bottom") } }
                .overlay(alignment: .bottomTrailing) {
                    if !follow {
                        Button("到最新消息", systemImage: "arrow.down") {
                            follow = true
                            reader.scrollTo("bottom")
                        }
                        .labelStyle(.iconOnly).glassButton().buttonBorderShape(.circle).padding()
                    }
                }
        }
    }

    private var emptyRoom: some View {
        VStack(spacing: 12) {
            switch model.room.channel {
            case .havi:
                HaviStage(size: 106, listening: typing)
                Text("今天想聊点什么？").font(.title2.bold())
                HaviSuggestions { example in
                    model.draft.text = example
                    typing = true
                }.disabled(!model.draft.text.isEmpty || model.sending || !model.draft.pending.isEmpty)
            case .workbook:
                Glyph(symbol: "tablecells", color: .positive, size: 64)
                Text("处理工作簿").font(.title2.bold())
                Text("点下方回形针选择表格，再告诉我如何处理。").font(.subheadline).foregroundStyle(Color.subtext)
            default:
                Image(systemName: "paperplane.fill").font(.system(size: 33)).foregroundStyle(Color.apricot)
                    .frame(width: 68, height: 68).background(Color.apricot.opacity(0.09), in: Circle())
                Text("从一个问题开始").font(.title2.bold())
                Text(model.room.context.or("可以附上文件，或直接描述你的任务。"))
                    .font(.subheadline).foregroundStyle(Color.subtext)
            }
        }.frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.top, typing ? 5 : 48)
    }

    private func locate(_ reader: ScrollViewProxy) async {
        let anchor = target
        locating = true
        defer { locating = false }
        for _ in 0..<12 {
            guard !Task.isCancelled, !model.before.isEmpty, !model.timeline.rows.contains(where: { $0.id == anchor })
            else { break }
            let previous = model.before
            await model.more()
            if previous == model.before { break }
        }
        guard !Task.isCancelled else { return }
        if model.timeline.rows.contains(where: { $0.id == anchor }) {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            follow = false
            reader.scrollTo(anchor, anchor: .center)
        } else {
            model.warning = "在最近加载的记录中未定位到该消息，可以继续读取更早的记录。"
            follow = true
            reader.scrollTo("bottom")
        }
        target = ""
    }

    @ViewBuilder var queue: some View {
        if !model.queue.messages.items.isEmpty {
            ForEach(model.queue.messages.items) { item in
                QueueRow(model: model, item: item)
            }
            if model.queue.paused.flag {
                Button("继续队列") { model.perform { try await model.queueAction("resume") } }
            } else if model.run.isEmpty && !model.sending {
                Button("核对状态并继续") { model.retryQueue() }
            }
        }
    }
}

private struct HaviSuggestions: View {
    let choose: (String) -> Void
    private let examples = [("规划周末行程", "map"), ("整理今天的待办", "checklist"), ("帮我比较几种方案", "rectangle.split.2x1")]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(examples.indices, id: \.self) { index in
                let item = examples[index]
                Button {
                    choose(item.0)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.1).foregroundStyle(Color.ocean).frame(width: 22)
                        Text(item.0).font(.subheadline.weight(.medium))
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.left").font(.footnote).foregroundStyle(Color.quiet)
                    }.padding(.horizontal, 18).frame(minHeight: 56)
                }.buttonStyle(GlassPress())
                if index < examples.count - 1 { Divider().padding(.leading, 52) }
            }
        }.surface(22).frame(maxWidth: 330).padding(.top, 11)
    }
}

private struct HistoryRows: View, Equatable {
    let model: ChatModel
    let revision: Int
    @AppStorage("showTools") private var showTools = true
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model === rhs.model && lhs.revision == rhs.revision
    }
    var body: some View {
        ForEach(model.timeline.rows) { line in
            if showTools || line.tool.isEmpty || !line.changes.missing || !line.photos.isEmpty {
                MessageRow(line: line, model: model)
            }
        }
    }
}

struct Composer: View {
    @Bindable var model: ChatModel
    var typing: FocusState<Bool>.Binding
    @Binding var options: Bool
    let send: () -> Void
    @State private var photos = [PhotosPickerItem]()
    @State private var picking = false
    @State private var camera = false
    @State private var processing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picker = false
    private var formats: [String] {
        switch model.room.channel {
        case .havi: ["txt", "md", "csv", "json"]
        case .cloud: ["docx", "pptx", "xlsx", "pdf", "txt", "mp3", "wav", "mp4", "m4a", "mov"]
        default: ["xlsx"]
        }
    }
    private var compact: Bool {
        !typing.wrappedValue && model.draft.text.isEmpty && model.files.isEmpty && model.sheet == nil
            && model.documents.isEmpty && model.selectedTools.isEmpty && model.draft.reply.isEmpty && !locked
            && !typeSize.isAccessibilitySize
    }
    @ViewBuilder private var attachments: some View {
        if model.room.channel.agent {
            Menu {
                if model.room.channel == .cloud {
                    Button("从文件选择", systemImage: "folder") { picking = true }.disabled(model.documents.count >= 4)
                }
                Button("从相册选择", systemImage: "photo.on.rectangle") { picker = true }.disabled(model.files.count >= 6)
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("拍照", systemImage: "camera") { camera = true }.disabled(model.files.count >= 6)
                }
            } label: {
                Image(systemName: "plus").font(.body.weight(.medium)).frame(width: 33, height: 33)
                    .background(Color.ink.opacity(0.075), in: Circle()).frame(width: 44, height: 44)
                    .contentShape(Circle())
            }.disabled(locked || (model.files.count >= 6 && model.room.channel != .cloud)).accessibilityLabel("添加附件")
        } else {
            Button {
                picking = true
            } label: {
                Image(systemName: "paperclip").font(.title3).frame(width: 44, height: 44)
            }.disabled(!model.draft.reply.isEmpty || locked || model.documents.count >= 4).accessibilityLabel("选择文件")
        }
    }
    @ViewBuilder private var settings: some View {
        if model.room.channel != .workbook {
            Button {
                options = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                    if !compact { Text(model.draft.model.or("默认模型")).lineLimit(1).font(.subheadline) }
                }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("执行选项，" + model.draft.model.or("默认模型")).disabled(locked)
        }
    }
    private var canSend: Bool {
        !locked && model.writable && (model.room.channel.agent || model.run.isEmpty)
            && (!model.draft.text.trimmed.isEmpty || !model.files.isEmpty
                || (model.room.channel.agent && !model.documents.isEmpty))
    }
    private var locked: Bool { model.sending || processing || !model.draft.pending.isEmpty }

    var body: some View {
        VStack(spacing: 9) {
            if !model.files.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(model.files.indices, id: \.self) { index in
                            SelectedPhoto(data: model.files[index], index: index) {
                                if model.files.indices.contains(index) { model.files.remove(at: index) }
                            }.disabled(locked)
                        }
                    }
                }
            }
            if !model.documents.isEmpty || !model.selectedTools.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(model.documents) { file in
                            Button(file.name, systemImage: "xmark.circle") {
                                model.documents.removeAll { $0.id == file.id }
                            }
                        }
                        ForEach(model.selectedTools) { tool in
                            Button(tool.displayTitle, systemImage: "xmark.circle") {
                                model.selectedTools.removeAll { $0.id == tool.id }
                            }
                        }
                    }.font(.caption).glassButton().disabled(locked)
                }.scrollIndicators(.hidden)
            }
            if let sheet = model.sheet {
                Button(sheet.0, systemImage: "xmark.circle") { model.sheet = nil }.disabled(locked)
            }
            if !model.draft.reply.isEmpty { Button("正在补充信息，点此取消") { model.draft.reply = "" }.disabled(locked) }
            HStack(spacing: 0) {
                if compact { attachments }
                TextField(
                    "消息", text: $model.draft.text,
                    prompt: Text(model.run.isEmpty ? (model.room.channel == .havi ? "给 Havi 发消息" : "输入任务或消息") : "补充说明…")
                        .foregroundColor(.quiet), axis: .vertical
                )
                .foregroundStyle(Color.ink).lineLimit(1...(heightClass == .compact ? 2 : 5)).focused(typing).padding(
                    .horizontal, 8
                ).padding(.top, compact ? 0 : 6).disabled(
                    locked)
                if compact { settings }
            }.frame(minHeight: compact ? 44 : 24)
            if !compact {
                HStack(spacing: 8) {
                    attachments
                    settings
                    Spacer(minLength: 2)
                    if typing.wrappedValue && !typeSize.isAccessibilitySize {
                        Button {
                            typing.wrappedValue = false
                        } label: {
                            Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 44)
                        }.foregroundStyle(Color.subtext).accessibilityLabel("收起键盘")
                    }
                    if model.sending || processing {
                        ProgressView().padding(9)
                    } else {
                        GlassSend(enabled: canSend, send: send)
                    }
                }
            }
        }.padding(.horizontal, compact ? 6 : 10).padding(.vertical, compact ? 4 : 9)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: compact)
            .background(Color.sheetSurface.opacity(0.82), in: RoundedRectangle(cornerRadius: compact ? 30 : 26))
            .glassPanel(compact ? 30 : 26)
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 30 : 26).strokeBorder(Color.line.opacity(0.8), lineWidth: 0.7)
                    .allowsHitTesting(false)
            )
            .buttonStyle(GlassPress(radius: 22))
            .frame(maxWidth: 760).padding(.horizontal, 16).padding(.vertical, 7)
            .background(LinearGradient(colors: [.paper.opacity(0), .paper], startPoint: .top, endPoint: .bottom))
            .sensoryFeedback(.selection, trigger: model.files.count)
            .photosPicker(
                isPresented: $picker, selection: $photos, maxSelectionCount: max(1, 6 - model.files.count),
                matching: .images
            )
            .onChange(of: photos) { loadPhotos() }
            .fullScreenCover(isPresented: $camera) {
                Camera { image in
                    processing = true
                    Task {
                        defer { processing = false }
                        do {
                            guard
                                let data = await Task.detached(operation: { image.jpegData(compressionQuality: 0.93) })
                                    .value
                            else { throw Failure("拍照失败。") }
                            let jpeg = try await Photo.prepare(data)
                            model.files.append(jpeg)
                        } catch { model.warning = error.localizedDescription }
                    }
                }.ignoresSafeArea()
            }
            .fileImporter(
                isPresented: $picking, allowedContentTypes: formats.compactMap { UTType(filenameExtension: $0) }
            ) { result in
                guard case .success(let url) = result else { return }
                processing = true
                Task {
                    defer { processing = false }
                    do {
                        let file = try await LocalFile.read(
                            url, formats: formats, maxBytes: model.room.channel == .havi ? 262144 : 100_000_000)
                        if model.room.channel == .workbook {
                            model.sheet = (file.name, file.bytes)
                        } else {
                            model.documents.append(file)
                        }
                    } catch { model.warning = error.localizedDescription }
                }
            }
    }

    func loadPhotos() {
        guard !photos.isEmpty else { return }
        processing = true
        Task {
            defer {
                photos = []
                processing = false
            }
            do {
                for item in photos {
                    guard let data = try await item.loadTransferable(type: Data.self)
                    else { throw Failure("无法读取这张图片。") }
                    let jpeg = try await Photo.prepare(data)
                    model.files.append(jpeg)
                }
            } catch { model.warning = error.localizedDescription }
        }
    }
}

struct ModelOptions: View {
    @Bindable var model: ChatModel
    @Environment(\.dismiss) var dismiss
    @State private var error = ""
    @State private var search = ""
    private var matches: [JSON] {
        model.models.filter { option in
            search.trimmed.isEmpty || option.id == model.draft.model || option.id == model.draft.taskModel
                || (option.display.string + " " + option.id + " " + option.provider.string)
                    .localizedCaseInsensitiveContains(search.trimmed)
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                if !error.isEmpty { Notice(error) }
                Section("选择模型") {
                    Picker("模型", selection: $model.draft.model) {
                        Text("使用默认模型").tag("")
                        ForEach(matches) { Text($0.display.string.or($0.id)).tag($0.id) }
                    }.pickerStyle(.inline).onChange(of: model.draft.model) { model.draft.effort = "" }
                }
                Section("本次会话") {
                    if model.room.channel == .havi {
                        Picker("任务模型", selection: $model.draft.taskModel) {
                            Text("跟随聊天").tag(nil as String?)
                            ForEach(matches) { Text($0.display.string.or($0.id)).tag(Optional($0.id)) }
                        }
                    }
                    if model.room.channel == .cloud {
                        NavigationLink {
                            ToolSelection(model: model)
                        } label: {
                            LabeledContent("本次使用的扩展", value: String(model.selectedTools.count))
                        }
                        Toggle("快速模式", isOn: $model.fastMode)
                    }
                    if model.room.channel != .workbook {
                        let efforts =
                            model.models.first { $0.id == model.draft.model }?.supported_reasoning_efforts.items ?? []
                        if !efforts.isEmpty {
                            Picker("推理强度", selection: $model.draft.effort) {
                                Text("默认").tag("")
                                ForEach(efforts, id: \.effort.string) { Text($0.name.string).tag($0.effort.string) }
                            }
                        }
                    }
                }
                if model.room.channel.agent {
                    Section("后续消息") {
                        Picker("审批策略", selection: $model.draft.permission) {
                            Text("每次询问").tag("ask")
                            Text("自动判断").tag("auto")
                            Text("跳过审批").tag("bypass")
                        }
                        if !model.run.isEmpty && model.room.channel == .cloud {
                            Button("应用到当前任务") {
                                Task {
                                    do {
                                        try await model.changePermission(model.draft.permission)
                                        dismiss()
                                    } catch { self.error = error.localizedDescription }
                                }
                            }
                        }
                        if model.draft.permission == "bypass" { Notice("工具可以直接执行操作。只在可信环境中使用。") }
                    }
                }
            }.workspacePage().searchable(text: $search, prompt: "查找模型或提供商").navigationTitle("执行选项")
                .navigationBarTitleDisplayMode(
                    .inline
                )
                .toolbar {
                    Button("完成") {
                        model.save()
                        dismiss()
                    }
                }
                .task { do { try await model.catalog() } catch { self.error = error.localizedDescription } }
        }.presentationDetents([.medium, .large])
    }
}
