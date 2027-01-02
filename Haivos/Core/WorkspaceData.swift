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
    var number = 0

    static func recorded(_ hunks: [JSON]) -> [Self] {
        var rows = [Self]()
        for hunk in hunks {
            let lines = hunk.lines.items
            guard !lines.isEmpty else { continue }
            if !rows.isEmpty { rows.append(Self(id: rows.count, sign: "⋯", content: "")) }
            for item in lines {
                let deleted = item.type.string == "del"
                rows.append(Self(id: rows.count, sign: deleted ? "−" : item.type.string == "add" ? "+" : " ",
                                 content: item.text.string, number: deleted ? item.old.number : item.new.number))
            }
        }
        return rows
    }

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
                output.append(Self(id: output.count, sign: "−", content: a[i], number: i + 1))
                i += 1
            } else if added.contains(j) {
                output.append(Self(id: output.count, sign: "+", content: b[j], number: j + 1))
                j += 1
            } else {
                guard i < a.count, j < b.count else { return nil }
                output.append(Self(id: output.count, sign: " ", content: a[i], number: i + 1))
                i += 1
                j += 1
            }
        }
        return output
    }
}

// A user mutation supersedes an older read. A timer must never supersede
// the mutation or publish a stale list while that mutation is in flight.
struct ProjectRequests {
    private var generation = 0
    private var writing = false
    private(set) var busy = false

    mutating func begin(write: Bool) -> Int? {
        guard !writing else { return nil }
        generation += 1
        writing = write
        busy = true
        return generation
    }

    func current(_ ticket: Int) -> Bool { ticket == generation && busy }

    mutating func finish(_ ticket: Int) {
        guard current(ticket) else { return }
        busy = false
        writing = false
    }
}

// A branch belongs to the computer's shared checkout, not the new chat.
// Only an explicit confirmation can perform a switch. Re-read the branch
// before creation so a stale selection cannot silently target another one.
struct ComputerBranches {
    let project: String
    let git: Bool
    let current: String
    let names: [String]

    init(project: String, data: JSON) throws {
        guard !project.isEmpty, data.is_git.raw is Bool else { throw Failure("无法读取项目分支。") }
        self.project = project
        git = data.is_git.flag
        current = data.current_branch.string
        var seen = Set<String>()
        names = data.branches.items.compactMap { item in
            let name = item.string
            guard !name.isEmpty, !name.hasPrefix("-"), seen.insert(name).inserted else { return nil }
            return name
        }
    }

    static func read(_ service: Service, host: String, project: String) async throws -> Self {
        let result = try await service.relay(host, "project-branches", ["project_id": project])
        return try Self(project: project, data: result)
    }

    func check(_ target: String) throws -> Bool {
        if target == current { return false }
        guard git, names.contains(target) else { throw Failure("分支已变化，请重新选择。") }
        return true
    }

    func confirmSwitch(_ target: String, service: Service, host: String) async throws {
        guard try check(target) else { return }
        let value = try await service.relay(host, "switch-project-branch",
            ["project_id": project, "branch": target, "confirm_commit": true])
        guard value.current_branch.string == target else { throw Failure("没有确认切换结果，请核对电脑上的分支。") }
    }
}

// A lost response must not turn the next tap into a second remote write.
struct RemoteCreation {
    enum Kind {
        case conversation(project: String)
        case project(name: String)
    }

    let host: String
    let kind: Kind
    let requestID: String
    let conversationID: String
    private let restored: Bool

    init(host: String, kind: Kind) {
        self.host = host
        self.kind = kind
        requestID = identifier()
        conversationID = identifier()
        restored = false
    }

    // Recovery only needs the receipt and destination. Do not store names,
    // credentials, message contents or a replayable POST body.
    struct Receipt: Codable {
        let requestID: String
        let project: String?
    }

    var receipt: Receipt {
        switch kind {
        case .conversation(let project): Receipt(requestID: requestID, project: project)
        case .project: Receipt(requestID: requestID, project: nil)
        }
    }

    init(host: String, receipt: Receipt) {
        self.host = host
        requestID = receipt.requestID
        conversationID = ""
        restored = true
        if let project = receipt.project { kind = .conversation(project: project) }
        else { kind = .project(name: "") }
    }

    var title: String {
        switch kind {
        case .conversation: "新建会话"
        case .project: "新建项目"
        }
    }

    func perform(_ service: Service, recover: Bool) async throws -> String {
        let operation: String
        let payload: Fields
        switch kind {
        case .project(let name):
            operation = "create-project"
            payload = ["name": name]
        case .conversation(let project):
            operation = "create-conversation"
            payload = ["project_id": project.isEmpty ? NSNull() : project as Any,
                       "client_conversation_id": conversationID]
        }
        let response = try await service.relay(host, operation, payload, requestID: requestID, recover: recover || restored)
        return try response[dynamicMember: "id"].required()
    }
}

struct DeviceWrites {
    private var pending = [String: RemoteCreation]()
    private var running = Set<String>()
    private let file: URL?
    private(set) var storageError = ""

    static func location(_ account: Account) -> URL {
        var folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DeviceReceipts", isDirectory: true)
        let identity = account.server.absoluteString + "\n" + account.userID.or(account.user)
        var key = identity.utf8.map { String(format: "%02x", $0) }.joined()[...]
        while key.count > 200 {
            folder.appendPathComponent("part-" + key.prefix(200), isDirectory: true)
            key = key.dropFirst(200)
        }
        return folder.appendingPathComponent(String(key) + ".json")
    }

    init(file: URL? = nil) {
        self.file = file
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let receipts = try JSONDecoder().decode([String: RemoteCreation.Receipt].self, from: Data(contentsOf: file))
            for (host, receipt) in receipts where !host.isEmpty && !receipt.requestID.isEmpty {
                pending[host] = RemoteCreation(host: host, receipt: receipt)
            }
        } catch {
            storageError = "无法读取上次操作的回执，请先在电脑上核对结果。"
        }
    }

    @discardableResult private mutating func persist() -> Bool {
        guard let file else { return true }
        do {
            let manager = FileManager.default
            if pending.isEmpty {
                if manager.fileExists(atPath: file.path) { try manager.removeItem(at: file) }
            } else {
                try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(pending.mapValues(\.receipt))
                try data.write(to: file, options: [.atomic, .completeFileProtection])
            }
            storageError = ""
            return true
        } catch {
            storageError = "回执未能保存，重启后请先在电脑上核对结果。"
            return false
        }
    }

    mutating func clear() {
        pending.removeAll()
        running.removeAll()
        persist()
    }

    func operation(_ host: String) -> RemoteCreation? { pending[host] }
    func busy(_ host: String) -> Bool { running.contains(host) }

    mutating func begin(_ operation: RemoteCreation) -> Bool {
        guard !operation.host.isEmpty, pending[operation.host] == nil else { return false }
        pending[operation.host] = operation
        guard persist() else {
            pending[operation.host] = nil
            storageError = "无法保存回执，未发送创建请求。请检查本机存储后重试。"
            return false
        }
        running.insert(operation.host)
        return true
    }

    mutating func check(_ host: String) -> RemoteCreation? {
        guard let operation = pending[host], running.insert(host).inserted else { return nil }
        return operation
    }

    @discardableResult mutating func finish(_ operation: RemoteCreation, resolved: Bool) -> Bool {
        let host = operation.host
        guard pending[host]?.requestID == operation.requestID, running.remove(host) != nil else { return false }
        if resolved { pending[host] = nil }
        persist()
        return true
    }

    mutating func forget(_ host: String) {
        pending[host] = nil
        running.remove(host)
        persist()
    }
}


// An older page can overlap both the bootstrap snapshot and the previous page.
// Keep the newer copy and preserve the server's ordering.
enum HaviPages {
    static func additions(_ page: [JSON], after existing: [JSON], excluding known: Set<String> = []) -> [JSON] {
        var ids = known
        ids.formUnion(existing.lazy.map(\.id))
        return page.filter { row in
            let id = row.id
            return id.isEmpty || ids.insert(id).inserted
        }
    }
}

extension JSON {
    var scheduleSummary: String {
        guard self.enabled.flag else { return "已暂停" }
        let raw = self.next_fire_at.string.trimmed
        guard !raw.isEmpty else { return "已启用" }
        let local = raw.serverDate?.formatted(date: .abbreviated, time: .shortened) ?? raw
        return "已启用 · 下次执行 " + local
    }
}

/// Project the end of a vertical drag on the recent conversations stack.
/// The projected distance and release velocity are both measured in points.
enum RecentStackGesture {
    static func pull(expanded: Bool, x: CGFloat, y: CGFloat) -> CGFloat {
        guard (expanded ? y : -y) > abs(x) * 1.5 else { return 0 }
        return min(1, max(-1, y / 60))
    }

    static func commits(expanded: Bool, x: CGFloat, y: CGFloat, velocity: CGFloat) -> Bool {
        let direction: CGFloat = expanded ? 1 : -1
        guard direction * y > max(8, abs(x) * 1.5) else { return false }
        let predicted = (y + 0.15 * velocity) * direction
        // Either direction travels a quarter of the reveal distance before settling.
        return predicted >= 32
    }
}

// Never pass a message target to the device filesystem. Only the conversation's
// workspace API can resolve it, and only after a user opens the reference.
struct ProjectReference: Equatable {
    let path: String
    var line = 0
    var end = 0
    var heading = ""

    init?(_ target: String) {
        let parts = target.trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = parts.first, !first.contains("?"), var name = first.removingPercentEncoding,
              !name.isEmpty, !name.hasPrefix("//"), !name.hasPrefix("~"), !name.contains("\\"),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        if parts.count == 2 {
            guard let hash = parts[1].removingPercentEncoding else { return nil }
            if let match = hash.uppercased().wholeMatch(of: #/L([0-9]+)(?:C[1-9][0-9]*)?(?:-L([0-9]+)(?:C[1-9][0-9]*)?)?/#) {
                guard let start = Int(match.1), start > 0, let last = Int(match.2 ?? match.1), last >= start else { return nil }
                line = start
                end = last
            } else { heading = hash }
        }
        if line == 0, let match = name.wholeMatch(of: #/([^:]+):([0-9]+)(?::[1-9][0-9]*)?/#) {
            guard let start = Int(match.2), start > 0 else { return nil }
            line = start
            end = start
            name = String(match.1)
        }
        guard !name.contains(":"), !name.contains("?"), !name.hasSuffix("/"),
              !name.split(separator: "/").contains("..") else { return nil }
        while name.hasPrefix("./") { name.removeFirst(2) }
        guard !name.isEmpty, name != ".", !name.hasPrefix("//") else { return nil }
        path = name
    }

    func relative(to cwd: String) -> String? {
        guard path.hasPrefix("/") else { return path }
        guard cwd.hasPrefix("/"), cwd != "/" else { return nil }
        let prefix = cwd.hasSuffix("/") ? cwd : cwd + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }

    func location(in lines: [String]) -> Int {
        guard line == 0, !heading.isEmpty else { return line }
        for (index, item) in lines.enumerated() {
            let title = item.drop(while: { $0 == "#" })
            guard title.count < item.count, title.first == " " else { continue }
            let slug = String(title).trimmed.lowercased().replacing(#/[^\p{L}\p{M}\p{N}\s_-]/#, with: "")
                .replacing(#/\s/#, with: "-")
            if slug == heading.lowercased() { return index + 1 }
        }
        return 0
    }
}

// A chunk can end inside a UTF-8 scalar. Decode only after all offsets,
// identities and the desktop's file revision agree.
enum ComputerDocument {
    static let chunk = 512 * 1024
    static func isMedia(_ path: String) -> Bool {
        ["pdf", "png", "jpg", "jpeg", "webp", "gif", "docx", "pptx", "xlsx"]
            .contains((path as NSString).pathExtension.lowercased())
    }

    static func bytes(room: Room, path: String, api: Service) async throws -> Data {
        let limit = (isMedia(path) ? 8 : 2) * 1024 * 1024
        guard let device = room.channel.device, !device.isEmpty, !room.id.isEmpty else {
            throw Failure("请先连接会话所在的电脑。")
        }
        var buffer = Data()
        var version: String?
        var size: Int?
        repeat {
            try Task.checkCancellation()
            var request: Fields = ["conversation_id": room.id, "path": path, "offset": buffer.count]
            if let version { request["version"] = version }
            let part: JSON
            do {
                part = try await api.relay(device, "project-document", request)
            } catch let failure as Failure where [400, 403, 404].contains(failure.status) {
                throw Failure("无法查看文件，请检查电脑连接、访问权限及桌面端和中继版本。")
            }
            try Task.checkCancellation()
            let revision = part.version.string
            guard part.conversation_id.string == room.id, part.path.string == path,
                  part.offset.raw as? Int == buffer.count, let total = part.total.raw as? Int,
                  (0...limit).contains(total), size == nil || total == size,
                  revision.utf8.count == 64, revision.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  version == nil || revision == version,
                  let encoded = part.data_base64.raw as? String, encoded.utf8.count <= (chunk + 2) / 3 * 4,
                  let bytes = Data(base64Encoded: encoded), bytes.count == min(chunk, total - buffer.count)
            else { throw Failure("文件已变化或分段不完整，请重新读取。") }
            version = revision
            size = total
            buffer.append(bytes)
            if buffer.count == total { break }
        } while buffer.count < limit
        guard buffer.count == size else { throw Failure("文件不完整，请重新读取。") }
        return buffer
    }

    static func read(room: Room, path: String, api: Service) async throws -> String {
        let buffer = try await bytes(room: room, path: path, api: api)
        guard !buffer.contains(0), let text = String(data: buffer, encoding: .utf8) else {
            throw Failure("仅支持 2 MB 以内的 UTF-8 文本文件。")
        }
        return String(text.dropFirst(text.hasPrefix("\u{feff}") ? 1 : 0)).replacingOccurrences(of: "\r\n", with: "\n")
    }
}
