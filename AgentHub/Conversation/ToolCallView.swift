import SwiftUI

/// Labels, symbols and one-line summaries per tool (mirrors the web client's TOOL_LABEL / toolSummary).
enum ToolInfo {
    static func mcp(_ name: String) -> (server: String, tool: String)? {
        guard name.hasPrefix("mcp__") else { return nil }
        let parts = name.dropFirst(5).components(separatedBy: "__")
        guard parts.count >= 2 else { return nil }
        return (parts[0], parts.dropFirst().joined(separator: "__"))
    }

    static func label(_ name: String) -> String {
        if let m = mcp(name) { return m.tool }
        switch name {
        case "Bash": return String(localized: "运行命令")
        case "BashOutput": return String(localized: "读取输出")
        case "KillShell": return String(localized: "结束进程")
        case "Read": return String(localized: "读取")
        case "Write": return String(localized: "写入")
        case "Edit", "MultiEdit": return String(localized: "编辑")
        case "NotebookEdit": return String(localized: "编辑笔记本")
        case "Grep": return String(localized: "搜索")
        case "Glob": return String(localized: "查找文件")
        case "LS": return String(localized: "列目录")
        case "WebFetch": return String(localized: "抓取网页")
        case "WebSearch": return String(localized: "网页搜索")
        case "TodoWrite": return String(localized: "待办")
        case "Task", "Agent": return String(localized: "子任务")
        case "ExitPlanMode": return String(localized: "计划")
        case "Skill": return String(localized: "技能")
        case "AskUserQuestion": return String(localized: "提问")
        case "SlashCommand": return String(localized: "命令")
        default: return name
        }
    }

    static func symbol(_ name: String) -> String {
        if mcp(name) != nil { return "wrench.and.screwdriver" }
        switch name {
        case "Bash", "BashOutput": return "apple.terminal"
        case "KillShell": return "stop.circle"
        case "Read": return "doc.text"
        case "Write": return "doc.badge.plus"
        case "Edit", "MultiEdit", "NotebookEdit": return "pencil.line"
        case "Grep", "Glob": return "magnifyingglass"
        case "LS": return "folder"
        case "WebFetch", "WebSearch": return "globe"
        case "TodoWrite": return "checklist"
        case "Task", "Agent": return "person.2"
        case "ExitPlanMode": return "map"
        case "Skill": return "sparkles"
        case "AskUserQuestion": return "questionmark.bubble"
        case "SlashCommand": return "command"
        default: return "wrench.and.screwdriver"
        }
    }

    static func summary(name: String, input x: JSONValue?, root: String?) -> String {
        let x = x ?? .object([:])
        if x["_clipped"] != nil { return String(localized: "(参数过长，已截断)") }
        let rel = { (k: String) in TextUtils.rel(x[k]?.string, root: root) }
        switch name {
        case "Bash": return x["description"]?.string ?? TextUtils.short(x["command"]?.string, 160)
        case "Read":
            let off = x["offset"]?.int.map { " :\($0)" } ?? ""
            return rel("file_path") + off
        case "Write", "Edit", "MultiEdit": return rel("file_path")
        case "NotebookEdit": return rel("notebook_path")
        case "Grep":
            var s = x["pattern"]?.string ?? ""
            if let p = x["path"]?.string { s += " · " + TextUtils.rel(p, root: root) }
            if let g = x["glob"]?.string { s += " · " + g }
            return s
        case "Glob": return x["pattern"]?.string ?? ""
        case "WebFetch": return (x["url"]?.string ?? "").replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
        case "WebSearch": return x["query"]?.string ?? ""
        case "Task", "Agent": return x["description"]?.string ?? TextUtils.short(x["prompt"]?.string)
        case "TodoWrite":
            let todos = x["todos"]?.array ?? []
            let done = todos.filter { $0["status"]?.string == "completed" }.count
            return "\(done)/\(todos.count)"
        case "Skill": return x["skill"]?.string ?? x["command"]?.string ?? ""
        default:
            guard let o = x.object, let k = o.keys.sorted().first, let v = o[k] else { return "" }
            return TextUtils.short(v.compactText)
        }
    }
}

/// A tool call with its result, collapsible. The header is always visible; the body opens on tap.
struct ToolCallView: View {
    let entry: TranscriptEntry
    let result: TranscriptEntry?
    let root: String?

    @State private var expanded: Bool

    init(entry: TranscriptEntry, result: TranscriptEntry?, root: String?) {
        self.entry = entry
        self.result = result
        self.root = root
        let name = entry.name ?? ""
        var open = name == "TodoWrite" || name == "ExitPlanMode"
        if name == "Edit", let o = entry.input?["old_string"]?.string, let n = entry.input?["new_string"]?.string {
            let d = LineDiff(old: o, new: n)
            open = d.added + d.removed <= 12
        }
        if result?.err == true { open = true }
        _expanded = State(initialValue: open)
    }

    private var name: String { entry.name ?? "" }
    private var input: JSONValue { entry.input ?? .object([:]) }
    private var resultText: String { TextUtils.clean(result?.text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                header
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    ToolInputBody(name: name, input: input, root: root)
                    resultBody
                }
                .padding(.leading, 30)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: ToolInfo.symbol(name))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            Text(verbatim: ToolInfo.label(name))
                .font(.subheadline.weight(.semibold))
            if let m = ToolInfo.mcp(name) {
                Text(verbatim: m.server).font(.caption).foregroundStyle(.tertiary)
            }
            Text(verbatim: ToolInfo.summary(name: name, input: entry.input, root: root))
                .font(name == "Bash" && input["description"] == nil ? .footnote.monospaced() : .subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if name == "Edit", let o = input["old_string"]?.string, let n = input["new_string"]?.string {
                let d = LineDiff(old: o, new: n)
                DiffStat(added: d.added, removed: d.removed)
            }
            statusGlyph
        }
        .contentShape(.rect)
    }

    @ViewBuilder
    private var statusGlyph: some View {
        if let r = result {
            Image(systemName: r.err == true ? "exclamationmark.circle.fill" : "checkmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(r.err == true ? Color.red : Color.secondary)
        } else {
            ProgressView().controlSize(.mini)
        }
    }

    // MARK: result rendering

    @ViewBuilder
    private var resultBody: some View {
        let text = resultText
        if let r = result, !text.isEmpty {
            if r.err == true {
                OutputBlock(text: text.replacingOccurrences(of: "<tool_use_error>", with: "").replacingOccurrences(of: "</tool_use_error>", with: ""), isError: true)
            } else {
                switch name {
                case "Bash", "BashOutput":
                    OutputBlock(text: text)
                case "Read":
                    if let p = TextUtils.parseNumbered(text) {
                        NumberedCodeView(lines: p.body, numbers: p.nums)
                    } else {
                        OutputBlock(text: text)
                    }
                case "Glob", "Grep":
                    FileListView(text: text, root: root)
                case "Task", "Agent", "WebFetch", "WebSearch":
                    MarkdownView(String(text.prefix(40000)), compact: true)
                case "Edit", "MultiEdit", "Write", "TodoWrite", "ExitPlanMode":
                    EmptyView()
                default:
                    OutputBlock(text: text)
                }
            }
        }
    }
}

/// Renders a tool's input (command, diff, file content, todo list, plan…). Shared by tool calls and permission prompts.
struct ToolInputBody: View {
    let name: String
    let input: JSONValue
    var root: String? = nil

    var body: some View {
        if let clipped = input["_clipped"]?.string {
            OutputBlock(text: clipped)
        } else {
            switch name {
            case "Bash":
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        Text(verbatim: "$ " + (input["command"]?.string ?? ""))
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                        CopyButton(text: input["command"]?.string ?? "")
                    }
                }
            case "Edit":
                DiffView(old: input["old_string"]?.string ?? "", new: input["new_string"]?.string ?? "")
            case "MultiEdit":
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array((input["edits"]?.array ?? []).enumerated()), id: \.offset) { _, e in
                        DiffView(old: e["old_string"]?.string ?? "", new: e["new_string"]?.string ?? "")
                    }
                }
            case "Write":
                NumberedCodeView(text: String((input["content"]?.string ?? "").prefix(20000)), maxLines: 60)
            case "TodoWrite":
                TodoListView(todos: input["todos"]?.array ?? [])
            case "ExitPlanMode":
                if let plan = input["plan"]?.string { MarkdownView(plan) }
            case "Task", "Agent":
                if let p = input["prompt"]?.string {
                    VStack(alignment: .leading, spacing: 6) {
                        if let t = input["subagent_type"]?.string { Text(verbatim: t).font(.caption.monospaced()).foregroundStyle(.secondary) }
                        MarkdownView(p, compact: true).foregroundStyle(.secondary)
                    }
                }
            case "WebFetch":
                VStack(alignment: .leading, spacing: 6) {
                    if let s = input["url"]?.string, let u = URL(string: s) { Link(destination: u) { Text(verbatim: s).font(.footnote).lineLimit(2) } }
                    if let p = input["prompt"]?.string { Text(verbatim: p).font(.footnote).foregroundStyle(.secondary) }
                }
            case "Read", "Glob", "LS", "BashOutput", "WebSearch":
                EmptyView()
            case "Grep":
                VStack(alignment: .leading, spacing: 4) {
                    ForEach((input.object ?? [:]).keys.sorted().filter { $0 != "pattern" }, id: \.self) { k in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: k).font(.caption).foregroundStyle(.secondary)
                            Text(verbatim: input[k]?.compactText ?? "").font(.caption.monospaced())
                        }
                    }
                }
            default:
                CodeBlockView(code: input.prettyText, language: "json")
            }
        }
    }

}

struct TodoListView: View {
    let todos: [JSONValue]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(todos.enumerated()), id: \.offset) { _, t in
                let status = t["status"]?.string ?? "pending"
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: status == "completed" ? "checkmark.circle.fill" : status == "in_progress" ? "circle.dotted.circle" : "circle")
                        .foregroundStyle(status == "completed" ? Color.green : status == "in_progress" ? Color.accentColor : Color.secondary)
                    Text(verbatim: status == "in_progress" ? (t["activeForm"]?.string ?? t["content"]?.string ?? "") : (t["content"]?.string ?? ""))
                        .strikethrough(status == "completed", color: .secondary)
                        .foregroundStyle(status == "completed" ? .secondary : .primary)
                        .fontWeight(status == "in_progress" ? .semibold : .regular)
                }
                .font(.subheadline)
            }
        }
    }
}

struct FileListView: View {
    let text: String
    let root: String?
    var body: some View {
        let lines = text.components(separatedBy: "\n").filter { !$0.isEmpty }
        let looksLikeFiles = !lines.isEmpty && lines.allSatisfy { ($0.hasPrefix("/") || $0.hasPrefix(".") || $0.contains("/")) && !$0.contains(": ") }
        if looksLikeFiles {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.prefix(200).enumerated()), id: \.offset) { _, l in
                    let r = TextUtils.rel(l, root: root)
                    let base = TextUtils.fileName(r)
                    HStack(spacing: 0) {
                        Text(verbatim: String(r.dropLast(base.count))).foregroundStyle(.secondary)
                        Text(verbatim: base)
                    }
                    .font(.footnote.monospaced())
                    .lineLimit(1)
                    .truncationMode(.head)
                }
                if lines.count > 200 {
                    Text(verbatim: "… \(lines.count)").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } else {
            OutputBlock(text: text)
        }
    }
}
