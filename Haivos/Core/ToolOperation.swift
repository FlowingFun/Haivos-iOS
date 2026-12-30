import Foundation

// Desktop ad6f35e, web/src/lib/{toolIcon,toolLabel,executionToolSummary}.
// Keep display metadata separate from the command and its original output.
struct ToolOperation {
    enum Icon: String {
        case edit = "Pencil", terminal = "Terminal", read = "BookOpenText", search = "Search"
        case question = "MessageCircleQuestion", browser = "Globe", computer = "Monitor"
        case subagent = "Bot", tool = "Wrench"
    }
    enum Family { case tools, isolated, computer, agents }

    let icon: Icon
    private(set) var detail: String
    let summaryTitle: String
    let paths: [String]
    let family: Family
    let shell: String
    var outputID = ""
    let task: String
    let parent: String
    let description: String
    private(set) var target = ""
    private(set) var app = ""
    private var action = ""
    private var batch = [String]()
    var appLabel: String {
        icon == .browser ? (target.hasPrefix("chrome:") ? "Chrome" : "内置浏览器") : app.or("电脑")
    }

    init(_ name: String, _ args: JSON, subagent: Bool = false) {
        let action = args.action.string
        let path = args.file_path.string
        let command = args.command.string
        let file = (path as NSString).lastPathComponent.or("文件")
        let edits = Set(args.edits.items.map { $0.file_path.string }.filter { !$0.isEmpty })
        let skillFile = args.path.string.trimmed
        parent = subagent ? args.parent_call_id.string : ""
        description = name == "Bash" && (action == "run" || action.isEmpty) ? args.description.string.trimmed : ""
        shell = name == "Bash" && ["read_output", "output"].contains(action) ? args.shell_id.string : ""
        task = action == "run" ? args.goal.string.trimmed : ""
        family = subagent ? .agents : ["AskUser", "RequestPermissions"].contains(name) ? .isolated
            : ["Computer", "Browser"].contains(name) ? .computer : .tools
        if name == "Edit" { paths = Array(edits) }
        else if name == "Skill" { paths = [args.skill_name.string + "/" + skillFile] }
        else { paths = path.isEmpty ? [] : [path] }

        func quote(_ value: String, _ limit: Int = 96) -> String {
            guard !value.isEmpty else { return "" }
            let text = value.count > limit ? String(value.prefix(limit)) + "…" : value
            return " \"\(text)\""
        }
        func search(_ title: String, _ filter: String) -> String {
            [title, filter.trimmed, args.path.string.trimmed].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if subagent {
            icon = .subagent
            detail = name.trimmed.or(args.agent_id.string.lowercased() == "explore" ? "探索代码" : "运行子 Agent")
            summaryTitle = detail
            return
        }
        var symbol: Icon = .tool
        let label: String
        var summary: String?
        switch name {
        case "Read":
            symbol = .read
            label = "读取 " + file
            summary = "读取文件"
        case "Write":
            symbol = .edit
            label = "写入 " + file
            summary = "编辑文件"
        case "Edit":
            symbol = .edit
            if edits.count > 1 { label = "编辑 \(edits.count) 个文件" }
            else if let one = edits.first { label = "编辑 " + (one as NSString).lastPathComponent }
            else { label = "编辑文件" }
            summary = "编辑文件"
        case "Glob":
            symbol = .search
            label = search("查找文件", args.pattern.string)
            summary = "查找文件"
        case "Grep":
            symbol = .search
            let pattern = args.pattern.string
            let han = pattern.contains("[一-龥]") || pattern.contains("[一-鿿]") ||
                ["\\p{Han}", "\\p{Script=Han}", "\\p{sc=Han}"].contains { pattern.hasPrefix($0) }
            label = search(han ? "搜索中文文案" : "搜索文件内容", args.glob.string)
            summary = "执行搜索"
        case "Bash":
            symbol = .terminal
            switch action {
            case "project":
                label = "识别项目环境" + quote(args.directory.string)
                summary = "识别项目环境"
            case "service_status": label = "检查开发服务"
            case "verification": label = "核对验证记录"
            case "start_service", "restart_service":
                let title = action == "start_service" ? "启动开发服务" : "重启开发服务"
                label = title + quote(args.name.string, 48) + quote(command, 120)
                summary = title
            case "read_output", "output": label = "查看命令输出"
            case "stop": label = "终止命令"
            default:
                let searching = Self.isSearch(command)
                if searching { symbol = .search }
                label = args.description.string.or((searching ? "搜索" : "运行命令") + quote(command, 80))
                summary = searching ? "执行搜索" : "运行命令"
            }
        case "WebSearch":
            symbol = .search
            label = "搜索" + quote(args.query.string)
            summary = "执行搜索"
        case "ExtensionSearch", "ToolSearch":
            symbol = .search
            let title = name == "ToolSearch" || args.kind.string == "tool" ? "查找工具" : "查找扩展"
            label = title + quote(args.query.string)
            summary = title
        case "MCPCall":
            label = "调用 MCP 工具" + quote(args.name.string)
            summary = "调用 MCP 工具"
        case "RunSubagent":
            let count = args.agents.items.count
            label = action == "apply" ? "应用 Worker 变更" : count > 1 ? "运行 \(count) 个子Agent" : "运行子Agent"
            summary = action == "apply" ? label : "运行子Agent"
        case "Browser":
            self.action = action
            target = args.tab_id.string.or(args.target.string)
            symbol = .browser
            if action == "set_checked" {
                label = args.checked.raw as? Bool == false ? "取消勾选网页选项" : "勾选网页选项"
            } else {
                label = Self.browser[action] ?? "操作浏览器"
            }
        case "Computer":
            self.action = action
            if action == "batch" { batch = args.steps.items.map { $0.action.string } }
            target = args.bundle_id.string.or(args.target.string)
            symbol = .computer
            label = Self.computer[action] ?? "操作窗口"
        case "Skill":
            if args.query.raw is String { label = "查找技能" }
            else if !skillFile.isEmpty {
                label = "读取技能文件 " + skillFile
                summary = "读取技能文件"
            } else {
                label = ("加载技能 " + args.skill_name.string).trimmed
                summary = "加载技能"
            }
        case "AskUser":
            symbol = .question
            label = "询问用户"
        case "RequestPermissions": label = "申请本机路径读取权限"
        case "Plan": label = action == "update_task" ? "更新任务" : "制定计划"
        case "Extension":
            let noun = args.kind.string == "skill" ? "技能" : args.kind.string == "mcp" ? "MCP 服务" : "插件"
            label = (Self.extensions[action] ?? "管理") + noun
        default:
            if let labels = Self.management[name] { label = labels[action] ?? labels[""] ?? name }
            else { label = name; summary = "调用其他工具" }
        }
        icon = symbol
        detail = label
        summaryTitle = summary ?? label
    }

    // Keep only application identity and action names. Window contents, typed
    // values and element titles never become part of the activity header.
    mutating func receive(_ data: JSON) {
        outputID = data.output_ref.output_id.string
        guard family == .computer else { return }
        let result: JSON
        if let string = data.result.raw as? String {
            guard let object = try? JSON(data: Data(string.utf8)) else { return }
            result = object
        } else { result = data.result }
        if icon == .browser {
            let received = result.tab.id.or(result.target.string)
            if action == "claim_chrome" && target.hasPrefix("chrome-candidate:") {
                target = received.hasPrefix("chrome:") ? received : ""
            } else if !received.isEmpty {
                target = target.isEmpty || target == received ? received : ""
            }
            return
        }
        let appInfo = action == "run" ? result.observation.app : result.app
        var ids = Set([target, appInfo.bundle_id.string])
        if action == "run" { ids.formUnion([result.target.string, result.bundle_id.string]) }
        ids.remove("")
        target = ids.count == 1 ? ids.first ?? "" : ""
        if !target.isEmpty && appInfo.display_name.string != target {
            app = appInfo.display_name.string.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        if action == "run", let count = result.actions_sent.raw as? Int, count > 0 {
            let actions = result.history.items.map { $0.action.string }
                .filter { ["open", "raise", "click", "type", "press", "scroll"].contains($0) }
            if count == actions.count, let summary = Self.describe(actions) { detail = "已发送：" + summary }
            else { detail = "已发送 \(count) 次操作" }
        } else if action == "batch", let count = result.completed_steps.raw as? Int, (1...6).contains(count),
                  !Line.failedStep(data), result.failed_step.missing {
            if count == batch.count, let summary = Self.describe(batch) { detail = summary }
            else if count >= 2 { detail = "完成 \(count - 1) 次操作，查看窗口内容" }
        }
    }

    private static func describe(_ actions: [String]) -> String? {
        var runs: [(String, Int)] = []
        for action in actions {
            guard let name = computer[action] else { return nil }
            if runs.last?.0 == name { runs[runs.count - 1].1 += 1 }
            else { runs.append((name, 1)) }
        }
        return runs.map { $1 > 1 ? "\($0) \($1) 次" : $0 }.joined(separator: "，")
    }

    private static let browser = [
        "run": "执行网页任务", "list": "查看浏览器标签页", "list_chrome_tabs": "查找 Chrome 标签页",
        "claim_chrome": "接管 Chrome 标签页", "open": "打开网页", "navigate": "跳转网页",
        "back": "网页后退", "forward": "网页前进", "reload": "刷新网页", "read": "读取网页",
        "wait": "等待网页登录或用户操作", "screenshot": "截取网页画面", "console": "查看网页控制台",
        "click": "点击网页元素", "type": "填写网页输入框", "press": "按下网页按键", "scroll": "滚动网页",
        "select": "选择网页下拉选项", "hover": "悬停网页元素", "webmcp_list": "查看网页可用工具",
        "webmcp_describe": "查看网页工具说明", "webmcp_call": "调用网页工具"
    ]
    private static let computer = [
        "status": "检查操作权限", "list": "查找可用应用", "open": "打开应用", "read": "查看窗口内容",
        "raise": "将窗口切到前台", "screenshot": "截取窗口画面", "click": "点击控件", "type": "填写文本",
        "press": "发送按键", "scroll": "滚动页面", "batch": "操作窗口", "run": "自动操作窗口"
    ]
    private static let extensions = [
        "list": "查看", "inspect": "检查", "detail": "查看", "install": "安装", "uninstall": "卸载",
        "update": "更新", "enable": "启用", "disable": "停用", "configure": "配置", "retry": "重试", "cancel": "取消检查"
    ]
    private static let management = [
        "Project": ["": "管理项目", "list": "查看项目", "rename": "重命名项目"],
        "Conversation": ["": "管理会话", "list": "查看会话", "rename": "重命名会话", "preview_delete": "预览删除会话", "delete": "删除会话"],
        "Loop": ["": "管理定时任务", "list": "查看定时任务", "get": "查看定时任务详情", "create": "创建定时任务",
                 "update": "更新定时任务", "enable": "启用定时任务", "disable": "停用定时任务", "archive": "归档定时任务",
                 "run": "运行定时任务", "list_runs": "查看运行记录", "get_run": "查看运行详情"],
        "Goal": ["": "管理当前目标", "get": "查看当前目标", "complete": "报告目标已完成", "blocked": "报告目标暂时无法继续"],
        "Memory": ["": "管理记忆", "read": "读取记忆", "write": "写入记忆", "delete": "删除记忆"]
    ]

    // Presentation only. Respect shell quoting so an argument containing a pipe
    // does not turn a read into a search or a mixed command into a pure search.
    private static func isSearch(_ command: String) -> Bool {
        var words = [String](), word = ""
        var quote: Character?
        var escape = false, search = false
        func flushWord() {
            if !word.isEmpty { words.append(word); word = "" }
        }
        func segment() -> Bool {
            flushWord()
            defer { words.removeAll(keepingCapacity: true) }
            var index = 0
            while index < words.count {
                let name = (words[index] as NSString).lastPathComponent
                if name == "xargs" {
                    index += 1
                    while index < words.count && words[index].hasPrefix("-") {
                        let flag = words[index]
                        index += 1
                        if ["-n", "-P", "-L", "-s", "-E", "-I", "-d", "--max-args", "--max-procs", "--max-lines",
                            "--max-chars", "--eof", "--replace", "--delimiter"].contains(flag) { index += 1 }
                    }
                    continue
                }
                if ["find", "grep", "rg", "ag", "ack", "locate", "which", "whereis"].contains(name) {
                    search = true
                    return true
                }
                return ["cat", "head", "tail", "wc", "stat", "file", "strings", "jq", "cut", "sort", "uniq",
                        "tr", "ls", "tree", "du", "echo", "printf", "true", "false", ":"].contains(name)
            }
            return words.isEmpty
        }
        for char in command {
            if escape { word.append(char); escape = false }
            else if char == "\\" && quote != "'" { escape = true }
            else if let inside = quote {
                if char == inside { quote = nil } else { word.append(char) }
            } else if char == "'" || char == "\"" { quote = char }
            else if char.isWhitespace { flushWord() }
            else if "|&;".contains(char) {
                if !segment() { return false }
            } else { word.append(char) }
        }
        return segment() && search
    }

    static func summary(_ lines: ArraySlice<Line>) -> String {
        guard let last = lines.last else { return "" }
        if last.operation?.family == .agents && lines.count > 1 {
            let running = lines.filter(\.running).count
            let failed = lines.filter(\.failed).count
            var parts = ["并行子任务 · \(lines.count - running - failed)/\(lines.count) 已完成"]
            if running > 0 { parts.append("\(running) 运行中") }
            if failed > 0 { parts.append("\(failed) 失败") }
            return parts.joined(separator: " · ")
        }
        if let running = lines.last(where: \.running) { return running.operation?.detail ?? running.tool }
        if lines.count == 1 { return last.operation?.detail ?? last.tool }
        let operations = lines.map { $0.operation ?? ToolOperation($0.tool, JSON()) }
        let groups = Dictionary(grouping: operations, by: \.summaryTitle)
        let order = ["编辑文件", "读取文件", "运行命令", "查看命令输出", "执行搜索", "终止命令", "查找文件",
                     "查找技能", "加载技能", "读取技能文件", "询问用户"]
        var seen = Set<String>()
        let titles = order + operations.map(\.summaryTitle).filter { $0 != "调用其他工具" } + ["调用其他工具"]
        return titles.compactMap { kind -> String? in
            guard seen.insert(kind).inserted, let group = groups[kind] else { return nil }
            let count = group.count
            switch kind {
            case "读取文件", "编辑文件", "读取技能文件":
                let files = Set(group.flatMap(\.paths)).count
                guard files > 1 else { return kind }
                return "\(kind.prefix(2)) \(files) 个" + (kind == "读取技能文件" ? "技能文件" : "文件")
            case "运行命令": return count > 1 ? "运行多个命令" : kind
            case "执行搜索": return count > 1 ? "搜索 \(count) 次" : kind
            case "查看命令输出", "终止命令", "查找技能": return kind
            case "调用其他工具": return count > 1 ? "调用 \(count) 个其他工具" : kind
            default: return count > 1 ? "\(kind) \(count) 次" : kind
            }
        }.joined(separator: "、")
    }

    static func rowLabels(_ lines: ArraySlice<Line>) -> [String: String] {
        var descriptions = [String: String]()
        var reads = [String: Set<String>]()
        var labels = [String: String]()
        for step in lines {
            guard let op = step.operation else { continue }
            if op.icon == .read, let path = op.paths.first { reads[op.detail, default: []].insert(path) }
            if !op.outputID.isEmpty && !op.description.isEmpty { descriptions[op.outputID] = op.description }
            if !op.shell.isEmpty, let title = descriptions[op.shell] { labels[step.id] = "查看输出 · " + title }
        }
        for step in lines {
            guard let op = step.operation, op.icon == .read, (reads[op.detail]?.count ?? 0) > 1,
                  let path = op.paths.first else { continue }
            labels[step.id] = "读取 " + path
        }
        return labels
    }
}

// Keep interaction boundaries intact. A browser or app task can span
// successive observations interleaved with progress text and ordinary tools.
struct ProcessSegment: Identifiable {
    let id: String
    var steps: [Line]
    var task = ""
    var outcome = ""
    var family: ToolOperation.Family? { steps.first?.operation?.family }

    static func group(_ lines: ArraySlice<Line>) -> [ProcessSegment] {
        var groups = [ProcessSegment]()
        var computer: Int?
        var commentary = ""
        for line in lines {
            let op = line.operation
            if line.tool.isEmpty {
                commentary = line.text
                if let last = groups.indices.last, groups[last].family == .computer,
                   let first = line.text.trimmed.split(whereSeparator: { "。！？\n，,".contains($0) }).first,
                   first.range(of: #"^我?已经?(核对|检查|确认|查到|找到|查看|完成|打开|获取|验证|更新|保存)"#,
                               options: .regularExpression) != nil {
                    groups[last].outcome = String(first)
                }
                groups.append(ProcessSegment(id: line.id, steps: [line]))
                continue
            }
            defer { commentary = "" }
            let family = op?.family ?? .tools
            if family == .computer {
                let goal = op?.task.or(commentary) ?? commentary
                if let index = computer {
                    groups[index].steps.append(line)
                    if !goal.isEmpty { groups[index].task = goal }
                    groups[index].outcome = ""
                    if index != groups.count - 1, op?.target.isEmpty == false {
                        let merged = groups.remove(at: index)
                        computer = groups.count
                        groups.append(merged)
                    }
                } else {
                    computer = groups.count
                    groups.append(ProcessSegment(id: line.id, steps: [line], task: goal))
                }
                continue
            }
            if family != .tools { computer = nil }
            if let last = groups.indices.last, let previous = groups[last].steps.last, !previous.tool.isEmpty,
               (previous.operation?.family ?? .tools) == family,
               family == .tools || (family == .agents && op?.parent.isEmpty == false && previous.operation?.parent == op?.parent) {
                groups[last].steps.append(line)
            } else {
                groups.append(ProcessSegment(id: line.id, steps: [line]))
            }
        }
        return groups
    }

    func computerTitle(active: Bool) -> String {
        let text = active ? task : outcome.or(task)
        let line = text.split(whereSeparator: { "。！？\n".contains($0) }).last(where: { !String($0).trimmed.isEmpty })
        let title = String(line ?? "").trimmed
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            .filter { !"*`#".contains($0) }
            .replacingOccurrences(of: #"^(我(会|来|将|再|先|要|这就)?|接下来[，,]?|正在)\s*"#, with: "", options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let fallback = steps.last?.operation?.icon == .browser ? "查看网页内容" : "查看应用内容"
        return title.count > 64 ? String(title.prefix(63)) + "…" : title.or(fallback)
    }
}
