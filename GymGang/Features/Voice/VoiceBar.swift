import SwiftUI

/// 训练页底部的语音记组状态：正在听、做好了要不要撤销、没听懂。没在用时不占地方。
struct VoiceBar: View {
    @Environment(\.openURL) private var openURL
    private var logger: VoiceLogger { .shared }

    var body: some View {
        switch logger.phase {
        case .idle: EmptyView()
        case .starting: listening("")
        case .listening(let text), .working(let text): listening(text)
        case .logged(let note):
            card("checkmark.circle.fill", note.text, tr("要撤销吗？")) {
                UndoButton(seconds: logger.undoWindow) { logger.undo() }.id(logger.logCount)
            }
        case .answer(let note):
            card("checkmark.circle.fill", note.text, tr("完成")) {
                button(tr("关闭"), "xmark") { logger.dismiss() }
            }
            .task(id: logger.logCount) { await hide(after: 10) }
        case .failed(let error):
            card("exclamationmark.circle.fill", error.message, error == .denied ? tr("到系统设置里打开后就能用") : VoiceExample.text) {
                button(tr("关闭"), "xmark") { logger.dismiss() }
                if error == .denied {
                    button(tr("去设置"), "gear", prominent: true) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                } else {
                    button(tr("重说"), "mic.fill", prominent: true) { record() }
                }
            }
        }
    }

    private func hide(after seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
        guard !Task.isCancelled else { return }
        if case .answer = logger.phase { logger.dismiss() }
    }

    static func record() { Task { try? await VoiceLogger.shared.record() } }
    private func record() { Self.record() }

    private func listening(_ text: String) -> some View {
        card("waveform", text.isEmpty ? tr("正在听…") : text, VoiceExample.text) {
            button(tr("取消"), "xmark") { logger.cancel() }
            button(tr("说完了"), "checkmark", prominent: true) { Task { await logger.finish() } }
        }
    }

    private func card(_ symbol: String, _ title: String, _ detail: String, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.variableColor.iterative, isActive: symbol == "waveform")
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack(spacing: 8, content: buttons)
        }
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .accessibilityIdentifier("voiceBar")
    }

    private func button(_ title: String, _ symbol: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .frame(width: 44, height: 44)
                .background(prominent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// 圆圈走完就不再问了
private struct UndoButton: View {
    let seconds: Double
    let action: () -> Void
    @State private var left = 1.0

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle()
                    .trim(from: 0, to: left)
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .background(Circle().stroke(.white.opacity(0.35), lineWidth: 2.5))
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                Text(tr("撤销")).font(.subheadline.weight(.semibold)).fixedSize()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(Color.accentColor, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("撤销"))
        .onAppear { withAnimation(.linear(duration: seconds)) { left = 0 } }
    }
}
