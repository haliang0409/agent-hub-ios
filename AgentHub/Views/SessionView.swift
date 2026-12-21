import SwiftUI
import UIKit

/// Detail for one live session: a headless chat opens the conversation; a tmux terminal opens xterm
/// (with a conversation view when its agent writes Claude transcripts).
struct SessionView: View {
    let name: String
    @Environment(AppModel.self) private var app

    var body: some View {
        let t = app.terminal(name)
        Group {
            if t?.isChat ?? name.hasPrefix("cw-c") {
                ConversationView(name: name, isChat: true)
            } else {
                TerminalSessionView(name: name)
            }
        }
        .navigationTitle(t?.title ?? app.agentLabel(t?.agent))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    StatusDot(status: t?.state)
                    Text(verbatim: t?.title ?? app.agentLabel(t?.agent))
                        .font(.headline)
                        .lineLimit(1)
                }
            }
        }
    }
}

struct TerminalSessionView: View {
    let name: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var controller = TerminalController()
    @State private var showTranscript = false
    @State private var keyboardUp = false
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmKill = false

    private var terminal: TerminalInfo? { app.terminal(name) }
    private var canTranscript: Bool { app.agent(terminal?.agent)?.canChat == true }

    var body: some View {
        Group {
            if showTranscript {
                ConversationView(name: name, isChat: false)
            } else if let base = app.serverURL {
                TerminalWebView(name: name, baseURL: base, controller: controller)
                    .overlay {
                        if case .closed(let code) = controller.state, code == 4000 || code == 4004 {
                            ContentUnavailableView("会话已结束", systemImage: "moon.zzz")
                        }
                    }
                    .safeAreaBar(edge: .bottom) { keyBar }
            }
        }
        .toolbar {
            if canTranscript {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.snappy) { showTranscript.toggle() }
                    } label: {
                        Label(LocalizedStringKey(showTranscript ? "终端" : "对话"), systemImage: showTranscript ? "apple.terminal" : "text.bubble")
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("复制终端全部文本", systemImage: "doc.on.doc") { copyAll() }
                    Button("重命名", systemImage: "pencil") { newTitle = terminal?.title ?? ""; renaming = true }
                    Button("重启", systemImage: "arrow.clockwise") { run { _ = try await app.api.restart(name) } }
                    Divider()
                    Button("终止会话", systemImage: "xmark.circle", role: .destructive) { confirmKill = true }
                } label: {
                    Label("更多", systemImage: "ellipsis")
                }
            }
        }
        .onAppear { app.visibleSession = name }
        .onDisappear { if app.visibleSession == name { app.visibleSession = nil } }
        .onChange(of: controller.lastCopied) { _, new in if new != nil { app.toast(String(localized: "已复制")) } }
        .alert("重命名", isPresented: $renaming) {
            TextField("标题", text: $newTitle)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { run { try await app.api.rename(name, title: t) } }
            }
        }
        .confirmationDialog("终止这个会话？", isPresented: $confirmKill, titleVisibility: .visible) {
            Button("终止会话", role: .destructive) {
                run { try await app.api.kill(name); dismiss() }
            }
        }
    }

    private struct Key: Identifiable {
        let id: String
        let symbol: String?
        let title: String?
        let send: String
    }
    private let keys: [Key] = [
        Key(id: "esc", symbol: "escape", title: nil, send: "\u{1b}"),
        Key(id: "tab", symbol: "arrow.right.to.line", title: nil, send: "\t"),
        Key(id: "stab", symbol: "arrow.left.to.line", title: nil, send: "\u{1b}[Z"),
        Key(id: "ctrlc", symbol: nil, title: "⌃C", send: "\u{03}"),
        Key(id: "up", symbol: "arrow.up", title: nil, send: "\u{1b}[A"),
        Key(id: "down", symbol: "arrow.down", title: nil, send: "\u{1b}[B"),
        Key(id: "left", symbol: "arrow.left", title: nil, send: "\u{1b}[D"),
        Key(id: "right", symbol: "arrow.right", title: nil, send: "\u{1b}[C"),
        Key(id: "enter", symbol: "return", title: nil, send: "\r"),
    ]

    private var keyBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        keyboardUp.toggle()
                        if keyboardUp { controller.focus() } else { controller.blur() }
                    } label: {
                        Image(systemName: keyboardUp ? "keyboard.chevron.compact.down" : "keyboard")
                            .frame(width: 24, height: 28)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel(Text("键盘"))
                    ForEach(keys) { k in
                        Button {
                            controller.send(k.send)
                        } label: {
                            Group {
                                if let s = k.symbol { Image(systemName: s) } else { Text(verbatim: k.title ?? "") }
                            }
                            .font(.body.monospaced())
                            .frame(minWidth: 24, minHeight: 28)
                        }
                        .buttonStyle(.glass)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .sensoryFeedback(.selection, trigger: keyboardUp)
    }

    private func copyAll() {
        run {
            let text = try await app.api.fullText(name)
            UIPasteboard.general.string = text
            app.toast(String(localized: "已复制"))
        }
    }

    private func run(_ op: @escaping @MainActor () async throws -> Void) {
        Task { do { try await op() } catch { app.handle(error) } }
    }
}
