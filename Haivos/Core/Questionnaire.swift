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

    var needsPermission: Bool { self.type.string == "permission_request" || self.kind.string == "permission" }
}

struct AnswerDraft {
    var page = 0
    private(set) var choices = [String: [String]]()
    private(set) var notes = [String: String]()

    mutating func toggle(_ label: String, for prompt: JSON) {
        let key = prompt.question.string
        if choices[key]?.contains(label) == true {
            choices[key]?.removeAll { $0 == label }
        } else if prompt.multi_select.flag {
            choices[key, default: []].append(label)
        } else {
            choices[key] = [label]
            notes[key] = nil
        }
    }

    mutating func write(_ note: String, for prompt: JSON) {
        let key = prompt.question.string
        notes[key] = note
        if !prompt.multi_select.flag && !note.trimmed.isEmpty { choices[key] = nil }
    }

    func answers(for prompts: [JSON]) -> Fields {
        var result = Fields()
        for prompt in prompts {
            let key = prompt.question.string
            let note = notes[key, default: ""].trimmed
            var values = choices[key, default: []]
            if !note.isEmpty && !values.contains(note) { values.append(note) }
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
