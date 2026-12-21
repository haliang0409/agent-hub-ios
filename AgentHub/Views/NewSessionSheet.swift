import SwiftUI

/// Start a new conversation (chat mode, Claude-harness agents) or a terminal session (any agent).
struct NewSessionSheet: View {
    enum Kind: String, CaseIterable, Identifiable { case chat, terminal; var id: String { rawValue } }

    let workspace: Workspace
    let onCreated: (String) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage("newSession.kind") private var kindRaw = Kind.chat.rawValue
    @AppStorage("newSession.agent") private var agentID = ""
    @AppStorage("chatMode") private var modeRaw = PermissionMode.default.rawValue
    @State private var model = ""
    @State private var title = ""
    @State private var creating = false

    private var kind: Kind { Kind(rawValue: kindRaw) ?? .chat }
    private var candidates: [Agent] {
        app.agents.filter { $0.isAvailable && (kind == .terminal || $0.canChat) }
    }
    private var selectedAgent: Agent? { candidates.first { $0.id == agentID } ?? candidates.first }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: $kindRaw) {
                        Text("对话").tag(Kind.chat.rawValue)
                        Text("终端").tag(Kind.terminal.rawValue)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section("Agent") {
                    ForEach(candidates) { a in
                        Button {
                            agentID = a.id
                        } label: {
                            HStack {
                                Text(verbatim: a.label).foregroundStyle(.primary)
                                Spacer()
                                if selectedAgent?.id == a.id {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if kind == .chat {
                    Section {
                        Picker("权限模式", selection: $modeRaw) {
                            ForEach(PermissionMode.allCases) { m in
                                Text(verbatim: m.label).tag(m.rawValue)
                            }
                        }
                        TextField("模型", text: $model, prompt: Text("默认"))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                Section {
                    TextField("标题", text: $title, prompt: Text(verbatim: selectedAgent?.label ?? ""))
                }
            }
            .navigationTitle("新会话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        create()
                    } label: {
                        if creating { ProgressView() } else { Text("创建") }
                    }
                    .disabled(selectedAgent == nil || creating)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func create() {
        guard let agent = selectedAgent else { return }
        creating = true
        let api = app.api, ws = workspace.id, kind = self.kind, mode = modeRaw
        let model = self.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = self.title.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { creating = false }
            do {
                let r: NameResponse
                if kind == .chat {
                    r = try await api.startChat(workspace: ws, agent: agent.id, title: title, mode: mode, model: model)
                } else {
                    r = try await api.startTerminal(workspace: ws, agent: agent.id, title: title)
                }
                if let list = try? await api.terminals() { app.terminals = list }
                dismiss()
                onCreated(r.name)
            } catch {
                app.handle(error)
            }
        }
    }
}
