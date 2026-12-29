import SwiftData
import SwiftUI

/// 从下面升起的一页：「更新模板「练胸日」？这次有 3 处和模板不一样」。盖在总结页或首页上面
struct TemplateAskLayer: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 答完了
    var onEnd: () -> Void = {}
    private var ask: TemplateAsk { .shared }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let asking = ask.asking {
                Color.scrim.ignoresSafeArea().accessibilityHidden(true).transition(.opacity)
                TemplateAskCard(asking: asking, answer: answer).transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .offset(y: 60)))
                VoicePanel(isOverTemplate: true)
            }
        }
        .animation(.spring(duration: 0.38, bounce: 0.12), value: ask.asking != nil)
    }

    private func answer(_ updates: Bool) {
        guard ask.asking != nil else { return }
        if updates { ask.update(in: context) } else { ask.decline() }
        onEnd()
    }
}

private struct TemplateAskCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let asking: TemplateAsk.Asking
    let answer: (Bool) -> Void
    @State private var drag: CGFloat = 0
    /// 刚升起来时不接点击：连点「结束」的第二下会落在这一页上
    @State private var isReady = false
    @AccessibilityFocusState private var readsTitle: Bool

    private var changes: [TemplateDiff.Change] { asking.diff.changes }

    var body: some View {
        VStack(spacing: 13) {
            ViewThatFits(in: .vertical) {
                list
                ScrollView { list }.scrollBounceBehavior(.basedOnSize)
            }
            buttons
        }
        .padding(16)
        .padding(.top, 4)
        .frame(maxWidth: 520)
        .background { RoundedRectangle(cornerRadius: 24).fill(Color.sheet).shadow(color: .panelShadow, radius: 24, y: -4) }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .offset(y: drag)
        // 往下划就是不改
        .gesture(DragGesture(minimumDistance: 14).onChanged { drag = max(0, $0.translation.height) }.onEnded { value in
            if value.translation.height > 90 || value.predictedEndTranslation.height > 240 { answer(false) } else { withAnimation(.snappy) { drag = 0 } }
        })
        .allowsHitTesting(isReady)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { answer(false) }
        .accessibilityIdentifier("templateAsk")
        .task {
            TrainingKeyboard.hide()
            VoiceLogger.shared.page = heard
            VoiceLogger.shared.pageExamples = TemplateAsk.examples
            try? await Task.sleep(for: .milliseconds(600))
            isReady = true
            readsTitle = true
        }
        .onDisappear { (VoiceLogger.shared.page, VoiceLogger.shared.pageExamples) = (nil, []) }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 7) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("更新模板「\(asking.routine.displayName)」？")).font(.title3.weight(.semibold)).foregroundStyle(Color.ink)
                Text(tr("这次有 \(changes.count) 处和模板不一样")).font(.footnote).foregroundStyle(Color.ink2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.bottom, 5)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($readsTitle)
            ForEach(changes) { change in line(change, isOn: asking.picked.contains(change.id)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ change: TemplateDiff.Change, isOn: Bool) -> some View {
        Button { TemplateAsk.shared.toggle(change.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(isOn ? Color.onBrand : .ink3, isOn ? Color.brand : .ink3)
                    .accessibilityHidden(true)
                let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
                row {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(change.title).font(.subheadline).foregroundStyle(Color.ink)
                        Text(change.detail).font(.caption).foregroundStyle(Color.ink3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !change.new.isEmpty { value(change).layoutPriority(1) }
                }
                .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(minHeight: 52)
            .background(Color.row, in: .rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([change.title, change.detail, change.old.isEmpty ? change.new : tr("从 \(change.old) 改成 \(change.new)")].filter { !$0.isEmpty }.joined(separator: tr("，")))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("templateChange")
    }

    private func value(_ change: TemplateDiff.Change) -> some View {
        Text("\(Text(change.old.isEmpty ? "" : change.old + " → ").foregroundStyle(Color.ink3))\(Text(change.new).foregroundStyle(Color.ink))").font(.din(16, relativeTo: .callout)).lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.7)
    }

    /// 字太大一行放不下时，「更新模板」单独一行
    private var buttons: some View {
        let isLarge = typeSize.isAccessibilitySize
        return VStack(spacing: 12) {
            if isLarge { updateButton }
            HStack(spacing: 10) {
                Button(tr("这次不改")) { answer(false) }.buttonStyle(MainButtonStyle(.quiet, height: 48)).accessibilityIdentifier("keepTemplate")
                if !isLarge { updateButton }
                Button { Task { try? await VoiceLogger.shared.record() } } label: { Image(systemName: "mic.fill").dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(width: 48, height: 48).foregroundStyle(Color.ink).background(Color.fill, in: .circle) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("说话"))
                    .accessibilityIdentifier("templateMic")
            }
        }
        .padding(.bottom, 3)
    }
    private var updateButton: some View {
        Button(updateTitle) { answer(true) }.buttonStyle(MainButtonStyle(height: 48)).disabled(!asking.isReady).accessibilityIdentifier("updateTemplate")
    }

    private var updateTitle: String {
        if asking.picked.isEmpty { return tr("选一处再更新") }
        if asking.leavesNothing { return tr("至少留一个动作") }
        return asking.picked.count == changes.count ? tr("更新模板") : tr("更新 \(asking.picked.count) 处")
    }

    /// 说「更新」「不改」也行
    private func heard(_ text: String) -> VoiceLogger.Note? {
        guard let updates = TemplateAsk.understand(text), let asking = TemplateAsk.shared.asking else { return .init(exercise: "", detail: tr("说「更新」或「不改」")) }
        if updates, !asking.isReady { return .init(exercise: "", detail: updateTitle) }
        Task { VoiceLogger.shared.dismiss(); answer(updates) }
        return .init(exercise: "", detail: updates ? tr("更新模板") : tr("这次不改"))
    }
}

// MARK: - 首页

extension View {
    /// 手表、锁屏或语音结束的，在这里补问；「模板已更新」也在这里显示
    func asksTemplateUpdate() -> some View { modifier(AsksTemplateUpdate()) }
}

private struct AsksTemplateUpdate: ViewModifier {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @Environment(Session.self) private var session
    private var ask: TemplateAsk { .shared }

    /// 训练页和总结页都收起来了，App 开着
    private var isDue: Bool { ask.pending != nil && session.presented == nil && !session.isOverSheet && FinishFlow.shared.draft == nil && phase == .active }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { TemplateNotice() }
            // 训练页盖在上面时由它来问
            .overlay { if session.presented == nil { TemplateAskLayer() } }
            .onChange(of: isDue, initial: true) { if isDue { ask.ask(in: context) } }
    }
}

/// 「模板已更新 3 处　撤销」，在标签栏和话筒上面停几秒
private struct TemplateNotice: View {
    private var ask: TemplateAsk { .shared }

    var body: some View {
        ZStack {
            if let notice = ask.notice {
                HStack(spacing: 10) {
                    Text(notice.text).frame(maxWidth: .infinity, alignment: .leading)
                    if notice.canUndo { Button(tr("撤销")) { ask.undo() }.fontWeight(.semibold).frame(minWidth: 44, minHeight: 46).contentShape(.rect).buttonStyle(.plain).accessibilityIdentifier("undoTemplate") }
                }
                .font(.subheadline)
                .foregroundStyle(Color.doneInk)
                .padding(.horizontal, 16)
                .frame(minHeight: 46)
                .background { RoundedRectangle(cornerRadius: 14).fill(Color.donePale).shadow(color: .popShadow, radius: 14, y: 6) }
                .frame(maxWidth: 520)
                .padding(.horizontal, 16)
                .padding(.bottom, VoiceLogger.shared.roomForTabs)
                .transition(.opacity.combined(with: .offset(y: 12)))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("templateNotice")
                .task(id: notice.id) {
                    let seconds: Double = !notice.canUndo ? 4 : UIAccessibility.isVoiceOverRunning ? 20 : 8
                    try? await Task.sleep(for: .seconds(seconds))
                    if !Task.isCancelled { ask.hideNotice(notice.id) }
                }
            }
        }
        .animation(.snappy, value: ask.notice)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}
