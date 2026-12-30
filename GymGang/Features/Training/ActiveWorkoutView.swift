import SwiftData
import SwiftUI

/// 训练中页面。点「结束」后原地换成总结页，还能回来接着练。
struct ActiveWorkoutView: View {
    @Environment(Session.self) private var session
    @Environment(\.modelContext) private var context
    @Bindable var workout: Workout

    var body: some View {
        if workout.endedAt != nil || FinishFlow.shared.isFinishing(workout) {
            // 存好以后，和模板不一样就先问一句再收起来
            WorkoutSummaryView(workout: workout) { if !TemplateAsk.shared.ask(in: context) { session.presented = nil } }
                // 问的时候底下这页对读屏藏起来，不然字最大时读屏按不到问题里的按钮
                .accessibilityHidden(TemplateAsk.shared.asking != nil)
                .overlay { TemplateAskLayer { session.presented = nil } }
        } else {
            NextFrame(color: .page) { TrainingView(workout: workout) }
        }
    }
}

/// 一次只显示一组：第几组、多重、几个。做完就换成休息倒计时，再换成下一组。
private struct TrainingView: View {
    @Environment(\.modelContext) private var context
    @Environment(Session.self) private var session
    @Environment(RestTimer.self) private var timer
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(TrainingPref.countdown) private var countdown = true
    @Bindable var workout: Workout

    @State private var previous = PreviousSets()
    /// 正在改的、已经做完的一组
    @State private var fixing: SetEntry?
    @State private var sheet: Sheet?
    /// 弹窗里的内容是从「全部动作」原地换来的
    @State private var isSwapped = false
    /// 等 sheet 关闭后再执行，避免 sheet 还在读取被删除的对象
    @State private var afterClose: (() -> Void)?
    /// 整页放得下，不用滚动
    @State private var fits = false
    @State private var editing = false
    @State private var bottomInset: CGFloat = 34
    /// 正在直接输入重量、打开了选刻度的面板、正在自己填刻度
    @State private var typesWeight = false
    @State private var picksStep = false
    @State private var typesStep = false
    @State private var nothingDone = false
    @State private var asksEnd = false
    @State private var rested = Rested()
    /// 什么时候说的不轮着做了
    @State private var unpairedAt = Date.distantPast

    private enum Sheet: Identifiable {
        case all, pick, more, settings(WorkoutEntry), demo(Exercise, MotionSubject), plates(WorkoutEntry, Double)
        /// 都算同一个弹窗：从「全部动作」点进设置时原地换内容，不用先收起来再开一个
        var id: Int { 0 }
    }
    private enum Page {
        case empty
        case set(SetEntry, WorkoutEntry)
        case rest(TrainingFlow.Step?)
        /// 选中的动作已经做完了，别的还有
        case entryDone(WorkoutEntry)
        /// 都做完了，停在这里等用户加动作或结束。带着刚做的那个，想再来一组也行
        case allDone(WorkoutEntry)
    }

    private var page: Page {
        let entries = workout.sortedEntries
        guard !entries.isEmpty else { return .empty }
        if let fixing, let entry = fixing.entry, entries.contains(where: { $0 === entry }) { return .set(fixing, entry) }
        let step = TrainingFlow.next(in: workout)
        if timer.endDate != nil { return .rest(step) }
        if let step { return .set(step.set, step.entry) }
        let done = VoiceLogger.shared.current(in: workout) ?? entries[0]
        return TrainingFlow.isAllDone(workout) ? .allDone(done) : .entryDone(done)
    }

    var body: some View {
        let page = page
        VStack(spacing: 0) {
            header
            GeometryReader { geo in
                ScrollView {
                    content(page, size: CGSize(width: geo.size.width - 40, height: geo.size.height))
                        .padding(.horizontal, 20)
                        .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
                        .answersTouchesAtOnce(fits)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height <= $0.containerSize.height + 1 } action: { fits = $1 }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar(page) }
        .overlay(alignment: .bottom) { VoicePanel() }
        .pageBackground()
        .onAppear { VoiceLogger.shared.openWorkout = workout }
        .onDisappear { if VoiceLogger.shared.openWorkout === workout { VoiceLogger.shared.openWorkout = nil } }
        .onChange(of: VoiceLogger.shared.logCount) { (fixing, picksStep) = (nil, false) }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { _ in
            editing = true
            if !typesStep { picksStep = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) { _ in editing = false }
        .sensoryFeedback(.success, trigger: workout.completedSets.count) { $0 < $1 }
        .alert(tr("还没有完成的组"), isPresented: $nothingDone) {
            Button(tr("继续训练"), role: .cancel) {}
            Button(tr("放弃训练"), role: .destructive, action: discard)
        } message: {
            Text(tr("做完一组点「完成」，才会记录下来。"))
        }
        .confirmationDialog(tr("什么时候练完的？"), isPresented: $asksEnd, titleVisibility: .visible, presenting: forgottenEnd) { end in
            Button(tr("按 \(momentText(end)) 结束")) { finish(at: end) }
            Button(tr("现在结束")) { finish(at: Date()) }
        } message: { end in
            Text(tr("最后一组是 \(momentText(end)) 做完的。"))
        }
        .sheet(item: $sheet, onDismiss: runAfterClose) { sheet in
            switch sheet {
            case .all:
                NextFrame(color: .page) { WorkoutEntriesView(workout: workout, onAction: pick) }
            case .pick:
                NextFrame(color: .page) { NavigationStack { ExerciseListView { add($0) } }.announcesScreen(isSwapped) }
            case .more:
                NextFrame(color: .page) { WorkoutMoreView(workout: workout) { closeSheet(then: discard) }.announcesScreen(isSwapped) }
            case .settings(let entry):
                EntrySettingsView(entry: entry, workout: workout) { action in
                    closeSheet { perform(action, on: entry) }
                }
                .announcesScreen(isSwapped)
            case let .demo(exercise, subject):
                ExerciseMotionSheet(exercise: exercise, subject: subject)
            case let .plates(entry, kg):
                NavigationStack {
                    PlateCalculatorView(equipment: entry.exercise?.equipment ?? .barbell, weights: entry.sortedSets.map(\.weightKg), initial: kg)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("关闭")) { self.sheet = nil } } }
                }
            }
        }
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 0) {
            Button { session.presented = nil } label: { RoundKey(symbol: "chevron.down") }.accessibilityLabel(tr("最小化")).frame(width: 70, alignment: .leading)
            Button { sheet = .more } label: {
                HStack(spacing: 11) {
                    Text(workout.displayName).lineLimit(1).minimumScaleFactor(0.8)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(durationText(workout.duration)).monospacedDigit().fixedSize()
                    }
                }
                .sized(16, .semibold, as: .callout)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(.rect)
            }
            .accessibilityLabel(tr("\(workout.displayName)，训练时长 \(durationText(workout.duration))"))
            .accessibilityHint(tr("更多"))
            Button(action: end) { Text(tr("结束")).sized(16, .semibold, as: .callout).foregroundStyle(Color.link).frame(width: 70, height: 48, alignment: .trailing).contentShape(.rect) }
                .accessibilityLabel(tr("完成训练"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 20)
        .frame(minHeight: 58)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    // MARK: - 中间

    @ViewBuilder private func content(_ page: Page, size: CGSize) -> some View {
        let isShort = size.height < 500, width = size.width
        switch page {
        case .empty:
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("先选一个动作")).sized(31, .bold, as: .title).tracking(-0.6)
                Text(tr("从动作库里挑，或者按话筒说「加深蹲，4 组 8 个」。")).sized(16, as: .callout).foregroundStyle(Color.ink2)
            }
            .padding(.top, 26)
        case .set(let set, let entry):
            SetPage(set: set, entry: entry, isFixing: set === fixing, isShort: isShort, width: width, previous: previous(for: set, in: entry), superset: superset(entry), rested: rested, nextWarmup: { nextWarmup(entry) }, typesWeight: $typesWeight, picksStep: $picksStep) { pick in
                select(pick, in: entry)
            } onSettings: {
                sheet = .settings(entry)
            } onDemo: {
                if let exercise = entry.exercise, let subject = MotionSubject(exercise) { sheet = .demo(exercise, subject) }
            } onPlates: {
                TrainingKeyboard.hide()
                sheet = .plates(entry, set.weightKg)
            } onDelete: {
                delete(set, from: entry)
            } onUncheck: {
                fixing = nil
                WorkoutService.setCompleted(set, false, timer: timer)
            } onUnit: { switchUnit() } onSets: { changeSets($0, of: entry) } onKind: { change(set, to: $0) } onWarmup: { addWarmup(to: entry) }
                // 按完「完成」不淡出：第一帧就是休息页，动的只是上面的东西
                .transition(.identity)
                .onAppear { rested.last = nil }
        case .rest(let step):
            RestPage(step: step, last: lastDone, size: size, isNewEntry: step.map { $0.entry !== lastDone?.entry } ?? false, partner: partner?.title, rested: rested, nextWarmup: { step.map { nextWarmup($0.entry) } ?? SetValues() }) { set in
                if let entry = set.entry { select(set, in: entry) }
            } onPair: { if let partner, let entry = lastDone?.entry { pair(partner, entry, next: partner) } } onKind: { if let step { change(step.set, to: $0) } } onWarmup: { if let step { addWarmup(to: step.entry) } }
                .transition(.identity)
                .onAppear { rested.last = lastDone?.persistentModelID }
        case .entryDone(let entry):
            VStack(alignment: .leading, spacing: 0) {
                SetStage(title: entry.title, headline: tr("做完了"), detail: TrainingFlow.total(entry), exercise: entry.exercise, isShort: isShort).frame(height: isShort ? 150 : 210).padding(.top, isShort ? 2 : 7)
                SetStations(entry: entry, current: nil, isFixing: false, width: width, from: justDone) { select($0, in: entry) }.padding(.top, 13)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        case .allDone(let entry):
            VStack(alignment: .leading, spacing: 0) {
                SetStage(title: workout.displayName, headline: tr("都做完了"), detail: tr("\((workout.entries ?? []).count) 个动作，\(workout.completedSets.count) 组"), exercise: entry.exercise, rail: SetDots.groups(workout), isShort: isShort).frame(height: isShort ? 150 : 210).padding(.top, isShort ? 2 : 7)
                SetStations(entry: entry, current: nil, isFixing: false, width: width, from: justDone) { select($0, in: entry) }.padding(.top, 13)
                HStack(spacing: 12) {
                    Text(entry.title).sized(16, .semibold, as: .callout).lineLimit(2).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    SetCountKey(entry: entry) { changeSets($0, of: entry) }
                }
                .frame(minHeight: 60)
                .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
                .padding(.top, 6)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    // MARK: - 底部

    private func bottomBar(_ page: Page) -> some View {
        VStack(spacing: 14) {
            if let exercise = stepExercise(page) {
                StepPanel(exercise: exercise, unit: unit, isTyping: editing, isCustom: Binding { typesStep } set: {
                    typesStep = $0
                    if $0 { picksStep = true }
                }) {
                    TrainingKeyboard.hide()
                    picksStep = false
                }
            } else if editing {
                HStack {
                    Spacer()
                    KeyboardConfirm().buttonStyle(.pill(on: true))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            } else {
                if !(workout.entries ?? []).isEmpty {
                    ExerciseStrip(workout: workout, current: fixing?.entry ?? VoiceLogger.shared.current(in: workout)) { go(to: $0) } onPair: { entry in
                        if let now = VoiceLogger.shared.current(in: workout) { pair(now, entry, next: now) }
                    } onUnpair: { unpair($0) } onSettings: { sheet = .settings($0) } onAll: { sheet = .all }
                }
                // 「结束训练」不放在「完成」「跳过休息」的位置：做完最后一组顺手再点一下，不能把训练结束了
                if case .allDone = page { Button(tr("结束训练")) { unlessJustDone(end) }.buttonStyle(MainButtonStyle(workout.isFree ? .quiet : .main)).padding(.horizontal, 20) }
                HStack(spacing: 12) {
                    mainButton(page)
                    MicKey(size: 62)
                }
                .padding(.horizontal, 20)
            }
        }
        .padding(.top, 9)
        // 有横条的手机下面本来就空着一截
        .padding(.bottom, bottomInset > 0 ? 5 : 12)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
        .background { if stepExercise(page) != nil { StepPanel.Backdrop() } }
        .background(Color.page)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .animation(.snappy(duration: 0.2), value: picksStep)
    }

    /// 正在给哪个动作选刻度
    private func stepExercise(_ page: Page) -> Exercise? {
        guard typesWeight || picksStep, case .set(_, let entry) = page else { return nil }
        return entry.exercise
    }

    // MARK: - 换动作

    /// 直接做这个动作，不管排在第几。在休息的话继续休息，只换接下来做什么；
    /// 接下来做什么换不了（它已经做完，或者本来就排在下面），就打开它刚做完的那组，看一眼或者改
    private func go(to entry: WorkoutEntry) {
        TrainingKeyboard.hide()
        let isSame = TrainingFlow.pending(entry) == nil || VoiceLogger.shared.current(in: workout) === entry
        fixing = timer.endDate != nil && isSame ? TrainingFlow.lastDone(entry.sets ?? []) : nil
        if fixing != nil { return }
        withAnimation(.snappy) { VoiceLogger.shared.choose(entry) }
        retitleRest()
    }
    /// 锁屏和通知上写的「接下来」也跟着换；没有要做的了就不用再休息
    private func retitleRest() {
        if TrainingFlow.isAllDone(workout) { return timer.stop() }
        if timer.current != nil, let step = TrainingFlow.next(in: workout) { timer.retitle(step.entry.title, next: TrainingFlow.position(step)) } else { LiveActivityController.refresh(timer.current) }
    }

    /// 加一组照抄最后一组，减一组只减没做的
    private func changeSets(_ up: Bool, of entry: WorkoutEntry) {
        if up { withAnimation(.snappy) { WorkoutService.addSet(to: entry, in: context) } } else {
            // 减掉的可能就是正显示着的这组，不能带动画：动画期间旧的那页还会读它
            WorkoutService.removeLastSet(from: entry, in: context)
            // 这个动作没有要做的了，接着做后面的
            if TrainingFlow.pending(entry) == nil { VoiceLogger.shared.choose(nil) }
        }
        retitleRest()
    }

    /// 只换类型，重量、次数、组数都不动。做完的组也能换
    private func change(_ set: SetEntry, to kind: SetKind) {
        guard set.kind != kind else { return }
        TrainingKeyboard.hide()
        picksStep = false
        withAnimation(.snappy(duration: 0.2)) { set.kind = kind }
        try? context.save()
        // 锁屏上写着是不是热身
        retitleRest()
    }

    /// 在接下来的正式组前面插一组热身，马上就做它。正在填的数字先收好，正式组一组不少
    private func addWarmup(to entry: WorkoutEntry) {
        TrainingKeyboard.hide()
        picksStep = false
        fixing = nil
        withAnimation(.snappy) { _ = WorkoutService.addWarmups(to: entry, in: context) }
        if VoiceLogger.shared.current(in: workout) !== entry { VoiceLogger.shared.choose(entry) }
        retitleRest()
    }

    private func nextWarmup(_ entry: WorkoutEntry) -> SetValues { WorkoutService.nextWarmup(for: entry, last: previous.warmups(for: entry.exercise)) }

    /// 刚做完最后一组，两个按钮才出现。连点两下「完成」的第二下不算
    private func unlessJustDone(_ action: () -> Void) {
        if Date().timeIntervalSince(lastDone?.completedAt ?? .distantPast) > 0.6 { action() }
    }

    /// 刚从一个没做完的动作换过来做了一组，多半是想两个轮着做。刚说了不轮着做，就不再问
    private var partner: WorkoutEntry? {
        guard (lastDone?.completedAt ?? .distantPast) > unpairedAt else { return nil }
        let recent = workout.completedSets.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }.prefix(2).compactMap(\.entry)
        guard recent.count == 2, recent[0] !== recent[1], recent.allSatisfy({ $0.supersetID.isEmpty && TrainingFlow.pending($0) != nil }) else { return nil }
        return recent[1]
    }
    /// 两个动作轮着做：一个一组，练完一轮再休息。已经在轮的再加进来一个
    private func pair(_ a: WorkoutEntry, _ b: WorkoutEntry, next: WorkoutEntry) {
        let members = workout.sortedEntries.filter { $0 === a || $0 === b || !a.supersetID.isEmpty && $0.supersetID == a.supersetID }
        withAnimation(.snappy) {
            WorkoutService.group(members, in: workout)
            VoiceLogger.shared.choose(next)
        }
        try? context.save()
        retitleRest()
    }

    /// 不轮着做了。做过的组和填着的数字都不动，还是接着做现在这个
    private func unpair(_ entry: WorkoutEntry) {
        let now = VoiceLogger.shared.current(in: workout)
        withAnimation(.snappy) {
            WorkoutService.leaveSuperset(entry, in: workout)
            VoiceLogger.shared.choose(now)
        }
        unpairedAt = Date()
        try? context.save()
        retitleRest()
    }

    @ViewBuilder private func mainButton(_ page: Page) -> some View {
        switch page {
        case .empty: Button(tr("添加动作")) { sheet = .pick }.buttonStyle(MainButtonStyle(height: 62))
        case .rest: Button(tr("跳过休息")) { timer.stop() }.buttonStyle(MainButtonStyle(height: 62))
        case .entryDone(let entry): Button(tr("再加一组")) { WorkoutService.addSet(to: entry, in: context) }.buttonStyle(MainButtonStyle(height: 62))
        case .allDone: Button { unlessJustDone { sheet = .pick } } label: { Label(tr("加动作"), systemImage: "plus") }.buttonStyle(MainButtonStyle(workout.isFree ? .main : .quiet, height: 62))
        case .set(let set, _) where set === fixing:
            Button(tr("改好了")) {
                fixing = nil
                try? context.save()
            }
            .buttonStyle(MainButtonStyle(height: 62))
        case .set(let set, let entry) where entry.mode == .duration:
            let running = SetStopwatch.shared.set === set
            Button(running ? tr("停") : tr("开始计时")) { toggleStopwatch(set) }.buttonStyle(MainButtonStyle(height: 62))
        case .set(let set, let entry):
            Button { complete(set) } label: { Label(tr("完成"), systemImage: "checkmark") }
                .buttonStyle(MainButtonStyle(.done, height: 62))
                .disabled(!set.values.isFilled(entry.mode))
                .accessibilityLabel(tr("完成这一组"))
        }
    }

    // MARK: - 做完一组

    private var lastDone: SetEntry? { TrainingFlow.lastDone(workout.completedSets) }
    private var justDone: PersistentIdentifier? { lastDone.flatMap { TrainingFlow.isJustDone($0) ? $0.persistentModelID : nil } }

    /// 不弹提示也不问：手机震一下，那一组打上勾。要改就点打了勾的那一组
    private func complete(_ set: SetEntry) {
        withAnimation(Moves.slide) { WorkoutService.setCompleted(set, true, timer: timer) }
        TrainingFlow.announce(set, unit: unit)
    }

    private func toggleStopwatch(_ set: SetEntry) {
        if SetStopwatch.shared.set === set { return SetStopwatch.shared.stop() }
        let timer = timer, unit = unit
        timer.stop()
        SetStopwatch.shared.start(set, target: countdown ? set.durationSeconds : 0) { set, end in
            WorkoutService.setCompleted(set, true, at: end, timer: timer)
            TrainingFlow.announce(set, unit: unit)
        }
    }

    private func select(_ set: SetEntry, in entry: WorkoutEntry) {
        TrainingKeyboard.hide()
        picksStep = false
        // 没做的组按顺序来，点了也只是回到该做的那组
        fixing = set.isCompleted ? set : nil
        if !set.isCompleted, VoiceLogger.shared.current(in: workout) !== entry { VoiceLogger.shared.choose(entry) }
    }

    private func delete(_ set: SetEntry, from entry: WorkoutEntry) {
        TrainingKeyboard.hide()
        if set === fixing { fixing = nil }
        picksStep = false
        if SetStopwatch.shared.set === set { SetStopwatch.shared.cancel() }
        WorkoutService.remove(set, from: entry, in: context)
        try? context.save()
    }

    private func switchUnit() {
        TrainingKeyboard.hide()
        UnitSwitch.toggle(in: context)
    }

    /// 和哪几个动作轮着做，连它自己；没有是空的
    private func superset(_ entry: WorkoutEntry) -> [String] { TrainingFlow.superset(entry).map(\.title) }

    /// 上次训练里同一序号的组；热身组不对比
    private func previous(for set: SetEntry, in entry: WorkoutEntry) -> SetValues? {
        guard let i = TrainingFlow.workIndex(set, in: entry) else { return nil }
        let sets = previous.sets(for: entry.exercise)
        return i < sets.count ? sets[i] : nil
    }

    // MARK: - 操作

    /// 在「全部动作」里点了什么。去设置、加动作时在原地换内容，不关掉再开
    private func pick(_ action: WorkoutEntriesView.Action) {
        switch action {
        case .choose(let entry):
            go(to: entry)
            sheet = nil
        case .settings(let entry): swap(to: .settings(entry))
        case .add: swap(to: .pick)
        case .more: swap(to: .more)
        case .discard: closeSheet(then: discard)
        }
    }
    private func swap(to new: Sheet) { (sheet, isSwapped) = (new, true) }

    private func closeSheet(then action: @escaping () -> Void) {
        afterClose = action
        sheet = nil
    }

    private func runAfterClose() {
        isSwapped = false
        let action = afterClose
        afterClose = nil
        action?()
    }

    private func add(_ exercise: Exercise) {
        // 正在做的动作还没做完，新加的排在后面，不打断
        let wasBusy = TrainingFlow.next(in: workout) != nil
        let entry = WorkoutService.add(exercise, to: workout, in: context)
        if !wasBusy { VoiceLogger.shared.choose(entry) }
        retitleRest()
    }

    private func perform(_ action: EntrySettingsView.Action, on entry: WorkoutEntry) {
        if SetStopwatch.shared.set?.entry === entry { SetStopwatch.shared.cancel() }
        fixing = nil
        let isCurrent = VoiceLogger.shared.current(in: workout) === entry
        switch action {
        case .replace(let exercise):
            let new = WorkoutService.replace(entry, with: exercise, in: workout, context: context)
            if isCurrent { VoiceLogger.shared.choose(new) }
        case .remove:
            WorkoutService.remove(entry, from: workout, in: context)
            try? context.save()
        }
    }

    /// 离最后一组已经很久，多半是忘了点结束
    private var forgottenEnd: Date? {
        guard let last = workout.completedSets.compactMap(\.completedAt).max(),
              last > workout.startedAt, Date().timeIntervalSince(last) > 30 * 60 else { return nil }
        return last
    }

    private func end() {
        if workout.completedSets.isEmpty { nothingDone = true } else if forgottenEnd != nil { asksEnd = true } else { finish(at: Date()) }
    }

    private func finish(at date: Date) {
        TrainingKeyboard.hide()
        SetStopwatch.shared.cancel()
        VoiceLogger.shared.stop()
        timer.stop()
        // 真正的保存在总结页里做，那时本页已不再读取会被删除的组
        FinishFlow.shared.begin(workout, at: date)
    }

    private func discard() {
        SetStopwatch.shared.cancel()
        VoiceLogger.shared.stop()
        timer.stop()
        session.discard(workout)
    }
}

/// 训练中点单位换磅或公斤，没做的组换成能装出来的重量
@MainActor
enum UnitSwitch {
    private static let otherKey = "training.otherUnit"
    static func toggle(in context: ModelContext) {
        let defaults = UserDefaults.standard
        let old = defaults.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg
        // 用斤的人换回来时还是斤
        let new = defaults.string(forKey: otherKey).flatMap(WeightUnit.init).flatMap { $0 == old ? nil : $0 } ?? (old == .lb ? .kg : .lb)
        defaults.set(old.rawValue, forKey: otherKey)
        defaults.set(new.rawValue, forKey: Pref.unit)
        changed(from: old, to: new, in: context)
    }
    static func changed(from old: WeightUnit, to new: WeightUnit, in context: ModelContext) {
        if let workout = context.activeWorkout { TrainingFlow.convertPending(in: workout, from: old, to: new) }
        AppEvents.refresh(in: context)
    }
}

/// 「上次」成绩的缓存。训练过程中历史不会变，每个动作只查一次。
private final class PreviousSets {
    private var cache: [PersistentIdentifier: (sets: [SetValues], warmups: [SetValues])] = [:]

    @MainActor func sets(for exercise: Exercise?) -> [SetValues] { load(exercise).sets }
    @MainActor func warmups(for exercise: Exercise?) -> [SetValues] { load(exercise).warmups }
    @MainActor private func load(_ exercise: Exercise?) -> (sets: [SetValues], warmups: [SetValues]) {
        guard let exercise, let context = exercise.modelContext else { return ([], []) }
        if let hit = cache[exercise.persistentModelID] { return hit }
        let last = WorkoutService.LastTime(in: context), found = (last.sets(exercise).map(\.values), last.warmups(exercise).map(\.values))
        cache[exercise.persistentModelID] = found
        return found
    }
}

/// 不是今天就带上日期，避免隔夜的时间看不出是哪天
func momentText(_ date: Date) -> String {
    Calendar.current.isDateInToday(date) ? clockText(date) : "\(date.formatted(.dateTime.month().day().locale(.app))) \(clockText(date))"
}
