import SwiftUI
import PhotosUI

/// Message composer. Each control is its own Liquid Glass shape; the parent wraps the bar in a
/// GlassEffectContainer so the send / stop buttons and the permission controls morph into each other.
struct ComposerBar: View {
    @Binding var text: String
    let busy: Bool
    let canAttach: Bool
    let uploading: Bool
    let namespace: Namespace.ID
    @Binding var photo: PhotosPickerItem?
    var focus: FocusState<Bool>.Binding
    let onSend: () -> Void
    let onQueue: (_ front: Bool) -> Void
    let onStop: () -> Void

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            if canAttach {
                PhotosPicker(selection: $photo, matching: .images) {
                    Group {
                        if uploading { ProgressView() } else { Image(systemName: "plus").font(.title3) }
                    }
                    .frame(width: 50, height: 50)
                    .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("添加图片"))
                .glassEffect(.regular.interactive(), in: .circle)
                .glassEffectID("attach", in: namespace)
            }

            TextField("给 Agent 发消息", text: $text, axis: .vertical)
                .lineLimit(1...8)
                .focused(focus)
                .submitLabel(.return)
                .padding(.horizontal, 20)
                .padding(.vertical, 15)
                .frame(minHeight: 50)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 25))
                .glassEffectID("field", in: namespace)
                .accessibilityIdentifier("composer.input")

            if busy {
                Button(action: onStop) {
                    Image(systemName: "stop.fill")
                        .font(.body)
                        .frame(width: 50, height: 50)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("中断"))
                .glassEffect(.regular.interactive(), in: .circle)
                .glassEffectID("stop", in: namespace)
                .sensoryFeedback(.impact(weight: .medium), trigger: busy)
            }

            if hasText {
                Button(action: onSend) {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 50, height: 50)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("发送"))
                .accessibilityIdentifier("composer.send")
                .glassEffect(.regular.tint(Color.accentColor).interactive(), in: .circle)
                .glassEffectID("send", in: namespace)
                .contextMenu {
                    Button("加入队列", systemImage: "text.line.last.and.arrowtriangle.forward") { onQueue(false) }
                    Button("插队到最前", systemImage: "text.line.first.and.arrowtriangle.forward") { onQueue(true) }
                }
            }
        }
        .animation(.snappy, value: hasText)
        .animation(.snappy, value: busy)
    }
}
