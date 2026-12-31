import SwiftUI

// Isolate keystrokes from the project list. Selecting a target is local.
// A change to the shared checkout requires confirmation at send time.
struct ComputerInput: View {
    @Environment(Session.self) private var session
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: ChatModel
    let projects: [JSON]
    let names: [String: String]
    let loadingProjects: Bool
    let composing: Bool
    var typing: FocusState<Bool>.Binding
    @Binding var checking: Bool
    let send: (RemoteCreation) -> Void
    @State private var options = false
    private enum PickerKind: String, Identifiable {
        case project = "选择项目", branch = "选择分支"
        var id: String { rawValue }
    }
    @State private var picker: PickerKind?
    @State private var resumeEditing = false
    @State private var branches: ComputerBranches?
    @State private var retry = 0
    @State private var error = ""
    @State private var confirm: ComputerBranches?
    @State private var visible = false
    private var host: String { model.room.channel.device ?? "" }
    private var project: String { model.draft.computerProject ?? "" }
    private var target: String { model.draft.computerBranch ?? branches?.current ?? "" }
    private var validProject: Bool { project.isEmpty || names[project] != nil }

    var body: some View {
        VStack(spacing: 0) {
            if composing && !validProject && !loadingProjects {
                Notice("项目不可用，请重新选择。").padding(.horizontal, 20)
            } else if validProject && !error.isEmpty {
                let layout = size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Notice(error)
                    if composing && !project.isEmpty {
                        Button("刷新分支") { retry += 1 }.fixedSize().frame(minHeight: 44)
                    }
                }.padding(.horizontal, 20)
            }
            if !model.warning.isEmpty { Notice(model.warning).padding(.horizontal, 20) }
            Composer(model: model, typing: typing, options: $options,
                     keepExpanded: composing, submissionAllowed: validProject,
                     destinationBar: showsDestinations ? { AnyView(destinationRow) } : nil) { prepare() }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: composing)
        .disabled(checking)
        .appSheet(isPresented: $options, onDismiss: { model.save() }) { ModelOptions(model: model) }
        .sheet(item: $picker, onDismiss: {
            if resumeEditing && composing && visible && !checking { typing.wrappedValue = true }
            resumeEditing = false
        }) { kind in
            pickerPanel(kind)
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: model.draft.text) {
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            if model.room.id.isEmpty { model.save() }
        }
        .task(id: BranchKey(host: host, project: project, available: composing && validProject, retry: retry)) {
            branches = nil
            error = ""
            guard composing, validProject, !project.isEmpty else { return }
            let id = project
            do {
                let values = try await ComputerBranches.read(session.api, host: host, project: id)
                guard !Task.isCancelled, id == project, !checking else { return }
                branches = values
                if let choice = model.draft.computerBranch { _ = try values.check(choice) }
            } catch {
                if !Task.isCancelled, id == project, !checking { self.error = error.localizedDescription }
            }
        }
        .confirmationDialog("切换到「\(target)」并发送？",
            isPresented: .init(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
            titleVisibility: .visible, presenting: confirm
        ) { original in
            Button("确认切换并发送", role: .destructive) { prepare(confirmed: original) }
            Button("取消", role: .cancel) {}
        } message: { original in
            Text("「\(names[original.project] ?? "")」的当前分支是「\(original.current.or("未命名"))」。电脑上未提交的改动会先自动提交，切换会影响共用此工作目录的会话。")
        }
    }

    private struct BranchKey: Hashable {
        let host: String
        let project: String
        let available: Bool
        let retry: Int
    }

    private var showsDestinations: Bool {
        composing && (!projects.isEmpty || !project.isEmpty)
    }

    @ViewBuilder private var destinationRow: some View {
        if !validProject && loadingProjects {
            ProgressView("正在读取项目").controlSize(.small).frame(minHeight: 44)
        } else {
            destinations.frame(maxWidth: .infinity, alignment: .leading).buttonStyle(RowPress())
                .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
        }
    }

    @ViewBuilder private var destinations: some View {
        // Keep both destination pickers readable when a long repository
        // and a feature branch cannot share the compact composer width.
        if size >= .xxLarge {
            VStack(alignment: .leading, spacing: 0) { destinationControls }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { destinationControls }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 0) { destinationControls }
            }
        }
    }

    @ViewBuilder private var destinationControls: some View {
        Group {
            Button { present(.project) } label: {
                chip(Shortcut.projects.symbol, names[project]?.or("未命名项目") ?? "选择项目")
            }.accessibilityLabel("选择项目").accessibilityValue(names[project] ?? "不关联项目")
            if validProject && !project.isEmpty {
                if let values = branches, values.project == project {
                    if values.git || model.draft.computerBranch != nil {
                        Button { present(.branch) } label: {
                            chip("arrow.triangle.branch", target.or("当前分支"))
                        }.accessibilityLabel("选择分支").accessibilityValue(target.or("当前分支"))
                    }
                } else if error.isEmpty && !checking {
                    ProgressView().controlSize(.small).accessibilityLabel("读取分支")
                }
            }
            if checking { ProgressView().controlSize(.small).accessibilityLabel("核对分支") }
        }
    }

    private func present(_ kind: PickerKind) {
        resumeEditing = typing.wrappedValue
        typing.wrappedValue = false
        picker = kind
    }

    private func pickerPanel(_ kind: PickerKind) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(kind.rawValue).interfaceText(.question).accessibilityAddTraits(.isHeader)
                Spacer()
                SheetClose().buttonStyle(WorkspaceHeaderButton())
            }.padding(.leading, 22).padding(.trailing, 10).padding(.top, 14)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if kind == .project {
                        ForEach(projects) { item in
                            pickerRow(item.name.string.or("未命名项目"), symbol: "folder",
                                      selected: item.id == project, id: "project-" + item.id) {
                                select(item.id)
                            }
                        }
                        pickerRow("不关联项目", symbol: "tray", selected: project.isEmpty, id: "project-none") {
                            select("")
                        }
                    } else if let values = branches, values.project == project {
                        ForEach(values.names, id: \.self) { name in
                            pickerRow(name, symbol: "arrow.triangle.branch",
                                      selected: model.draft.computerBranch == name, id: "branch-" + name) {
                                chooseBranch(name)
                            }
                        }
                        pickerRow("跟随当前分支", symbol: "arrow.triangle.branch",
                                  selected: model.draft.computerBranch == nil, id: "branch-current") {
                            chooseBranch(nil)
                        }
                    } else {
                        Text("请重新选择项目").foregroundStyle(Color.quiet).padding()
                    }
                }.padding(.horizontal, 12).padding(.top, 6)
            }
        }
        .background(Color.canvas.ignoresSafeArea())
        .presentationDetents(size.isAccessibilitySize ? [.large] : [.fraction(0.42), .large])
        .presentationDragIndicator(.visible)
    }

    private func pickerRow(_ title: String, symbol: String, selected: Bool, id: String,
                           choose: @escaping () -> Void) -> some View {
        Button {
            choose()
            picker = nil
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 24).accessibilityHidden(true)
                Text(verbatim: title).interfaceText(.row).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: selected ? "checkmark" : "chevron.forward")
                    .font(.footnote.weight(.medium)).foregroundStyle(Color.subtext).accessibilityHidden(true)
            }.foregroundStyle(Color.ink).padding(.horizontal, 12).padding(.vertical, 8)
                .frame(minHeight: 54).contentShape(Rectangle())
        }.buttonStyle(GlassPress(radius: 14))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("target-" + id)
    }

    private func chooseBranch(_ name: String?) {
        guard !checking else { return }
        model.draft.computerBranch = name
        error = ""
        model.save()
    }

    private func chip(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 16)).accessibilityHidden(true)
            Text(verbatim: title).interfaceText(.detail).fontWeight(.medium)
                .lineLimit(size.isAccessibilitySize ? 2 : 1).truncationMode(.middle).multilineTextAlignment(.leading)
            Image(systemName: "chevron.down").font(.caption2.weight(.medium)).fixedSize().accessibilityHidden(true)
        }.foregroundStyle(Color.subtext).padding(.horizontal, 4).frame(minHeight: 44).contentShape(Rectangle())
    }

    private func select(_ id: String) {
        guard !checking, id != project else { return }
        model.draft.computerProject = id.isEmpty ? nil : id
        model.draft.computerBranch = nil
        model.save()
    }

    private func prepare(confirmed: ComputerBranches? = nil) {
        guard !checking, validProject, !model.sending, model.room.id.isEmpty, model.draft.pending.isEmpty,
              !model.draft.outgoing.isEmpty || !model.files.isEmpty else { return }
        let id = project
        let branch = target
        let api = session.api
        let account = session.account?.token
        let device = host
        guard !device.isEmpty else { return }
        @MainActor func valid() -> Bool {
            visible && phase == .active && account == session.account?.token && device == host
                && id == project && validProject && session.deviceWrites.operation(device) == nil
        }
        guard valid() else { return }
        checking = true
        error = ""
        model.save()
        Task { @MainActor in
            defer { checking = false }
            do {
                if !id.isEmpty {
                    let latest = try await ComputerBranches.read(api, host: device, project: id)
                    guard valid() else { return }
                    branches = latest
                    let choice = model.draft.computerBranch ?? latest.current
                    if try latest.check(choice) {
                        guard let confirmed, confirmed.project == id, confirmed.current == latest.current,
                              branch == choice else { confirm = latest; return }
                        try await latest.confirmSwitch(choice, service: api, host: device)
                        let after = try await ComputerBranches.read(api, host: device, project: id)
                        guard valid() else { return }
                        branches = after
                        guard after.current == choice else { throw Failure("分支又发生变化，请核对后再发送。") }
                    }
                }
                guard valid() else { return }
                send(RemoteCreation(host: device, kind: .conversation(project: id)))
            } catch { if valid() { self.error = error.localizedDescription } }
        }
    }
}
