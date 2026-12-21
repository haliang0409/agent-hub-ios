import SwiftUI
import UserNotifications

@main
struct AgentHubApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UNUserNotificationCenter.current().delegate = NotificationCenterDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .task { await app.launch() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                if app.phase == .signedIn {
                    app.startEvents()
                    Task { await app.refresh() }
                }
            case .background:
                // Live updates only while the app is in the foreground (no background SSE on iOS).
                app.stopEvents()
            default:
                break
            }
        }
    }
}
