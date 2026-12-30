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
