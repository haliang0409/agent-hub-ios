import Foundation
import Observation
import SwiftUI

/// App-wide state: server + auth, the project tree, and the live session list fed by /api/events.
@Observable
@MainActor
final class AppModel {
    enum Phase: Equatable { case launching, signedOut, signedIn }

    struct Banner: Identifiable, Equatable {
        let id = UUID()
        var title: String
        var sessionName: String?
        var isError = false
    }

    var phase: Phase = .launching
    var serverText: String = ""
    var username: String = ""
    var user: HubUser?
    var agents: [Agent] = []
    var projects: [Project] = []
    var terminals: [TerminalInfo] = []
    var eventsConnected = false
    var mustChangePassword = false
    var banner: Banner?
    /// Session currently on screen (no local notification for it).
    var visibleSession: String?
    /// Set to navigate somewhere (e.g. from a notification tap).
    var pendingOpen: String?

    let api = APIClient()
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var lastSnapshot = Date.distantPast

    init() {
        if let s = Keychain.load() {
            serverText = s.server
            username = s.username
            api.configure(baseURL: APIClient.normalize(s.server), cookie: s.cookie)
        }
    }

    var isAdmin: Bool { user?.isAdmin == true }
    var serverURL: URL? { api.baseURL }
    var waitingCount: Int { terminals.filter { $0.state == .waiting }.count }
    var allWorkspaces: [Workspace] { projects.flatMap(\.workspaces) }

    func agent(_ id: String?) -> Agent? { agents.first { $0.id == id } }
    func agentLabel(_ id: String?) -> String { agent(id)?.label ?? id ?? "" }
    func workspace(_ id: String?) -> Workspace? { allWorkspaces.first { $0.id == id } }
    func project(ofWorkspace id: String?) -> Project? { projects.first { p in p.workspaces.contains { $0.id == id } } }
    func terminal(_ name: String?) -> TerminalInfo? { terminals.first { $0.name == name } }
    func terminals(inWorkspace id: String) -> [TerminalInfo] {
        terminals.filter { $0.workspaceId == id }.sorted { ($0.activity ?? 0) > ($1.activity ?? 0) }
    }
    func status(ofWorkspace id: String) -> SessionStatus? {
        let ts = terminals(inWorkspace: id)
        if ts.contains(where: { $0.state == .waiting }) { return .waiting }
        if ts.contains(where: { $0.state == .busy }) { return .busy }
        return ts.isEmpty ? nil : .idle
    }

    // MARK: lifecycle

    func launch() async {
        guard api.baseURL != nil, api.cookie != nil else { phase = .signedOut; return }
        do {
            let me = try await api.me()
            guard me.authed else { phase = .signedOut; return }
            user = me.user
            if let c = api.cookie { await WebSession.install(cookie: c, baseURL: api.baseURL) }
            try await loadBootstrap()
            phase = .signedIn
            startEvents()
        } catch APIError.mustChangePassword {
            phase = .signedIn
            mustChangePassword = true
        } catch {
            // Offline or server down: keep the stored session and let the user retry from the login screen.
            phase = .signedOut
            show(error)
        }
    }

    func loadBootstrap() async throws {
        let b = try await api.bootstrap()
        agents = b.agents
        projects = b.projects
        if let u = b.user { user = u }
        mustChangePassword = user?.mustChange == true
        if let list = try? await api.terminals() { terminals = list }
    }

    func refresh() async {
        do { try await loadBootstrap() } catch { handle(error) }
    }

    /// Validates and stores the server address before a login attempt.
    func setServer(_ text: String) -> Bool {
        guard let url = APIClient.normalize(text) else { return false }
        if url != api.baseURL { api.configure(baseURL: url, cookie: nil) }
        serverText = url.absoluteString
        return true
    }

    func didSignIn(user u: HubUser?, cookie: SessionCookie, username name: String) async {
        username = name
        Keychain.save(StoredSession(server: serverText, username: name, cookie: cookie))
        await WebSession.install(cookie: cookie, baseURL: api.baseURL)
        user = u
        do {
            try await loadBootstrap()
        } catch APIError.mustChangePassword {
            mustChangePassword = true
        } catch {
            show(error)
        }
        phase = .signedIn
        startEvents()
        await LocalNotifier.requestAuthorization()
    }

    func signOut(expired: Bool = false) async {
        stopEvents()
        if !expired { await api.logout() }
        api.setCookie(nil)
        Keychain.clearCookie()
        await WebSession.clear()
        user = nil; projects = []; terminals = []; agents = []
        mustChangePassword = false
        phase = .signedOut
        if expired { banner = Banner(title: String(localized: "登录已失效，请重新登录"), isError: true) }
    }

    // MARK: errors

    func handle(_ error: Error) {
        if error is CancellationError { return }
        switch error as? APIError {
        case .unauthorized?: Task { await signOut(expired: true) }
        case .mustChangePassword?: mustChangePassword = true
        default: show(error)
        }
    }

    func show(_ error: Error) {
        if error is CancellationError { return }
        banner = Banner(title: error.localizedDescription, isError: true)
    }

    func toast(_ text: String) { banner = Banner(title: text) }

    // MARK: /api/events

    func startEvents() {
        guard eventsTask == nil, phase == .signedIn else { return }
        eventsTask = Task { [weak self] in
            var retry = 0
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    for try await data in self.api.events("/events") {
                        retry = 0
                        self.eventsConnected = true
                        guard let ev = try? JSONDecoder().decode(HubEvent.self, from: data) else { continue }
                        self.apply(ev)
                    }
                } catch APIError.unauthorized {
                    self.eventsConnected = false
                    await self.signOut(expired: true)
                    return
                } catch {
                    if Task.isCancelled { break }
                }
                self.eventsConnected = false
                retry += 1
                try? await Task.sleep(for: .milliseconds(min(8000, 800 * retry)))
                // The stream also ends when the session is revoked: check before reconnecting.
                if let me = try? await self.api.me(), !me.authed { await self.signOut(expired: true); return }
            }
        }
    }

    func stopEvents() {
        eventsTask?.cancel()
        eventsTask = nil
        eventsConnected = false
    }

    private func apply(_ ev: HubEvent) {
        switch ev.type {
        case "snapshot":
            if let list = ev.terminals { terminals = list; lastSnapshot = .now }
        case "notify":
            let title = ev.title ?? ""
            let watching = ev.name != nil && ev.name == visibleSession
            if !watching {
                banner = Banner(title: title, sessionName: ev.name)
                LocalNotifier.post(title: title, body: ev.text ?? "", sessionName: ev.name)
            }
        case "sent":
            if let t = ev.text { banner = Banner(title: String(localized: "队列消息已发送") + ": " + t, sessionName: ev.name) }
        default:
            break
        }
    }

    /// Optimistic local update while waiting for the next snapshot.
    func patchTerminal(_ name: String, _ change: (inout TerminalInfo) -> Void) {
        guard let i = terminals.firstIndex(where: { $0.name == name }) else { return }
        change(&terminals[i])
    }
}
