import SwiftUI
import UIKit

/// Copy-to-clipboard icon button that confirms with a checkmark.
struct CopyButton: View {
    let text: String
    var label: LocalizedStringKey = "复制"
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.4)); copied = false }
        } label: {
            Label(label, systemImage: copied ? "checkmark" : "doc.on.doc")
                .labelStyle(.iconOnly)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
    }
}

private var codeFont: Font { .system(.footnote, design: .monospaced) }
private var codeBackground: Color { Color(uiColor: .secondarySystemBackground) }

/// Fenced code block: language, copy, horizontally scrolling monospace text.
struct CodeBlockView: View {
    let code: String
    var language: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: language.isEmpty ? "text" : language)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                CopyButton(text: code)
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(codeFont)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
        .background(codeBackground, in: .rect(cornerRadius: 14))
    }
}

/// Code with line numbers (Write content, Read results).
struct NumberedCodeView: View {
    let lines: [String]
    let numbers: [String]
    var maxLines = 80
    @State private var expanded = false

    init(text: String, startAt: Int = 1, maxLines: Int = 80) {
        let l = text.components(separatedBy: "\n")
        lines = l
        numbers = l.indices.map { String(startAt + $0) }
        self.maxLines = maxLines
    }
    init(lines: [String], numbers: [String], maxLines: Int = 80) {
        self.lines = lines; self.numbers = numbers; self.maxLines = maxLines
    }

    var body: some View {
        let shown = expanded ? lines.count : min(lines.count, maxLines)
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    Text(verbatim: numbers.prefix(shown).joined(separator: "\n"))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.trailing)
                    Text(verbatim: lines.prefix(shown).joined(separator: "\n"))
                        .textSelection(.enabled)
                }
                .font(codeFont)
                .fixedSize(horizontal: true, vertical: false)
                .padding(14)
            }
            .background(codeBackground, in: .rect(cornerRadius: 14))
            if shown < lines.count {
                MoreButton(remaining: lines.count - shown) { expanded = true }
            }
        }
    }
}

struct MoreButton: View {
    let remaining: Int
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text("展开剩余")
                Text(verbatim: "\(remaining)")
                Text("行")
            }
            .font(.footnote)
        }
        .buttonStyle(.borderless)
    }
}

/// Unified diff of an Edit (old_string → new_string).
struct DiffView: View {
    let diff: LineDiff
    var maxRows = 400
    @State private var expanded = false

    init(old: String, new: String, start: Int = 1) {
        diff = LineDiff(old: old, new: new, start: start)
    }

    var body: some View {
        let rows = expanded ? diff.rows : Array(diff.rows.prefix(maxRows))
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if diff.skipped > 0 {
                        HStack(spacing: 4) {
                            Text(verbatim: "…")
                            Text("前面")
                            Text(verbatim: "\(diff.skipped)")
                            Text("行未改动")
                        }
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 14)
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                        DiffLine(row: r)
                    }
                }
                .padding(.vertical, 8)
                .fixedSize(horizontal: true, vertical: false)
            }
            .background(codeBackground, in: .rect(cornerRadius: 14))
            if rows.count < diff.rows.count {
                MoreButton(remaining: diff.rows.count - rows.count) { expanded = true }
            }
        }
    }
}

private struct DiffLine: View {
    let row: DiffRow
    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: row.oldNo.map(String.init) ?? "").frame(minWidth: 28, alignment: .trailing)
            Text(verbatim: row.newNo.map(String.init) ?? "").frame(minWidth: 28, alignment: .trailing)
            Text(verbatim: sign).frame(width: 10).foregroundStyle(tint)
            Text(verbatim: row.text.isEmpty ? " " : row.text).foregroundStyle(.primary)
        }
        .font(codeFont)
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 14)
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
    }
    private var sign: String { row.kind == .insert ? "+" : row.kind == .delete ? "−" : "" }
    private var tint: Color { row.kind == .insert ? .green : row.kind == .delete ? .red : .clear }
    private var background: Color {
        switch row.kind {
        case .insert: return Color.green.opacity(0.14)
        case .delete: return Color.red.opacity(0.14)
        case .context: return .clear
        }
    }
}

/// "+12 −3" counter.
struct DiffStat: View {
    let added: Int
    let removed: Int
    var body: some View {
        HStack(spacing: 6) {
            if added > 0 { Text(verbatim: "+\(added)").foregroundStyle(.green) }
            if removed > 0 { Text(verbatim: "−\(removed)").foregroundStyle(.red) }
        }
        .font(.caption.monospacedDigit())
    }
}

/// Command / tool output, clipped to `maxLines` until expanded.
struct OutputBlock: View {
    let text: String
    var isError = false
    var maxLines = 40
    @State private var expanded = false

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        let clipped = !expanded && lines.count > maxLines
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: clipped ? lines.prefix(maxLines).joined(separator: "\n") : text)
                    .font(codeFont)
                    .foregroundStyle(isError ? Color.red : Color.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(14)
            }
            .background(isError ? Color.red.opacity(0.08) : codeBackground, in: .rect(cornerRadius: 14))
            if clipped {
                MoreButton(remaining: lines.count - maxLines) { expanded = true }
            }
        }
    }
}
