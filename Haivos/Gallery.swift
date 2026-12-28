#if DEBUG
    import SwiftUI

    private struct LaunchPreview: UIViewControllerRepresentable {
        func makeUIViewController(context: Context) -> UIViewController {
            UIStoryboard(name: "LaunchScreen", bundle: .main).instantiateInitialViewController()!
        }
        func updateUIViewController(_ view: UIViewController, context: Context) {}
    }

    // Render a pushed destination, not a standalone root that has no back item.
    private struct PushedPreview<Destination: View>: View {
        let page: String
        @ViewBuilder let destination: () -> Destination
        @State private var path = [true]

        @ViewBuilder private var parent: some View {
            switch page {
            case "activity", "activityOpen", "activityOpenDark", "activityDark":
                DeviceSpace(device: JSON(["id": "mac", "name": "MacBook Pro"]))
            case "computer", "computerDark", "computerOpen", "computerLoading": Devices()
            case "devices", "office", "officeDark", "library", "schedule", "models": Tools()
            case "reading", "personalization", "personalizationDark": Preferences()
            case "memories", "memoriesDark", "haviMemories": PersonalizationSettings()
            case "haviChat": HaviHub()
            default: Home()
            }
        }

        var body: some View {
            NavigationStack(path: $path) {
                parent.navigationDestination(for: Bool.self) { _ in destination() }
            }
        }
    }

    struct Gallery: View {
        let page: String
        @Environment(Session.self) var session
        @State private var ready = false
        var body: some View {
            ZStack {
                if ready {
                    switch page {
                    case "launch", "launchDark": LaunchPreview().ignoresSafeArea()
                    case "login", "loginDark", "loginKeyboard": SignIn()
                    case "register", "registerKeyboard": SignIn(register: true)
                    case "directory": PushedPreview(page: page) { Directory() }
                    case "selection":
                        TextSelectionSheet(
                            source: "这周有两项优先任务。\n\n周三前，确认离线状态下的草稿恢复。\n\n周五前，完成文件预览验收。", canQuote: true,
                            quote: .constant(""))
                    case "reading": PushedPreview(page: page) { ReadingSettings() }
                    case "computer", "computerDark", "computerOpen", "computerLoading":
                        PushedPreview(page: page) { DeviceSpace(device: JSON(["id": "mac", "name": "MacBook Pro"])) }
                    case "activity", "activityOpen", "activityOpenDark", "activityDark":
                        PushedPreview(page: page) {
                            Chat(room: Room(channel: .computer("mac"), id: "1", title: "梳理本周发布计划", context: "MacBook Pro"))
                        }
                    case "library": PushedPreview(page: page) { Management(kind: .library) }
                    case "schedule": PushedPreview(page: page) { Management(kind: .schedule) }
                    case "devices": PushedPreview(page: page) { Devices() }
                    case "extensions", "extensionsDark", "extensionsLarge":
                        PushedPreview(page: page) { ExtensionCatalog() }
                    case "personalization", "personalizationDark": PushedPreview(page: page) { PersonalizationSettings() }
                    case "haviMemories": PushedPreview(page: page) { MemoryList(havi: true) }
                    case "memories", "memoriesDark": PushedPreview(page: page) { MemoryList() }
                    case "models", "modelsOpen": PushedPreview(page: page) { ModelDirectory() }
                    case "keyboard":
                        PushedPreview(page: page) { Chat(room: Room(channel: .cloud), initial: "请帮我梳理这周的工作安排") }
                    case "agent", "agentDark", "long", "historyStart", "historyAdded", "streamPreview", "search", "quote", "send", "sendDark", "sendAccent", "access", "compactDraft", "stopping", "stopExpanded", "emptyExpanded":
                        PushedPreview(page: page) {
                            Chat(room: Room(channel: .cloud, id: "1", title: "梳理本周发布计划", context: "移动端"))
                        }
                    case "havi", "haviReduced", "haviDark": MainTabs(selected: 1)
                    case "haviChat": PushedPreview(page: page) { Chat(room: Room(channel: .havi, id: "main", title: "Havi")) }
                    case "desk":
                        PushedPreview(page: page) { ConversationDesk(room: Room(channel: .cloud, id: "1", title: "梳理本周发布计划")) }
                    case "office", "officeDark": PushedPreview(page: page) { OfficeHub() }
                    case "preferences", "preferencesDark": PushedPreview(page: page) { Preferences() }
                    case "projects": PushedPreview(page: page) { Projects() }
                    case "tools", "toolsDark": MainTabs(selected: 2)
                    default: MainTabs()
                    }
                }
            }.dynamicTypeSize((page == "largeType" || page == "extensionsLarge") ? .accessibility1 : .large)
                .task {
                    var api = Service(URL(string: "https://example.invalid")!)
                    api.sample = Self.sample
                    if page.hasPrefix("flow") { Self.configureFlow(&api, page: page) }
                    api.sampleRelay = { operation in
                        switch operation {
                        case "projects", "conversations", "models": return try Self.sample("/haivos/" + operation)
                        case "project-branches": return JSON(["is_git": false])
                        case "snapshot": return try Self.sample("/bootstrap?preview")
                        case "queue": return try Self.sample("/preview/queue")
                        default: throw Failure("无示例数据")
                        }
                    }
                    session.demo = api
                    session.account = Account(server: api.server, user: "小林", userID: "demo-" + page, token: "preview")
                    if ["picker", "pickerDark", "avatar", "preferences"].contains(page),
                        let sample = UIImage(named: "HaviMark") {
                        session.profile.uploaded(sample, url: "/sample?v=1")
                        session.profile.rename("林一")
                    }
                    if page == "directory" { session.togglePin("2") }
                    ready = true
                    // Slow simulators may still be starting up when a timer fires.
                    // Let the search results and keyboard scenes signal readiness.
                    if page.hasPrefix("flow") || ["activity", "activityOpen", "activityOpenDark", "activityDark", "agent", "agentDark", "long", "historyStart", "historyAdded", "streamPreview", "quote", "keyboard", "search", "homeKeyboard", "composeDark", "picker", "pickerDark", "send", "sendDark", "sendAccent", "access", "compactDraft", "stopping", "stopExpanded", "emptyExpanded"]
                        .contains(page)
                    {
                        for _ in 0..<160 {
                            if Self.settled { break }
                            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                        }
                    }
                    try? await Task.sleep(for: .seconds(page.hasSuffix("Keyboard") || page == "keyboard" ? 7 : 4))
                    let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    try? Data().write(to: folder.appendingPathComponent("ready-" + page))
                }
        }

        @MainActor static var settled = false

        static let question = "这周要发布离线草稿功能，帮我整理一份验收清单。"

        private static func configureFlow(_ api: inout Service, page: String) {
            let answer = "**先验证草稿能否恢复，再检查多端同步。**\n\n- 断网后输入一段文字，关闭应用再打开。\n- 恢复网络，确认同一条消息只发送一次。\n- 切换账号，检查草稿是否正确隔离。\n\n最后在弱网下复测，记录失败时的操作步骤。"
            api.sampleWrite = { path, fields in
                if path == "/haivos/conversations" { return JSON(["id": "demo"]) }
                if path.hasSuffix("/queue/actions"), let item = fields["item"] as? Fields {
                    return JSON(["messages": [item], "revision": 1] as Fields)
                }
                throw Failure("未配置的预览请求")
            }
            api.sample = { path in
                if path.contains("/demo/bootstrap?") {
                    let rows: [Fields] = [
                        ["message_id": "q", "display_type": "user", "data": ["content": question]],
                        ["message_id": "a", "display_type": "assistant", "data": ["content": answer]],
                    ]
                    return JSON(["messages": rows, "run": ["active": false]] as Fields)
                }
                return try sample(path)
            }
            api.sampleDelay = page == "flowStart" ? 15000 : (page == "flowStream" ? 70 : 0)
            api.sampleRun = { _ in
                let tokens = Array(answer)
                let events = (0...tokens.count).map { index -> JSON in
                    let done = index == tokens.count
                    let data = ["block_id": "a", "content": done ? "" : String(tokens[index])]
                    return JSON(["conversation_id": "demo", "run_id": "r", "sequence": index,
                                 "type": done ? "agent_done" : "text_delta", "data": data] as Fields)
                }
                return ("r", events)
            }
        }

        static func sample(_ path: String) throws -> JSON {
            switch path {
            case "/haivos/conversations":
                return JSON([
                    ["id": "1", "title": "梳理本周发布计划", "project_id": "p", "run_active": true] as Fields,
                    ["id": "2", "title": "整理客户访谈纪要", "project_id": "q"], ["id": "3", "title": "检查更新说明与版本号"],
                ])
            case "/haivos/resources/slash?include_disabled=true":
                return JSON(["items": [
                    ["id": "brief", "kind": "skill", "name": "整理会议纪要", "enabled": true] as Fields,
                    ["id": "paper", "kind": "skill", "name": "核对产品发布说明和测试清单", "enabled": false],
                    ["id": "chart", "kind": "skill", "name": "分析表格", "enabled": true],
                ]])
            case "/havi/preferences": return JSON(["auto_memory": true, "version": 1] as Fields)
            case "/havi/memory-blocks": return JSON([])
            case "/havi/memories":
                return JSON([["id": "a", "name": "summary", "spec": ["title": "周报格式", "description": "先列进展，再写下周安排。"]] as Fields])
            case "/haivos/memories":
                return JSON(["items": [
                    ["name": "style", "title": "写作偏好", "description": "先给结论，再列出依据。", "content": "先给结论，再列出依据。"],
                    ["name": "language", "title": "默认语言", "description": "简体中文", "content": "简体中文"],
                ]])
            case "/haivos/models":
                return JSON([
                    "models": [
                        ["id": "a", "display": "通用助手", "provider": "云端"],
                        ["id": "b", "display": "代码助手", "provider": "云端"],
                    ]
                ])
            case "/remote/devices":
                return JSON([["id": "mac", "name": "MacBook Pro", "online": true] as Fields,
                             ["id": "pc", "name": "工作室电脑", "online": false]])
            case "/haivos/knowledge-bases?include_archived=true":
                return JSON([["id": "kb", "name": "产品手册", "wiki_page_count": 12, "raw_file_count": 6] as Fields])
            case "/haivos/loops?include_archived=true":
                return JSON([["id": "schedule", "name": "每周进度汇总", "enabled": true] as Fields,
                             ["id": "next", "name": "整理访谈记录", "enabled": false]])
            case "/haivos/projects": return JSON([["id": "p", "name": "移动端"], ["id": "q", "name": "产品研究"]])
            case "/havi/bootstrap":
                return JSON(
                    [
                        "main_conversation_id": "main",
                        "conversations": [["id": "day", "title": "周末徒步计划", "kind": "topic"]],
                    ] as Fields)
            case "/havi/messages?conversation_id=main&limit=50": return JSON([Fields]())
            case "/havi/updates?conversation_id=main": return JSON(["items": [Fields]()])
            case "/havi/conversations?archived=false": return JSON(["topics": []])
            case let s where s.contains("/bootstrap?"):
                if s.contains("before_message_id=older") {
                    let page: [Fields] = (0..<40).map { i in
                        ["message_id": "older-\(i)", "display_type": "user", "data": ["content": "上一页第 \(i + 1) 条消息"]]
                    }
                    return JSON(["messages": page] as Fields)
                }
                var rows: [Fields] = [
                    ["message_id": "a", "display_type": "user", "data": ["content": "帮我整理本周的发布计划，列出上线前还需要确认的事情。"]],
                    ["message_id": "hint", "display_type": "commentary", "data": ["content": "我会先核对周报和测试清单。"]],
                    ["message_id": "b", "display_type": "tool_call", "data": ["tool_name": "读取项目周报", "result": "完成"]],
                    ["message_id": "test", "display_type": "tool_call", "data": ["tool_name": "检查测试清单", "result": "已读取"]],
                    ["message_id": "check", "display_type": "tool_call", "data": ["tool_name": "核对版本记录", "result": "已读取"]],
                    [
                        "message_id": "c", "display_type": "assistant",
                        "data": [
                            "content":
                                "本周有两项更新准备上线，分别是**离线草稿**和**文件预览**。\n\n**周三 · 联调**\n验证断网后重新打开会话，确认草稿能恢复。\n\n**周四 · 验收**\n用实际文档检查预览效果，补齐深色模式截图。\n\n**周五 · 发布**\n确认签名和版本号后，分批开放更新。"
                        ],
                    ],
                ]
                if ["long", "search", "historyStart", "historyAdded"].contains(ProcessInfo.processInfo.environment["GALLERY"] ?? "") {
                    let earlier: [Fields] = (0..<96).map { i in
                        [
                            "message_id": "history-\(i)", "display_type": i % 2 == 0 ? "user" : "assistant",
                            "data": [
                                "content": "第 \(i / 2 + 1) 轮 · " + (i % 2 == 0 ? "核对发布前的准备工作" : "已整理好检查项，下一步验证草稿和附件。")
                            ],
                        ]
                    }
                    rows = earlier + rows
                }
                let page = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
                if ["historyStart", "historyAdded"].contains(page) {
                    return JSON(["messages": rows, "run": ["active": false], "history": ["next_before": "older"]] as Fields)
                }
                let active = ["stopping", "stopExpanded"].contains(page)
                let run: Fields = ["active": active, "run_id": active ? "preview-run" : ""]
                return JSON(["messages": rows, "run": run] as Fields)
            case let s where s.hasSuffix("/queue"): return JSON(["messages": [], "revision": 0] as Fields)
            default: throw Failure("无示例数据")
            }
        }
    }
#endif
