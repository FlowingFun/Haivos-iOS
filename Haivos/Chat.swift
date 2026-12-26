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
    @State private var viewed: URL?
    @State private var forget = false
    @State private var top = ""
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
            model.configure(session.api, account: session.account)
            if model.room.id.isEmpty && model.reload == 0 { typing = true }
            await model.watch()
        }
        .onDisappear { model.save() }
        .onChange(of: phase) { if phase == .background { model.save() } }
        .sheet(isPresented: $options) { ModelOptions(model: model) }
        .quickLookPreview($viewed)
    }

    var transcript: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 19) {
                    if model.loading { ProgressView().frame(maxWidth: .infinity) }
                    if !model.before.isEmpty {
                        Button(model.fetching ? "正在读取" : "更早的记录") {
                            follow = false
                            let anchor = (model.older.first ?? model.latest.first)?.id
                            Task {
                                await model.more()
                                if let anchor { reader.scrollTo(anchor, anchor: .top) }
                            }
                        }.frame(maxWidth: .infinity).disabled(model.fetching)
                    }
                    if model.latest.isEmpty && model.older.isEmpty && model.live == nil && !model.loading {
                        VStack(spacing: 9) {
                            Emblem(size: 76)
                            Text(model.room.channel == .workbook ? "上传工作簿，描述处理要求" : "把任务交给 " + model.room.channel.label)
                                .font(.title3.bold())
                        }.frame(maxWidth: .infinity).padding(.top, 48)
                    }
                    ForEach(Line.merge(model.older, model.latest)) { line in
                        MessageRow(line: line, model: model, viewed: $viewed)
                    }
                    ForEach(model.live?.lines ?? []) { line in MessageRow(line: line, model: model, viewed: $viewed) }
                    queue
                    ForEach(model.live?.requests ?? [], id: \.data.call_id.string) { item in
                        Decision(item: item, busy: model.sending) { model.respond(item, $0) }
                    }
                    ForEach(model.requests) { item in
                        Decision(item: item, busy: model.sending) { model.respond(item, $0) }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { follow = true }
                }.frame(maxWidth: 760).padding(18).frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(DragGesture().onChanged { if $0.translation.height > 10 { follow = false } })
                .onChange(of: model.latest.last?.text) { if follow { reader.scrollTo("bottom") } }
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

struct Composer: View {
    @Bindable var model: ChatModel
    var typing: FocusState<Bool>.Binding
    @Binding var options: Bool
    let send: () -> Void
    @State private var photos = [PhotosPickerItem]()
    @State private var picking = false
    @State private var camera = false
    @State private var processing = false
    private var locked: Bool { model.sending || processing || !model.draft.pending.isEmpty }

    var body: some View {
        VStack(spacing: 9) {
            if !model.files.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(model.files.indices, id: \.self) { index in
                            if let image = UIImage(data: model.files[index]) {
                                Button {
                                    model.files.remove(at: index)
                                } label: {
                                    Image(uiImage: image).resizable().scaledToFill().frame(width: 65, height: 65)
                                        .clipped().clipShape(RoundedRectangle(cornerRadius: 12))
                                        .overlay(alignment: .topTrailing) {
                                            Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                                .foregroundStyle(.white, .black)
                                        }
                                }.accessibilityLabel("移除图片 \(index + 1)").disabled(locked)
                            }
                        }
                    }
                }
            }
            if let sheet = model.sheet {
                Button(sheet.0, systemImage: "xmark.circle") { model.sheet = nil }.disabled(locked)
            }
            if !model.draft.reply.isEmpty { Button("正在补充信息，点此取消") { model.draft.reply = "" } }
            TextField(model.run.isEmpty ? "输入任务或消息" : "补充说明…", text: $model.draft.text, axis: .vertical)
                .lineLimit(1...7).focused(typing).padding(.horizontal, 8).padding(.top, 6).disabled(locked)
            HStack(spacing: 16) {
                if model.room.channel.agent {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button("拍照", systemImage: "camera") { camera = true }.labelStyle(.iconOnly).disabled(
                            locked || model.files.count >= 6)
                    }
                    PhotosPicker(
                        selection: $photos, maxSelectionCount: max(1, 6 - model.files.count), matching: .images
                    ) {
                        Image(systemName: "photo.on.rectangle").font(.title3).frame(width: 35, height: 36)
                    }.accessibilityLabel("添加照片").disabled(locked || model.files.count == 6)
                }
                if model.room.channel == .workbook {
                    Button("选择 Excel", systemImage: "paperclip") { picking = true }.disabled(
                        !model.draft.reply.isEmpty || locked)
                } else {
                    Button(model.draft.model.or("默认模型"), systemImage: "slider.horizontal.3") { options = true }
                        .lineLimit(1).font(.subheadline).disabled(locked)
                }
                Spacer()
                if model.sending || processing {
                    ProgressView().padding(9)
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up").font(.headline.bold()).foregroundStyle(.white)
                            .frame(width: 40, height: 40).background(Color.brand.gradient, in: Circle())
                    }.accessibilityLabel("发送").disabled(
                        locked || !model.writable || (!model.room.channel.agent && !model.run.isEmpty)
                            || (model.draft.text.trimmed.isEmpty && model.files.isEmpty && model.sheet == nil))
                }
            }
        }.padding(12).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 26))
            .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.quaternary))
            .frame(maxWidth: 760).padding(.horizontal, 13).padding(.vertical, 8)
            .onChange(of: photos) { loadPhotos() }
            .fullScreenCover(isPresented: $camera) {
                Camera { image in
                    do { try addImage(image) } catch { model.warning = error.localizedDescription }
                }.ignoresSafeArea()
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .data]) {
                result in
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    guard url.pathExtension.lowercased() == "xlsx" else { throw Failure("请选择 .xlsx 工作簿。") }
                    model.sheet = (url.lastPathComponent, try Data(contentsOf: url))
                } catch { model.warning = error.localizedDescription }
            }
    }

    func addImage(_ image: UIImage) throws {
        var scale = min(1, 1920 / max(image.size.width, image.size.height))
        var jpeg: Data?
        for _ in 0..<6 {
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            if let result = small.jpegData(compressionQuality: 0.8), result.count <= 1_000_000 {
                jpeg = result
                break
            }
            scale *= 0.75
        }
        guard let jpeg else { throw Failure("图片过大，请换一张。") }
        model.files.append(jpeg)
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
                    guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data)
                    else { throw Failure("无法读取这张图片。") }
                    try addImage(image)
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
                Notice(error)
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
