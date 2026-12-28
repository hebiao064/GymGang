import SwiftData
import SwiftUI

/// 训练中页面。结束后原地换成总结页。
struct ActiveWorkoutView: View {
    @Environment(Session.self) private var session
    @Bindable var workout: Workout
    @State private var finishDate: Date?

    var body: some View {
        if let date = workout.endedAt ?? finishDate {
            WorkoutSummaryView(workout: workout, finishDate: date) { session.presented = nil }
        } else {
            TrainingView(workout: workout) { finishDate = $0 }
        }
    }
}

private struct TrainingView: View {
    @Environment(\.modelContext) private var context
    @Environment(Session.self) private var session
    @Environment(RestTimer.self) private var timer
    @Bindable var workout: Workout
    /// 参数是训练结束时刻；真正的保存在总结页里做，那时本页已不再读取会被删除的组
    let onFinish: (Date) -> Void

    @State private var expanded: Set<PersistentIdentifier> = []
    @State private var previous = PreviousSets()
    @State private var sheet: Sheet?
    /// 等 sheet 关闭后再执行，避免 sheet 还在读取被删除的对象
    @State private var afterClose: (() -> Void)?
    @State private var scrollTarget: String?
    @State private var editing = false
    @State private var confirmFinish = false
    @State private var nothingDone = false

    private enum Sheet: Identifiable {
        case pick, more, note, settings(WorkoutEntry), demo(Exercise, MotionSubject)
        var id: String {
            switch self {
            case .pick: "pick"
            case .more: "more"
            case .note: "note"
            case .settings(let entry): "settings-\(entry.persistentModelID.hashValue)"
            case .demo(_, let subject): "demo-\(subject.key)"
            }
        }
    }

    var body: some View {
        let entries = workout.sortedEntries
        let letters = SupersetRule.letters(entries.map(\.supersetID))
        VStack(spacing: 0) {
            WorkoutHeader(workout: workout)
            ScrollViewReader { proxy in
                List {
                    if entries.isEmpty {
                        ContentUnavailableView(tr("还没有动作"), systemImage: "dumbbell", description: Text(tr("点下方的加号，从动作库里挑选")))
                            .listRowBackground(Color.clear)
                    }
                    ForEach(entries) { entry in
                        EntryCard(entry: entry, previous: expanded.contains(entry.persistentModelID) ? previous.sets(for: entry.exercise) : [], superset: letters[entry.supersetID], expanded: isExpanded(entry)) {
                            sheet = .settings(entry)
                        } openDemo: {
                            sheet = .demo($0, $1)
                        } onSetCompleted: {
                            expandNext(after: entry)
                        }
                    }
                    Section {
                        DiscardButton(action: discard).frame(maxWidth: .infinity)
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.insetGrouped)
                .listSectionSpacing(12)
                .environment(\.defaultMinListRowHeight, 10)
                .contentMargins(.top, 12, for: .scrollContent)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: scrollTarget) {
                    guard let target = scrollTarget else { return }
                    scrollTarget = nil
                    // 等新卡片真正出现在列表里再滚动
                    Task {
                        try? await Task.sleep(for: .milliseconds(150))
                        withAnimation { proxy.scrollTo(target, anchor: .top) }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .pageBackground()
        .onAppear {
            if expanded.isEmpty { expandNext(after: nil) }
            VoiceLogger.shared.openWorkout = workout
        }
        .onDisappear { if VoiceLogger.shared.openWorkout === workout { VoiceLogger.shared.openWorkout = nil } }
        .onChange(of: VoiceLogger.shared.finishRequest) { _, date in
            guard let date else { return }
            VoiceLogger.shared.finishRequest = nil
            finish(at: date)
        }
        .onChange(of: VoiceLogger.shared.logCount) {
            guard let entry = VoiceLogger.shared.lastEntry, entry.workout === workout else { return }
            expanded.insert(entry.persistentModelID)
            expandNext(after: entry)
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { _ in editing = true }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification)) { _ in editing = false }
        .alert(tr("完成训练？"), isPresented: $confirmFinish) {
            Button(tr("继续训练"), role: .cancel) {}
            Button(tr("完成", "finish")) { finish(at: Date()) }
            if let forgotten = forgottenEnd {
                Button(tr("按 \(momentText(forgotten)) 结束")) { finish(at: forgotten) }
            }
        } message: {
            Text(finishMessage)
        }
        .alert(tr("还没有完成的组"), isPresented: $nothingDone) {
            Button(tr("继续训练"), role: .cancel) {}
        } message: {
            Text(tr("做完一组后点右侧的圆圈打勾，才会记录下来。"))
        }
        .sheet(item: $sheet, onDismiss: runAfterClose) { sheet in
            switch sheet {
            case .pick:
                NavigationStack { ExerciseListView { add($0) } }
            case .more:
                WorkoutMoreView(workout: workout) { closeSheet(then: discard) }
            case .note:
                WorkoutNoteView(note: $workout.note)
            case .settings(let entry):
                EntrySettingsView(entry: entry, workout: workout) { action in
                    closeSheet { perform(action, on: entry) }
                }
            case let .demo(exercise, subject):
                ExerciseMotionSheet(exercise: exercise, subject: subject)
            }
        }
    }

    @ViewBuilder private var bottomBar: some View {
        VStack(spacing: 8) {
            VoiceBar().padding(.horizontal, 12)
            if timer.endDate != nil {
                RestBar().padding(.horizontal, 12).transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if editing {
                HStack {
                    Spacer()
                    Button(tr("收起键盘"), systemImage: "keyboard.chevron.compact.down") { TrainingKeyboard.hide() }
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                }
                .padding(.horizontal, 16)
                .background(.bar)
            } else {
                toolbar
            }
        }
        .animation(.snappy, value: timer.endDate == nil)
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            BarButton(title: tr("最小化"), icon: "arrow.down.right.and.arrow.up.left") { session.presented = nil }
            BarButton(title: tr("更多"), icon: "square.grid.2x2") { sheet = .more }
            BarButton(title: tr("加动作"), icon: "plus.circle.fill", prominent: true) { sheet = .pick }
                .accessibilityLabel(tr("添加动作"))
            BarButton(title: tr("说一组"), icon: "mic.fill", action: VoiceBar.record)
                .accessibilityHint(tr("说出重量和次数来记录"))
            BarButton(title: tr("写心得"), icon: "square.and.pencil") { sheet = .note }
            BarButton(title: tr("完成", "finish"), icon: "checkmark.circle") {
                if workout.completedSets.isEmpty { nothingDone = true } else { confirmFinish = true }
            }
            .accessibilityLabel(tr("完成训练"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.bar)
    }

    // MARK: - 展开

    private func isExpanded(_ entry: WorkoutEntry) -> Binding<Bool> {
        let id = entry.persistentModelID
        return Binding(get: { expanded.contains(id) }, set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }

    /// 当前动作还有没做的组时什么也不做；否则展开下一个没做完的动作（超级组整组展开）
    private func expandNext(after current: WorkoutEntry?) {
        func hasPending(_ entry: WorkoutEntry) -> Bool { (entry.sets ?? []).contains { !$0.isCompleted } }
        if let current, hasPending(current) { return }
        let entries = workout.sortedEntries
        let start = current.flatMap { c in entries.firstIndex { $0 === c } } ?? 0
        guard let next = (entries[start...] + entries[..<start]).first(where: hasPending) else { return }
        let group = next.supersetID.isEmpty ? [next] : entries.filter { $0.supersetID == next.supersetID }
        withAnimation { expanded.formUnion(group.map(\.persistentModelID)) }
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
        let entry = WorkoutService.add(exercise, to: workout, in: context)
        expanded.insert(entry.persistentModelID)
        scrollTarget = EntryCard.headerID(entry)
    }

    private func perform(_ action: EntrySettingsView.Action, on entry: WorkoutEntry) {
        if SetStopwatch.shared.set?.entry === entry { SetStopwatch.shared.cancel() }
        switch action {
        case .replace(let exercise):
            let new = withAnimation { WorkoutService.replace(entry, with: exercise, in: workout, context: context) }
            expanded.insert(new.persistentModelID)
            scrollTarget = EntryCard.headerID(new)
        case .remove:
            withAnimation { WorkoutService.remove(entry, from: workout, in: context) }
        }
    }

    /// 离最后一组已经很久，多半是忘了点完成
    private var forgottenEnd: Date? {
        guard let last = workout.completedSets.compactMap(\.completedAt).max(),
              last > workout.startedAt, Date().timeIntervalSince(last) > 30 * 60 else { return nil }
        return last
    }

    private var finishMessage: String {
        let pending = (workout.entries ?? []).flatMap { $0.sets ?? [] }.filter { !$0.isCompleted }.count
        var text = pending > 0 ? tr("还有 \(pending) 组没打勾，不会保存。") : tr("全部 \(workout.completedSets.count) 组都已完成。")
        if let forgottenEnd { text += tr("最后一组是 \(momentText(forgottenEnd)) 做完的，可以按这个时间结束。") }
        return text
    }

    private func finish(at date: Date) {
        TrainingKeyboard.hide()
        SetStopwatch.shared.cancel()
        VoiceLogger.shared.cancel()
        timer.stop()
        onFinish(date)
    }

    private func discard() {
        SetStopwatch.shared.cancel()
        VoiceLogger.shared.cancel()
        timer.stop()
        session.pendingDiscard = workout
        session.presented = nil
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

// MARK: - 顶部

private struct WorkoutHeader: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @ScaledMetric(relativeTo: .largeTitle) private var clockSize = 44
    @Bindable var workout: Workout

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 12) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(durationText(workout.duration))
                        .font(.system(size: min(clockSize, 64), weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .accessibilityLabel(tr("训练时长 \(durationText(workout.duration))"))
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(tr("已完成 \(workout.completedSets.count) 组"))
                    Text(tr("容量 \(unit.volume(workout.volumeKg))"))
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            HStack(spacing: 8) {
                Image(systemName: "pencil").foregroundStyle(.secondary).accessibilityHidden(true)
                NameField(tr("训练名称"), name: $workout.name)
                    .font(.title3.weight(.semibold))
                    .submitLabel(.done)
                    .frame(minHeight: 44)
                    .accessibilityLabel(tr("训练名称"))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}

// MARK: - 动作卡片

private struct EntryCard: View {
    @Environment(\.modelContext) private var context
    @AppStorage(TrainingPref.recordRPE) private var recordRPE = false
    @AppStorage(TrainingPref.countdown) private var countdown = true
    @Bindable var entry: WorkoutEntry
    let previous: [SetValues]
    /// 所在超级组的编号，nil 表示不在超级组里
    let superset: String?
    @Binding var expanded: Bool
    let openSettings: () -> Void
    let openDemo: (Exercise, MotionSubject) -> Void
    let onSetCompleted: () -> Void

    var body: some View {
        let sets = entry.sortedSets
        let showsRPE = recordRPE || sets.contains { $0.rpe > 0 }
        let marked = superset != nil
        // 组的行背景会变色，所以背景逐行设置，不放在 Section 上
        Section {
            Group {
                header(sets).id(Self.headerID(entry))
                if expanded {
                    notes
                    if entry.mode == .duration {
                        Picker(tr("计时方式"), selection: $countdown) {
                            Text(tr("倒计时")).tag(true)
                            Text(tr("正计时")).tag(false)
                        }
                        .pickerStyle(.segmented)
                    }
                    SetColumnHeader(mode: entry.mode, showsRPE: showsRPE)
                        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 6))
                }
            }
            .listRowBackground(CardBackground(marked: marked))
            if expanded {
                ForEach(sets) { set in
                    ActiveSetRow(set: set, mode: entry.mode, number: number(of: set, in: sets), previous: previous(for: set, in: sets), showsRPE: showsRPE, marked: marked, onCompleted: onSetCompleted)
                        .swipeActions(allowsFullSwipe: false) {
                            if sets.count > 1 {
                                Button(tr("删除"), role: .destructive) { delete(set) }
                            }
                        }
                }
                Button { WorkoutService.addSet(to: entry, in: context) } label: {
                    Label(tr("加一组"), systemImage: "plus").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 32)
                }
                .listRowBackground(CardBackground(marked: marked))
            }
        }
        .listRowSeparator(.hidden)
    }

    /// 列表按表头行定位
    static func headerID(_ entry: WorkoutEntry) -> String { "card-\(entry.persistentModelID.hashValue)" }

    private func header(_ sets: [SetEntry]) -> some View {
        let done = sets.filter(\.isCompleted).count
        return HStack(spacing: 4) {
            if let exercise = entry.exercise, let subject = MotionSubject(exercise) {
                Button { openDemo(exercise, subject) } label: {
                    ExerciseThumb(exercise: exercise, size: 56).overlay(alignment: .bottomTrailing) {
                        Image(systemName: "play.circle.fill").font(.footnote).symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor).padding(3)
                    }
                }
                .accessibilityLabel(tr("看\(entry.title)的动作示范"))
            } else {
                ExerciseThumb(exercise: entry.exercise, size: 56)
            }
            Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let superset {
                            Label(tr("超级组 \(superset)"), systemImage: "link")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.14), in: .capsule)
                        }
                        Text(entry.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                        Text(tr("\(sets.count) 组")).font(.subheadline).foregroundStyle(.secondary)
                        SetDots(done: sets.map(\.isCompleted))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 8)
                .contentShape(.rect)
            }
            .accessibilityLabel(tr("\(entry.title)，\(superset.map { tr("超级组 \($0)，") } ?? "")已完成 \(done) 组，共 \(sets.count) 组"))
            .accessibilityHint(expanded ? tr("收起") : tr("展开"))
            Divider().frame(height: 28)
            Button(action: openSettings) {
                Image(systemName: "gearshape.fill").font(.title3).foregroundStyle(Color.accentColor).frame(width: 48, height: 48).contentShape(.rect)
            }
            .accessibilityLabel(tr("\(entry.title)设置"))
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 8))
    }

    @ViewBuilder private var notes: some View {
        let pinned = entry.exercise?.note ?? ""
        if !pinned.isEmpty || !entry.note.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if !pinned.isEmpty { Label(pinned, systemImage: "pin.fill").accessibilityLabel(tr("置顶备注：\(pinned)")) }
                if !entry.note.isEmpty { Label(entry.note, systemImage: "text.bubble").accessibilityLabel(tr("本次备注：\(entry.note)")) }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func number(of set: SetEntry, in sets: [SetEntry]) -> Int {
        sets.filter { $0.kind == .normal && $0.order <= set.order }.count
    }

    /// 上次训练里同一序号的组；热身组不对比
    private func previous(for set: SetEntry, in sets: [SetEntry]) -> SetValues? {
        guard set.kind != .warmup else { return nil }
        let i = sets.filter { $0.kind != .warmup && $0.order < set.order }.count
        return i < previous.count ? previous[i] : nil
    }

    private func delete(_ set: SetEntry) {
        TrainingKeyboard.hide()
        if SetStopwatch.shared.set === set { SetStopwatch.shared.cancel() }
        WorkoutService.remove(set, from: entry, in: context)
    }
}

/// 一个圆点代表一组，做完的填满
private struct SetDots: View {
    let done: [Bool]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 8, maximum: 8), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(Array(done.enumerated()), id: \.offset) { _, on in
                Circle().fill(on ? Color.accentColor : Color(.systemFill)).frame(width: 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct CardBackground: View {
    /// 超级组的卡片左侧画一条色带
    let marked: Bool
    var tint = Color.clear
    var body: some View {
        Color(.secondarySystemGroupedBackground)
            .overlay(tint)
            .overlay(alignment: .leading) { if marked { Color.accentColor.frame(width: 4) } }
    }
}

private struct ActiveSetRow: View {
    @Environment(RestTimer.self) private var timer
    @Bindable var set: SetEntry
    let mode: TrackingMode
    let number: Int
    let previous: SetValues?
    let showsRPE: Bool
    let marked: Bool
    let onCompleted: () -> Void

    var body: some View {
        let running = SetStopwatch.shared.set === set
        SetRow(values: $set.values, mode: mode, number: number, previous: previous, showsRPE: showsRPE, live: set) {
            Button {
                if running {
                    SetStopwatch.shared.stop()
                } else {
                    WorkoutService.setCompleted(set, !set.isCompleted, timer: timer)
                }
            } label: {
                Image(systemName: set.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(set.isCompleted ? Color.green : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .disabled(!set.isCompleted && !running && !set.values.isFilled(mode))
            .accessibilityLabel(set.isCompleted ? tr("取消完成") : tr("完成这一组"))
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 6))
        .listRowBackground(CardBackground(marked: marked, tint: Color.green.opacity(set.isCompleted ? 0.12 : 0)))
        .sensoryFeedback(.success, trigger: set.isCompleted) { _, done in done }
        .onChange(of: set.isCompleted) { if set.isCompleted { onCompleted() } }
    }
}

// MARK: - 底部

private struct BarButton: View {
    let title: String
    let icon: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(prominent ? .title : .title3)
                    .foregroundStyle(prominent ? Color.accentColor : Color.primary)
                    .frame(height: 32)
                Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

private struct RestBar: View {
    @Environment(RestTimer.self) private var timer

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let shown = timer.displaySeconds(at: context.date)
            let progress = min(1, shown / max(timer.total, 1))
            HStack(spacing: 8) {
                ZStack {
                    Circle().stroke(Color(.systemFill), lineWidth: 4)
                    Circle().trim(from: 0, to: progress).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                }
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(durationText(shown)).font(.title2.bold().monospacedDigit())
                    Text(timer.title.isEmpty ? tr("休息") : tr("休息 · \(timer.title)")).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                adjustButton("−15", -15).accessibilityLabel(tr("减少 15 秒"))
                adjustButton("+15", 15).accessibilityLabel(tr("增加 15 秒"))
                Button { timer.stop() } label: {
                    Text(tr("跳过"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Color.accentColor, in: .rect(cornerRadius: 12))
                }
            }
            .buttonStyle(.plain)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    private func adjustButton(_ title: String, _ delta: TimeInterval) -> some View {
        Button { timer.adjust(delta) } label: {
            Text(title)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .frame(minWidth: 48, minHeight: 44)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
        }
    }
}
