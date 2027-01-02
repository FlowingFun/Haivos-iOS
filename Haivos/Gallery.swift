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
            case "answerCalc", "activity", "activityOpen", "activityOpenDark", "activityDark", "activityOpenDiff", "activityEmpty", "activityLarge", "activityApproval":
                DeviceSpace(device: JSON(["id": "mac", "name": "MacBook Pro"]))
            case "computer", "computerDark", "computerOpen", "computerLarge", "computerLoading", "computerEmpty", "computerPair", "computerOpenDark", "computerNoHost", "computerDraft", "computerLongDraft", "computerDraftDark", "computerFocus", "computerDismissed": Tools()
            case "devices", "office", "officeDark", "library", "libraryDark", "schedule", "scheduleDark",
                 "projects", "projectsDark", "models", "modelsDark", "extensions", "extensionsDark": Tools()
            case "usage", "usageDark", "usageLarge", "usageEmpty", "reading", "readingDark", "memories", "memoriesDark", "haviMemories": Preferences()
            case "haviChat": HaviHub()
            default: Color.clear.navigationTitle("首页")
            }
        }

        var body: some View {
            NavigationStack(path: $path) {
                parent.navigationDestination(for: Bool.self) { _ in destination() }
            }
        }
    }

    // Exercise both variants of each template, including the ones that
    // do not fit in the two customizable positions at the same time.
    private struct NavigationMarks: View {
        private let tabs: [WorkspaceTab] = [
            .home, .tool(.projects), .tool(.library), .tool(.schedule),
            .tool(.computers), .tool(.extensions), .tool(.models)
        ]

        var body: some View {
            Grid(horizontalSpacing: 22, verticalSpacing: 24) {
                GridRow {
                    Text("入口").gridColumnAlignment(.leading)
                    Text("未选中")
                    Text("选中")
                    Text("侧栏")
                }.font(.subheadline).foregroundStyle(Color.subtext)
                ForEach(tabs) { tab in
                    GridRow {
                        Text(tab.title)
                        WorkspaceGlyph(tab: tab).foregroundStyle(Color.subtext.opacity(0.86))
                        WorkspaceGlyph(tab: tab, active: true)
                            .frame(width: 62, height: 38)
                            .background(Color.subtext.opacity(0.1), in: Capsule())
                        WorkspaceGlyph(tab: tab, sidebar: true)
                    }
                }
            }
            .foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { GlassCanvas() }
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
                    case "register", "registerDark", "registerKeyboard": SignIn(register: true)
                    case "directory": PushedPreview(page: page) { Directory() }
                    case "computerSearch":
                        PushedPreview(page: page) {
                            Directory(title: "MacBook Pro", device: "mac", remoteProjects: ["p": "移动端", "q": "产品研究"])
                        }
                    case "selection":
                        TextSelectionSheet(
                            source: "这周有两项优先任务。\n\n周三前，确认离线状态下的草稿恢复。\n\n周五前，完成文件预览验收。", canQuote: true,
                            quote: .constant(""))
                    case "usage", "usageDark", "usageLarge", "usageEmpty": PushedPreview(page: page) { UsagePage() }
                    case "reading", "readingDark": PushedPreview(page: page) { ReadingSettings() }
                    case "computer", "computerDark", "computerOpen", "computerLarge", "computerLoading", "computerEmpty", "computerPair", "computerOpenDark", "computerNoHost", "computerDraft", "computerLongDraft", "computerDraftDark", "computerFocus", "computerDismissed":
                        PushedPreview(page: page) { Devices() }
                    case "answerCalc", "activity", "activityOpen", "activityOpenDark", "activityDark", "activityOpenDiff", "activityEmpty", "activityLarge", "activityApproval":
                        PushedPreview(page: page) {
                            Chat(room: Room(channel: .computer("mac"), id: "1", title: page == "activityEmpty" ? "新会话" : "梳理本周发布计划",
                                            project: "p", context: "MacBook Pro · 移动端"))
                        }
                    case "library", "libraryDark": PushedPreview(page: page) { Management(kind: .library) }
                    case "schedule", "scheduleDark": PushedPreview(page: page) { Management(kind: .schedule) }
                    case "devices": PushedPreview(page: page) { Devices() }
                    case "extensions", "extensionsDark", "extensionsLarge":
                        PushedPreview(page: page) { ExtensionCatalog() }
                    case "haviMemories": PushedPreview(page: page) { MemoryList(havi: true) }
                    case "memories", "memoriesDark": PushedPreview(page: page) { MemoryList() }
                    case "models", "modelsOpen", "modelsDark": PushedPreview(page: page) { ModelDirectory() }
                    case "keyboard":
                        PushedPreview(page: page) { Chat(room: Room(channel: .cloud), initial: "请帮我梳理这周的工作安排") }
                    case "fileReview", "photoGroup", "answerCompare", "answerFlow", "answerProgram", "questions", "questionsDark", "questionsLarge", "questionsPermission", "questionsPermissionDark", "agentOpen", "agent", "agentDark", "richReply", "richReplyDark", "richReplyLarge", "long", "historyStart", "historyAdded", "streamPreview", "search", "quote", "send", "sendDark", "sendAccent", "access", "compactDraft", "stopping", "stopExpanded", "emptyExpanded":
                        PushedPreview(page: page) {
                            Chat(room: Room(channel: .cloud, id: "1", title: "梳理本周发布计划", context: "移动端"))
                        }
                    case "haviArrival", "haviWorking", "haviReplyDark", "haviWaiting", "haviWorkingLarge", "haviStatusMotion",
                         "answerHaviGDP", "answerHaviGDPDark", "answerHaviGDPLarge", "answerHavi", "answerHaviDark", "answerHaviLarge", "haviHelloDark", "haviThreadLarge", "haviThread", "haviThreadDark", "havi", "haviReduced", "haviLarge", "haviDark": MainTabs(selected: 1)
                    case "haviActivity", "haviActivityLarge", "haviActivityDark": PushedPreview(page: page) { Inventory(mode: .activity) }
                    case "haviTopics": MainTabs(selected: 1)
                    case "haviChat": PushedPreview(page: page) { Chat(room: Room(channel: .havi, id: "day", title: "周末徒步计划")) }
                    case "office", "officeDark": PushedPreview(page: page) { OfficeHub() }
                    case "profile", "profileDark", "profileLarge", "preferences", "preferencesDark", "preferencesLarge", "preferencesSearch", "preferencesGeneral", "preferencesAbout",
                         "preferencesColors", "preferencesColorsDark":
                        PushedPreview(page: page) { Preferences() }
                    case "projects", "projectsDark": PushedPreview(page: page) { Projects() }
                    case "toolsPinnedStart", "tools", "toolsAvatar", "toolsSearch", "toolsLarge", "toolsDark", "toolsPin", "toolsFull", "toolsFullDark", "toolsReplace", "toolsUnpin",
                         "toolsLibraryClock", "toolsExtensionModel":
                        MainTabs(selected: 2)
                    case "navigationMarks", "navigationMarksDark": NavigationMarks()
                    case "pinnedComputer": MainTabs(selected: Shortcut.computers.tabID)
                    default: MainTabs()
                    }
                }
            }.dynamicTypeSize((page == "largeType" || page.hasSuffix("Large")) ? .accessibility1 : .large)
                .task {
                    var api = Service(URL(string: "https://example.invalid")!)
                    api.sample = Self.sample
                    if page == "usageEmpty" {
                        api.sample = { path in
                            if path.hasPrefix("/haivos/profile/token-usage") {
                                return JSON(["range_start": "2026-01-01", "range_end": "2026-12-31", "days": [Fields]()] as Fields)
                            }
                            return try Self.sample(path)
                        }
                    }
                    if page.hasPrefix("preferences") || page.hasPrefix("profile") {
                        api.sampleWrite = { path, body in
                            guard path == "/haivos/profile" else { throw Failure("未配置的预览请求") }
                            return JSON(body)
                        }
                    }
                    if page.hasPrefix("sidebar") {
                        api.sample = { route in
                            guard route == "/haivos/conversations" else { return try Self.sample(route) }
                            let titles = ["梳理本周发布计划", "拉取最新代码并解决冲突", "运行 iOS 交互预览", "整理客户访谈纪要",
                                          "检查更新说明与版本号", "准备下周的项目演示", "规划周末徒步路线", "预览 SwiftUI 界面",
                                          "对比两份合同的修改", "评估移动端性能", "汇总本月项目进度", "分析用户反馈",
                                          "整理产品需求", "优化首页和侧栏", "核对上线清单", "记录会议结论"]
                            return JSON(titles.enumerated().map { ["id": String($0.offset + 1), "title": $0.element] })
                        }
                    }
                    if page == "haviArrival" {
                        var posted: Date?
                        api.sampleWrite = { route, _ in
                            guard route == "/havi/messages" else { throw Failure("未配置的预览请求") }
                            posted = Date()
                            return JSON(["id": "arrival", "status": "running"])
                        }
                        api.sample = { route in
                            guard route.hasPrefix("/havi/messages?") else { return try Self.sample(route) }
                            guard let posted else { return JSON([Fields]()) }
                            let done = Date().timeIntervalSince(posted) >= 1.6
                            return JSON([["id": "arrival", "status": done ? "completed" : "running",
                                          "content": "周四要验收什么？",
                                          "output": done ? "先检查离线草稿能否恢复，再上传两份附件，最后确认文件预览。" : ""]])
                        }
                    }
                    if page.hasPrefix("flow") { Self.configureFlow(&api, page: page) }
                    api.sampleRelay = { operation in
                        switch operation {
                        case "projects", "conversations", "models":
                            if page == "computerEmpty" && operation != "models" { return JSON([Fields]()) }
                            if page == "computerLongDraft" && operation == "projects" {
                                return JSON([["id": "p", "name": "移动端与跨平台体验设计评审"]])
                            }
                            if page == "computerLarge" && operation == "projects" {
                                return JSON([["id": "p", "name": "移动端"], ["id": "q", "name": "产品研究与跨平台体验设计评审"]])
                            }
                            return try Self.sample("/haivos/" + operation)
                        case "project-branches":
                            let feature = page == "computerLongDraft" ? "feature/sync-offline-drafts-on-ios" : "feature/drafts"
                            return JSON(["is_git": true, "current_branch": "main", "branches": ["main", feature]] as Fields)
                        case "project-document":
                            let bytes = Data("import SwiftUI\n// 电脑会话\nstruct Toolbar {\n    let spacing = 8\n}".utf8)
                            return JSON(["conversation_id": "1", "path": "Views/Toolbar.swift", "offset": 0,
                                         "total": bytes.count, "version": String(repeating: "a", count: 64),
                                         "data_base64": bytes.base64EncodedString()] as Fields)
                        case "snapshot":
                            if page == "activityEmpty" { return JSON(["messages": [Fields](), "run": ["active": false]] as Fields) }
                            return try Self.sample("/bootstrap?preview")
                        case "queue": return try Self.sample("/preview/queue")
                        default: throw Failure("无示例数据")
                        }
                    }
                    session.demo = api
                    session.account = Account(server: api.server, user: "小林", userID: "demo-" + page, token: "preview")
                    if ["avatar", "toolsAvatar"].contains(page), let sample = UIImage(named: "Emblem") {
                        // Opaque to the edges, like a cropped photo from the picker.
                        session.profile.uploaded(sample, url: "/sample?v=1")
                        session.profile.rename("林一")
                    } else if (["picker", "pickerDark"].contains(page) || page.hasPrefix("preferences")),
                        let sample = UIImage(named: "HaviMark") {
                        if !page.hasPrefix("preferences") { session.profile.uploaded(sample, url: "/sample?v=1") }
                        session.profile.rename("林一")
                    }
                    if page.hasPrefix("profile") { session.profile.rename("林一") }
                    if page == "photoGroup" {
                        for id in ["HaviMascot", "Emblem"] {
                            if let image = UIImage(named: id), let data = image.pngData() {
                                let key = AttachmentKey.make(room: Room(channel: .cloud, id: "1"), id: id, pixels: 432)
                                session.attachments.insert(PhotoResource(image: image, bytes: data), key: key as NSString)
                            }
                        }
                    }
                    if page == "directory" { session.togglePin("2") }
                    #if targetEnvironment(simulator)
                    // Each gallery launch has its own fixture, independent of the previous pin test.
                    let initialPins = switch page {
                    case "toolsPinnedStart", "toolsFull", "pinnedComputer", "sidebarPin": Shortcut.computers.rawValue
                    case "toolsLibraryClock": "知识库|定时任务"
                    case "toolsExtensionModel": "扩展|模型"
                    case "toolsUnpin", "toolsReplace", "toolsFullDark", "sidebarFull", "sidebarLarge", "sidebarFullDark": "电脑会话|项目"
                    case "sidebarReplace": "知识库|项目"
                    case "sidebarUnpin": "项目"
                    default: Shortcut.none.rawValue
                    }
                    session.shortcuts = PinnedShortcuts(rawValue: initialPins)
                    #endif
                    ready = true
                    // Slow simulators may still be starting up when a timer fires.
                    // Let the search results and keyboard scenes signal readiness.
                    if ["cardColors", "typedHome", "inputRefold", "home", "homeLarge", "homeOpen", "dark", "homeOpenDark"].contains(page)
                        || ["computer", "computerDark", "computerOpen", "computerOpenDark", "computerLarge", "computerDraft", "computerLongDraft", "computerDraftDark", "computerFocus", "computerDismissed", "computerLoading"].contains(page)
                        || page.hasPrefix("flow") || ["activity", "activityOpen", "activityOpenDark", "activityDark", "activityOpenDiff", "activityEmpty", "activityLarge", "activityApproval", "questions", "questionsDark", "questionsLarge", "questionsPermission", "questionsPermissionDark", "agentOpen", "agent", "agentDark", "richReply", "richReplyDark", "richReplyLarge", "long", "historyStart", "historyAdded", "streamPreview", "quote", "keyboard", "search", "homeKeyboard", "composeDark", "picker", "pickerDark", "send", "sendDark", "sendAccent", "access", "compactDraft", "stopping", "stopExpanded", "emptyExpanded"]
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

        static var questionSamples: [JSON] {
            let first: [Fields] = [
                ["header": "发布范围", "question": "这次更新先开放给哪些用户？", "options": [
                    ["label": "内部测试", "description": "先收集团队反馈，再逐步开放"],
                    ["label": "全部用户", "description": "通过验收后直接推送给所有用户"]]],
                ["header": "验收内容", "question": "上线前需要核对哪些功能？", "multi_select": true,
                 "options": [["label": "离线草稿 (Recommended)"], ["label": "文件预览"]]]
            ]
            let second: [Fields] = [["header": "发布时间", "question": "计划什么时候发布？",
                                     "options": [["label": "周四"], ["label": "周五"]]]]
            return [JSON(["id": "first", "data": ["questions": first]] as Fields),
                    JSON(["id": "second", "questions": second] as Fields)]
        }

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
                        ["message_id": "q", "display_type": "user", "data": ["content": page == "flowStable" ? "Hello" : question]],
                        ["message_id": "a", "display_type": "assistant", "data": ["content": answer]],
                    ]
                    return JSON(["messages": rows, "run": ["active": false]] as Fields)
                }
                return try sample(path)
            }
            api.sampleDelay = ["flowStart", "flowTap"].contains(page) ? 15000 : (["flowStream", "flowMotion"].contains(page) ? 70 : 0)
            if page == "flowStable" { api.sampleDelay = 150 }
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

        private static let sampleTime = Date()

        private static func answer(_ page: String) -> String {
            let weather = """
            北京未来三天会逐渐回暖，出门仍要注意防风。

            | 日期 | 天气 | 气温 |
            | --- | --- | --- |
            | 今天 | 多云转晴 | −12 至 −3°C |
            | 明天 | 晴转多云 | −8 至 −1°C |
            | 后天 | 多云 | −7 至 2°C |

            ~~~answer-ui
            {"v":1,"id":"bj3d","summary":"北京未来三天最高气温从零下 3°C 升至 2°C","widget":{"type":"chart","title":"北京未来三天最高气温","mode":"line","unit":"°C","points":[["今天",-3],["明天",-1],["后天",2]]}}
            ~~~

            来源：[北京天气预报](https://www.weather.com.cn/weather/101010100.shtml)、[中央气象台](https://www.nmc.cn/)

            详细风力可查看[逐小时预报](https://www.weather.com.cn/)，以最新预报为准。 [北京天气预报](https://www.weather.com.cn/weather/101010100.shtml) [中央气象台](https://www.nmc.cn/) [北京市气象局](https://bj.cma.gov.cn/)
            """
            switch page {
            case "answerHaviGDP", "answerHaviGDPDark", "answerHaviGDPLarge":
                return """
                2025 年实际增长 5%，名义增长 4%。

                ~~~answer-ui
                {"v":1,"id":"gdp5","summary":"近五年增长率","widget":{"type":"compare","columns":[{"label":"年份"},{"label":"实际增速","unit":"%"},{"label":"名义增速","unit":"%"},{"label":"平减指数","unit":"%"}],"rows":[["2021",8.4,13.4,4.6],["2022",3,5.1,2],["2023",5.2,4.9,-0.3],["2024",5,4.2,-0.8],["2025",5,4,-1]]}}
                ~~~

                部分年份的初步核算与最终核实数据存在差异。
                **来源：**[中华人民共和国国民经济和社会发展统计公报](https://www.stats.gov.cn/sj/tjgb/)、[国民经济运行情况](https://www.stats.gov.cn/sj/zxfb/)。 [统计公报](https://www.stats.gov.cn/sj/tjgb/) [季度数据](https://data.stats.gov.cn/)
                """
            case "answerCompare":
                return """
                下面列出了三条高铁路线，选择一条就能标记你的偏好。

                ~~~answer-ui
                {"v":1,"id":"route","summary":"三种出行方案","widget":{"type":"compare","columns":[{"label":"目的地"},{"label":"票价","unit":"元"}],"rows":[["杭州",73],["苏州",40],["南京",135]],"select":true,"selected":0,"search":true,"sort":[{"label":"价格从低到高","column":1,"direction":"asc"},{"label":"价格从高到低","column":1,"direction":"desc"}],"budget":{"label":"预算上限","value":180,"min":50,"max":200,"column":1,"unit":"元"}}}
                ~~~
                """
            case "answerCalc":
                return """
                调整人数或人均预算，下面会自动算出总费用。

                ~~~answer-ui
                {"v":1,"id":"cost","summary":"按人数计算总费用","widget":{"type":"calculator","fields":[{"id":"people","label":"出行人数","input":"range","value":3,"min":1,"max":10,"unit":"人"},{"id":"price","label":"人均预算","unit":"元","value":200,"min":0}],"results":[{"label":"总费用","formula":"people * price","unit":"元"}]}}
                ~~~
                """
            case "answerFlow":
                return """
                ~~~answer-ui
                {"v":1,"id":"review","summary":"从提交到发布的流程","widget":{"type":"flow","title":"版本发布流程","nodes":[{"id":"a","kind":"start","label":"提交审核"},{"id":"b","kind":"decision","label":"审核通过？","detail":"确认构建、交互测试与截图均已通过。"},{"id":"c","kind":"end","label":"发布","outcome":"success"}],"edges":[{"from":"a","to":"b"},{"from":"b","to":"a","label":"退回"},{"from":"b","to":"c","label":"通过"}]}}
                ~~~
                """
            case "answerProgram":
                return """
                ~~~answer-ui
                {"v":1,"id":"double","summary":"拖动滑块，查看两倍数值。","widget":{"type":"interactive","title":"倍数演示","html":"<label>原数<input type='range' id='n' min='1' max='10' value='3'></label><output id='out'></output><button id='double'>增加一倍</button>","script":"const factor=changed==='double'?(state.factor||2)*2:2;return {state:{factor},text:{out:'计算结果 '+values.n*factor}}"}}
                ~~~
                """
            default: return weather
            }
        }


        static func sample(_ path: String) throws -> JSON {
            switch path {
            case "/haivos/conversations/1/files/document?path=" + "Views/Toolbar.swift".escaped:
                let code = """
                    import SwiftUI

                    struct Toolbar: View {
                        let spacing = 8

                        var body: some View {
                            HStack(spacing: spacing) {
                                Text("工具栏")
                            }
                        }
                    }
                    """
                return JSON(["path": "Views/Toolbar.swift", "workspace_key": "demo", "version": "1",
                             "newline": "lf", "text": code])
            case "/haivos/conversations":
                if let scene = ProcessInfo.processInfo.environment["GALLERY"], scene.hasPrefix("stackCards") {
                    let stamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-59 * 60))
                    let rows: [Fields] = [
                        ["id": "1", "title": "会话运行失败排查", "updated_at": stamp],
                        ["id": "2", "title": "整理客户访谈纪要", "project_id": "q"],
                        ["id": "3", "title": "检查更新说明与版本号", "project_id": "p", "run_active": true]
                    ]
                    let count = scene == "stackCardsOne" ? 1 : scene == "stackCardsTwo" ? 2 : 3
                    return JSON(Array(rows.prefix(count)))
                }
                if ProcessInfo.processInfo.environment["GALLERY"] == "cardColors" {
                    let stamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-7 * 3600))
                    return JSON([
                        ["id": "1", "title": "Haivos 助手能力与执行方式", "updated_at": stamp] as Fields,
                        ["id": "2", "title": "整理客户访谈纪要", "project_id": "q", "run_active": true],
                        ["id": "3", "title": "检查更新说明与版本号", "project_id": "p"],
                    ])
                }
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
            case "/haivos/profile": return JSON(["display_name": "林一"])
            case "/haivos/profile/token-usage?days=365":
                let activity = ["01-01": 220000, "03-21": 132100, "05-15": 125000, "06-03": 254200,
                                "09-14": 180000, "12-03": 5400, "12-28": 78840, "12-30": 149540, "12-31": 4920]
                let rows: [Fields] = activity.map { ["date": "2026-" + $0.key, "total_tokens": $0.value] }
                return JSON(["total_tokens": 1150000, "prompt_tokens": 1123000, "completion_tokens": 27000,
                             "cache_read_tokens": 750000, "active_days": 9,
                             "range_start": "2026-01-01", "range_end": "2026-12-31", "days": rows] as Fields)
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
                    "default_model": "a",
                    "models": [
                        ["id": "a", "display": "通用助手", "provider": "云端", "default_reasoning_effort": "medium",
                         "supported_reasoning_efforts": [["effort": "medium", "name": "标准"], ["effort": "high", "name": "深入"]]] as Fields,
                        ["id": "b", "display": "代码助手", "provider": "云端"],
                    ]
                ] as Fields)
            case "/remote/devices":
                let scene = ProcessInfo.processInfo.environment["GALLERY"] ?? ""
                if ["computerNoHost", "computerPair"].contains(scene) { return JSON([Fields]()) }
                if scene == "devices" {
                    return JSON([["id": "mac", "name": "MacBook Pro", "online": true] as Fields,
                                 ["id": "pc", "name": "工作室电脑", "online": true],
                                 ["id": "office", "name": "办公室", "online": false]])
                }
                return JSON([["id": "mac", "name": "MacBook Pro", "online": true] as Fields,
                             ["id": "pc", "name": "工作室电脑", "online": false]])
            case "/haivos/knowledge-bases?include_archived=true":
                return JSON([["id": "kb", "name": "产品手册", "wiki_page_count": 12, "raw_file_count": 6] as Fields])
            case "/haivos/loops?include_archived=true":
                return JSON([["id": "schedule", "name": "每周进度汇总", "enabled": true, "next_fire_at": "2027-01-04T09:15:00+08:00"] as Fields,
                             ["id": "next", "name": "整理访谈记录", "enabled": false]])
            case "/haivos/projects": return JSON([["id": "p", "name": "移动端"], ["id": "q", "name": "产品研究"]])
            case "/assistant/bootstrap": return JSON(Fields())
            case "/havi/work-tasks?limit=50":
                return JSON([
                    ["id": "a", "status": "waiting", "content": "确认周末徒步的集合时间",
                     "output": "路线已经整理好，等你确认出发时间后，我再发给同行的朋友。"],
                    ["id": "b", "status": "running", "content": "下周发布提醒", "commitment_id": "reminder",
                     "output": "周四 10:00 检查离线草稿的验收结果，周五上午提醒团队确认版本。"],
                    ["id": "c", "status": "running", "content": "整理本周访谈记录",
                     "output": "已提取四场访谈中的主要问题，正在核对原文并整理优先级。"],
                    ["id": "d", "status": "completed", "content": "汇总三月的差旅费用", "artifact_id": "report",
                     "output": "交通、住宿和餐饮费用已分组，汇总表里标注了还缺发票的两笔支出。"],
                    ["id": "e", "status": "completed", "content": "核对移动端的版本说明",
                     "output": "已核对本次上线的功能和修复记录，补齐需要用户重新登录的说明。"]
                ])
            case "/havi/bootstrap":
                return JSON(
                    [
                        "main_conversation_id": ProcessInfo.processInfo.environment["GALLERY"] == "haviLarge" ? "" : "main",
                        "conversations": [["id": "day", "title": "周末徒步计划", "kind": "topic"]],
                    ] as Fields)
            case "/havi/messages?conversation_id=main&limit=50", "/havi/messages?conversation_id=day&limit=50":
                if let page = ProcessInfo.processInfo.environment["GALLERY"],
                    ["haviWorking", "haviReplyDark", "haviWaiting", "haviWorkingLarge", "haviStatusMotion"].contains(page) {
                    var status = page == "haviWaiting" ? "waiting" : "running"
                    var reply = page == "haviReplyDark" ? "周四要验收两个功能，上午检查离线草稿，下午验证文件预览。" : ""
                    if page == "haviStatusMotion" {
                        let marker = URL.documentsDirectory.appending(path: "motion-start")
                        guard let start = try? marker.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                        else { return JSON([["id": "past", "content": "查看本周安排", "output": "周四是验收日。", "status": "completed"]]) }
                        let elapsed = Date().timeIntervalSince(start)
                        status = elapsed < 2 ? "queued" : elapsed < 10 ? "running" : "completed"
                        if elapsed >= 6 { reply = "周四要验收两个功能，上午检查离线草稿，下午验证文件预览。" }
                    }
                    var rows: [Fields] = []
                    if page == "haviStatusMotion" {
                        rows.append(["id": "past", "content": "查看本周安排", "output": "周四是验收日。", "status": "completed"])
                    }
                    rows.append(["id": "current", "content": "帮我梳理一下验收安排", "sequence": 2,
                                 "status": status, "output": reply])
                    return JSON(rows)
                }
                if let page = ProcessInfo.processInfo.environment["GALLERY"], page.hasPrefix("answerHavi") {
                    if page.hasPrefix("answerHaviGDP") {
                        return JSON([["id": "growth", "content": "近五年的 GDP 增速是多少？", "sequence": 1,
                                      "status": "completed", "output": Self.answer(page)] as Fields])
                    }
                    let items = [["url": "https://www.nmc.cn/", "title": "中央气象台"],
                                 ["url": "https://bj.cma.gov.cn/", "title": "北京市气象局"]]
                    let summary = ["sources": [["scope": "天气预报", "status": "success", "items": items] as Fields]]
                    return JSON([["id": "weather", "content": "北京未来三天天气怎么样？", "sequence": 1,
                                  "status": "completed", "created_at": ISO8601DateFormatter().string(from: Date()),
                                  "output": Self.answer(page), "source_summary": summary] as Fields])
                }
                if ProcessInfo.processInfo.environment["GALLERY"] == "haviHelloDark" {
                    return JSON([["id": "hello", "content": "hello", "sequence": 1, "status": "completed",
                                  "created_at": ISO8601DateFormatter().string(from: Date()), "output": "你好，有什么可以帮助你的？"] as Fields])
                }
                if ProcessInfo.processInfo.environment["GALLERY"]?.hasPrefix("haviThread") == true {
                    let now = Date()
                    let messages: [Fields] = [
                        ["id": "h1", "content": "这周还有哪些事需要跟进？", "sequence": 1, "status": "completed",
                         "created_at": ISO8601DateFormatter().string(from: now.addingTimeInterval(-7200)),
                         "output": "有两项更新需要在本周完成验收，时间都已经排好。\n\n- **离线草稿**：先在断网状态下编辑一条消息，退出会话后重新打开，检查草稿是否保留。恢复网络后，核对消息是否只发送一次。\n- **文件预览**：用实际文档检查浅色和深色模式，重点看长标题和多页文件。切换到大字号后，再确认操作按钮有没有被遮挡。"],
                        ["id": "h2", "content": "", "sequence": 2, "status": "completed",
                         "created_at": ISO8601DateFormatter().string(from: now),
                         "output": "**周四的验收清单**已经整理好了。上午先检查草稿恢复和附件上传，下午再验证文件预览。\n\n我会在 **10:00** 提醒你确认第一轮结果。还有两份文档需要补充，拿到后我会更新清单。\n\n[查看项目说明](https://github.com/FlowingFun/Haivos-iOS)"]
                    ]
                    return JSON(messages)
                }
                return JSON([Fields]())
            case "/havi/updates?conversation_id=main", "/havi/updates?conversation_id=day": return JSON(["items": [Fields]()])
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
                let now = sampleTime
                rows[0]["created_at"] = now.addingTimeInterval(-86).ISO8601Format()
                rows[5]["created_at"] = now.ISO8601Format()
                if ["agent", "agentDark", "agentOpen"].contains(ProcessInfo.processInfo.environment["GALLERY"] ?? "") {
                    rows[2]["data"] = ["tool_name": "Read", "arguments": ["file_path": "项目周报.md"], "result": "完成"] as Fields
                    rows[3]["data"] = ["tool_name": "Read", "arguments": ["file_path": "测试清单.md"], "result": "完成"] as Fields
                    rows.append(["message_id": "end", "display_type": "agent_done", "data": ["execution_time_ms": 18540]])
                    rows[4]["data"] = ["tool_name": "核对版本记录", "status": "failed", "result": "没有找到对应的版本记录"]
                }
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
                if page == "activityOpenDiff" || page == "fileReview" {
                    let lines: [Fields] = [
                        ["type": "context", "new": 3, "text": "struct Toolbar: View {"],
                        ["type": "del", "old": 4, "text": "    let spacing = 4"],
                        ["type": "add", "new": 4, "text": "    let spacing = 8"]
                    ]
                    let later: [Fields] = [
                        ["type": "del", "old": 7, "text": "        HStack {"],
                        ["type": "add", "new": 7, "text": "        HStack(spacing: spacing) {"]
                    ]
                    let diff: Fields = ["file_path": "Views/Toolbar.swift", "additions": 2, "deletions": 2,
                                        "hunks": [["lines": lines], ["lines": later]]]
                    rows = [
                        ["message_id": "a", "display_type": "user", "data": ["content": "调整工具栏按钮间距"]],
                        ["message_id": "hint", "display_type": "commentary", "data": ["content": "正在核对工具栏布局。"]],
                        ["message_id": "b", "display_type": "tool_call", "data": ["tool_name": "更新工具栏", "result": "完成", "diff": diff] as Fields],
                        ["message_id": "c", "display_type": "assistant", "data": ["content": "按钮间距已从 4 点调到 8 点。查看 [工具栏实现](Views/Toolbar.swift#L4-L7)。"]]
                    ]
                }
                if page == "photoGroup" {
                    let images = [["id": "HaviMascot"], ["id": "Emblem"]]
                    rows = [["message_id": "gallery", "display_type": "assistant",
                             "data": ["images": images, "content": "两张图片"] as Fields]]
                }
                if page.hasPrefix("answer") {
                    rows = [["message_id": "r", "display_type": "assistant", "data": ["content": Self.answer(page)]]]
                }
                if page.hasPrefix("richReply") {
                    let question = "比较两次发布的通过率，并给出计算公式。"
                    let response = """
                    ## 测试结果

                    `Haivos` 的通过率由 **90%** 升至 **95%**，提升了 5 个百分点。

                    | 版本 | 通过 | 总数 |
                    | --- | --- | --- |
                    | v1 | 90 | 100 |
                    | v2 | 95 | 100 |

                    `rate` 表示通过率 $p$。

                    $$p = \\frac{n_{pass}}{n_{total}} \\times 100\\%$$

                    ```js
                    const rate = (n, total) => n / total
                    console.log(rate(95, 100))
                    ```
                    """
                    rows = [
                        ["message_id": "q2", "display_type": "user", "data": ["content": question]],
                        ["message_id": "t", "display_type": "tool_call", "data": ["tool_name": "核对测试记录", "result": "完成"]],
                        ["message_id": "r2", "display_type": "assistant", "data": ["content": response]],
                    ]
                }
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
