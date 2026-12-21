import SwiftUI

/// Messages queued for a session; the server sends them when the agent goes idle.
struct QueueSheet: View {
    let name: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var queue = QueueList(paused: false, items: [])
    @State private var newText = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        TextField("排队一条消息", text: $newText, axis: .vertical)
                            .lineLimit(1...4)
                        Button {
                            add()
                        } label: {
                            Image(systemName: "plus")
                        }
                        .disabled(newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel(Text("加入队列"))
                    }
                }
                Section {
                    ForEach(queue.items) { item in
                        Text(verbatim: item.text)
                            .lineLimit(4)
                            .swipeActions(edge: .trailing) {
                                Button("删除", systemImage: "trash", role: .destructive) { op { try await app.api.dequeue(name, id: item.id) } }
                            }
                            .swipeActions(edge: .leading) {
                                Button("立即发送", systemImage: "paperplane") { op { try await app.api.sendQueuedNow(name, id: item.id) } }
                                    .tint(.accentColor)
                            }
                            .contextMenu {
                                Button("立即发送", systemImage: "paperplane") { op { try await app.api.sendQueuedNow(name, id: item.id) } }
                                Button("上移", systemImage: "arrow.up") { op { try await app.api.moveQueued(name, id: item.id, dir: -1) } }
                                Button("下移", systemImage: "arrow.down") { op { try await app.api.moveQueued(name, id: item.id, dir: 1) } }
                                Button("删除", systemImage: "trash", role: .destructive) { op { try await app.api.dequeue(name, id: item.id) } }
                            }
                    }
                }
            }
            .overlay {
                if loaded && queue.items.isEmpty {
                    ContentUnavailableView("队列为空", systemImage: "tray")
                }
            }
            .navigationTitle("消息队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .close) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(LocalizedStringKey(queue.paused == true ? "继续队列" : "暂停队列"), systemImage: queue.paused == true ? "play" : "pause") {
                            let p = !(queue.paused ?? false)
                            op { try await app.api.pauseQueue(name, paused: p) }
                        }
                        Button("清空队列", systemImage: "trash", role: .destructive) { op { try await app.api.clearQueue(name) } }
                            .disabled(queue.items.isEmpty)
                    } label: {
                        Label("更多", systemImage: "ellipsis")
                    }
                }
            }
            .task { await load() }
            .refreshable { await load() }
            .onChange(of: app.terminal(name)?.queueCount) { _, _ in Task { await load() } }
        }
    }

    private func load() async {
        do { queue = try await app.api.queue(name); loaded = true } catch { app.handle(error) }
    }

    private func add() {
        let t = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        newText = ""
        op { try await app.api.enqueue(name, text: t) }
    }

    private func op(_ f: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await f(); await load() } catch { app.handle(error) }
        }
    }
}
