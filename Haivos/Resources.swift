import SwiftUI

struct ModelDirectory: View {
    @State private var query = ""
    var body: some View {
        RemoteList(path: "/haivos/models") { data in
            let search = ListSearch(query)
            let models = data.models.items.filter { item in
                search.matches(item.display.string) || search.matches(item.id) || search.matches(item.provider.string)
            }
            if models.isEmpty { StatePanel(title: "没有匹配的模型", detail: "", symbol: "cpu") }
            ForEach(models) { item in
                DetailFold(title: item.display.string.or(item.id), icon: "cpu", detail: item.provider.string) {
                    LabeledContent("标识", value: item.id).textSelection(.enabled)
                    let options = item.supported_reasoning_efforts.items.map { $0.name.string.or($0.effort.string) }
                    if !options.isEmpty { LabeledContent("推理强度", value: options.joined(separator: " · ")) }
                }
            }
            Section { Text("在会话输入栏选择模型。供应商和凭据由桌面端管理。").font(.footnote).foregroundStyle(Color.subtext) }
        }.searchable(text: $query, prompt: "名称或提供方").navigationTitle("可用模型")
    }
}

struct ExtensionCatalog: View {
    @Environment(Session.self) private var session
    @State private var selection = 0
    @State private var query = ""
    @State private var revision = 0
    @State private var pending: JSON?
    @State private var busy = false
    @State private var error = ""
    private var route: String { ["/slash?include_disabled=true", "/mcp/servers", "/plugins"][selection] }
    var body: some View {
        RemoteList(path: "/haivos/resources" + route, revision: revision) { value in
            Notice(error)
            let all = selection == 2 ? value.items : value.itemsFromPage
            let search = ListSearch(query)
            let results = all.filter {
                (selection != 0 || $0.kind.string == "skill")
                    && (search.matches($0.displayTitle) || search.matches($0.description.string))
            }
            if results.isEmpty { StatePanel(title: "暂无匹配扩展", detail: "", symbol: "puzzlepiece.extension") }
            // Stable within a category, even when filtering moves a row.
            let rows = results.map { item in
                let key = selection == 2 ? item.plugin_id.string : item.name.string
                return (id: String(selection) + "/" + key.or(item.id), value: item)
            }
            ForEach(rows, id: \.id) { row in
                let item = row.value
                DetailFold(title: item.displayTitle,
                           icon: ["puzzlepiece.extension", "cable.connector", "shippingbox"][selection],
                           status: item.enabled.flag ? "enabled" : "disabled") {
                    if !item.description.string.isEmpty { Text(item.description.string).interfaceText(.detail) }
                    if selection == 0 {
                        NavigationLink("使用说明") {
                            RemoteList(path: "/haivos/resources/skills/" + item.name.string.escaped + "/preview") {
                                RichText($0.content.string)
                            }.navigationTitle(item.displayTitle)
                        }
                    }
                    if selection == 1 {
                        LabeledContent("可用工具", value: String(item.tool_count.number))
                        LabeledContent("传输方式", value: item.transport.string)
                    }
                    if selection == 2 {
                        LabeledContent("版本", value: item.version.string)
                        ForEach(item.components.items, id: \.qualified_name.string) { component in
                            Text(component.name.string).font(.callout)
                        }
                    }
                    Notice(item.error.string)
                    Button(item.enabled.flag ? "停用" : "启用") { pending = item }.disabled(busy || item.busy.flag)
                }
            }
        }
        .safeAreaInset(edge: .top) {
            Picker("种类", selection: $selection) {
                Text("技能").tag(0)
                Text("MCP").tag(1)
                Text("插件").tag(2)
            }.pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 8).disabled(
                busy)
        }.navigationTitle("扩展").searchable(text: $query)
        .onChange(of: selection) {
            error = ""
            query = ""
        }
        .confirmationDialog(
            "更改“\(pending?.displayTitle ?? "")”的启用状态？",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible,
            presenting: pending
        ) { item in
            Button(item.enabled.flag ? "停用" : "启用") { change(item) }
        }
    }
    private func change(_ item: JSON) {
        let kind = selection
        busy = true
        Task {
            defer { busy = false }
            do {
                let base = "/haivos/resources/"
                if kind == 2 {
                    let path = "plugins/" + item.plugin_id.string.escaped + (item.enabled.flag ? "/disable" : "/enable")
                    try await session.api.call(base + path, ["expected_digest": try item.digest.required()])
                } else {
                    let path = (kind == 0 ? "skills/" : "mcp/servers/") + item.name.string.escaped + "/enabled"
                    try await session.api.call(base + path, ["enabled": !item.enabled.flag], method: "PATCH")
                }
                error = ""
                revision += 1
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct ToolSelection: View {
    let model: ChatModel
    @State private var search = ""
    var body: some View {
        RemoteList(path: "/haivos/resources/slash") { response in
            let term = ListSearch(search)
            let tools = response.itemsFromPage.filter { tool in
                (tool.enabled.missing || tool.enabled.flag)
                    && term.matches(tool.displayTitle)
            }
            if tools.isEmpty { StatePanel(title: "没有可用扩展", detail: "", symbol: "puzzlepiece.extension") }
            ForEach(tools) { item in
                let on = model.selectedTools.containsID(item.id)
                Button {
                    if on {
                        model.selectedTools.removeAll { $0.id == item.id }
                    } else {
                        model.selectedTools.append(item)
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.displayTitle).interfaceText(.emphasizedRow)
                            Text(item.description.string).interfaceText(.detail).foregroundStyle(Color.subtext).lineLimit(3)
                        }
                        Spacer()
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(
                            on ? Color.graphite : Color.quiet)
                    }
                }.buttonStyle(GlassPress())
            }
        }.navigationTitle("本次使用的扩展").searchable(text: $search)
    }
}
