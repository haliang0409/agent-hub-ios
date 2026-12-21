import Foundation
import Observation

/// One rendered row of a conversation.
struct TranscriptItem: Identifiable, Hashable, Sendable {
    let id: String
    let entry: TranscriptEntry
}

/// Live state of one conversation, fed by GET /api/terminals/:name/stream.
/// Works for headless chats (full control) and for Claude-backed tmux terminals (read + send text).
@Observable
@MainActor
final class ConversationModel {
    private(set) var name: String = ""
    var items: [TranscriptItem] = []
    /// tool_use id → result entry
    var results: [String: TranscriptEntry] = [:]
    var partial: String = ""
    var thinking = false
    var perms: [PermissionRequest] = []
    var info: ChatInfo?
    var last: TurnResult?
    var chat: TerminalInfo?
    var commands: [SlashCommand] = []
    var placeholder: String? = String(localized: "加载对话…")
    var unsupported = false
    var connected = false

    @ObservationIgnored private var seen = Set<String>()
    @ObservationIgnored private var localCounter = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private weak var app: AppModel?

    func attach(name: String, app: AppModel) {
        guard name != self.name || task == nil else { return }
        detach()
        self.name = name
        self.app = app
        items = []; results = [:]; seen = []; partial = ""; perms = []; info = nil; last = nil; chat = nil; thinking = false
        placeholder = String(localized: "加载对话…")
        let api = app.api
        task = Task { [weak self] in
            var retry = 0
            while !Task.isCancelled {
                do {
                    for try await data in api.events("/terminals/\(name)/stream") {
                        retry = 0
                        guard let self else { return }
                        self.connected = true
                        guard let ev = try? JSONDecoder().decode(StreamEvent.self, from: data) else { continue }
                        self.apply(ev)
                    }
                } catch APIError.unauthorized {
                    self?.app?.handle(APIError.unauthorized)
                    return
                } catch APIError.server(let status, _, _, _) where status == 404 || status == 400 {
                    self?.placeholder = String(localized: "会话已结束")
                    self?.connected = false
                    return
                } catch {
                    if Task.isCancelled { return }
                }
                self?.connected = false
                retry += 1
                try? await Task.sleep(for: .milliseconds(min(8000, 800 * retry)))
            }
        }
    }

    func detach() {
        task?.cancel()
        task = nil
        connected = false
    }

    // MARK: events

    private func apply(_ ev: StreamEvent) {
        switch ev.type {
        case "reset":
            items = []; results = [:]; seen = []
            append(ev.entries ?? [])
        case "append":
            append(ev.entries ?? [])
        case "nosid":
            if items.isEmpty {
                unsupported = ev.supported == false
                placeholder = unsupported ? String(localized: "这个 Agent 不支持对话视图") : String(localized: "等待对话开始")
            }
        case "partial":
            partial = ev.text ?? ""
            if !partial.isEmpty { thinking = false }
        case "thinking":
            if partial.isEmpty { thinking = true }
        case "chat":
            chat = ev.chat
            info = ev.info
            last = ev.last
            commands = ev.commands ?? []
            perms = ev.perms ?? []
            partial = ev.partial ?? ""
        case "perm":
            if let p = ev.perm, !perms.contains(where: { $0.id == p.id }) { perms.append(p) }
        case "perm-done":
            perms.removeAll { $0.id == ev.id }
        case "info":
            info = ev.info
            if let c = ev.chat { chat = c }
        case "commands":
            commands = ev.commands ?? []
        case "result":
            last = TurnResult(cost: ev.cost, ms: ev.ms, turns: ev.turns, error: nil)
            thinking = false
        case "status":
            if let c = ev.chat { chat = c; app?.patchTerminal(name) { $0.status = c.status; $0.stopped = c.stopped; $0.mode = c.mode; $0.model = c.model } }
            if ev.status != "busy" { thinking = false }
        case "error":
            appendLocal(TranscriptEntry(k: "sys", text: ev.text, err: true))
        case "note":
            appendLocal(TranscriptEntry(k: "sys", text: ev.text, err: ev.err))
        case "exit":
            thinking = false
            partial = ""
        default:
            break
        }
    }

    private func append(_ entries: [TranscriptEntry]) {
        var added: [TranscriptItem] = []
        for e in entries {
            if e.k == "result" {
                if let tid = e.tid { results[tid] = e }
                continue
            }
            let key: String
            if let id = e.id, !id.isEmpty {
                key = e.k + ":" + id
                if seen.contains(key) { continue }
                seen.insert(key)
            } else {
                localCounter += 1
                key = "local:\(localCounter)"
            }
            if e.k == "turn", (e.ms ?? 0) <= 3000 { continue }
            added.append(TranscriptItem(id: key, entry: e))
            if e.k == "text" { thinking = false }
        }
        if !added.isEmpty { items.append(contentsOf: added) }
        placeholder = items.isEmpty ? String(localized: "还没有消息") : nil
    }

    private func appendLocal(_ e: TranscriptEntry) { append([e]) }

    // MARK: derived

    var status: SessionStatus {
        if let c = chat { return c.state }
        return app?.terminal(name)?.state ?? .idle
    }
    var isBusy: Bool { status == .busy || status == .waiting }
    var mode: PermissionMode { PermissionMode(rawValue: chat?.mode ?? info?.permissionMode ?? "default") ?? .default }
    var model: String { chat?.model ?? "" }

    /// Plain-text export (Markdown) of the conversation.
    func markdownExport() -> String {
        items.compactMap { item -> String? in
            let e = item.entry
            switch e.k {
            case "user": return "**" + String(localized: "用户") + ":** " + (e.text ?? "")
            case "text": return e.text
            case "tool": return "> " + (e.name ?? "") + ": " + ToolInfo.summary(name: e.name ?? "", input: e.input, root: nil)
            default: return nil
            }
        }.joined(separator: "\n\n")
    }
}
