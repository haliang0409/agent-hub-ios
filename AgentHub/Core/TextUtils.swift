import Foundation

enum TextUtils {
    nonisolated(unsafe) private static let ansi = try? NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}]*\u{07}")
    nonisolated(unsafe) private static let reminder = try? NSRegularExpression(pattern: "<system-reminder>[\\s\\S]*?</system-reminder>")

    static func replacing(_ re: NSRegularExpression?, in s: String, with t: String = "") -> String {
        guard let re else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }

    /// Same cleanup the web client applies to tool results.
    static func clean(_ s: String?) -> String {
        var t = replacing(ansi, in: s ?? "")
        t = replacing(reminder, in: t)
        while t.hasSuffix("\n") || t.hasSuffix(" ") { t.removeLast() }
        return t
    }

    static func short(_ s: String?, _ n: Int = 90) -> String {
        let t = (s ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return t.count > n ? String(t.prefix(n)) + "…" : t
    }

    /// Path relative to the workspace root when it lies inside it.
    static func rel(_ p: String?, root: String?) -> String {
        guard let p else { return "" }
        if let root, p.hasPrefix(root + "/") { return String(p.dropFirst(root.count + 1)) }
        return p
    }

    static func fileName(_ p: String) -> String { (p as NSString).lastPathComponent }

    static func lang(ofPath p: String?) -> String {
        guard let p else { return "" }
        let ext = (p as NSString).pathExtension.lowercased()
        return ext.isEmpty ? fileName(p).lowercased() : ext
    }

    /// Claude's Read output ("   12→code" or "   12\tcode") → numbers + body, or nil when not numbered.
    static func parseNumbered(_ text: String) -> (nums: [String], body: [String])? {
        let lines = text.components(separatedBy: "\n")
        var nums: [String] = [], body: [String] = []
        var hit = 0
        for l in lines {
            if let r = numbered(l) { hit += 1; nums.append(r.0); body.append(r.1) } else { nums.append(""); body.append(l) }
        }
        let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        return hit > 0 && Double(hit) >= Double(nonEmpty) * 0.6 ? (nums, body) : nil
    }

    private static func numbered(_ l: String) -> (String, String)? {
        var i = l.startIndex
        while i < l.endIndex, l[i] == " " { i = l.index(after: i) }
        let ds = i
        while i < l.endIndex, l[i].isASCII, l[i].isNumber { i = l.index(after: i) }
        guard i > ds, i < l.endIndex, l[i] == "→" || l[i] == "\t" else { return nil }
        return (String(l[ds..<i]), String(l[l.index(after: i)...]))
    }

    static func duration(_ ms: Double) -> String {
        let s = Int(ms / 1000)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \((s % 3600) / 60)m"
    }

    static func charCount(_ n: Int) -> String { n > 999 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)" }
}

// MARK: - Line diff (port of the web client's lineDiff: common prefix/suffix + LCS, 3 lines of context)

struct DiffRow: Hashable, Sendable {
    enum Kind: Sendable { case context, insert, delete }
    var kind: Kind
    var text: String
    var oldNo: Int?
    var newNo: Int?
}

struct LineDiff: Sendable {
    var rows: [DiffRow]
    var added: Int
    var removed: Int
    var skipped: Int

    init(old: String, new: String, start: Int = 1) {
        let a = old.components(separatedBy: "\n"), b = new.components(separatedBy: "\n")
        var pre = 0
        while pre < a.count, pre < b.count, a[pre] == b[pre] { pre += 1 }
        var suf = 0
        while suf < a.count - pre, suf < b.count - pre, a[a.count - 1 - suf] == b[b.count - 1 - suf] { suf += 1 }
        let a2 = Array(a[pre..<(a.count - suf)]), b2 = Array(b[pre..<(b.count - suf)])
        var mid: [(DiffRow.Kind, String)] = []
        let n = a2.count, m = b2.count
        if n * m > 250_000 {
            mid = a2.map { (DiffRow.Kind.delete, $0) } + b2.map { (DiffRow.Kind.insert, $0) }
        } else if n > 0 || m > 0 {
            var L = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
            if n > 0 && m > 0 {
                for i in stride(from: n - 1, through: 0, by: -1) {
                    for j in stride(from: m - 1, through: 0, by: -1) {
                        L[i][j] = a2[i] == b2[j] ? L[i + 1][j + 1] + 1 : max(L[i + 1][j], L[i][j + 1])
                    }
                }
            }
            var i = 0, j = 0
            while i < n && j < m {
                if a2[i] == b2[j] { mid.append((.context, a2[i])); i += 1; j += 1 }
                else if L[i + 1][j] >= L[i][j + 1] { mid.append((.delete, a2[i])); i += 1 }
                else { mid.append((.insert, b2[j])); j += 1 }
            }
            while i < n { mid.append((.delete, a2[i])); i += 1 }
            while j < m { mid.append((.insert, b2[j])); j += 1 }
        }
        let ctx = 3
        let headStart = max(0, pre - ctx)
        let head = a[headStart..<pre].map { (DiffRow.Kind.context, $0) }
        let tailEnd = min(a.count, a.count - suf + ctx)
        let tail = a[(a.count - suf)..<tailEnd].map { (DiffRow.Kind.context, $0) }
        var o = start + headStart, nn = start + headStart
        var rows: [DiffRow] = []
        for (k, t) in head + mid + tail {
            switch k {
            case .context: rows.append(DiffRow(kind: k, text: t, oldNo: o, newNo: nn)); o += 1; nn += 1
            case .delete: rows.append(DiffRow(kind: k, text: t, oldNo: o, newNo: nil)); o += 1
            case .insert: rows.append(DiffRow(kind: k, text: t, oldNo: nil, newNo: nn)); nn += 1
            }
        }
        self.rows = rows
        added = mid.filter { $0.0 == .insert }.count
        removed = mid.filter { $0.0 == .delete }.count
        skipped = headStart
    }
}
