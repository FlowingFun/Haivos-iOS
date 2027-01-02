import SwiftUI

// Present one request, even when several arrive in the same stream batch.
// Keep the draft outside the sheet so a drag to dismiss only minimizes it.
struct DecisionInbox: View {
    let items: [JSON]
    let busy: Bool
    let warning: String
    var cloud = false
    var autoOpen = false
    let refresh: () -> Void
    let submit: (JSON, Fields) -> Void
    @State private var presented = false
    @State private var current = ""
    @State private var draft = AnswerDraft()

    private var active: JSON? {
        items.first(where: { $0.decisionID == current }) ?? items.first
    }

    var body: some View {
        if let item = active {
            Button { presented = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: item.needsPermission ? "lock.shield" : "text.bubble")
                    Text(item.needsPermission ? "等待确认" : item.kind.string == "browser" ? "网页登录" : "等待回答")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    if items.count > 1 { Text("共 \(items.count)\u{00a0}项").font(.footnote).foregroundStyle(Color.quiet) }
                    Image(systemName: "chevron.up").font(.caption.weight(.semibold))
                }.padding(.horizontal, 16).frame(minHeight: 44).contentShape(Capsule())
            }
            .buttonStyle(RowPress()).glassPanel(22, interactive: true)
            .accessibilityIdentifier("decision-open")
            .onChange(of: item.decisionID, initial: true) { _, key in
                guard key != current else { return }
                draft = AnswerDraft()
                current = key
                if autoOpen { presented = true }
            }
            .sheet(isPresented: $presented) {
                if let request = active, current == request.decisionID {
                    DecisionSheet(item: request, cloud: cloud, remaining: items.count - 1, busy: busy, warning: warning,
                                  draft: $draft, refresh: refresh) { result in
                        guard current == request.decisionID, !busy else { return }
                        submit(request, result)
                    }
                    .id(current)
                    .presentationDragIndicator(.visible)
                    .interactiveDismissDisabled(busy)
                }
            }
        }
    }
}

private struct DecisionSheet: View {
    let item: JSON
    let cloud: Bool
    let remaining: Int
    let busy: Bool
    let warning: String
    @Binding var draft: AnswerDraft
    let refresh: () -> Void
    let submit: (Fields) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showPage = false
    @State private var skip = false
    @State private var reviewing = false
    @State private var deciding: ApprovalChoice?
    @State private var forward = true
    @State private var questionHeight: CGFloat = 294
    @ScaledMetric(relativeTo: .body) private var controlsHeight: CGFloat = 142
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var writing: Bool
    @AppStorage("accent") private var accent = "默认"

    var body: some View {
        let prompts = item.prompts
        let asking = !item.needsPermission && item.kind.string != "browser" && prompts.indices.contains(draft.page)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if asking {
                    Text(prompts[draft.page].header.string.or("请你选择")).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    if prompts.count > 1 {
                        Text("\(draft.page + 1) / \(prompts.count)").monospacedDigit().fixedSize()
                    }
                } else {
                    Text(item.needsPermission ? "操作审批" : "等待处理")
                }
                Spacer(minLength: 0)
                if remaining > 0 && !typeSize.isAccessibilitySize {
                    Text("另有 \(remaining)\u{00a0}项").font(.footnote).fixedSize()
                }
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                }.buttonStyle(WorkspaceHeaderButton()).accessibilityLabel("稍后处理").accessibilityIdentifier("decision-close")
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(Color.quiet)
            .padding(.leading, 22).padding(.trailing, 14).padding(.top, 12)
            if typeSize.isAccessibilitySize && remaining > 0 {
                Text("另有 \(remaining) 项").font(.footnote).foregroundStyle(Color.quiet)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22)
            }
            ScrollView {
                if asking {
                    question(prompts[draft.page]).padding(.horizontal, 20).padding(.vertical, 12)
                        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { questionHeight = $0 }
                } else {
                    confirmation.padding(20)
                        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { questionHeight = $0 }
                }
            }.scrollDismissesKeyboard(.interactively)
                .id(draft.page)
                .transition(reduced ? .identity : .asymmetric(
                    insertion: .opacity.combined(with: .offset(x: forward ? 14 : -14)),
                    removal: .opacity.combined(with: .offset(x: forward ? -14 : 14))))
            if !warning.isEmpty {
                HStack {
                    Text(verbatim: warning).font(.footnote).foregroundStyle(Color.quiet).lineLimit(3)
                    Button("刷新") { refresh() }.buttonStyle(RowPress()).frame(minHeight: 44)
                }.padding(.horizontal, 20)
            }
            if asking { footer(prompts) }
        }
        .disabled(busy)
        .onChange(of: busy) { _, pending in if !pending { deciding = nil } }
        .presentationBackground(Color.sheetSurface.opacity(solid || contrast == .increased ? 1 : 0.98))
        .presentationDetents(detents(asking: asking))
        .confirmationDialog("跳过本次询问？", isPresented: $skip, titleVisibility: .visible) {
            Button("跳过本次询问", role: .destructive) { submit(["answers": Fields(), "cancelled": true]) }
        } message: { Text("本次询问中已填写的答案将被丢弃。") }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["GALLERY"]?.hasPrefix("questions") == true { Gallery.settled = true }
        }
        #endif
    }

    private func detents(asking: Bool) -> Set<PresentationDetent> {
        if typeSize.isAccessibilitySize { return [.large] }
        if item.needsPermission { return [.height(max(360, questionHeight + 96)), .large] }
        guard asking else { return [.medium, .large] }
        // Measure the scroll content, independent of the available sheet height.
        // Keep a large detent for long answers, keyboard editing and small phones.
        return [.height(max(320, questionHeight + controlsHeight)), .large]
    }

    private func question(_ prompt: JSON) -> some View {
        let key = prompt.question.string
        let multi = prompt.multi_select.flag
        return VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: key).interfaceText(.question).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader).padding(.bottom, 6)
            if multi { Text("可多选").font(.footnote).foregroundStyle(Color.quiet) }
            ForEach(prompt.options.items, id: \.label.string) { option in
                let label = option.label.string
                let selected = draft.choices[key]?.contains(label) == true
                Button {
                    writing = false
                    draft.toggle(label, for: prompt)
                } label: {
                    optionRow(option, multi: multi, selected: selected)
                }
                .buttonStyle(RowPress())
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("choice-" + label)
            }
            let other = draft.other.contains(key)
            if !prompt.options.items.isEmpty {
                Button {
                    draft.toggleOther(for: prompt)
                    writing = draft.other.contains(key)
                } label: {
                    optionRow(JSON(["label": "其他"]), multi: multi, selected: other)
                }
                .buttonStyle(RowPress())
                .accessibilityAddTraits(other ? .isSelected : [])
                .accessibilityIdentifier("decision-other")
            }
            if prompt.options.items.isEmpty || other {
                TextField(prompt.options.items.isEmpty ? "输入回答" : "其他回答", text: Binding(
                get: { draft.notes[key] ?? "" }, set: { draft.write($0, for: prompt) }), axis: .vertical)
                .textFieldStyle(.plain).font(.body).lineSpacing(3).lineLimit(1...5).focused($writing)
                .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 48)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(writing ? Palette.color(accent) : Color.ink.opacity(contrast == .increased ? 0.45 : 0.1),
                                      lineWidth: writing ? 1.5 : 0.75)
                        .allowsHitTesting(false)
                }
                .accessibilityIdentifier("decision-note")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func optionRow(_ option: JSON, multi: Bool, selected: Bool) -> some View {
        let tint = Palette.color(accent)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                let presented = option.presentedOption
                if presented.recommended {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(verbatim: presented.title).interfaceText(.emphasizedRow)
                        Text("推荐").font(.caption.weight(.medium)).foregroundStyle(tint)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(tint.opacity(0.09), in: Capsule()).fixedSize()
                    }
                } else {
                    Text(verbatim: presented.title).interfaceText(.emphasizedRow)
                }
                if !option.description.string.isEmpty {
                    Text(verbatim: option.description.string).interfaceText(.detail).foregroundStyle(Color.subtext)
                }
            }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: multi ? (selected ? "checkmark.square.fill" : "square")
                                    : (selected ? "checkmark.circle.fill" : "circle"))
                .font(.title3).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(selected ? tint : Color.quiet.opacity(contrast == .increased ? 1 : 0.65))
                .accessibilityHidden(true)
        }
        .padding(14).frame(minHeight: 52)
        .background(shape.fill(selected ? tint.opacity(0.09) : Color.panel.opacity(0.78)))
        .overlay { shape.strokeBorder(selected ? tint : Color.line, lineWidth: selected ? 1.5 : 0.75) }
        .contentShape(shape)
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: selected)
    }

    private func footer(_ prompts: [JSON]) -> some View {
        let last = draft.page == prompts.count - 1
        let answers = draft.answers(for: prompts)
        let ready = last ? answers.count == prompts.count : answers[prompts[draft.page].question.string] != nil
        let stacked = typeSize >= .accessibility2
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            if draft.page > 0 {
                Button { move(-1) } label: {
                    Text("上一步").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(RowPress()).foregroundStyle(Color.subtext).accessibilityIdentifier("decision-back")
            }
            Button { writing = false; skip = true } label: {
                Text("跳过").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(RowPress()).foregroundStyle(Color.quiet).accessibilityIdentifier("decision-skip")
            if !stacked { Spacer(minLength: 4) }
            Button {
                if last { writing = false; submit(["answers": answers, "cancelled": false]) }
                else { move(1) }
            } label: {
                Text(last ? "提交回答" : "下一步").fontWeight(.semibold)
                    .opacity(busy ? 0 : 1)
                    .overlay {
                        if busy { ProgressView().tint(Palette.foreground(accent)) }
                    }
            }
            .glassButton(primary: true).disabled(!ready)
            .accessibilityLabel(busy ? "正在提交" : (last ? "提交回答" : "下一步"))
            .accessibilityIdentifier(last ? "decision-submit" : "decision-next")
        }.padding(.horizontal, 22).padding(.vertical, 12)
    }

    private func move(_ delta: Int) {
        writing = false
        forward = delta > 0
        withAnimation(reduced ? nil : .easeInOut(duration: 0.18)) { draft.page += delta }
    }

    private func argumentText(_ text: String) -> some View {
        Text(verbatim: text).reading(code: true)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled).padding(12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 14) {
            if item.kind.string == "browser" {
                Label("网页需要你登录", systemImage: "globe").font(.headline)
                if let url = URL(string: item.browser.url.string), let name = url.host {
                    Text(name).font(.callout).foregroundStyle(Color.subtext)
                }
                Button("查看云端网页") { showPage = true }
                    .glassButton(primary: true)
                    .fullScreenCover(isPresented: $showPage, onDismiss: refresh) {
                        WebHandoff(item: item)
                    }
            } else if item.needsPermission {
                let info = item.data.missing ? item.approval : item.data
                let review = ApprovalReview(info)
                Text(verbatim: review.title).font(.headline)
                if !info.action.string.isEmpty { Text(verbatim: info.action.string) }
                if !review.reason.isEmpty {
                    Text(verbatim: review.reason).font(.subheadline).foregroundStyle(Color.subtext)
                }
                if review.deletesData {
                    Label("同时删除插件数据", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.medium)).foregroundStyle(Color.caution)
                }
                if !review.detail.isEmpty { argumentText(review.detail) }
                if review.showArguments {
                    if review.detail.isEmpty { argumentText(info.arguments.pretty) }
                    else {
                        DisclosureGroup("审批详情", isExpanded: $reviewing) {
                            if reviewing { argumentText(info.arguments.pretty) }
                        }.font(.subheadline).tint(Color.subtext)
                    }
                }
                VStack(spacing: 6) {
                    ForEach(ApprovalChoice.options(item, cloud: cloud), id: \.rawValue) { choice in
                        Button {
                            deciding = choice
                            submit(["decision": choice.rawValue])
                        } label: {
                            Text(verbatim: choice.title).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.leading, 14).padding(.trailing, 40).padding(.vertical, 10)
                                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                                .overlay(alignment: .trailing) {
                                    if busy && deciding == choice { ProgressView().controlSize(.small).padding(.trailing, 14) }
                                }
                                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPress()).foregroundStyle(Color.ink)
                        .accessibilityIdentifier("approval-" + choice.rawValue)
                    }
                }
            } else {
                Text("需要在桌面端继续处理。")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
