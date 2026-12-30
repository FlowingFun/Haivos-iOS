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
            destinations.buttonStyle(.plain)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
        }
    }

    private var destinations: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Menu {
                Button { select("") } label: {
                    Label("不关联项目", systemImage: project.isEmpty ? "checkmark" : "tray")
                }
                ForEach(projects) { item in
                    Button { select(item.id) } label: {
                        Label(item.name.string.or("未命名项目"), systemImage: project == item.id ? "checkmark" : Shortcut.projects.symbol)
                    }
                }
            } label: {
                chip(Shortcut.projects.symbol, names[project]?.or("未命名项目") ?? "选择项目")
            }.accessibilityLabel("选择项目").accessibilityValue(names[project] ?? "不关联项目")
            if validProject && !project.isEmpty {
                if let values = branches, values.project == project {
                    if values.git || model.draft.computerBranch != nil {
                        Menu {
                            Button {
                                model.draft.computerBranch = nil
                                error = ""
                                model.save()
                            } label: {
                                Label("跟随当前分支", systemImage: model.draft.computerBranch == nil ? "checkmark" : "arrow.triangle.branch")
                            }
                            Section("本地分支") {
                                ForEach(values.names, id: \.self) { name in
                                    Button {
                                        model.draft.computerBranch = name
                                        error = ""
                                        model.save()
                                    } label: {
                                        if model.draft.computerBranch == name { Label(name, systemImage: "checkmark") }
                                        else { Text(verbatim: name) }
                                    }
                                }
                            }
                        } label: {
                            chip("arrow.triangle.branch", target.or("当前分支"))
                        }.accessibilityLabel("选择分支").accessibilityValue(target)
                    }
                } else if error.isEmpty && !checking {
                    ProgressView().controlSize(.small).accessibilityLabel("读取分支")
                }
            }
            if checking { ProgressView().controlSize(.small).accessibilityLabel("核对分支") }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 16))
            Text(verbatim: title).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
            Image(systemName: "chevron.down").font(.caption2.weight(.medium))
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
