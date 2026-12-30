import AVFAudio
import Speech
import SwiftData
import SwiftUI

/// 浮在底部的键：右下角的话筒，训练页左下角的加号，一样大、一样高。做成按钮或菜单以后还要加上 `.floats()`
struct FloatingKey: View {
    let symbol: String
    var color = Color.link
    var isFloating = true
    /// 离屏幕边和标签栏多远；页面底部要让出多高，内容才不会停在键下面
    static let margin: CGFloat = 16, room: CGFloat = 76

    var body: some View {
        let icon = Image(systemName: symbol).font(.system(size: 21, weight: .medium)).foregroundStyle(color).frame(width: 52, height: 52)
        if isFloating, GlassSetting.shared.isOn { icon.contentShape(.circle) } else { icon.background { KeyCap(radius: 17).shadow(color: .floatShadow, radius: 8, y: 6) }.contentShape(.rect(cornerRadius: 17)) }
    }
}

/// iOS 26 起，浮着的键是系统的液态玻璃，和底栏一样。以前的系统、打开了「降低透明度」或「增强对比度」时是实色的立体键
@MainActor @Observable
private final class GlassSetting {
    static let shared = GlassSetting()
    private(set) var isOn = GlassSetting.isWanted

    /// 直接问系统设置：日间我们自己把窗口调成了高对比一档，从环境里读到的总是「增强」
    private static var isWanted: Bool {
        guard #available(iOS 26, *) else { return false }
        return !UIAccessibility.isReduceTransparencyEnabled && !UIAccessibility.isDarkerSystemColorsEnabled
    }
    private init() {
        for name in [UIAccessibility.reduceTransparencyStatusDidChangeNotification, UIAccessibility.darkerSystemColorsStatusDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { GlassSetting.shared.isOn = GlassSetting.isWanted } }
        }
    }
}

extension View {
    /// 玻璃要加在按钮或菜单外面：加在菜单的图标上，弹出时影子会被切成方块
    @ViewBuilder func floats(_ isFloating: Bool = true) -> some View {
        if #available(iOS 26, *), isFloating, GlassSetting.shared.isOn {
            // 日间窗口是高对比一档，玻璃会变得几乎不透，这里和底栏一样留在普通档
            glassEffect(.regular.tint(.glass).interactive(), in: .circle).environment(\._colorSchemeContrast, .standard)
        } else { self }
    }
}

/// 话筒：每一页都在右下角同一个位置
struct MicKey: View {
    /// 底下是实色面板、不是浮在内容上的，用立体键
    var isFloating = true
    private var logger: VoiceLogger { .shared }
    @State private var isDenied = false

    var body: some View {
        Button { Task { try? await logger.record() } } label: { FloatingKey(symbol: isDenied ? "mic.slash.fill" : "mic.fill", color: isDenied ? .ink3 : .link, isFloating: isFloating) }
        .buttonStyle(.plain)
        .floats(isFloating)
        .accessibilityLabel(logger.isTraining ? tr("说一组") : tr("说话"))
        .accessibilityIdentifier("mic")
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in check() }
        .onAppear(perform: check)
    }

    private func check() { isDenied = AVAudioApplication.shared.recordPermission == .denied || [.denied, .restricted].contains(SFSpeechRecognizer.authorizationStatus()) }
}

extension View {
    /// 右下角放话筒，说话时换成对话框。页面底部给话筒留的空见 AboveMic
    func talks(_ isOn: Bool = true) -> some View { modifier(TalkingPage(isOn: isOn)) }
}

/// 底部有按钮的页面把话筒往上推，不压着按钮
@MainActor @Observable
private final class MicSpot {
    static let shared = MicSpot()
    var bars: [UUID: CGFloat] = [:]
    var lift: CGFloat { bars.values.max() ?? 0 }
    /// 话筒从屏幕的哪个高度往上排
    var floor: CGFloat?
}

extension View {
    /// 固定在底部的主要按钮
    func bottomBar(@ViewBuilder _ content: () -> some View) -> some View { modifier(BottomBar(bar: content())) }
}

/// 滚到底时最后一行停在话筒上面，不被挡住。话筒在导航外面，它留的空传不进来，所以每一页按话筒的实际位置自己留。
/// 弹出来的页面一直到屏幕底，没有这个话筒，不用留
struct AboveMic: ViewModifier {
    @State private var bottom: CGFloat?
    private var room: CGFloat {
        let spot = MicSpot.shared
        guard let floor = spot.floor, let bottom, bottom < floor + 1 else { return 0 }
        return min(FloatingKey.room, max(0, FloatingKey.room + spot.lift - (floor - bottom)))
    }

    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, room).overlay(alignment: .bottom) {
            Color.clear.frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom = $0 }
        }
    }
}

private struct BottomBar<Bar: View>: ViewModifier {
    let bar: Bar
    @State private var id = UUID()
    @State private var height: CGFloat = 0
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 6) { bar }
                    .buttonStyle(.main)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0; update() }
                    .padding(.vertical, height > 0 ? 10 : 0)
                    .background(Color.page)
            }
            .onAppear { isShown = true; update() }
            .onDisappear { isShown = false; update() }
    }
    private func update() { MicSpot.shared.bars[id] = isShown && height > 0 ? height + 20 : nil }
}

private struct TalkingPage: ViewModifier {
    @Environment(Session.self) private var session
    let isOn: Bool

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottomTrailing) {
            // 训练页盖在上面时用它自己的话筒
            if isOn, session.presented == nil {
                ZStack(alignment: .bottomTrailing) {
                    if VoiceLogger.shared.isQuiet { MicKey().padding(FloatingKey.margin).padding(.bottom, MicSpot.shared.lift).transition(.opacity) }
                    VoicePanel()
                    Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { MicSpot.shared.floor = $0 }
                }
                .ignoresSafeArea(.keyboard)
                .animation(.snappy, value: VoiceLogger.shared.isQuiet)
            }
        }
    }
}

extension VoiceLogger {
    /// 从屏幕底边的安全区往上，让开标签栏、底部按钮和话筒
    var roomForTabs: CGFloat { 50 + FloatingKey.room + MicSpot.shared.lift }
    var isQuiet: Bool { if case .idle = phase { true } else { false } }
}

/// 说话时从底部升起的对话框：右边蓝色是你说的，左边灰色是 App 回的
struct VoicePanel: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @State private var isEditing = false
    /// 「确定」刚换成下一步的键，先这么多秒不收点按
    @State private var hold: Double?
    @State private var didConfirm = false
    /// 问要不要更新模板时，对话框在那一页上面，下面那一页的不显示
    var isOverTemplate = false
    private var logger: VoiceLogger { .shared }

    var body: some View {
        ZStack(alignment: .bottom) {
            if !logger.isQuiet, isOverTemplate == (TemplateAsk.shared.asking != nil) {
                VStack(alignment: .leading, spacing: 8) { content }
                    .overlay { if hold != nil { Color.clear.contentShape(.rect).onTapGesture {}.accessibilityHidden(true) } }
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 14)
                    .frame(maxWidth: 520)
                    // 影子只给底板，不然里面的气泡和按钮也会各自投影，看着发灰
                    .background { RoundedRectangle(cornerRadius: 28).fill(Color.tray).shadow(color: .popShadow, radius: 22, y: 12) }
                    .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(Color.hairline) }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("voicePanel")
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: logger.isQuiet)
        // 「确定」连点两下，第二下会落在同一个位置的「改计划」「存好」「撤销」上，所以刚换过去时不算数。
        // 没点「确定」、说完自己停的，只防手指正要按时画面刚好换掉
        .onChange(of: canConfirm) { if canConfirm { didConfirm = false } else if !logger.isQuiet { hold = didConfirm ? 0.6 : 0.3 } }
        .task(id: hold) {
            guard let seconds = hold else { return }
            try? await Task.sleep(for: .seconds(seconds))
            hold = nil
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sheet(isPresented: $isEditing) {
            if let draft = logger.draft { TemplateDraftEditor(draft: draft) { new in logger.edit { $0 = new } } }
        }
    }

    /// 画面上是「取消」和「确定」
    private var canConfirm: Bool {
        guard logger.draft == nil, logger.homeQuestion == nil else { return false }
        return switch logger.phase { case .starting, .listening, .working: true; default: false }
    }

    @ViewBuilder private var content: some View {
        switch logger.phase {
        case .idle: EmptyView()
        case .question where logger.consent != nil: askingConsent
        case .template: if let draft = logger.draft { template(draft, isListening: false) }
        case .starting where logger.draft != nil, .listening where logger.draft != nil, .working where logger.draft != nil: if let draft = logger.draft { template(draft, isListening: true) }
        case .question where logger.homeQuestion != nil: asking(isListening: false)
        case .starting where logger.homeQuestion != nil, .listening where logger.homeQuestion != nil, .working where logger.homeQuestion != nil: asking(isListening: true)
        case .starting: listening("", isWorking: false, isReady: false)
        case .listening(let text): listening(text, isWorking: false)
        case .working(let text): listening(text, isWorking: true)
        case .logged(let note):
            mine
            reply(note.answer)
            if let warning = note.warning { reply(warning) }
            HStack { UndoButton(seconds: logger.undoWindow) { logger.undo() }.id(logger.logCount) }.padding(.top, 6)
        case .answer(let note):
            mine
            reply(note.answer)
            if let warning = note.warning { reply(warning) }
            HStack { button(tr("好", "done")) { logger.dismiss() } }.padding(.top, 6)
                .task(id: logger.logCount) { await hide(after: 10) }
        case .question(let question):
            mine
            reply(question)
            HStack(spacing: 10) {
                button(tr("关闭")) { logger.dismiss() }
                Button(tr("回答"), action: record).buttonStyle(MainButtonStyle(height: 48))
            }
            .padding(.top, 6)
        case .confirm(let change):
            mine
            if let note = logger.doneToday { reply(note.answer) }
            PlanChangeList(change: change)
            HStack(spacing: 10) {
                button(tr("不改")) { logger.decline() }
                Button(tr("改计划")) { logger.confirm() }.buttonStyle(MainButtonStyle(height: 48))
                // 也可以直接说「可以」，或者换个改法
                Button(action: record) { Image(systemName: "mic.fill").frame(width: 48, height: 48).background(Color.fill, in: .circle) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("说话"))
            }
            .padding(.top, 6)
        case .failed(let error):
            mine
            if let note = logger.homeNote { reply(note) }
            if logger.choices.isEmpty { reply(logger.misses > 1 && error.isMiss ? tr("还是没听懂，直接点屏幕吧") : error.message) } else {
                reply(logger.misses > 1 ? tr("还是没听懂，直接点下面的吧") : error.message + tr("。是不是想："))
                choiceButtons
            }
            HStack(spacing: 10) {
                button(tr("关闭")) { logger.dismiss() }
                if error == .denied {
                    button(tr("去设置")) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                } else {
                    button(tr("重说"), action: record)
                }
            }
            .padding(.top, 6)
        }
    }

    /// 没在训练时问一句：点一下，或者说「对」「第二个」。听和不听时按钮都在同一个位置，手指不会落空
    @ViewBuilder private func asking(isListening: Bool) -> some View {
        mine
        if let note = logger.homeNote { reply(note) }
        reply(logger.homeQuestion ?? "")
        choiceButtons
        HStack(spacing: 10) {
            button(logger.choices.count == 1 ? tr("不是") : tr("都不是")) { logger.dismiss() }
            Button { if isListening { Task { await logger.finish() } } else { record() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: isListening ? "waveform" : "mic.fill").symbolEffect(.variableColor.iterative, isActive: isListening).accessibilityHidden(true)
                    Text(isListening ? tr("正在听…") : tr("回答"))
                }
            }
            .buttonStyle(MainButtonStyle(isQuiet: true, height: 48))
        }
    }

    /// 新建或修改模板：一边说一边列，看过再存
    @ViewBuilder private func template(_ draft: TemplateDraft, isListening: Bool) -> some View {
        mine
        if let note = logger.homeNote { reply(note) }
        if let text = logger.draftProblem ?? draft.reply { reply(text) }
        TemplateDraftCard(draft: draft) {
            if isListening { logger.cancel() }
            isEditing = true
        }
        HStack(spacing: 10) {
            button(draft.isNew ? tr("不建了") : tr("不改了")) { logger.dismiss() }
            if draft.isBuilding {
                Button(tr("好了", "building")) { logger.edit { $0.isBuilding = false } }.buttonStyle(MainButtonStyle(height: 48)).disabled(draft.rows.isEmpty)
            } else {
                Button(tr("存好")) { logger.saveDraft() }.buttonStyle(MainButtonStyle(height: 48)).disabled(!draft.isReady).accessibilityIdentifier("saveDraft")
            }
            Button { if isListening { Task { await logger.finish() } } else { record() } } label: {
                Image(systemName: isListening ? "waveform" : "mic.fill").symbolEffect(.variableColor.iterative, isActive: isListening).frame(width: 48, height: 48).background(Color.fill, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isListening ? tr("确定") : tr("说话"))
        }
        .padding(.top, 6)
    }

    private var choiceButtons: some View {
        VStack(spacing: 8) {
            ForEach(logger.choices) { choice in
                Button(choice.title) { logger.pick(choice) }
                    .buttonStyle(MainButtonStyle(isQuiet: logger.choices.count > 1, height: 48))
                    .accessibilityIdentifier("voiceChoice")
            }
        }
        .padding(.top, 6)
    }

    @ViewBuilder private var askingConsent: some View {
        mine
        reply(logger.consent.map(VoiceProvider.homeQuestion) ?? "")
        HStack(spacing: 10) {
            button(tr("不用")) { Task { await logger.allowHome(false) } }
            Button(tr("同意")) { Task { await logger.allowHome(true) } }.buttonStyle(MainButtonStyle(height: 48))
        }
        .padding(.top, 6)
    }

    /// isReady：麦克风开好了。没开好先不说「正在听」，也不催人开口，不然头几个字会漏掉
    @ViewBuilder private func listening(_ text: String, isWorking: Bool, isReady: Bool = true) -> some View {
        reply(isReady ? prompt : tr("正在打开麦克风…"))
        if text.isEmpty {
            FlowRow(spacing: 8) {
                ForEach(examples, id: \.self) { example in
                    Button(example) { Task { await logger.submit(example) } }
                        .font(.subheadline)
                        .foregroundStyle(Color.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .overlay { Capsule().strokeBorder(Color.ghost, lineWidth: 1.5) }
                        .contentShape(.capsule)
                        .buttonStyle(.plain)
                }
            }
        }
        bubble(isMine: true) {
            HStack(spacing: 8) {
                if !text.isEmpty { Text(text) }
                Image(systemName: isWorking ? "ellipsis" : "waveform").symbolEffect(.variableColor.iterative, isActive: isReady).opacity(isReady ? 1 : 0.35).font(text.isEmpty ? .title2 : .body).accessibilityHidden(true)
            }
            .frame(minHeight: 24)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(!isReady ? tr("正在打开麦克风…") : text.isEmpty ? tr("正在听…") : text)
        HStack(spacing: 10) {
            button(tr("取消")) { logger.cancel() }
            button(tr("确定")) {
                didConfirm = true
                Task { await logger.finish() }
            }
            .disabled(text.isEmpty || isWorking)
        }
        .padding(.top, 6)
    }

    private func record() { Task { try? await logger.record() } }

    private var prompt: String {
        if logger.change != nil { return tr("以后的计划这样改？") }
        return logger.question?.question ?? (logger.isTraining ? tr("说重量和次数，我先填好。说「做完了」才打勾") : tr("你说"))
    }

    private var examples: [String] {
        if logger.change != nil { return [tr("可以", "spoken"), tr("不用了", "spoken")] }
        if logger.question != nil { return [] }
        if !logger.pageExamples.isEmpty { return logger.pageExamples }
        guard logger.isTraining else { return VoiceHome.examples(in: context) }
        guard let workout = context.activeWorkout, let step = TrainingFlow.next(in: workout), step.entry.mode.usesReps else {
            return (context.activeWorkout.flatMap(TrainingFlow.next) == nil ? [] : [tr("做完了", "spoken")]) + [tr("加深蹲，4 组 8 个")] + (context.activeWorkout.map(TrainingFlow.isAllDone) == true ? [tr("结束训练")] : [])
        }
        let load = step.set.weightKg > 0 ? "\(unit.number(step.set.weightKg)) \(spokenUnit) " : ""
        // 两句摆在一起，看得出说了「做完了」才算完成
        let set = load + tr("\(step.set.reps) 个", "spoken reps")
        return [set, tr("\(set)，做完了", "spoken"), tr("加深蹲，4 组 8 个")]
    }
    private var spokenUnit: String { unit == .lb ? tr("磅") : unit == .jin ? tr("斤") : tr("公斤") }

    // MARK: 零件

    @ViewBuilder private var mine: some View { if !logger.said.isEmpty { bubble(isMine: true) { Text(logger.said) } } }
    private func reply(_ text: String) -> some View { bubble(isMine: false) { Text(text) } }

    private func bubble(isMine: Bool, @ViewBuilder content: () -> some View) -> some View {
        content()
            .font(.body)
            .foregroundStyle(isMine ? Color.onBrand : .ink)
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .background(isMine ? Color.brand : .fill, in: .rect(cornerRadii: .init(topLeading: 20, bottomLeading: isMine ? 20 : 6, bottomTrailing: isMine ? 6 : 20, topTrailing: 20)))
            .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
            .padding(isMine ? .leading : .trailing, 44)
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(MainButtonStyle(isQuiet: true, height: 48))
    }

    private func hide(after seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
        guard !Task.isCancelled else { return }
        if case .answer = logger.phase { logger.dismiss() }
    }
}

extension VoiceError {
    /// 听到了但不明白；麦克风之类的问题不算
    var isMiss: Bool { if case .notUnderstood = self { true } else { false } }
}

/// 改长期计划前，先看改前改后
private struct PlanChangeList: View {
    let change: PlanChange

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("以后的计划这样改？")).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(change.rows.enumerated()), id: \.offset) { _, row in line(row) }
                    ForEach(change.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.ink2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 220)
            .fixedSize(horizontal: false, vertical: true)
            Text(tr("「\(change.program)」里还没练的 \(change.count) 次会改，正在练的这次不变。")).font(.footnote).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(Color.fill, in: .rect(cornerRadius: 20))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("planChange")
    }

    private func line(_ row: PlanChange.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.day).font(.footnote).foregroundStyle(Color.ink2)
            if let before = row.before { Text(before).strikethrough().foregroundStyle(Color.ink2).accessibilityLabel(tr("改前：\(before)")) }
            if let after = row.after { Text(after).fontWeight(.semibold).accessibilityLabel(tr("改后：\(after)")) }
        }
    }
}

/// 圆圈走完就不再问了
private struct UndoButton: View {
    let seconds: Double
    let action: () -> Void
    @State private var left = 1.0

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle()
                    .trim(from: 0, to: left)
                    .stroke(Color.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .background(Circle().stroke(Color.ghost, lineWidth: 2.5))
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                Text(tr("撤销"))
            }
        }
        .buttonStyle(MainButtonStyle(isQuiet: true, height: 48))
        .accessibilityLabel(tr("撤销"))
        .onAppear { withAnimation(.linear(duration: seconds)) { left = 0 } }
    }
}

/// 一行放不下就换行
struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = place(subviews, in: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, place(subviews, in: bounds.width)) { view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size)) }
    }
    private func place(_ subviews: Subviews, in width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return subviews.map { view in
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(.init(width: width, height: nil)) }
            if x > 0, x + size.width > width { (x, y, line) = (0, y + line + spacing, 0) }
            defer { (x, line) = (x + size.width + spacing, max(line, size.height)) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
