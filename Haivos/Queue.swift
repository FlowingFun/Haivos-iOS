import SwiftUI

struct QueueRow: View {
    let model: ChatModel
    let item: JSON
    @State private var editing = false
    @State private var text = ""
    var body: some View {
        HStack {
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                Text(item.text.string.or("图片"))
                HStack {
                    Label(
                        model.queue.paused.flag ? "已暂停" : "等待执行",
                        systemImage: model.queue.paused.flag ? "pause.circle" : "clock"
                    ).foregroundStyle(Color.subtext)
                    Menu {
                        if model.live != nil && model.steerable && (item.steerable.missing || item.steerable.flag) {
                            Button("补充到当前任务", systemImage: "arrow.turn.up.left") { steer() }
                        }
                        Button("编辑", systemImage: "pencil") {
                            text = item.text.string
                            editing = true
                        }
                        if model.room.channel == .cloud, let index = items.firstIndex(where: { $0.id == item.id }) {
                            if index > 0 { Button("上移", systemImage: "arrow.up") { move(to: items[index - 1].id) } }
                            if index + 1 < items.count {
                                Button("下移", systemImage: "arrow.down") { move(to: items[index + 1].id) }
                            }
                        }
                        if !model.queue.paused.flag {
                            Button("暂停队列", systemImage: "pause") {
                                model.perform { try await model.queueAction("pause") }
                            }
                        }
                        Button("移除", systemImage: "trash", role: .destructive) {
                            model.perform { try await model.queueAction("cancel", extra: ["id": item.id]) }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.body).frame(width: 44, height: 44)
                    }
                    .disabled(model.sending).accessibilityLabel("队列操作")
                }.font(.caption)
            }.padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 4).surface(18)
        }.alert("编辑排队消息", isPresented: $editing) {
            TextField("消息", text: $text)
            Button("保存") {
                model.perform {
                    try await model.queueAction(
                        "edit", extra: ["id": item.id, "expected_text": item.text.string, "text": text.trimmed])
                }
            }.disabled(text.trimmed.isEmpty)
            Button("取消", role: .cancel) {}
        }
    }
    private var items: [JSON] { model.queue.messages.items }
    private func move(to target: String) {
        model.perform {
            try await model.queueAction("reorder", extra: ["id": item.id, "target_id": target])
        }
    }
    func steer() {
        let run = model.run
        model.perform {
            var body: Fields = [
                "conversation_id": model.room.id, "queued_input_id": item.id, "message": item.text.string,
                "client_input_id": identifier(), "expected_run_id": run,
            ]
            if !item.opts.contentParts.missing { body["content_parts"] = item.opts.contentParts.raw }
            if let device = model.room.channel.device {
                _ = try await model.api.relay(device, "steer", body)
            } else {
                try await model.api.call("/haivos/chat/steer", body)
            }
        }
    }
}

struct Camera: UIViewControllerRepresentable {
    @Environment(\.dismiss) var dismiss
    let capture: (UIImage) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let owner: Camera
        init(owner: Camera) { self.owner = owner }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { owner.dismiss() }
        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage { owner.capture(image) }
            owner.dismiss()
        }
    }
}
