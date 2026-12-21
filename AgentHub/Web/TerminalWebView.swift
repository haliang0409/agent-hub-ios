import SwiftUI
import WebKit
import UIKit

/// Drives an xterm.js page that attaches to a tmux session over the server's WebSocket (/ws/term).
/// The page is a small local HTML document whose base URL is the server, so it loads xterm from the
/// server's /vendor/ path and the WebSocket passes the server's same-origin check.
@Observable
@MainActor
final class TerminalController: NSObject, WKScriptMessageHandler {
    enum State: Equatable { case connecting, open, closed(Int) }
    var state: State = .connecting
    var lastCopied: String?
    @ObservationIgnored weak var webView: WKWebView?

    func send(_ data: String) {
        guard let webView, let json = Self.jsString(data) else { return }
        webView.evaluateJavaScript("window.ahInput && window.ahInput(\(json))", completionHandler: nil)
    }
    func focus() { webView?.evaluateJavaScript("window.ahFocus && window.ahFocus()", completionHandler: nil) }
    func blur() { webView?.evaluateJavaScript("window.ahBlur && window.ahBlur()", completionHandler: nil) }
    func refit() { webView?.evaluateJavaScript("window.ahFit && window.ahFit()", completionHandler: nil) }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let t = body["t"] as? String else { return }
        switch t {
        case "open": state = .open
        case "close": state = .closed((body["code"] as? Int) ?? 0)
        case "copy":
            if let s = body["text"] as? String, !s.isEmpty { UIPasteboard.general.string = s; lastCopied = s }
        default: break
        }
    }

    static func jsString(_ s: String) -> String? {
        guard let d = try? JSONEncoder().encode(s) else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

struct TerminalWebView: UIViewRepresentable {
    let name: String
    let baseURL: URL
    let controller: TerminalController
    @Environment(\.colorScheme) private var scheme

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.userContentController.add(WeakScriptHandler(controller), name: "ah")
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsLinkPreview = false
        controller.webView = web
        web.loadHTMLString(Self.html(name: name, dark: scheme == .dark), baseURL: baseURL)
        context.coordinator.dark = scheme == .dark
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let dark = scheme == .dark
        if context.coordinator.dark != dark {
            context.coordinator.dark = dark
            web.evaluateJavaScript("window.ahTheme && window.ahTheme(\(dark ? "true" : "false"))", completionHandler: nil)
        }
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.evaluateJavaScript("window.ahClose && window.ahClose()", completionHandler: nil)
        web.configuration.userContentController.removeScriptMessageHandler(forName: "ah")
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        var dark = false
    }

    /// Only names the server would accept are ever interpolated into the page.
    static func isValidName(_ n: String) -> Bool {
        n.range(of: "^cw-[a-z0-9]{6,20}$", options: .regularExpression) != nil
    }

    static func html(name: String, dark: Bool) -> String {
        let safeName = isValidName(name) ? name : ""
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover">
        <link rel="stylesheet" href="/vendor/xterm/css/xterm.css">
        <link rel="stylesheet" href="/vendor/jbmono/index.css">
        <style>
        html,body{margin:0;height:100%;background:transparent;overflow:hidden;-webkit-text-size-adjust:100%}
        #t{position:absolute;inset:0;padding:12px 12px 0 16px}
        .xterm-viewport{background:transparent!important}
        </style></head><body><div id="t"></div>
        <script src="/vendor/xterm/lib/xterm.js"></script>
        <script src="/vendor/addon-fit/lib/addon-fit.js"></script>
        <script src="/vendor/addon-unicode11/lib/addon-unicode11.js"></script>
        <script>
        (function(){
          const NAME = "\(safeName)";
          const THEMES = {
            light: { background:'#00000000', foreground:'#161C24', cursor:'#6B4A00', cursorAccent:'#FAF8F5', selectionBackground:'#E6DDCB' },
            dark: { background:'#00000000', foreground:'#E6EDF3', cursor:'#E3B341', cursorAccent:'#0D1117', selectionBackground:'#33415588' }
          };
          const post = (m) => { try { webkit.messageHandlers.ah.postMessage(m); } catch (e) {} };
          const term = new Terminal({ fontSize: 13, lineHeight: 1.18, cursorBlink: true, scrollback: 3000, allowTransparency: true,
            allowProposedApi: true, fontFamily: '"JetBrains Mono Variable", ui-monospace, Menlo, monospace', theme: THEMES[\(dark ? "'dark'" : "'light'")] });
          const fit = new FitAddon.FitAddon(); term.loadAddon(fit);
          try { term.loadAddon(new Unicode11Addon.Unicode11Addon()); term.unicode.activeVersion = '11'; } catch (e) {}
          const el = document.getElementById('t');
          let ws = null, retry = 0, closed = false;
          const send = (o) => { if (ws && ws.readyState === 1) { ws.send(JSON.stringify(o)); return true; } return false; };
          const doFit = () => { try { fit.fit(); } catch (e) {} send({ t: 'r', cols: term.cols, rows: term.rows }); };
          term.parser.registerOscHandler(52, (data) => {
            const i = data.indexOf(';'); const p = i >= 0 ? data.slice(i + 1) : data;
            if (!p || p === '?') return true;
            try { const bin = atob(p); post({ t: 'copy', text: new TextDecoder().decode(Uint8Array.from(bin, c => c.charCodeAt(0))) }); } catch (e) {}
            return true;
          });
          function connect() {
            if (closed || !NAME) return;
            const proto = location.protocol === 'https:' ? 'wss' : 'ws';
            ws = new WebSocket(proto + '://' + location.host + '/ws/term?name=' + NAME + '&cols=' + (term.cols || 80) + '&rows=' + (term.rows || 24));
            ws.onopen = () => { retry = 0; post({ t: 'open' }); doFit(); };
            ws.onmessage = (e) => term.write(e.data);
            ws.onclose = (e) => {
              post({ t: 'close', code: e.code });
              if (closed || e.code === 4000 || e.code === 4001 || e.code === 4004) return;
              setTimeout(connect, Math.min(8000, 700 * ++retry));
            };
          }
          term.onData((d) => send({ t: 'i', d }));
          window.ahInput = (d) => send({ t: 'i', d });
          window.ahFocus = () => term.focus();
          window.ahBlur = () => term.blur();
          window.ahFit = doFit;
          window.ahTheme = (dark) => { term.options.theme = THEMES[dark ? 'dark' : 'light']; };
          window.ahClose = () => { closed = true; try { ws && ws.close(); } catch (e) {} };
          const start = () => { term.open(el); doFit(); connect(); new ResizeObserver(doFit).observe(el); };
          (document.fonts ? document.fonts.load('13px "JetBrains Mono Variable"').catch(() => {}) : Promise.resolve()).then(start, start);
        })();
        </script></body></html>
        """
    }
}
