import Foundation
import Synchronization

/// The session cookie the server sets on login: `__Host-ah_sid` over HTTPS, `ah_sid` over plain HTTP.
struct SessionCookie: Codable, Sendable, Hashable {
    var name: String
    var value: String
}

enum APIError: LocalizedError, Sendable {
    case noServer
    case invalidURL
    case unauthorized
    case mustChangePassword
    case server(status: Int, message: String, retryAfter: Int?, restart: Bool)
    case decoding(String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .noServer: return String(localized: "请先填写服务器地址")
        case .invalidURL: return String(localized: "服务器地址无效")
        case .unauthorized: return String(localized: "登录已失效，请重新登录")
        case .mustChangePassword: return String(localized: "需要先修改密码")
        case .server(_, let m, _, _): return m
        case .decoding(let m): return String(localized: "无法解析服务器响应") + " (" + m + ")"
        case .transport(let m): return m
        }
    }
}

/// HTTP client for the Agent Hub `/api`. Cookies are handled manually (not via HTTPCookieStorage) so
/// the session token lives only in the Keychain and can be handed to WKWebView for the terminal page.
/// Requests carry no Origin / Sec-Fetch-Site header, which the server's CSRF check accepts.
final class APIClient: Sendable {
    private struct State: Sendable {
        var baseURL: URL?
        var cookie: SessionCookie?
    }
    private let state = Mutex(State())
    private let session: URLSession
    private let streamSession: URLSession

    init() {
        let c = URLSessionConfiguration.default
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 30
        c.waitsForConnectivity = false
        session = URLSession(configuration: c)

        let s = URLSessionConfiguration.default
        s.httpShouldSetCookies = false
        s.httpCookieAcceptPolicy = .never
        s.httpCookieStorage = nil
        s.urlCache = nil
        s.requestCachePolicy = .reloadIgnoringLocalCacheData
        s.timeoutIntervalForRequest = 75 // server heartbeats every 20 s
        s.timeoutIntervalForResource = 60 * 60 * 24
        streamSession = URLSession(configuration: s)
    }

    var baseURL: URL? { state.withLock { $0.baseURL } }
    var cookie: SessionCookie? { state.withLock { $0.cookie } }

    func configure(baseURL: URL?, cookie: SessionCookie?) {
        state.withLock { $0.baseURL = baseURL; $0.cookie = cookie }
    }
    func setCookie(_ cookie: SessionCookie?) { state.withLock { $0.cookie = cookie } }

    /// Normalizes user input like "host:7681" or "https://host/" into a base URL.
    static func normalize(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let u = URL(string: s), let scheme = u.scheme, ["http", "https"].contains(scheme.lowercased()), u.host() != nil else { return nil }
        return u
    }

    // MARK: request building

    func url(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        guard let base = baseURL else { throw APIError.noServer }
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw APIError.invalidURL }
        let basePath = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
        comps.path = basePath + path
        if !query.isEmpty { comps.queryItems = query }
        guard let u = comps.url else { throw APIError.invalidURL }
        return u
    }

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data?, contentType: String?) throws -> URLRequest {
        var r = URLRequest(url: try url("/api" + path, query: query))
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let contentType { r.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let c = cookie { r.setValue("\(c.name)=\(c.value)", forHTTPHeaderField: "Cookie") }
        r.httpBody = body
        return r
    }

    private func perform(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw APIError.transport(error.localizedDescription)
        }
        guard let http = resp as? HTTPURLResponse else { throw APIError.transport("no response") }
        try Self.check(http, data: data, path: req.url?.path ?? "")
        return (data, http)
    }

    private static func check(_ http: HTTPURLResponse, data: Data, path: String) throws {
        if (200..<300).contains(http.statusCode) { return }
        let err = try? JSONDecoder().decode(ServerError.self, from: data)
        if http.statusCode == 401 && !path.contains("/api/auth/") { throw APIError.unauthorized }
        if http.statusCode == 403 && err?.error == "must_change_password" { throw APIError.mustChangePassword }
        let msg = err?.error ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
        throw APIError.server(status: http.statusCode, message: msg, retryAfter: err?.retryAfter, restart: err?.restart ?? false)
    }

    @discardableResult
    func send<T: Decodable & Sendable>(_ method: String, _ path: String, json: JSONValue? = nil, query: [URLQueryItem] = [], as type: T.Type) async throws -> T {
        let body = try json.map { try JSONEncoder().encode($0) }
        let req = try request(method, path, query: query, body: body, contentType: body == nil ? nil : "application/json")
        let (data, _) = try await perform(req)
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw APIError.decoding(String(describing: error).prefix(160).description) }
    }

    /// For endpoints that answer `{ ok: true }` or whose body we don't need.
    func call(_ method: String, _ path: String, json: JSONValue? = nil, query: [URLQueryItem] = []) async throws {
        let body = try json.map { try JSONEncoder().encode($0) }
        let req = try request(method, path, query: query, body: body, contentType: body == nil ? nil : "application/json")
        _ = try await perform(req)
    }

    func get<T: Decodable & Sendable>(_ path: String, query: [URLQueryItem] = [], as type: T.Type) async throws -> T {
        try await send("GET", path, query: query, as: type)
    }

    func upload(_ data: Data, path: String, query: [URLQueryItem], contentType: String) async throws -> UploadResponse {
        let req = try request("POST", path, query: query, body: data, contentType: contentType)
        let (d, _) = try await perform(req)
        do { return try JSONDecoder().decode(UploadResponse.self, from: d) } catch { throw APIError.decoding("upload") }
    }

    // MARK: login (server/auth.js)

    enum LoginOutcome: Sendable {
        case signedIn(HubUser?, SessionCookie)
        case needSecondFactor(ticket: String)
    }

    func login(username: String, password: String) async throws -> LoginOutcome {
        let body: JSONValue = ["username": .string(username), "password": .string(password), "remember": true]
        return try await loginRequest("/auth/login", body: body)
    }

    func loginSecondFactor(ticket: String, code: String) async throws -> LoginOutcome {
        try await loginRequest("/auth/login2", body: ["ticket": .string(ticket), "code": .string(code)])
    }

    private func loginRequest(_ path: String, body: JSONValue) async throws -> LoginOutcome {
        let req = try request("POST", path, body: try JSONEncoder().encode(body), contentType: "application/json")
        let (data, http) = try await perform(req)
        let r = try? JSONDecoder().decode(LoginResponse.self, from: data)
        if r?.need2fa == true, let t = r?.ticket { return .needSecondFactor(ticket: t) }
        guard let cookie = Self.sessionCookie(from: http) else { throw APIError.transport(String(localized: "服务器没有返回登录 Cookie")) }
        setCookie(cookie)
        return .signedIn(r?.user, cookie)
    }

    static func sessionCookie(from http: HTTPURLResponse) -> SessionCookie? {
        var fields: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            if let ks = k as? String, let vs = v as? String { fields[ks] = vs }
        }
        guard let url = http.url else { return nil }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        for name in ["__Host-ah_sid", "ah_sid"] {
            if let c = cookies.first(where: { $0.name == name && !$0.value.isEmpty }) { return SessionCookie(name: c.name, value: c.value) }
        }
        // Fallback: parse the raw header ourselves (some proxies fold headers differently).
        let raw = http.value(forHTTPHeaderField: "Set-Cookie") ?? ""
        for part in raw.components(separatedBy: ",") {
            let pair = part.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2, ["__Host-ah_sid", "ah_sid"].contains(kv[0]), !kv[1].isEmpty { return SessionCookie(name: kv[0], value: kv[1]) }
        }
        return nil
    }

    // MARK: server-sent events

    /// Opens an SSE stream and yields each `data:` payload. The server writes one `data:` line per
    /// event, so each line is dispatched immediately (AsyncLineSequence drops blank lines).
    func events(_ path: String) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var req = try request("GET", path, body: nil, contentType: nil)
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    req.timeoutInterval = 75
                    let (bytes, resp) = try await streamSession.bytes(for: req)
                    guard let http = resp as? HTTPURLResponse else { throw APIError.transport("no response") }
                    if !(200..<300).contains(http.statusCode) {
                        var data = Data()
                        for try await b in bytes { data.append(b); if data.count > 4096 { break } }
                        try Self.check(http, data: data, path: req.url?.path ?? "")
                    }
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).drop(while: { $0 == " " })
                        continuation.yield(Data(payload.utf8))
                    }
                    continuation.finish()
                } catch {
                    if (error as? URLError)?.code == .cancelled || error is CancellationError { continuation.finish() } else { continuation.finish(throwing: error) }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: - Endpoint helpers

extension APIClient {
    func me() async throws -> AuthMe { try await get("/auth/me", as: AuthMe.self) }
    func bootstrap() async throws -> Bootstrap { try await get("/bootstrap", as: Bootstrap.self) }
    func logout() async { try? await call("POST", "/auth/logout") }
    func changePassword(current: String, next: String) async throws {
        try await call("POST", "/account/password", json: ["current": .string(current), "next": .string(next)])
    }

    func terminals() async throws -> [TerminalInfo] { try await get("/terminals", as: [TerminalInfo].self) }
    func history(workspace: String) async throws -> [HistorySession] {
        try await get("/workspaces/\(workspace)/history", as: [HistorySession].self)
    }
    func deleteHistory(workspace: String, agent: String, sid: String) async throws {
        try await call("DELETE", "/workspaces/\(workspace)/history/\(Self.seg(agent))/\(Self.seg(sid))")
    }

    func startChat(workspace: String, agent: String, resumeId: String? = nil, fork: Bool = false, title: String? = nil, mode: String = "default", model: String = "") async throws -> NameResponse {
        var b: [String: JSONValue] = ["workspaceId": .string(workspace), "agent": .string(agent), "fork": .bool(fork), "mode": .string(mode), "model": .string(model)]
        if let resumeId { b["resumeId"] = .string(resumeId) }
        if let title, !title.isEmpty { b["title"] = .string(title) }
        return try await send("POST", "/chats", json: .object(b), as: NameResponse.self)
    }
    func startTerminal(workspace: String, agent: String, resumeId: String? = nil, fork: Bool = false, title: String? = nil) async throws -> NameResponse {
        var b: [String: JSONValue] = ["workspaceId": .string(workspace), "agent": .string(agent), "fork": .bool(fork)]
        if let resumeId { b["resumeId"] = .string(resumeId) }
        if let title, !title.isEmpty { b["title"] = .string(title) }
        return try await send("POST", "/terminals", json: .object(b), as: NameResponse.self)
    }

    func input(_ name: String, text: String) async throws { try await call("POST", "/terminals/\(name)/input", json: ["text": .string(text), "enter": true]) }
    func keys(_ name: String, _ keys: [String]) async throws { try await call("POST", "/terminals/\(name)/keys", json: .object(["keys": .array(keys.map { .string($0) })])) }
    func interrupt(_ name: String) async throws { try await call("POST", "/terminals/\(name)/interrupt") }
    func stopProcess(_ name: String) async throws { try await call("POST", "/terminals/\(name)/stop") }
    func restart(_ name: String) async throws -> NameResponse { try await send("POST", "/terminals/\(name)/restart", as: NameResponse.self) }
    func kill(_ name: String) async throws { try await call("DELETE", "/terminals/\(name)") }
    func rename(_ name: String, title: String) async throws { try await call("PATCH", "/terminals/\(name)", json: ["title": .string(title)]) }
    func setMode(_ name: String, _ mode: String) async throws { try await call("POST", "/terminals/\(name)/mode", json: ["mode": .string(mode)]) }
    func setModel(_ name: String, _ model: String) async throws { try await call("POST", "/terminals/\(name)/model", json: ["model": .string(model)]) }
    func fullText(_ name: String) async throws -> String { try await get("/terminals/\(name)/text", query: [URLQueryItem(name: "lines", value: "8000")], as: TextResponse.self).text }

    func answer(_ name: String, id: String, allow: Bool, always: Bool = false, message: String? = nil, answers: [String: String]? = nil) async throws {
        var b: [String: JSONValue] = ["id": .string(id), "allow": .bool(allow), "always": .bool(always)]
        if let message, !message.isEmpty { b["message"] = .string(message) }
        if let answers { b["answers"] = .object(answers.mapValues { .string($0) }) }
        try await call("POST", "/terminals/\(name)/permission", json: .object(b))
    }

    func queue(_ name: String) async throws -> QueueList { try await get("/terminals/\(name)/queue", as: QueueList.self) }
    func enqueue(_ name: String, text: String, front: Bool = false) async throws { try await call("POST", "/terminals/\(name)/queue", json: ["text": .string(text), "front": .bool(front)]) }
    func dequeue(_ name: String, id: String) async throws { try await call("DELETE", "/terminals/\(name)/queue/\(Self.seg(id))") }
    func sendQueuedNow(_ name: String, id: String) async throws { try await call("POST", "/terminals/\(name)/queue/\(Self.seg(id))/now") }
    func moveQueued(_ name: String, id: String, dir: Int) async throws { try await call("POST", "/terminals/\(name)/queue/\(Self.seg(id))/move", json: ["dir": .number(Double(dir))]) }
    func clearQueue(_ name: String) async throws { try await call("POST", "/terminals/\(name)/queue-clear") }
    func pauseQueue(_ name: String, paused: Bool) async throws { try await call("POST", "/terminals/\(name)/queue-pause", json: ["paused": .bool(paused)]) }

    func uploadAttachment(workspace: String, data: Data, fileName: String, contentType: String) async throws -> String {
        try await upload(data, path: "/workspaces/\(workspace)/upload",
                         query: [URLQueryItem(name: "path", value: ".agent-hub/uploads"), URLQueryItem(name: "name", value: fileName)],
                         contentType: contentType).path
    }

    func desktopStatus() async throws -> String { try await get("/desktop/status", as: DesktopStatus.self).state }
    func desktopStop() async throws { try await call("POST", "/desktop/stop") }

    /// Percent-encodes one dynamic path segment.
    static func seg(_ s: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}
