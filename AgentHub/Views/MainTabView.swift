import SwiftUI
import Combine

enum AppTab: Hashable { case sessions, activity, desktop, settings }

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Group {
            switch app.phase {
            case .launching:
                ProgressView()
            case .signedOut:
                LoginView()
            case .signedIn:
                MainTabView()
            }
        }
        .animation(.smooth, value: app.phase)
        .fullScreenCover(isPresented: $app.mustChangePassword) {
            ChangePasswordView(forced: true)
        }
    }
}

struct MainTabView: View {
    @Environment(AppModel.self) private var app
    @State private var tab: AppTab = .sessions
    @State private var workspaceID: String?
    @State private var sessionName: String?
    @State private var activityPath: [String] = []

    var body: some View {
        TabView(selection: $tab) {
            Tab("会话", systemImage: "bubble.left.and.text.bubble.right", value: AppTab.sessions) {
                WorkspacesView(workspaceID: $workspaceID, sessionName: $sessionName)
            }
            Tab("活动", systemImage: "waveform.path.ecg", value: AppTab.activity) {
                ActivityView(path: $activityPath)
            }
            .badge(app.waitingCount)
            if app.isAdmin {
                Tab("桌面", systemImage: "desktopcomputer", value: AppTab.desktop) {
                    DesktopView()
                }
            }
            Tab("设置", systemImage: "gearshape", value: AppTab.settings) {
                SettingsView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .modifier(WaitingAccessory(count: app.waitingCount) { tab = .activity })
        .overlay(alignment: .top) { BannerOverlay(open: open) }
        .onReceive(NotificationCenter.default.publisher(for: .openSession)) { note in
            if let name = note.userInfo?["name"] as? String { open(name) }
        }
        .onAppear {
            if workspaceID == nil { workspaceID = app.allWorkspaces.first?.id }
        }
    }

    /// Jump to a session (from a banner or a notification tap).
    private func open(_ name: String) {
        guard let t = app.terminal(name) else { tab = .activity; return }
        tab = .sessions
        workspaceID = t.workspaceId
        sessionName = name
    }
}

/// iOS 26.1+: a bottom accessory above the tab bar while sessions wait for a decision.
private struct WaitingAccessory: ViewModifier {
    let count: Int
    let action: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: count > 0) {
                Button(action: action) {
                    HStack(spacing: 10) {
                        StatusDot(status: .waiting)
                        Text("等待你确认")
                        Text(verbatim: "\(count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        } else {
            content
        }
    }
}

/// Transient message capsule at the top (Liquid Glass, control layer). Tapping a session banner opens it.
private struct BannerOverlay: View {
    @Environment(AppModel.self) private var app
    let open: (String) -> Void

    var body: some View {
        ZStack {
            if let b = app.banner {
                Button {
                    if let n = b.sessionName { open(n) }
                    app.banner = nil
                } label: {
                    HStack(spacing: 10) {
                        if b.isError { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                        Text(verbatim: b.title)
                            .font(.subheadline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: b.id) {
                    try? await Task.sleep(for: .seconds(b.isError ? 6 : 4))
                    if app.banner?.id == b.id { app.banner = nil }
                }
                .sensoryFeedback(b.isError ? .error : .success, trigger: b.id)
            }
        }
        .animation(.snappy, value: app.banner)
    }
}
