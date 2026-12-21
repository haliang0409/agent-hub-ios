import SwiftUI

/// Minimal block-level Markdown renderer. Blocks are parsed here; inline syntax (bold, italic, code,
/// links, strikethrough) is handled by Foundation's `AttributedString(markdown:)`.
enum MDBlock: Hashable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case code(lang: String, text: String)
    case quote(String)
    case list(items: [MDListItem])
    case table(header: [String], rows: [[String]])
    case rule
}

struct MDListItem: Hashable, Sendable {
    var marker: String      // "•", "1." …
    var checked: Bool?      // task list
    var indent: Int
    var text: String
}

enum MarkdownParser {
    static func parse(_ src: String) -> [MDBlock] {
        let lines = src.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MDBlock] = []
        var para: [String] = []
        var i = 0

        func flushPara() {
            if !para.isEmpty { blocks.append(.paragraph(para.joined(separator: "\n"))); para = [] }
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // fenced code
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushPara()
                let fence = String(trimmed.prefix(3))
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
                var body: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { body.append(lines[i]); i += 1 }
                blocks.append(.code(lang: lang, text: body.joined(separator: "\n")))
                i += 1
                continue
            }
            if trimmed.isEmpty { flushPara(); i += 1; continue }

            // heading
            if trimmed.hasPrefix("#") {
                let level = trimmed.prefix(while: { $0 == "#" }).count
                let rest = trimmed.dropFirst(level)
                if level <= 6, rest.first == " " {
                    flushPara()
                    blocks.append(.heading(level: level, text: rest.trimmingCharacters(in: .whitespaces)))
                    i += 1; continue
                }
            }
            // rule
            if isRule(trimmed) { flushPara(); blocks.append(.rule); i += 1; continue }

            // quote
            if trimmed.hasPrefix(">") {
                flushPara()
                var q: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    q.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.quote(q.joined(separator: "\n")))
                continue
            }

            // table: header row + separator row
            if trimmed.hasPrefix("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                flushPara()
                let header = cells(trimmed)
                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix("|") else { break }
                    rows.append(cells(t)); i += 1
                }
                blocks.append(.table(header: header, rows: rows))
                continue
            }

            // list
            if listItem(line) != nil {
                flushPara()
                var items: [MDListItem] = []
                while i < lines.count {
                    if let it = listItem(lines[i]) { items.append(it); i += 1; continue }
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    // continuation line of the previous item
                    if !t.isEmpty, lines[i].hasPrefix("  "), !items.isEmpty {
                        items[items.count - 1].text += "\n" + t; i += 1; continue
                    }
                    break
                }
                blocks.append(.list(items: items))
                continue
            }

            para.append(line)
            i += 1
        }
        flushPara()
        return blocks
    }

    private static func isRule(_ t: String) -> Bool {
        let c = t.replacingOccurrences(of: " ", with: "")
        guard c.count >= 3, let f = c.first, "-*_".contains(f) else { return false }
        return c.allSatisfy { $0 == f }
    }

    private static func isTableSeparator(_ l: String) -> Bool {
        let t = l.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.contains("|") else { return false }
        return t.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ row: String) -> [String] {
        var r = row
        if r.hasPrefix("|") { r.removeFirst() }
        if r.hasSuffix("|") { r.removeLast() }
        return r.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func listItem(_ line: String) -> MDListItem? {
        let indent = line.prefix(while: { $0 == " " }).count
        let t = line.dropFirst(indent)
        var marker = "", rest = Substring("")
        if let f = t.first, "-*+".contains(f), t.dropFirst().first == " " {
            marker = "•"; rest = t.dropFirst(2)
        } else {
            let digits = t.prefix(while: { $0.isASCII && $0.isNumber })
            let after = t.dropFirst(digits.count)
            guard !digits.isEmpty, digits.count <= 4, let d = after.first, d == "." || d == ")", after.dropFirst().first == " " else { return nil }
            marker = String(digits) + "."; rest = after.dropFirst(2)
        }
        var checked: Bool?
        if rest.hasPrefix("[ ] ") { checked = false; rest = rest.dropFirst(4) }
        else if rest.hasPrefix("[x] ") || rest.hasPrefix("[X] ") { checked = true; rest = rest.dropFirst(4) }
        return MDListItem(marker: marker, checked: checked, indent: indent / 2, text: String(rest))
    }

    static func inline(_ s: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false,
                                                           interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                           failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
    }
}

struct MarkdownView: View {
    let blocks: [MDBlock]
    var compact = false

    init(_ text: String, compact: Bool = false) {
        self.blocks = MarkdownParser.parse(text)
        self.compact = compact
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 14) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ b: MDBlock) -> some View {
        switch b {
        case .heading(let level, let text):
            Text(MarkdownParser.inline(text))
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, compact ? 2 : 6)
        case .paragraph(let text):
            Text(MarkdownParser.inline(text))
                .font(compact ? .callout : .body)
                .fixedSize(horizontal: false, vertical: true)
        case .code(let lang, let text):
            CodeBlockView(code: text, language: lang)
        case .quote(let text):
            Text(MarkdownParser.inline(text))
                .font(compact ? .callout : .body)
                .foregroundStyle(.secondary)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Capsule().fill(.tertiary).frame(width: 3) }
        case .list(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let c = it.checked {
                            Image(systemName: c ? "checkmark.square" : "square").foregroundStyle(.secondary)
                        } else {
                            Text(verbatim: it.marker).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Text(MarkdownParser.inline(it.text)).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(compact ? .callout : .body)
                    .padding(.leading, CGFloat(it.indent) * 18)
                }
            }
        case .table(let header, let rows):
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                    GridRow {
                        ForEach(Array(header.enumerated()), id: \.offset) { _, h in
                            Text(MarkdownParser.inline(h)).font(.subheadline.weight(.semibold))
                        }
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, c in
                                Text(MarkdownParser.inline(c)).font(.subheadline)
                            }
                        }
                    }
                }
            }
        case .rule:
            Spacer().frame(height: 8)
        }
    }
}
