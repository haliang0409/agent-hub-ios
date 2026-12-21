import SwiftUI

/// Every live session across workspaces, the ones waiting for you first.
struct ActivityView: View {
    @Environment(AppModel.self) private var app
    @Binding var path: [String]

    private func rank(_ s: SessionStatus) -> Int {
        switch s { case .waiting: return 0; case .busy: return 1; case .idle: return 2; case .stopped: return 3 }
    }
    private var sorted: [TerminalInfo] {
        app.terminals.sorted { a, b in
            rank(a.state) != rank(b.state) ? rank(a.state) < rank(b.state) : (a.activity ?? 0) > (b.activity ?? 0)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List(sorted) { t in
                NavigationLink(value: t.name) {
                    HStack(spacing: 14) {
                        StatusDot(status: t.state, size: 10)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: t.title ?? app.agentLabel(t.agent))
                                .lineLimit(1)
                            Text(verbatim: place(t))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
            .navigationTitle("活动")
            .navigationDestination(for: String.self) { name in
                SessionView(name: name)
            }
            .refreshable {
                if let list = try? await app.api.terminals() { app.terminals = list }
            }
            .overlay {
                if app.terminals.isEmpty {
                    ContentUnavailableView("没有运行中的会话", systemImage: "moon.zzz")
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Image(systemName: app.eventsConnected ? "dot.radiowaves.left.and.right" : "wifi.slash")
                        .foregroundStyle(app.eventsConnected ? Color.secondary : Color.orange)
                        .accessibilityLabel(Text(LocalizedStringKey(app.eventsConnected ? "已连接" : "未连接")))
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
    }

    private func place(_ t: TerminalInfo) -> String {
        let w = app.workspace(t.workspaceId)
        let p = app.project(ofWorkspace: t.workspaceId)
        return [p?.name, w?.name].compactMap { $0 }.joined(separator: " / ")
    }
}
