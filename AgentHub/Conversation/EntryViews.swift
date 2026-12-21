import SwiftUI
import UIKit

/// One transcript entry. Content layer only: no glass, no cards; hierarchy comes from type and spacing.
struct EntryView: View {
    let entry: TranscriptEntry
    let results: [String: TranscriptEntry]
    let root: String?

    var body: some View {
        switch entry.k {
        case "user": UserMessageView(text: entry.text ?? "", images: entry.images ?? 0)
        case "text": AssistantMessageView(text: entry.text ?? "")
        case "thinking": ThinkingView(text: entry.text ?? "")
        case "tool": ToolCallView(entry: entry, result: entry.tid.flatMap { results[$0] }, root: root)
        case "cmd":
            Label {
                Text(verbatim: (entry.text ?? "").hasPrefix("/") ? String((entry.text ?? "").dropFirst()) : (entry.text ?? ""))
            } icon: {
                Image(systemName: "command")
            }
            .font(.footnote.monospaced())
            .foregroundStyle(.secondary)
        case "sys": SystemNoteView(text: entry.text ?? "", isError: entry.err == true)
        case "turn":
            HStack(spacing: 4) {
                Text("本轮用时")
                Text(verbatim: TextUtils.duration(entry.ms ?? 0))
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity)
        default: EmptyView()
        }
    }
}

struct UserMessageView: View {
    let text: String
    var images = 0
    @State private var expanded = false

    var body: some View {
        let long = text.filter { $0 == "\n" }.count > 14 || text.count > 1400
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 8) {
                Text(verbatim: text)
                    .lineLimit(long && !expanded ? 14 : nil)
                    .textSelection(.enabled)
                if long && !expanded {
                    Button("展开全文") { withAnimation(.snappy) { expanded = true } }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                }
                if images > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "photo")
                        Text(verbatim: "\(images)")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 22))
            .contextMenu {
                Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
            }
        }
    }
}

struct AssistantMessageView: View {
    let text: String
    var streaming = false

    var body: some View {
        MarkdownView(text)
            .opacity(streaming ? 0.85 : 1)
            .contextMenu {
                Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
                ShareLink(item: text)
            }
    }
}

struct ThinkingView: View {
    let text: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "brain")
                    Text("思考过程")
                    Text(verbatim: TextUtils.charCount(text.count))
                        .foregroundStyle(.tertiary)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if expanded {
                MarkdownView(text, compact: true)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 28)
            }
        }
    }
}

struct ThinkingIndicator: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "ellipsis")
                .symbolEffect(.variableColor.iterative, options: .repeating)
            Text("思考中…")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}

struct SystemNoteView: View {
    let text: String
    var isError = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if isError { Image(systemName: "exclamationmark.triangle.fill") }
            Text(verbatim: text).textSelection(.enabled)
        }
        .font(.footnote)
        .foregroundStyle(isError ? Color.red : Color.secondary)
        .frame(maxWidth: .infinity, alignment: isError ? .leading : .center)
    }
}

/// Small colored dot for busy / waiting / idle / stopped.
struct StatusDot: View {
    let status: SessionStatus?
    var size: CGFloat = 8

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: size))
            .foregroundStyle(color)
            .opacity(status == nil ? 0 : 1)
            .symbolEffect(.pulse, options: .repeating, isActive: status == .busy || status == .waiting)
            .accessibilityLabel(Text(label))
    }

    private var color: Color {
        switch status {
        case .busy?: return .orange
        case .waiting?: return .pink
        case .idle?: return .green
        case .stopped?, nil: return .gray
        }
    }
    private var label: LocalizedStringKey {
        switch status {
        case .busy?: return "运行中"
        case .waiting?: return "等待你确认"
        case .idle?: return "空闲"
        case .stopped?, nil: return "未运行"
        }
    }
}

extension SessionStatus {
    var label: LocalizedStringKey {
        switch self {
        case .busy: return "运行中"
        case .waiting: return "等待你确认"
        case .idle: return "空闲"
        case .stopped: return "未运行"
        }
    }
}
