import SwiftUI
import WebKit
import UIKit

/// Claude Desktop (server page /desktop.html, noVNC over /ws/desktop). Admin only on the server.
struct DesktopView: View {
    @Environment(AppModel.self) private var app
    @State private var reloadToken = UUID()
    @State private var confirmStop = false

    var body: some View {
        NavigationStack {
            Group {
                if let base = app.serverURL, app.isAdmin {
                    ServerPageView(url: base.appending(path: "desktop.html"), homeURL: base)
                        .id(reloadToken)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    ContentUnavailableView("需要管理员权限", systemImage: "lock")
                }
            }
            .navigationTitle("桌面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重新连接", systemImage: "arrow.clockwise") { reloadToken = UUID() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭桌面", systemImage: "power") { confirmStop = true }
                }
            }
            .confirmationDialog("关闭 Claude Desktop？", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("关闭桌面", role: .destructive) {
                    Task {
                        do { try await app.api.desktopStop() } catch { app.handle(error) }
                    }
                }
            }
        }
    }
}

/// A server page in WKWebView that shares the login cookie. Links back to the web app's root are
/// swallowed (the native app is the "home"); other external links open in the browser.
struct ServerPageView: UIViewRepresentable {
    let url: URL
    let homeURL: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = false
        web.isOpaque = false
        web.backgroundColor = .clear
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(home: homeURL, page: url) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let home: URL
        let page: URL
        init(home: URL, page: URL) { self.home = home; self.page = page }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let target = navigationAction.request.url else { return .cancel }
            if target.host() == home.host() && target.port == home.port {
                let path = target.path()
                if path == "/" || path.isEmpty { return .cancel } // "back to Agent Hub" link
                return .allow
            }
            if navigationAction.navigationType == .linkActivated {
                _ = await UIApplication.shared.open(target)
                return .cancel
            }
            return .allow
        }
    }
}
