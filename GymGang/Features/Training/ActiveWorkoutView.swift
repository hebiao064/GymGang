import SwiftData
import SwiftUI

/// 训练中页面。点「结束」后原地换成总结页，还能回来接着练。
struct ActiveWorkoutView: View {
    @Environment(Session.self) private var session
    @Bindable var workout: Workout

    var body: some View {
        if workout.endedAt != nil || FinishFlow.shared.isFinishing(workout) {
            WorkoutSummaryView(workout: workout) { session.presented = nil }
        } else {
            TrainingView(workout: workout)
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
    /// 刚记上的一组，提示几秒
    @State private var logged: Logged?
    @State private var sheet: Sheet?
    /// 等 sheet 关闭后再执行，避免 sheet 还在读取被删除的对象
    @State private var afterClose: (() -> Void)?
    @State private var editing = false
    /// 正在直接输入重量、打开了选刻度的面板、正在自己填刻度
    @State private var typesWeight = false
    @State private var picksStep = false
    @State private var typesStep = false
    @State private var nothingDone = false
    @State private var asksEnd = false

    private struct Logged: Equatable {
        let id = UUID()
        let set: SetEntry
        let text: String
        static func == (a: Logged, b: Logged) -> Bool { a.id == b.id }
    }
    private enum Sheet: Identifiable {
        case all, pick, more, settings(WorkoutEntry), demo(Exercise, MotionSubject)
        var id: String {
            switch self {
            case .all: "all"
            case .pick: "pick"
            case .more: "more"
            case .settings(let entry): "settings-\(entry.persistentModelID.hashValue)"
            case .demo(_, let subject): "demo-\(subject.key)"
            }
        }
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
                    content(page, isShort: geo.size.height < 500, width: geo.size.width)
                        .padding(.horizontal, isSetPage(page) ? 0 : 20)
                        .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar(page) }
        .overlay(alignment: .bottom) { VoicePanel() }
        .pageBackground()
        .background { AlwaysDark().frame(width: 0, height: 0) }
        .onAppear { VoiceLogger.shared.openWorkout = workout }
        .onDisappear { if VoiceLogger.shared.openWorkout === workout { VoiceLogger.shared.openWorkout = nil } }
        .onChange(of: VoiceLogger.shared.logCount) { (fixing, picksStep) = (nil, false) }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { _ in
            editing = true
            if !typesStep { picksStep = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) { _ in editing = false }
        .sensoryFeedback(.success, trigger: workout.completedSets.count) { $0 < $1 }
        .task(id: logged) {
            guard logged != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { withAnimation { logged = nil } }
        }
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
                WorkoutEntriesView(workout: workout) { action in
                    switch action {
                    case .choose(let entry):
                        go(to: entry)
                        self.sheet = nil
                    case .settings(let entry): closeSheet { self.sheet = .settings(entry) }
                    case .add: closeSheet { self.sheet = .pick }
                    case .more: closeSheet { self.sheet = .more }
                    case .discard: closeSheet(then: discard)
                    }
                }
            case .pick:
                NavigationStack { ExerciseListView { add($0) } }
            case .more:
                WorkoutMoreView(workout: workout) { closeSheet(then: discard) }
            case .settings(let entry):
                EntrySettingsView(entry: entry, workout: workout) { action in
                    closeSheet { perform(action, on: entry) }
                }
            case let .demo(exercise, subject):
                ExerciseMotionSheet(exercise: exercise, subject: subject)
            }
        }
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 0) {
            IconButton(tr("最小化"), "chevron.down") { session.presented = nil }.frame(width: 64)
            Button { sheet = .more } label: {
                HStack(spacing: 10) {
                    Text(workout.displayName).foregroundStyle(Color.ink2).lineLimit(1)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(durationText(workout.duration)).font(.din(17)).fixedSize()
                    }
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(.rect)
            }
            .accessibilityLabel(tr("\(workout.displayName)，训练时长 \(durationText(workout.duration))"))
            .accessibilityHint(tr("更多"))
            Button(action: end) { Text(tr("结束")).font(.subheadline).frame(width: 64, height: 48).contentShape(.rect) }
                .accessibilityLabel(tr("完成训练"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    // MARK: - 中间

    @ViewBuilder private func content(_ page: Page, isShort: Bool, width: CGFloat) -> some View {
        switch page {
        case .empty:
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("先选一个动作")).font(.title.weight(.semibold))
                Text(tr("从动作库里挑，或者按话筒说「加深蹲，4 组 8 个」。")).font(.subheadline).foregroundStyle(Color.ink2)
            }
            .padding(.top, 32)
        case .set(let set, let entry):
            SetPage(set: set, entry: entry, isFixing: set === fixing, isShort: isShort, width: width, previous: previous(for: set, in: entry), superset: superset(entry), typesWeight: $typesWeight, picksStep: $picksStep) { pick in
                select(pick, in: entry)
            } onSettings: {
                sheet = .settings(entry)
            } onDemo: {
                if let exercise = entry.exercise, let subject = MotionSubject(exercise) { sheet = .demo(exercise, subject) }
            } onDelete: {
                delete(set, from: entry)
            } onUncheck: {
                fixing = nil
                WorkoutService.setCompleted(set, false, timer: timer)
            } onUnit: { switchUnit() } onSets: { changeSets($0, of: entry) }
        case .rest(let step):
            RestPage(step: step, last: lastDone, isShort: isShort, isNewEntry: step.map { $0.entry !== lastDone?.entry } ?? false, partner: partner?.title) { if let partner, let entry = lastDone?.entry { pair(partner, entry, next: partner) } }
        case .entryDone(let entry):
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.title).font(.body).foregroundStyle(Color.ink2).padding(.top, 10)
                Text(tr("做完了")).font(.largeTitle.weight(.semibold))
                ExerciseFigure(entry.exercise, width: 220, height: isShort ? 130 : 190).frame(maxWidth: .infinity).background { BigPlate().scaleEffect(1.3).opacity(0.5) }.padding(.vertical, 16)
                SetCells(entry: entry, current: nil, isFixing: false) { select($0, in: entry) }.padding(.top, 12)
            }
        case .allDone(let entry):
            VStack(alignment: .leading, spacing: 0) {
                Text(tr("都做完了")).font(.largeTitle.weight(.semibold)).padding(.top, isShort ? 4 : 14).accessibilityAddTraits(.isHeader)
                Text(tr("\((workout.entries ?? []).count) 个动作，\(workout.completedSets.count) 组")).foregroundStyle(Color.ink2).padding(.top, 2)
                SetDots(groups: SetDots.groups(workout), size: 12, spacing: 5).padding(.top, 14)
                ExerciseFigure(entry.exercise, width: 220, height: isShort ? 110 : 180).frame(maxWidth: .infinity).background { BigPlate().scaleEffect(1.3).opacity(0.5) }.padding(.vertical, isShort ? 10 : 18)
                HStack(spacing: 12) {
                    Text(entry.title).font(.subheadline).foregroundStyle(Color.ink2).lineLimit(2).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    SetCountKey(entry: entry) { changeSets($0, of: entry) }
                }
                SetCells(entry: entry, current: nil, isFixing: false) { select($0, in: entry) }.padding(.top, 10).padding(.bottom, 8)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    // MARK: - 底部

    private func bottomBar(_ page: Page) -> some View {
        VStack(spacing: 10) {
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
                    Button(tr("收起键盘"), systemImage: "keyboard.chevron.compact.down") { TrainingKeyboard.hide() }.buttonStyle(.pill)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            } else {
                if let logged, showsLogged(logged, page) {
                    Button { withAnimation { (fixing, self.logged) = (logged.set, nil) } } label: {
                        Text("\(logged.text)   \(Text(tr("改")).fontWeight(.semibold))")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Color.doneInk)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(Color.donePale, in: .rect(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
                if !(workout.entries ?? []).isEmpty {
                    ExerciseStrip(workout: workout, current: fixing?.entry ?? VoiceLogger.shared.current(in: workout)) { go(to: $0) } onPair: { entry in
                        if let now = VoiceLogger.shared.current(in: workout) { pair(now, entry, next: now) }
                    } onSettings: { sheet = .settings($0) } onAll: { sheet = .all }
                }
                // 「结束训练」不放在「完成」「跳过休息」的位置：做完最后一组顺手再点一下，不能把训练结束了
                if case .allDone = page { Button(tr("结束训练")) { unlessJustDone(end) }.buttonStyle(MainButtonStyle(workout.isFree ? .quiet : .main)).padding(.horizontal, 14) }
                HStack(spacing: 10) {
                    mainButton(page)
                    MicKey()
                }
                .padding(.horizontal, 14)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background { if stepExercise(page) != nil { StepPanel.Backdrop() } }
        .background(isSetPage(page) ? Color.tray : .page)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .animation(.snappy, value: logged)
        .animation(.snappy(duration: 0.2), value: picksStep)
    }

    /// 接着做同一个动作、或者都做完了，就不提示：上面那排已经打了勾，点它就能改。多出这一条会把加减组的按钮顶走，容易点错
    private func showsLogged(_ logged: Logged, _ page: Page) -> Bool {
        if fixing != nil { return false }
        return switch page {
        case .set(_, let entry), .allDone(let entry): logged.set.entry !== entry
        default: true
        }
    }

    /// 正在给哪个动作选刻度
    private func stepExercise(_ page: Page) -> Exercise? {
        guard typesWeight || picksStep, case .set(_, let entry) = page else { return nil }
        return entry.exercise
    }

    private func isSetPage(_ page: Page) -> Bool { if case .set = page { true } else { false } }

    // MARK: - 换动作

    /// 直接做这个动作，不管排在第几。在休息的话继续休息，只换接下来做什么
    private func go(to entry: WorkoutEntry) {
        TrainingKeyboard.hide()
        (fixing, logged) = (nil, nil)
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

    /// 刚做完最后一组，两个按钮才出现。连点两下「完成」的第二下不算
    private func unlessJustDone(_ action: () -> Void) {
        if Date().timeIntervalSince(lastDone?.completedAt ?? .distantPast) > 0.6 { action() }
    }

    /// 刚从一个没做完的动作换过来做了一组，多半是想两个轮着做
    private var partner: WorkoutEntry? {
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

    @ViewBuilder private func mainButton(_ page: Page) -> some View {
        switch page {
        case .empty: Button(tr("添加动作")) { sheet = .pick }.buttonStyle(.main)
        case .rest: Button(tr("跳过休息")) {
            logged = nil
            timer.stop()
        }.buttonStyle(.quiet)
        case .entryDone(let entry): Button(tr("再加一组")) { WorkoutService.addSet(to: entry, in: context) }.buttonStyle(.main)
        case .allDone: Button { unlessJustDone { sheet = .pick } } label: { Label(tr("加动作"), systemImage: "plus") }.buttonStyle(MainButtonStyle(workout.isFree ? .main : .quiet))
        case .set(let set, _) where set === fixing:
            Button(tr("改好了")) {
                fixing = nil
                try? context.save()
            }
            .buttonStyle(.main)
        case .set(let set, let entry) where entry.mode == .duration:
            let running = SetStopwatch.shared.set === set
            Button(running ? tr("停") : tr("开始计时")) { toggleStopwatch(set) }.buttonStyle(.main)
        case .set(let set, let entry):
            Button { complete(set, entry) } label: { Label(tr("完成"), systemImage: "checkmark") }
                .buttonStyle(.go)
                .disabled(!set.values.isFilled(entry.mode))
                .accessibilityLabel(tr("完成这一组"))
        }
    }

    // MARK: - 做完一组

    private var lastDone: SetEntry? { workout.completedSets.max { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) } }

    private func complete(_ set: SetEntry, _ entry: WorkoutEntry) {
        let text = tr("\(TrainingFlow.title(set, in: entry))记上了，\(SpokenSetWriter.summary([set.values], mode: entry.mode, unit: unit))")
        withAnimation(.snappy) {
            WorkoutService.setCompleted(set, true, timer: timer)
            logged = Logged(set: set, text: text)
        }
    }

    private func toggleStopwatch(_ set: SetEntry) {
        if SetStopwatch.shared.set === set { return SetStopwatch.shared.stop() }
        let timer = timer
        timer.stop()
        SetStopwatch.shared.start(set, target: countdown ? set.durationSeconds : 0) { set, end in
            WorkoutService.setCompleted(set, true, at: end, timer: timer)
        }
    }

    private func select(_ set: SetEntry, in entry: WorkoutEntry) {
        TrainingKeyboard.hide()
        (logged, picksStep) = (nil, false)
        // 没做的组按顺序来，点了也只是回到该做的那组
        fixing = set.isCompleted ? set : nil
        if !set.isCompleted, VoiceLogger.shared.current(in: workout) !== entry { VoiceLogger.shared.choose(entry) }
    }

    private func delete(_ set: SetEntry, from entry: WorkoutEntry) {
        TrainingKeyboard.hide()
        if set === fixing { fixing = nil }
        (logged, picksStep) = (nil, false)
        if SetStopwatch.shared.set === set { SetStopwatch.shared.cancel() }
        WorkoutService.remove(set, from: entry, in: context)
        try? context.save()
    }

    private func switchUnit() {
        TrainingKeyboard.hide()
        UnitSwitch.toggle(in: context)
    }

    private func superset(_ entry: WorkoutEntry) -> String? {
        entry.supersetID.isEmpty ? nil : SupersetRule.letters(workout.sortedEntries.map(\.supersetID))[entry.supersetID]
    }

    /// 上次训练里同一序号的组；热身组不对比
    private func previous(for set: SetEntry, in entry: WorkoutEntry) -> SetValues? {
        guard set.kind != .warmup else { return nil }
        let sets = previous.sets(for: entry.exercise), i = TrainingFlow.index(set, in: entry) - 1
        return i < sets.count ? sets[i] : nil
    }

    // MARK: - 操作

    private func closeSheet(then action: @escaping () -> Void) {
        afterClose = action
        sheet = nil
    }

    private func runAfterClose() {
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
        (fixing, logged) = (nil, nil)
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
        session.pendingDiscard = workout
        session.presented = nil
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
    private var cache: [PersistentIdentifier: [SetValues]] = [:]

    @MainActor func sets(for exercise: Exercise?) -> [SetValues] {
        guard let exercise else { return [] }
        if let hit = cache[exercise.persistentModelID] { return hit }
        let sets = WorkoutService.lastSets(exercise).map(\.values)
        cache[exercise.persistentModelID] = sets
        return sets
    }
}

/// 不是今天就带上日期，避免隔夜的时间看不出是哪天
func momentText(_ date: Date) -> String {
    Calendar.current.isDateInToday(date) ? clockText(date) : "\(date.formatted(.dateTime.month().day().locale(.app))) \(clockText(date))"
}
