import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

typealias Fields = [String: Any]

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var serverDate: Date? {
        guard !isEmpty else { return nil }
        return (try? Date(self, strategy: .iso8601)) ??
            (try? Date(self, strategy: .iso8601.time(includingFractionalSeconds: true)))
    }
    var escaped: String {
        addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_~"))) ?? ""
    }
    func or(_ fallback: String) -> String { isEmpty ? fallback : self }
}

func identifier() -> String { UUID().uuidString.lowercased() }

struct Failure: LocalizedError {
    var message: String
    var status: Int
    init(_ message: String, _ status: Int = 0) {
        self.message = message
        self.status = status
    }
    var errorDescription: String? { message }
}

// Events and task outputs have open-ended fields. Require identifiers and
// structural fields at the service boundary before using them for a write.
@dynamicMemberLookup
struct JSON: Identifiable {
    let raw: Any
    init(_ value: Any? = nil) { raw = value ?? NSNull() }
    init(data: Data) throws { raw = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) }
    subscript(dynamicMember key: String) -> JSON { JSON((raw as? Fields)?[key]) }
    var id: String { self[dynamicMember: "id"].string }
    var string: String { raw as? String ?? "" }
    var number: Int { raw as? Int ?? 0 }
    var flag: Bool { raw as? Bool == true }
    var items: [JSON] { (raw as? [Any] ?? []).map { JSON($0) } }
    var missing: Bool { raw is NSNull }
    var pretty: String {
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: raw, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
    func required() throws -> String {
        guard !string.isEmpty else { throw Failure("服务响应缺少必要字段，请检查服务版本。") }
        return string
    }
    func rows() throws -> [JSON] {
        guard raw is [Any] else { throw Failure("服务未返回有效列表。") }
        return items
    }
}

struct Account: Codable {
    let server: URL
    let user: String
    let userID: String
    let token: String

    // Use only the endpoint supplied with this build. A legacy user setting
    // must never redirect a password, nor a token from another deployment.
    static func deployment(_ raw: String?) -> URL? {
        guard let raw, raw.trimmed.hasPrefix("https://") else { return nil }
        return try? address(raw)
    }

    func matches(_ deployment: URL?) -> Bool {
        guard let deployment else { return false }
        return (try? Self.address(server.absoluteString)) == deployment
    }

    static func address(_ input: String) throws -> URL {
        let value = input.trimmed
        guard !value.isEmpty, !value.contains(where: { $0.isWhitespace }),
            var parts = URLComponents(string: value.contains("://") ? value : "https://" + value),
            parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
            parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil,
            !parts.path.contains("\\"), !parts.path.split(separator: "/").contains("..")
        else {
            throw Failure("此版本的登录配置无效。")
        }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        if parts.path.hasSuffix("/api/v1") { parts.path.removeLast(7) }
        guard let url = parts.url else { throw Failure("此版本的登录配置无效。") }
        return url
    }
}

private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct Service {
    let server: URL
    let token: String
    init(_ server: URL, token: String = "") {
        self.server = server
        self.token = token
    }
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 35
        return URLSession(configuration: config, delegate: RefuseRedirects(), delegateQueue: nil)
    }()

    func request(_ route: String, method: String = "GET", body: Fields? = nil, key: String? = nil) throws -> URLRequest
    {
        guard route.hasPrefix("/"), let url = URL(string: server.absoluteString + "/api/v1" + route) else {
            throw Failure("地址有误。")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let key { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    static func validate(_ response: URLResponse, data: Data = Data()) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let error = try? JSON(data: data)
            let reason = code == 401 ? "登录已失效或账号密码有误，请重新登录。" : "请求失败（\(code)）"
            throw Failure(error?.detail.string.or(error?.message.string.or(reason) ?? reason) ?? reason, code)
        }
    }

    func download(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await Self.session.data(for: request)
        try Self.validate(response, data: data)
        return data
    }

    static func decode(_ data: Data, cloud: Bool) throws -> JSON {
        if data.isEmpty { return JSON() }
        let result = try JSON(data: data)
        guard cloud else { return result }
        guard result.code.raw as? Int == 0 else { throw Failure(result.message.string.or("云端未返回有效结果。")) }
        return result.data
    }

    @discardableResult
    func call(_ route: String, _ body: Fields? = nil, method: String? = nil, key: String? = nil) async throws -> JSON {
        #if DEBUG
            if let body, let sampleWrite { return try sampleWrite(route, body) }
            if let mock = sample { return try mock(route) }
        #endif
        let request = try request(route, method: method ?? (body == nil ? "GET" : "POST"), body: body, key: key)
        return try Self.decode(await download(request), cloud: route.hasPrefix("/haivos/"))
    }
    #if DEBUG
        var sample: ((String) throws -> JSON)?
        var sampleWrite: ((String, Fields) throws -> JSON)?
        var sampleRun: ((Fields) throws -> (String, [JSON]))?
        var sampleDelay = 0
        func previewStream(_ body: Fields, started: ((String) async -> Void)?,
                           consume: (JSON) async throws -> Bool) async throws {
            guard let sampleRun else { throw Failure("Unexpected dispatch") }
            let (run, events) = try sampleRun(body)
            await started?(run)
            for event in events {
                if sampleDelay > 0 { try await Task.sleep(for: .milliseconds(sampleDelay)) }
                if try await !consume(event) { return }
            }
        }
        var sampleRelay: ((String) throws -> JSON)?
    #endif

    func login(_ username: String, password: String, invitation: String?) async throws -> Account {
        if let invitation {
            try await call("/account/register", ["username": username, "password": password, "invitation": invitation])
        }
        let result = try await call("/account/login", ["username": username, "password": password, "client": "native"])
        return try Account(
            server: server, user: result.account.username.required(),
            userID: result.account[dynamicMember: "id"].required(), token: result.token.required())
    }

    func relay(
        _ device: String, _ operation: String, _ payload: Fields = [:], requestID: String = identifier(),
        recover: Bool = false
    ) async throws -> JSON {
        #if DEBUG
            if let sampleRelay { return try sampleRelay(operation) }
        #endif
        let path = "/remote/devices/" + device.escaped + "/commands"
        let receipt = path + "/" + requestID.escaped
        var state =
            try await recover
            ? call(receipt)
            : call(
                path,
                [
                    "request_id": requestID, "created_at": Date().timeIntervalSince1970,
                    "operation": operation, "payload": payload,
                ])
        for _ in 0..<60 {
            try Task.checkCancellation()
            guard state.request_id.string == requestID else { throw Failure("电脑回执与当前操作不符。") }
            if state.state.string == "completed" {
                if ["projects", "conversations", "snapshot", "events", "image", "models", "queue", "project-document"].contains(operation) {
                    _ = try? await call(receipt, method: "DELETE")
                }
                guard state.result.ok.flag else { throw Failure(state.result.error.string.or("电脑未能完成此操作。"), 422) }
                return state.result.value
            }
            guard ["queued", "dispatched"].contains(state.state.string) else { break }
            try await Task.sleep(for: .milliseconds(500))
            state = try await call(receipt)
        }
        throw Failure("电脑未返回结果，请检查连接。")
    }
}

extension JSON {
    var itemsFromPage: [JSON] { self[dynamicMember: "items"].items }
}

struct BrowserFrame {
    let frame: JSON
    var ownsControl: Bool { frame.mode.string == "human" && frame.controlled.flag }
    var canTake: Bool { frame.mode.string == "waiting" }
    var returned: Bool { frame.mode.string == "returned" }
    var host: String {
        guard let url = URL(string: frame.handoff.url.string), let host = url.host else { return "未知站点" }
        return (url.scheme ?? "") + "://" + host + (url.port.map { ":\($0)" } ?? "")
    }

    init(_ frame: JSON, handoff: String) throws {
        guard !handoff.isEmpty, frame.handoff.id == handoff, frame.version.number > 0,
            ["waiting", "human", "returned"].contains(frame.mode.string)
        else {
            throw Failure("网页请求已变化，请返回并重新打开。")
        }
        self.frame = frame
    }

    func body(_ action: String, controller: String, values: Fields = [:]) throws -> Fields {
        guard !controller.isEmpty, action == "take" ? canTake : ownsControl else {
            throw Failure("当前设备没有网页控制权。")
        }
        var result: Fields = ["controller_id": controller, "expected_version": frame.version.number, "action": action]
        if action == "take" || action == "return" { return result }
        result["frame_id"] = try frame.frame_id.required()
        switch action {
        case "text":
            guard let input = values["text"] as? String, !input.isEmpty, input.utf8.count <= 4096,
                !input.contains("\0")
            else { throw Failure("请缩短输入内容。") }
            result["text"] = input
        case "click":
            guard let x = values["x"] as? Int, let y = values["y"] as? Int, x >= 0, y >= 0,
                x < frame.width.number, y < frame.height.number
            else { throw Failure("请点按网页内的内容。") }
            result["x"] = x
            result["y"] = y
        case "key":
            guard let key = values["key"] as? String,
                ["Tab", "Enter", "Escape", "Backspace", "ArrowUp", "ArrowDown"].contains(key)
            else {
                throw Failure("不支持这个按键。")
            }
            result["key"] = key
        case "scroll":
            guard let delta = values["delta_y"] as? Int, (-2000...2000).contains(delta) else {
                throw Failure("滚动范围无效。")
            }
            result["delta_y"] = delta
        default: throw Failure("不支持此操作。")
        }
        return result
    }

    func imageData() async throws -> Data {
        let header = "data:image/jpeg;base64,"
        let content = frame.image.string
        guard (1...1280).contains(frame.width.number), (1...900).contains(frame.height.number),
            content.hasPrefix(header), content.utf8.count < 8_000_000,
            let bytes = Data(base64Encoded: String(content.dropFirst(header.count)))
        else {
            throw Failure("网页画面读取失败。")
        }
        return bytes
    }
}
