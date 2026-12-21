import Foundation

// Shapes mirror the Agent Hub server (server/index.js, auth.js, chat.js, monitor.js, transcript.js).
// Every field the server may omit is optional so a newer/older server never breaks decoding.

struct HubUser: Codable, Sendable, Hashable {
    var id: String
    var username: String
    var role: String?
    var mustChange: Bool?
    var totp: Bool?
    var recovery: Int?
    var lastLogin: Double?
    var isAdmin: Bool { role == "admin" }
}

struct Agent: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var label: String
    var available: Bool?
    var history: Bool?
    var fork: Bool?
    /// true when the agent runs on the Claude Code harness, i.e. supports chat (conversation) mode.
    var chat: Bool?
    var canChat: Bool { chat == true }
    var isAvailable: Bool { available != false }
}

struct Workspace: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    var path: String
    var branch: String?
    var worktree: Bool?
    var created: Double?
}

struct Project: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    var repo: String?
    var workspaces: [Workspace]
    var created: Double?
}

struct Bootstrap: Codable, Sendable {
    var agents: [Agent]
    var projects: [Project]
    var home: String?
    var user: HubUser?
}

struct AuthMe: Codable, Sendable {
    var authed: Bool
    var user: HubUser?
}

struct LoginResponse: Codable, Sendable {
    var ok: Bool?
    var user: HubUser?
    var need2fa: Bool?
    var ticket: String?
}

struct QueueState: Codable, Sendable, Hashable {
    var count: Int?
    var paused: Bool?
}

enum SessionStatus: String, Sendable {
    case busy, idle, waiting, stopped
}

/// A live session: a tmux terminal or a headless chat ("kind": "chat"), as listed by
/// GET /api/terminals and the /api/events snapshot.
struct TerminalInfo: Codable, Sendable, Hashable, Identifiable {
    var name: String
    var kind: String?
    var workspaceId: String?
    var agent: String?
    var title: String?
    var sessionId: String?
    var created: Double?
    var activity: Double?
    var attached: Int?
    var status: String?
    var busyFor: Double?
    var tail: String?
    var queue: QueueState?
    var mode: String?
    var model: String?
    var running: Bool?
    var stopped: Bool?
    var pending: Int?

    var id: String { name }
    var isChat: Bool { kind == "chat" }
    var state: SessionStatus {
        if stopped == true { return .stopped }
        return SessionStatus(rawValue: status ?? "idle") ?? .idle
    }
    var queueCount: Int { queue?.count ?? 0 }
}

struct HistorySession: Codable, Sendable, Hashable, Identifiable {
    var agent: String
    var id: String
    var title: String?
    var mtime: Double?
    var size: Double?
    /// name of the live terminal/chat already running this conversation
    var terminal: String?
    var key: String { agent + ":" + id }
}

struct QueueItem: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var text: String
    var created: Double?
}

struct QueueList: Codable, Sendable {
    var paused: Bool?
    var items: [QueueItem]
}

struct NameResponse: Codable, Sendable {
    var name: String
    var reused: Bool?
}

struct TextResponse: Codable, Sendable {
    var text: String
}

struct UploadResponse: Codable, Sendable {
    var ok: Bool?
    var path: String
}

struct DesktopStatus: Codable, Sendable {
    var state: String
}

struct ServerError: Codable, Sendable {
    var error: String?
    var retryAfter: Int?
    var restart: Bool?
}

// MARK: - Conversation transcript (server/transcript.js normalize())

struct TranscriptEntry: Codable, Sendable, Hashable {
    /// user | text | thinking | tool | result | cmd | sys | turn
    var k: String
    var id: String?
    var ts: String?
    var text: String?
    var tid: String?
    var err: Bool?
    var name: String?
    var input: JSONValue?
    var ms: Double?
    var images: Int?
}

struct ChatInfo: Codable, Sendable, Hashable {
    var model: String?
    var tools: Int?
    var cwd: String?
    var permissionMode: String?
    var version: String?
}

struct TurnResult: Codable, Sendable, Hashable {
    var cost: Double?
    var ms: Double?
    var turns: Int?
    var error: String?
}

struct PermissionRequest: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var tool: String
    var input: JSONValue?
    var description: String?
    var suggestions: JSONValue?
    var blocked: String?

    var hasSuggestions: Bool { (suggestions?.array?.isEmpty == false) }
    var isPlan: Bool { tool == "ExitPlanMode" }
    var questions: [AskQuestion]? {
        guard tool == "AskUserQuestion", let qs = input?["questions"]?.array else { return nil }
        return qs.compactMap(AskQuestion.init(json:))
    }
}

struct AskQuestion: Sendable, Hashable {
    struct Option: Sendable, Hashable { var label: String; var description: String? }
    var question: String
    var header: String?
    var multiSelect: Bool
    var options: [Option]
    init?(json: JSONValue) {
        guard let q = json["question"]?.string else { return nil }
        question = q
        header = json["header"]?.string
        multiSelect = json["multiSelect"]?.bool ?? false
        options = (json["options"]?.array ?? []).compactMap { o in
            guard let l = o["label"]?.string else { return nil }
            return Option(label: l, description: o["description"]?.string)
        }
    }
}

struct SlashCommand: Codable, Sendable, Hashable {
    var name: String
    var description: String?
}

/// One SSE message from GET /api/terminals/:name/stream (flat union of every event type).
struct StreamEvent: Decodable, Sendable {
    var type: String
    var entries: [TranscriptEntry]?
    var sid: String?
    var supported: Bool?
    var text: String?
    var status: String?
    var chat: TerminalInfo?
    var partial: String?
    var perms: [PermissionRequest]?
    var perm: PermissionRequest?
    var commands: [SlashCommand]?
    var info: ChatInfo?
    var last: TurnResult?
    var id: String?
    var err: Bool?
    var cost: Double?
    var ms: Double?
    var turns: Int?
    var code: Int?

    enum CodingKeys: String, CodingKey {
        case type, entries, sid, supported, text, status, chat, partial, perms, perm, commands, info, last, id, err, cost, ms, turns, code
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        entries = try? c.decodeIfPresent([TranscriptEntry].self, forKey: .entries)
        sid = try? c.decodeIfPresent(String.self, forKey: .sid)
        supported = try? c.decodeIfPresent(Bool.self, forKey: .supported)
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        chat = try? c.decodeIfPresent(TerminalInfo.self, forKey: .chat)
        partial = try? c.decodeIfPresent(String.self, forKey: .partial)
        perms = try? c.decodeIfPresent([PermissionRequest].self, forKey: .perms)
        perm = try? c.decodeIfPresent(PermissionRequest.self, forKey: .perm)
        commands = try? c.decodeIfPresent([SlashCommand].self, forKey: .commands)
        info = try? c.decodeIfPresent(ChatInfo.self, forKey: .info)
        last = try? c.decodeIfPresent(TurnResult.self, forKey: .last)
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        err = try? c.decodeIfPresent(Bool.self, forKey: .err)
        cost = try? c.decodeIfPresent(Double.self, forKey: .cost)
        ms = try? c.decodeIfPresent(Double.self, forKey: .ms)
        turns = try? c.decodeIfPresent(Int.self, forKey: .turns)
        code = try? c.decodeIfPresent(Int.self, forKey: .code)
    }
}

/// One SSE message from GET /api/events.
struct HubEvent: Decodable, Sendable {
    var type: String
    var terminals: [TerminalInfo]?
    var kind: String?
    var name: String?
    var agent: String?
    var title: String?
    var text: String?

    enum CodingKeys: String, CodingKey { case type, terminals, kind, name, agent, title, text }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        terminals = try? c.decodeIfPresent([TerminalInfo].self, forKey: .terminals)
        kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        agent = try? c.decodeIfPresent(String.self, forKey: .agent)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        text = try? c.decodeIfPresent(String.self, forKey: .text)
    }
}

// MARK: - Chat permission modes

enum PermissionMode: String, CaseIterable, Identifiable, Sendable {
    case `default`, acceptEdits, plan, bypassPermissions
    var id: String { rawValue }
    var label: String {
        switch self {
        case .default: return String(localized: "每次询问")
        case .acceptEdits: return String(localized: "自动接受编辑")
        case .plan: return String(localized: "计划模式")
        case .bypassPermissions: return String(localized: "跳过所有权限")
        }
    }
    var symbol: String {
        switch self {
        case .default: return "hand.raised"
        case .acceptEdits: return "pencil.and.list.clipboard"
        case .plan: return "map"
        case .bypassPermissions: return "exclamationmark.shield"
        }
    }
}
