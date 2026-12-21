import SwiftUI

/// Projects → workspaces → sessions, as a three-column split view (stacks on iPhone).
struct WorkspacesView: View {
    @Environment(AppModel.self) private var app
    @Binding var workspaceID: String?
    @Binding var sessionName: String?
    @State private var visibility = NavigationSplitViewVisibility.automatic

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            List(selection: $workspaceID) {
                ForEach(app.projects) { p in
                    Section {
                        ForEach(p.workspaces) { w in
                            WorkspaceRow(workspace: w)
                                .tag(w.id)
                        }
                    } header: {
                        Text(verbatim: p.name)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Agent Hub")
            .refreshable { await app.refresh() }
            .overlay {
                if app.projects.isEmpty {
                    ContentUnavailableView("还没有项目", systemImage: "folder")
                }
            }
        } content: {
            if let id = workspaceID, let w = app.workspace(id) {
                WorkspaceView(workspace: w, selection: $sessionName)
                    .id(w.id)
            } else {
                ContentUnavailableView("选择一个工作空间", systemImage: "folder")
            }
        } detail: {
            if let n = sessionName {
                SessionView(name: n)
                    .id(n)
            } else {
                ContentUnavailableView("选择一个会话", systemImage: "bubble.left.and.text.bubble.right")
            }
        }
        .onChange(of: workspaceID) { old, new in
            if old != new, let s = sessionName, app.terminal(s)?.workspaceId != new { sessionName = nil }
        }
    }
}

private struct WorkspaceRow: View {
    let workspace: Workspace
    @Environment(AppModel.self) private var app

    var body: some View {
        let live = app.terminals(inWorkspace: workspace.id).count
        HStack(spacing: 12) {
            StatusDot(status: app.status(ofWorkspace: workspace.id))
            Text(verbatim: workspace.name)
                .lineLimit(1)
        }
        .padding(.vertical, 6)
        .badge(live)
    }
}

/// Sessions of one workspace: live ones first, then history (tap to resume).
struct WorkspaceView: View {
    let workspace: Workspace
    @Binding var selection: String?
    @Environment(AppModel.self) private var app
    @State private var history: [HistorySession] = []
    @State private var query = ""
    @State private var showNew = false
    @State private var busyKey: String?
    @State private var deleting: HistorySession?
    @Namespace private var zoom

    private var live: [TerminalInfo] { app.terminals(inWorkspace: workspace.id) }
    private var past: [HistorySession] {
        let liveSids = Set(live.compactMap(\.sessionId))
        let base = history.filter { $0.terminal == nil && !liveSids.contains($0.id) }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return base }
        return base.filter { ($0.title ?? "").localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        List(selection: $selection) {
            if !live.isEmpty {
                Section("运行中") {
                    ForEach(live) { t in
                        LiveSessionRow(terminal: t)
                            .tag(t.name)
                            .swipeActions {
                                Button("终止", systemImage: "xmark", role: .destructive) { kill(t.name) }
                            }
                    }
                }
            }
            if !past.isEmpty {
                Section("历史") {
                    ForEach(past) { h in
                        Button {
                            resume(h, preferChat: true, fork: false)
                        } label: {
                            HistoryRow(session: h, agent: app.agent(h.agent), working: busyKey == h.key)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { historyMenu(h) }
                        .swipeActions {
                            Button("删除", systemImage: "trash", role: .destructive) { deleting = h }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if live.isEmpty && past.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView {
                        Label("没有会话", systemImage: "bubble.left.and.text.bubble.right")
                    } actions: {
                        Button("新会话") { showNew = true }
                            .buttonStyle(.glassProminent)
                            .controlSize(.large)
                    }
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .navigationTitle(workspace.name)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("新会话", systemImage: "square.and.pencil") { showNew = true }
            }
            .matchedTransitionSource(id: "new", in: zoom)
        }
        .sheet(isPresented: $showNew) {
            NewSessionSheet(workspace: workspace) { name in
                selection = name
            }
            .navigationTransition(.zoom(sourceID: "new", in: zoom))
        }
        .confirmationDialog("删除这条历史？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) { if let d = deleting { delete(d) } }
        }
        .task(id: workspace.id) { await loadHistory() }
        .refreshable { await loadHistory(); await app.refresh() }
        .onChange(of: live.count) { _, _ in Task { await loadHistory() } }
    }

    @ViewBuilder
    private func historyMenu(_ h: HistorySession) -> some View {
        if app.agent(h.agent)?.canChat == true {
            Button("在对话中恢复", systemImage: "text.bubble") { resume(h, preferChat: true, fork: false) }
        }
        Button("在终端中恢复", systemImage: "apple.terminal") { resume(h, preferChat: false, fork: false) }
        if app.agent(h.agent)?.fork == true {
            Button("分叉", systemImage: "arrow.triangle.branch") { resume(h, preferChat: app.agent(h.agent)?.canChat == true, fork: true) }
        }
        Divider()
        Button("删除", systemImage: "trash", role: .destructive) { deleting = h }
    }

    private func loadHistory() async {
        do { history = try await app.api.history(workspace: workspace.id) } catch { app.handle(error) }
    }

    private func resume(_ h: HistorySession, preferChat: Bool, fork: Bool) {
        if !fork, let liveName = h.terminal { selection = liveName; return }
        guard busyKey == nil else { return }
        busyKey = h.key
        let api = app.api, ws = workspace.id
        let chat = preferChat && app.agent(h.agent)?.canChat == true
        Task {
            defer { busyKey = nil }
            do {
                let r: NameResponse
                if chat {
                    r = try await api.startChat(workspace: ws, agent: h.agent, resumeId: h.id, fork: fork, title: h.title)
                } else {
                    r = try await api.startTerminal(workspace: ws, agent: h.agent, resumeId: h.id, fork: fork, title: h.title)
                }
                if let list = try? await api.terminals() { app.terminals = list }
                selection = r.name
            } catch {
                app.handle(error)
            }
        }
    }

    private func kill(_ name: String) {
        Task {
            do {
                try await app.api.kill(name)
                if selection == name { selection = nil }
                if let list = try? await app.api.terminals() { app.terminals = list }
            } catch { app.handle(error) }
        }
    }

    private func delete(_ h: HistorySession) {
        Task {
            do {
                try await app.api.deleteHistory(workspace: workspace.id, agent: h.agent, sid: h.id)
                await loadHistory()
            } catch { app.handle(error) }
        }
    }
}

struct LiveSessionRow: View {
    let terminal: TerminalInfo
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: terminal.isChat ? "text.bubble" : "apple.terminal")
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(verbatim: terminal.title ?? app.agentLabel(terminal.agent))
                .lineLimit(1)
            Spacer(minLength: 8)
            if terminal.queueCount > 0 {
                Image(systemName: "tray.full")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            StatusDot(status: terminal.state)
        }
        .padding(.vertical, 8)
    }
}

private struct HistoryRow: View {
    let session: HistorySession
    let agent: Agent?
    let working: Bool

    var body: some View {
        HStack(spacing: 14) {
            Text(verbatim: String((agent?.label ?? session.agent).prefix(1)))
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(verbatim: session.title ?? session.id)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if working { ProgressView() }
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
    }
}
