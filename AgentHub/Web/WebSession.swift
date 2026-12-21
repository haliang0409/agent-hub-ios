import Foundation
import WebKit

/// Shares the API session cookie with WKWebView so the terminal page (WebSocket /ws/term) and
/// /desktop.html are authenticated as the same user.
@MainActor
enum WebSession {
    static func install(cookie: SessionCookie, baseURL: URL?) async {
        guard let baseURL, let host = baseURL.host() else { return }
        var props: [HTTPCookiePropertyKey: Any] = [
            .name: cookie.name,
            .value: cookie.value,
            .path: "/",
            .domain: host,
        ]
        if cookie.name.hasPrefix("__Host-") || baseURL.scheme?.lowercased() == "https" {
            props[.secure] = "TRUE"
        }
        guard let c = HTTPCookie(properties: props) else { return }
        await WKWebsiteDataStore.default().httpCookieStore.setCookie(c)
    }

    static func clear() async {
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }
}

/// Avoids the WKUserContentController → handler retain cycle.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
