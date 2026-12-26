import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct Chat: View {
    @Environment(Session.self) var session
    @Environment(\.scenePhase) var phase
    @State private var model: ChatModel
    @State private var options = false
    @State private var follow = true
    @State private var forget = false
    @FocusState private var typing: Bool

    init(room: Room, initial: String = "") { _model = State(initialValue: ChatModel(room: room, initial: initial)) }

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
                        model.sheet = nil
                        model.save()
                    }
                }
            }
            if !model.run.isEmpty {
                HStack {
                    ProgressView().controlSize(.small)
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
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack {
                    Text(model.room.title.or(model.room.channel.label)).font(.headline).lineLimit(1)
                    if !model.room.context.isEmpty {
                        Text(model.room.context).font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
            if model.room.id.isEmpty && model.reload == 0 { typing = true }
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
    }

    var transcript: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 19) {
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
                        VStack(spacing: 9) {
                            Emblem(size: 76)
                            Text(model.room.channel == .workbook ? "上传工作簿，描述处理要求" : "把任务交给 " + model.room.channel.label)
                                .font(.title3.bold())
                        }.frame(maxWidth: .infinity).padding(.top, 48)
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
                        .onAppear { follow = true }
                }.frame(maxWidth: 760).padding(18).frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(DragGesture().onChanged { if $0.translation.height > 10 { follow = false } })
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
                        .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle).padding()
                    }
                }
        }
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

private struct HistoryRows: View, Equatable {
    let model: ChatModel
    let revision: Int
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model === rhs.model && lhs.revision == rhs.revision
    }
    var body: some View {
        ForEach(model.timeline.rows) { line in MessageRow(line: line, model: model) }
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
    @AppStorage("accent") private var accent = "默认"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picker = false
    private var compact: Bool {
        !typing.wrappedValue && model.draft.text.isEmpty && model.files.isEmpty && model.sheet == nil
            && model.draft.reply.isEmpty && !locked && !typeSize.isAccessibilitySize
    }
    @ViewBuilder private var attachments: some View {
        if model.room.channel.agent {
            Menu {
                Button("从相册选择", systemImage: "photo.on.rectangle") { picker = true }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("拍照", systemImage: "camera") { camera = true }
                }
            } label: {
                Image(systemName: "plus").font(.title3.weight(.medium)).frame(width: 44, height: 44)
                    .contentShape(Circle())
            }.disabled(locked || model.files.count >= 6).accessibilityLabel("添加图片")
        } else if model.room.channel == .workbook {
            Button {
                picking = true
            } label: {
                Image(systemName: "paperclip").font(.title3).frame(width: 44, height: 44)
            }.disabled(!model.draft.reply.isEmpty || locked).accessibilityLabel("选择 Excel 工作簿")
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
            && (!model.draft.text.trimmed.isEmpty || !model.files.isEmpty)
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
            if let sheet = model.sheet {
                Button(sheet.0, systemImage: "xmark.circle") { model.sheet = nil }.disabled(locked)
            }
            if !model.draft.reply.isEmpty { Button("正在补充信息，点此取消") { model.draft.reply = "" }.disabled(locked) }
            HStack(spacing: 0) {
                if compact { attachments }
                TextField(model.run.isEmpty ? "输入任务或消息" : "补充说明…", text: $model.draft.text, axis: .vertical)
                    .lineLimit(1...7).focused(typing).padding(.horizontal, 8).padding(.top, compact ? 0 : 6).disabled(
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
                        }.foregroundStyle(.secondary).accessibilityLabel("收起键盘")
                    }
                    if model.sending || processing {
                        ProgressView().padding(9)
                    } else {
                        Button(action: send) {
                            Image(systemName: "arrow.up").font(.headline.bold()).foregroundStyle(.white)
                                .frame(width: 40, height: 40).background(
                                    canSend ? Palette.fill(accent) : Color.secondary.opacity(0.4), in: Circle()
                                )
                                .frame(width: 44, height: 44)
                        }.accessibilityLabel("发送").disabled(!canSend)
                            .keyboardShortcut(.return, modifiers: .command)
                    }
                }
            }
        }.padding(.horizontal, compact ? 6 : 10).padding(.vertical, compact ? 4 : 9)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: compact)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 26))
            .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.quaternary))
            .frame(maxWidth: 760).padding(.horizontal, 13).padding(.vertical, 8)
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
            .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .data]) {
                result in
                do {
                    let url = try result.get()
                    guard url.pathExtension.lowercased() == "xlsx" else { throw Failure("请选择 .xlsx 工作簿。") }
                    processing = true
                    Task {
                        defer { processing = false }
                        do {
                            let bytes = try await Task.detached {
                                let scoped = url.startAccessingSecurityScopedResource()
                                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                                return try Data(contentsOf: url, options: .mappedIfSafe)
                            }.value
                            model.sheet = (url.lastPathComponent, bytes)
                        } catch { model.warning = error.localizedDescription }
                    }
                } catch { model.warning = error.localizedDescription }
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
    var body: some View {
        NavigationStack {
            Form {
                if !error.isEmpty { Notice(error) }
                Picker("模型", selection: $model.draft.model) {
                    Text("使用默认模型").tag("")
                    ForEach(model.models) { Text($0.display.string.or($0.id)).tag($0.id) }
                }.pickerStyle(.inline).onChange(of: model.draft.model) { model.draft.effort = "" }
                if model.room.channel == .havi {
                    Picker("任务模型", selection: $model.draft.taskModel) {
                        Text("跟随聊天").tag(nil as String?)
                        ForEach(model.models) { Text($0.display.string.or($0.id)).tag(Optional($0.id)) }
                    }
                }
                if model.room.channel.agent {
                    let efforts =
                        model.models.first { $0.id == model.draft.model }?.supported_reasoning_efforts.items ?? []
                    if !efforts.isEmpty {
                        Picker("推理强度", selection: $model.draft.effort) {
                            Text("默认").tag("")
                            ForEach(efforts, id: \.effort.string) { Text($0.name.string).tag($0.effort.string) }
                        }
                    }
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
            }.navigationTitle("执行选项").navigationBarTitleDisplayMode(.inline)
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
