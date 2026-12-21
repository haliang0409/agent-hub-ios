import SwiftUI
import PhotosUI
import UIKit

/// Message sent to the agent when the user skips an AskUserQuestion prompt (same text as the web client).
private let skipQuestionMessage = "用户跳过了这个问题" // nolocalize

/// Structured conversation for a session. For headless chats (`isChat`) it owns the toolbar
/// (permission mode, model, queue, process control); for a Claude terminal it is a read view with a composer.
struct ConversationView: View {
    let name: String
    let isChat: Bool

    @Environment(AppModel.self) private var app
    @State private var model = ConversationModel()
    @State private var draft = ""
    @State private var atBottom = true
    @State private var askDraft = AskDraft()
    @State private var photo: PhotosPickerItem?
    @State private var uploading = false
    @State private var denyTarget: PermissionRequest?
    @State private var denyReason = ""
    @State private var showQueue = false
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var customModel = false
    @State private var modelText = ""
    @State private var confirmKill = false
    @FocusState private var composerFocused: Bool
    @Namespace private var glass
    @Environment(\.dismiss) private var dismiss

    private var terminal: TerminalInfo? { app.terminal(name) ?? model.chat }
    private var root: String? { app.workspace(terminal?.workspaceId)?.path ?? model.info?.cwd }
    private var activePerm: PermissionRequest? { isChat ? model.perms.first : nil }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(model.items) { item in
                        EntryView(entry: item.entry, results: model.results, root: root)
                            .id(item.id)
                    }
                    if !model.partial.isEmpty {
                        AssistantMessageView(text: model.partial, streaming: true)
                    } else if model.thinking {
                        ThinkingIndicator()
                    }
                    if let p = activePerm {
                        PermissionDetailView(perm: p, root: root, draft: $askDraft)
                            .id("perm-" + p.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 28)
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .scrollDismissesKeyboard(.interactively)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.containerSize.height >= geo.contentSize.height - 120
            } action: { _, new in
                atBottom = new
            }
            .onChange(of: model.items.count) { _, _ in if atBottom { scrollToBottom(proxy, animated: true) } }
            .onChange(of: model.partial) { _, _ in if atBottom { scrollToBottom(proxy, animated: false) } }
            .onChange(of: activePerm?.id) { _, new in
                askDraft = AskDraft()
                if new != nil { scrollToBottom(proxy, animated: true) }
            }
            .overlay {
                if model.items.isEmpty, model.partial.isEmpty, let p = model.placeholder {
                    Text(verbatim: p)
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !atBottom {
                    Button {
                        scrollToBottom(proxy, animated: true)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel(Text("回到底部"))
                    .padding(.trailing, 20)
                    .padding(.bottom, 12)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.snappy, value: atBottom)
            .safeAreaBar(edge: .bottom) {
                bottomBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 8)
                    .frame(maxWidth: 860)
                    .frame(maxWidth: .infinity)
            }
        }
        .toolbar { if isChat { chatToolbar } }
        .task(id: name) {
            model.attach(name: name, app: app)
            app.visibleSession = name
        }
        .onDisappear {
            model.detach()
            if app.visibleSession == name { app.visibleSession = nil }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task { await attach(item) }
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet(name: name)
                .presentationDetents([.medium, .large])
        }
        .alert("拒绝", isPresented: Binding(get: { denyTarget != nil }, set: { if !$0 { denyTarget = nil } })) {
            TextField("拒绝理由", text: $denyReason)
            Button("取消", role: .cancel) { denyTarget = nil }
            Button("拒绝", role: .destructive) {
                if let p = denyTarget { answer(p, allow: false, message: denyReason) }
                denyTarget = nil
            }
        }
        .alert("重命名", isPresented: $renaming) {
            TextField("标题", text: $newTitle)
            Button("取消", role: .cancel) {}
            Button("保存") { rename() }
        }
        .alert("模型", isPresented: $customModel) {
            TextField("模型名称", text: $modelText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("保存") { setModel(modelText) }
        }
        .confirmationDialog("终止这个会话？", isPresented: $confirmKill, titleVisibility: .visible) {
            Button("终止会话", role: .destructive) { kill() }
        }
    }

    // MARK: bottom bar (composer ⇄ permission controls)

    @ViewBuilder
    private var bottomBar: some View {
        GlassEffectContainer(spacing: 14) {
            if let p = activePerm {
                PermissionBar(perm: p, pendingCount: model.perms.count, namespace: glass,
                              onAllow: { always in answer(p, allow: true, always: always) },
                              onDeny: { denyReason = ""; denyTarget = p },
                              onSubmitAnswers: { submitAnswers(p) },
                              onSkip: { answer(p, allow: false, message: skipQuestionMessage) })
                    .transition(.opacity)
            } else {
                ComposerBar(text: $draft,
                            busy: model.isBusy,
                            canAttach: terminal?.workspaceId != nil,
                            uploading: uploading,
                            namespace: glass,
                            photo: $photo,
                            focus: $composerFocused,
                            onSend: { send(queue: false, front: false) },
                            onQueue: { front in send(queue: true, front: front) },
                            onStop: stop)
            }
        }
        .animation(.smooth(duration: 0.35), value: activePerm?.id)
    }

    // MARK: toolbar (chat mode)

    @ToolbarContentBuilder
    private var chatToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("权限模式", selection: Binding(get: { model.mode }, set: { setMode($0) })) {
                    ForEach(PermissionMode.allCases) { m in
                        Label(m.label, systemImage: m.symbol).tag(m)
                    }
                }
            } label: {
                Label("权限模式", systemImage: model.mode.symbol)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("模型", selection: Binding(get: { model.model }, set: { setModel($0) })) {
                    Text("默认").tag("")
                    ForEach(modelPresets, id: \.self) { m in Text(verbatim: m).tag(m) }
                    if !model.model.isEmpty && !modelPresets.contains(model.model) {
                        Text(verbatim: model.model).tag(model.model)
                    }
                }
                Button("其他模型…", systemImage: "character.cursor.ibeam") { modelText = model.model; customModel = true }
            } label: {
                Label("模型", systemImage: "cpu")
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("消息队列", systemImage: "tray.full") { showQueue = true }
                Button("重命名", systemImage: "pencil") { newTitle = terminal?.title ?? ""; renaming = true }
                Button("复制整段对话", systemImage: "doc.on.doc") { UIPasteboard.general.string = model.markdownExport() }
                Divider()
                Button("停止进程", systemImage: "pause.circle") { run { try await app.api.stopProcess(name) } }
                    .disabled(terminal?.running == false)
                Button("重启进程", systemImage: "arrow.clockwise") { run { _ = try await app.api.restart(name) } }
                Button("终止会话", systemImage: "xmark.circle", role: .destructive) { confirmKill = true }
            } label: {
                Label("更多", systemImage: "ellipsis")
            }
        }
    }

    private var modelPresets: [String] {
        let agent = terminal?.agent ?? ""
        if agent.lowercased().contains("deepseek") { return ["deepseek-chat", "deepseek-reasoner"] }
        return ["opus", "sonnet", "haiku"]
    }

    // MARK: actions

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        if animated { withAnimation(.snappy) { proxy.scrollTo("bottom", anchor: .bottom) } }
        else { proxy.scrollTo("bottom", anchor: .bottom) }
    }

    private func run(_ op: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await op() } catch { app.handle(error) }
        }
    }

    private func send(queue: Bool, front: Bool) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        let api = app.api
        let name = self.name
        Task {
            do {
                if queue {
                    try await api.enqueue(name, text: text, front: front)
                    app.toast(String(localized: "已加入队列，Agent 空闲后自动发送"))
                } else {
                    try await api.input(name, text: text)
                }
            } catch {
                if draft.isEmpty { draft = text }
                app.handle(error)
            }
        }
    }

    private func stop() {
        let api = app.api, name = self.name, chat = isChat
        run { if chat { try await api.interrupt(name) } else { try await api.keys(name, ["Escape"]) } }
    }

    private func answer(_ p: PermissionRequest, allow: Bool, always: Bool = false, message: String? = nil, answers: [String: String]? = nil) {
        model.perms.removeAll { $0.id == p.id }
        let api = app.api, name = self.name
        run { try await api.answer(name, id: p.id, allow: allow, always: always, message: message, answers: answers) }
    }

    private func submitAnswers(_ p: PermissionRequest) {
        let a = askDraft.answers(for: p.questions ?? [])
        guard !a.isEmpty else { app.toast(String(localized: "请至少回答一个问题")); return }
        answer(p, allow: true, answers: a)
    }

    private func setMode(_ m: PermissionMode) {
        let api = app.api, name = self.name
        run { try await api.setMode(name, m.rawValue) }
    }

    private func setModel(_ m: String) {
        let api = app.api, name = self.name
        let v = m.trimmingCharacters(in: .whitespacesAndNewlines)
        run { try await api.setModel(name, v) }
    }

    private func rename() {
        let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let api = app.api, name = self.name
        run { try await api.rename(name, title: t) }
    }

    private func kill() {
        let api = app.api, name = self.name
        run {
            try await api.kill(name)
            dismiss()
        }
    }

    private func attach(_ item: PhotosPickerItem) async {
        defer { photo = nil; uploading = false }
        guard let ws = terminal?.workspaceId else { return }
        uploading = true
        do {
            guard let raw = try await item.loadTransferable(type: Data.self) else { return }
            let jpeg = UIImage(data: raw)?.jpegData(compressionQuality: 0.85) ?? raw
            let f = DateFormatter()
            f.dateFormat = "yyyyMMddHHmmss"
            f.locale = Locale(identifier: "en_US_POSIX")
            let fileName = f.string(from: .now) + "-photo.jpg"
            let path = try await app.api.uploadAttachment(workspace: ws, data: jpeg, fileName: fileName, contentType: "image/jpeg")
            draft = (draft.isEmpty ? "" : draft + " ") + "@" + path + " "
            composerFocused = true
        } catch {
            app.handle(error)
        }
    }
}
