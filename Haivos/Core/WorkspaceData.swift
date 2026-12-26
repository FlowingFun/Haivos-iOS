import Foundation

extension Room {
    var desk: String { "/haivos/conversations/" + id.escaped }
}

struct SourceFile {
    let path: String
    let key: String
    let version: String
    let reason: String
    let text: String
    let wasCRLF: Bool
    let hadBOM: Bool

    init(_ file: JSON, path: String) throws {
        guard file.path.string == path, let content = file.text.raw as? String else {
            throw Failure("文档与所选文件不符，请刷新目录后重试。")
        }
        self.path = path
        key = try file.workspace_key.required()
        version = try file.version.required()
        reason = file.readonly_reason.string.or(["lf", "crlf"].contains(file.newline.string) ? "" : "不支持编辑这种换行格式。")
        wasCRLF = file.newline.string == "crlf"
        hadBOM = content.hasPrefix("\u{feff}")
        text = String(content.dropFirst(hadBOM ? 1 : 0)).replacingOccurrences(of: "\r\n", with: "\n")
    }
    func save(_ draft: String) throws -> Fields {
        guard reason.isEmpty, !draft.contains("\0") else { throw Failure("无法写入这个文件。") }
        let normalized = draft.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let content =
            (hadBOM ? "\u{feff}" : "")
            + (wasCRLF ? normalized.replacingOccurrences(of: "\n", with: "\r\n") : normalized)
        return ["workspace_key": key, "path": path, "expected_version": version, "text": content]
    }
}

enum FileChange: String, CaseIterable {
    case unstaged, staged, untracked
    var title: String {
        switch self {
        case .unstaged: "未暂存"
        case .staged: "已暂存"
        case .untracked: "未跟踪"
        }
    }
    func contains(_ file: JSON) -> Bool {
        let index = file.index.string.trimmed
        if index == "?" { return self == .untracked }
        switch self {
        case .staged: return !index.isEmpty
        case .unstaged: return !file.worktree.string.trimmed.isEmpty
        case .untracked: return false
        }
    }
}

struct ReviewLine: Identifiable, Sendable {
    let id: Int
    let sign: String
    let content: String
    static func comparison(_ original: String, _ modified: String) async -> [Self]? {
        guard original.utf8.count + modified.utf8.count <= 180_000 else { return nil }
        let a = original.components(separatedBy: "\n")
        let b = modified.components(separatedBy: "\n")
        // Bound worst-case work. Large rewrites still have both complete versions.
        guard a.count + b.count <= 1600, !Task.isCancelled else { return nil }
        let diff = b.difference(from: a)
        let removed = Set(
            diff.removals.compactMap { change -> Int? in
                if case .remove(let i, _, _) = change { return i }
                return nil
            })
        let added = Set(
            diff.insertions.compactMap { change -> Int? in
                if case .insert(let j, _, _) = change { return j }
                return nil
            })
        var output = [Self]()
        var i = 0
        var j = 0
        while i < a.count || j < b.count {
            if removed.contains(i) {
                output.append(Self(id: output.count, sign: "−", content: a[i]))
                i += 1
            } else if added.contains(j) {
                output.append(Self(id: output.count, sign: "+", content: b[j]))
                j += 1
            } else {
                guard i < a.count, j < b.count else { return nil }
                output.append(Self(id: output.count, sign: " ", content: a[i]))
                i += 1
                j += 1
            }
        }
        return output
    }
}
