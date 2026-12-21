import SwiftUI

/// Answers being composed for an AskUserQuestion prompt.
struct AskDraft: Equatable {
    var picks: [Int: Set<String>] = [:]
    var other: [Int: String] = [:]

    func answers(for questions: [AskQuestion]) -> [String: String] {
        var out: [String: String] = [:]
        for (i, q) in questions.enumerated() {
            var parts = q.options.map(\.label).filter { picks[i]?.contains($0) == true }
            let o = (other[i] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !o.isEmpty { parts.append(o) }
            if !parts.isEmpty { out[q.question] = parts.joined(separator: ", ") }
        }
        return out
    }
}

/// What the agent is asking for, shown in the transcript (content layer). The decision controls live
/// in the bottom bar (`PermissionBar`), which morphs out of the composer.
struct PermissionDetailView: View {
    let perm: PermissionRequest
    let root: String?
    @Binding var draft: AskDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let questions = perm.questions {
                ForEach(Array(questions.enumerated()), id: \.offset) { qi, q in
                    QuestionView(question: q, picks: binding(qi), other: otherBinding(qi))
                }
            } else {
                title
                if !perm.isPlan, let d = perm.description, !d.isEmpty {
                    Text(verbatim: d).font(.subheadline).foregroundStyle(.secondary)
                } else if !perm.isPlan {
                    Text(verbatim: ToolInfo.summary(name: perm.tool, input: perm.input, root: root))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ToolInputBody(name: perm.tool, input: perm.input ?? .object([:]), root: root)
                if let b = perm.blocked {
                    Text(verbatim: b).font(.caption.monospaced()).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var title: some View {
        if perm.isPlan {
            Label("Claude 提交了计划，是否开始执行？", systemImage: "map")
                .font(.headline)
        } else {
            Label {
                HStack(spacing: 4) {
                    Text("允许使用")
                    Text(verbatim: toolName).font(.headline.monospaced())
                }
            } icon: {
                Image(systemName: "hand.raised")
            }
            .font(.headline)
        }
    }

    private var toolName: String {
        if let m = ToolInfo.mcp(perm.tool) { return m.server + " · " + m.tool }
        return perm.tool
    }

    private func binding(_ i: Int) -> Binding<Set<String>> {
        Binding(get: { draft.picks[i] ?? [] }, set: { draft.picks[i] = $0 })
    }
    private func otherBinding(_ i: Int) -> Binding<String> {
        Binding(get: { draft.other[i] ?? "" }, set: { draft.other[i] = $0 })
    }
}

private struct QuestionView: View {
    let question: AskQuestion
    @Binding var picks: Set<String>
    @Binding var other: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let h = question.header, !h.isEmpty {
                Text(verbatim: h).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            }
            Text(verbatim: question.question).font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(question.options, id: \.self) { o in
                    Button {
                        toggle(o.label)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: icon(for: o.label))
                                .foregroundStyle(picks.contains(o.label) ? Color.accentColor : Color.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: o.label).foregroundStyle(.primary)
                                if let d = o.description, !d.isEmpty {
                                    Text(verbatim: d).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 8)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .sensoryFeedback(.selection, trigger: picks)
                }
            }
            TextField("其他", text: $other, axis: .vertical)
                .textFieldStyle(.plain)
                .padding(.vertical, 8)
        }
    }

    private func icon(for label: String) -> String {
        let on = picks.contains(label)
        if question.multiSelect { return on ? "checkmark.square.fill" : "square" }
        return on ? "largecircle.fill.circle" : "circle"
    }

    private func toggle(_ label: String) {
        if question.multiSelect {
            if picks.contains(label) { picks.remove(label) } else { picks.insert(label) }
        } else {
            picks = picks.contains(label) ? [] : [label]
        }
    }
}

/// Decision controls in the bottom bar; each button is its own glass shape inside the bar's
/// GlassEffectContainer so it morphs out of the composer.
struct PermissionBar: View {
    let perm: PermissionRequest
    let pendingCount: Int
    let namespace: Namespace.ID
    let onAllow: (_ always: Bool) -> Void
    let onDeny: () -> Void
    let onSubmitAnswers: () -> Void
    let onSkip: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if perm.questions != nil {
                glassButton("跳过", systemImage: "forward", id: "deny", prominent: false, action: onSkip)
                glassButton("提交回答", systemImage: "checkmark", id: "allow", prominent: true, action: onSubmitAnswers)
            } else {
                glassButton("拒绝", systemImage: "xmark", id: "deny", prominent: false, action: onDeny)
                if perm.hasSuggestions && !perm.isPlan {
                    glassButton("总是允许", systemImage: "checkmark.seal", id: "always", prominent: false) { onAllow(true) }
                }
                glassButton(perm.isPlan ? "批准计划" : "允许", systemImage: "checkmark", id: "allow", prominent: true) { onAllow(false) }
            }
            if pendingCount > 1 {
                Text(verbatim: "+\(pendingCount - 1)")
                    .font(.footnote.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .glassEffectID("count", in: namespace)
            }
        }
    }

    private func glassButton(_ title: LocalizedStringKey, systemImage: String, id: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.body.weight(prominent ? .semibold : .regular))
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(prominent ? Glass.regular.tint(Color.accentColor).interactive() : Glass.regular.interactive(), in: .capsule)
        .glassEffectID(id, in: namespace)
    }
}
