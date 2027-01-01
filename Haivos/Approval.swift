import SwiftUI

enum ApprovalMode: String, CaseIterable {
    case ask, auto, bypass

    var title: String {
        switch self {
        case .ask: "请求批准"
        case .auto: "替我批准"
        case .bypass: "完全访问"
        }
    }

    var detail: String {
        switch self {
        case .ask: "修改文件或执行命令前询问我"
        case .auto: "自动批准低风险操作，高风险操作仍需询问"
        case .bypass: "允许直接执行操作，仅在可信环境中使用"
        }
    }

    @ViewBuilder var icon: some View {
        switch self {
        case .ask: Image(systemName: "hand.raised").foregroundStyle(Color.ink)
        case .auto: Image(systemName: "checkmark.shield").foregroundStyle(Color.ink)
        case .bypass:
            ZStack {
                Image(systemName: "hexagon").rotationEffect(.degrees(90))
                Image(systemName: "exclamationmark").font(.system(size: 11, weight: .bold))
            }.foregroundStyle(Color.caution)
        }
    }
}

struct ApprovalPicker: View {
    @Bindable var model: ChatModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @State private var busy = false
    @State private var error = ""

    var body: some View {
        NavigationStack {
            GlassForm {
                Section {
                    ForEach(ApprovalMode.allCases, id: \.rawValue) { mode in
                        let selected = mode.rawValue == model.draft.permission
                        Button {
                            if mode == .bypass && !selected { confirming = true }
                            else { choose(mode) }
                        } label: {
                            HStack(spacing: 10) {
                                mode.icon.font(.body).frame(width: 24).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(mode.title).font(.callout.weight(.medium))
                                    Text(mode.detail).font(.footnote).foregroundStyle(Color.subtext)
                                }
                                Spacer(minLength: 0)
                                if selected { Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).accessibilityHidden(true) }
                            }.padding(.vertical, 3).multilineTextAlignment(.leading)
                        }.buttonStyle(GlassPress()).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                } footer: {
                    if !model.run.isEmpty { Text("选择后对后续消息生效。") }
                }
                if !model.run.isEmpty && model.room.channel == .cloud {
                    Button("应用到当前任务") {
                        busy = true
                        Task {
                            defer { busy = false }
                            do {
                                try await model.changePermission(model.draft.permission)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    }.glassButton(primary: true)
                }
                if !error.isEmpty { Notice(error) }
            }
            .disabled(busy)
            .navigationTitle("审批模式").navigationBarTitleDisplayMode(.inline)
            .toolbar { HeaderControl(placement: .topBarTrailing) { SheetClose().disabled(busy) } }
            .confirmationDialog("允许直接修改文件和执行命令？", isPresented: $confirming, titleVisibility: .visible) {
                Button("开启完全访问", role: .destructive) { choose(.bypass) }
            }
        }.presentationDetents([.medium, .large]).interactiveDismissDisabled(busy)
    }

    private func choose(_ mode: ApprovalMode) {
        error = ""
        model.draft.permission = mode.rawValue
        model.save()
        if model.run.isEmpty || model.room.channel != .cloud { dismiss() }
    }
}
