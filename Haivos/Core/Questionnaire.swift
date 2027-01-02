import Foundation

extension JSON {
    var decisionID: String {
        let call = self.data.call_id.string
        return call.isEmpty ? "attention:\(id):\(self.version.number)" : "call:\(self.run_id.string):\(call)"
    }

    var prompts: [JSON] {
        // The live event wraps the same fields that Havi returns at the root.
        let nested = self.data.questions.items
        return nested.isEmpty ? self.questions.items : nested
    }

    var presentedOption: (title: String, recommended: Bool) {
        let label = self.label.string
        let suffix = " (Recommended)"
        guard label.hasSuffix(suffix), label.count > suffix.count else { return (label, false) }
        return (String(label.dropLast(suffix.count)), true)
    }

    var needsPermission: Bool { self.type.string == "permission_request" || self.kind.string == "permission" }
}

struct AnswerDraft {
    var page = 0
    private(set) var choices = [String: [String]]()
    private(set) var notes = [String: String]()

    private(set) var other = Set<String>()

    mutating func toggleOther(for prompt: JSON) {
        let key = prompt.question.string
        if other.remove(key) == nil {
            other.insert(key)
            if !prompt.multi_select.flag { choices[key] = nil }
        }
    }

    mutating func toggle(_ label: String, for prompt: JSON) {
        let key = prompt.question.string
        if !prompt.multi_select.flag {
            choices[key] = [label]
            other.remove(key)
        } else if choices[key]?.contains(label) == true {
            choices[key]?.removeAll { $0 == label }
        } else {
            choices[key, default: []].append(label)
        }
    }

    mutating func write(_ note: String, for prompt: JSON) {
        let key = prompt.question.string
        other.insert(key)
        notes[key] = note
        if !prompt.multi_select.flag && !note.trimmed.isEmpty { choices[key] = nil }
    }

    func answers(for prompts: [JSON]) -> Fields {
        var result = Fields()
        for prompt in prompts {
            let key = prompt.question.string
            let note = notes[key, default: ""].trimmed
            var values = choices[key, default: []]
            if other.contains(key) && !note.isEmpty && !values.contains(note) { values.append(note) }
            if let last = values.last { result[key] = prompt.multi_select.flag ? values as Any : last }
        }
        return result
    }
}

// Match PermissionPanel's scope exclusions. Havi has a separate task-only API.
enum ApprovalChoice: String {
    case once = "allow_once", session = "allow_always", task = "allow_task", deny

    var title: String {
        switch self {
        case .once: "是，仅本次允许"
        case .session: "是，本会话不再询问此操作"
        case .task: "是，本次任务内不再询问"
        case .deny: "否，不执行"
        }
    }

    static func options(_ item: JSON, cloud: Bool) -> [Self] {
        let single: [Self] = [.once, .deny]
        if item.kind.string == "permission" {
            return item.approval.allow_task.flag ? [.once, .task, .deny] : single
        }
        let data = item.data
        let tool = data.tool_name.string
        let args = data.arguments
        let action = args.action.string
        guard item.type.string == "permission_request", !tool.isEmpty, !data.call_id.string.isEmpty,
              !data.call_id.string.hasPrefix("external:"), tool != "Extension", tool != "Loop" else { return single }
        switch tool {
        case "Browser" where action == "webmcp_call" || (cloud && action.isEmpty): return single
        case "Computer" where action == "batch" || action.isEmpty: return single
        case "Conversation" where action == "delete" || action.isEmpty: return single
        case "RequestPermissions" where cloud || args.grant_scope.string == "next_bash" || args.missing: return single
        default: return [.once, .session, .deny]
        }
    }
}

// Describe the request independently of the permissions the server offers.
// The original arguments remain available for review, including unknown fields.
struct ApprovalReview {
    let title: String
    let reason: String
    let detail: String
    let showArguments: Bool
    let deletesData: Bool

    init(_ info: JSON) {
        let args = info.arguments
        let tool = info.tool_name.string
        let reviewed = args.reviewed
        deletesData = tool == "Extension" && reviewed.delete_data.flag
        var fields = [String]()
        var keys = Set<String>()
        func add(_ key: String, _ label: String = "") {
            let value = args[dynamicMember: key].string
            if !value.isEmpty {
                fields.append(label.isEmpty ? value : label + "  " + value)
                keys.insert(key)
            }
        }
        switch tool {
        case "Bash":
            title = "是否运行以下命令？"
            add("command")
            add("cwd", "工作目录")
        case "Read", "Write", "Edit":
            title = tool == "Read" ? "是否读取以下文件？" : "是否修改以下文件？"
            add("file_path")
            for edit in args.edits.items {
                let path = edit.file_path.string
                if !path.isEmpty && !fields.contains(path) { fields.append(path) }
            }
        case "Glob", "Grep":
            title = "是否搜索以下内容？"
            add("pattern")
            add("path", "路径")
        case "WebSearch":
            title = "是否搜索以下内容？"
            add("query")
        case "RequestPermissions":
            title = "是否允许读取以下本机路径？"
            let paths = args.read_paths.items.map(\.string)
            if !paths.isEmpty && paths.allSatisfy({ !$0.isEmpty }) {
                fields += paths
                keys.insert("read_paths")
            }
        case "Computer":
            title = "是否在以下 macOS 应用执行操作？"
        case "Browser" where args.action.string == "webmcp_call":
            title = "是否调用以下网页工具？"
            add("webmcp_origin", "网站")
            add("webmcp_url", "页面")
            add("webmcp_name", "网页工具")
            if !args.tool_arguments.missing { fields.append(args.tool_arguments.pretty) }
        case "Extension":
            if args.action.string == "install", args.kind.string == "skill" { title = "是否将以下技能安装到 Haivos？" }
            else if args.action.string == "install", args.kind.string == "mcp" { title = "是否接入以下 MCP 服务？" }
            else { title = "是否执行以下扩展操作？" }
            let plugin = reviewed.replacement.missing ? reviewed.plugin : reviewed.replacement
            let origin = plugin.source.missing ? reviewed.origin : plugin.source
            let version = plugin.version.string
            let versions = [reviewed.current.version.string, version].filter { !$0.isEmpty }
            fields = [plugin.display_name.string.or(plugin.plugin_id.string).or(reviewed.skill.name.string).or(reviewed.name.string),
                      versions.joined(separator: " → "), origin.repo.string.or(origin.source_path.string).or(origin.path.string),
                      reviewed.connection.endpoint.string, reviewed.connection.command.string].filter { !$0.isEmpty }
        default:
            title = tool.isEmpty ? "是否执行以下操作？" : "确认操作 · " + tool
        }
        detail = fields.joined(separator: "\n")
        showArguments = !args.missing && (fields.isEmpty || (args.raw as? Fields)?.count != keys.count)
        let text = info.reason.string.trimmed
        let translations = [
            ("reading outside the workspace requires approval:", "读取工作区外文件需要你的确认"),
            ("allow sandbox read access to:", "需要临时允许读取这些本机路径"),
            ("command needs sandbox read access to:", "命令需要临时读取这些本机路径"),
            ("command looks dangerous and needs approval:", "命令可能存在风险，请核对后再决定")
        ]
        if let (prefix, message) = translations.first(where: { text.hasPrefix($0.0) }) {
            let suffix = String(text.dropFirst(prefix.count)).trimmed
            reason = suffix.isEmpty || fields.contains(suffix) ? message : message + "\n" + suffix
        } else if text == "native application interaction may change application data" {
            reason = "该操作可能修改应用数据，请核对应用和操作内容"
        } else if text == "allow extra sandbox permissions" {
            reason = "需要额外的沙箱权限"
        } else if fields.contains(text) || ["running commands requires approval in this mode",
                  "editing files requires approval in this mode", "批准本次扩展变更"].contains(text) {
            reason = ""
        } else {
            reason = text
        }
    }
}
