import SwiftData
import SwiftUI

private enum TodayRoute: Hashable { case day(ProgramDay), workout(UUID), plans, program(Program) }

/// 「今天」：今天练什么，一个按钮开始
struct TodayView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var today = Calendar.training.startOfDay(for: Date())

    var body: some View {
        TodayContent(today: today)
            .toolbar(.hidden, for: .navigationBar)
            // 不用 NavigationLink { 页面 }：那样打开的页面如果自己还会再打开下一页，会不停重画
            .navigationDestination(for: TodayRoute.self) { route in
                switch route {
                case .day(let day): ProgramDayView(day: day)
                case .workout(let id): HistoryWorkoutPage(id: id)
                case .plans: PlansHomeView(showing: .library)
                case .program(let program): ActiveProgramView(program: program)
                }
            }
            .onAppear(perform: refresh)
            .onChange(of: phase) { if phase == .active { refresh() } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in refresh() }
    }

    private func refresh() {
        today = Calendar.training.startOfDay(for: Date())
        ProgramService.sync(in: context)
    }
}

/// 今天页上的一个动作，全是值，不怕对象被删
private struct TodayRow: Identifiable {
    var id: String
    var title: String, detail: String
    var load: GearLoad
    var exercise: Exercise?
}

private struct TodayContent: View {
    @Environment(\.modelContext) private var context
    @Environment(Session.self) private var session
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Query(filter: #Predicate<Workout> { $0.endedAt == nil }) private var running: [Workout]
    @Query(filter: #Predicate<Program> { $0.isActive }, sort: \Program.createdAt, order: .reverse) private var programs: [Program]
    @Query(sort: [SortDescriptor(\Routine.order), SortDescriptor(\Routine.createdAt)]) private var routines: [Routine]
    @Query private var thisWeek: [Workout]
    @Query private var recent: [Workout]
    @Query private var exercises: [Exercise]
    let today: Date
    private let weekDates: [Date]
    /// 每个动作上次用的重量，打开页面时查一次
    @State private var last: [String: SetValues] = [:]
    @State private var request: StartRequest?
    @State private var skipping: ProgramDay?

    init(today: Date) {
        self.today = today
        let cal = Calendar.training
        let start = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        weekDates = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        let end = cal.date(byAdding: .day, value: 7, to: start) ?? today
        _thisWeek = Query(filter: #Predicate<Workout> { $0.endedAt != nil && $0.startedAt >= start && $0.startedAt < end }, sort: \.startedAt)
        var descriptor = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = 20
        _recent = Query(descriptor)
    }

    private enum Status { case running(Workout), due(ProgramDay), done(Workout), free }
    private var state: Status {
        let cal = Calendar.training
        if let workout = running.first { return .running(workout) }
        let done = thisWeek.last { cal.isDate($0.startedAt, inSameDayAs: today) }
        // 从模板练了同名的一天，就不再催着练计划里那次
        let pending = programs.first?.sortedDays.filter { $0.status == .pending && !(cal.isDate($0.date, inSameDayAs: today) && $0.displayTitle == done?.displayName) } ?? []
        // 关掉自动顺延时，过期没练的也算今天的
        if let day = pending.first(where: { cal.isDate($0.date, inSameDayAs: today) }) ?? pending.first(where: { $0.date < today }) { return .due(day) }
        if let done { return .done(done) }
        return .free
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(tr("今天")) { menu }
                week.padding(.top, 8)
                if running.isEmpty, let lost = AccountStore.shared.lostWorkout { LostWorkoutCard(lost: lost).padding(.top, 20) }
                Group {
                    switch state {
                    case .running(let workout): runningView(workout)
                    case .due(let day): dueView(day)
                    case .done(let workout): doneView(workout)
                    case .free: freeView
                    }
                }
                .padding(.top, 26)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .pageBackground()
        .startsTraining($request)
        .alert(tr("跳过「\(skipping?.displayTitle ?? "")」？"), isPresented: Binding(get: { skipping != nil }, set: { if !$0 { skipping = nil } }), presenting: skipping) { day in
            Button(tr("取消"), role: .cancel) {}
            Button(tr("跳过")) { ProgramService.setStatus(.skipped, for: day, in: context) }
        } message: { _ in Text(tr("之后可以在计划里恢复。")) }
        .task(id: neededKeys) { loadLast() }
        .onDataSaved { loadLast() }
    }

    // MARK: 顶部

    @ViewBuilder private var menu: some View {
        Menu {
            if running.isEmpty {
                Button(tr("自由训练"), systemImage: "play") { request = .free }
                if !startable.isEmpty {
                    Menu(tr("从模板开始"), systemImage: "square.stack") { ForEach(startable) { routine in Button(routine.displayName) { request = .routine(routine) } } }
                }
            }
            if case .due(let day) = state {
                Divider()
                Button(tr("顺延到明天"), systemImage: "calendar.badge.plus") { ProgramService.move(day, to: PlanSchedule.shift(today, days: 1), withFollowing: true, in: context) }
                Button(tr("跳过这次"), systemImage: "forward") { skipping = day }
            }
        } label: {
            Image(systemName: "ellipsis").font(.title3.weight(.medium)).foregroundStyle(Color.ink).frame(width: 48, height: 48).contentShape(.rect)
        }
        .accessibilityLabel(tr("换一个练"))
        .padding(.trailing, -12)
    }

    /// 练过的日子是浅蓝圆，今天有蓝圈，圆里写那天练了什么
    private var week: some View {
        let cal = Calendar.training
        let done = Dictionary(thisWeek.map { (cal.startOfDay(for: $0.startedAt), $0.displayName) }) { a, _ in a }
        let planned = Dictionary((programs.first?.days ?? []).filter { $0.status == .pending }.map { (cal.startOfDay(for: $0.date), $0.displayTitle) }) { a, _ in a }
        return HStack(spacing: 0) {
            ForEach(weekDates, id: \.self) { date in
                let day = cal.startOfDay(for: date), isToday = day == today, trained = done[day], plan = day >= today ? planned[day] : nil
                VStack(spacing: 6) {
                    Text(WeekdayText.letter(cal.component(.weekday, from: date))).font(.footnote).foregroundStyle(isToday ? Color.ink : .ink2).fontWeight(isToday ? .semibold : .regular)
                    ZStack {
                        if trained != nil { Circle().fill(Color.pale) }
                        if isToday { Circle().strokeBorder(Color.brand, lineWidth: 2) }
                        if let name = trained ?? plan { Text(name.prefix(1)).font(.callout.weight(.semibold)).foregroundStyle(trained != nil || isToday ? Color.onPale : .ink2) } else { Circle().fill(Color.ghost).frame(width: 5, height: 5) }
                    }
                    .frame(width: 38, height: 38)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(date.formatted(.dateTime.month().day().weekday().locale(.app)) + (isToday ? tr("，今天") : ""))
                .accessibilityValue(trained.map { tr("练了\($0)") } ?? plan.map { tr("计划\($0)") } ?? tr("没有训练"))
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, -6)
    }

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).font(.system(size: 40, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader).accessibilityIdentifier("todayTitle")
            if !detail.isEmpty { Text(detail).font(.body.monospacedDigit()).foregroundStyle(Color.ink2) }
        }
    }

    // MARK: 四种情况

    private func dueView(_ day: ProgramDay) -> some View {
        let items = day.items, rows = items.map { row($0) }
        let summary = tr("\(items.count) 个动作 · 约 \(PlanMath.minutes(items)) 分钟")
        return VStack(alignment: .leading, spacing: 0) {
            title(day.displayTitle, day.isOverdue ? tr("原定 \(day.date.relativePlanText) · \(summary)") : summary)
            if let first = rows.first { GearStage(load: first.load, height: 92).padding(.top, 20) }
            Button(tr("开始")) { request = .day(day) }.buttonStyle(.main).disabled(items.isEmpty).padding(.top, 12)
            NavigationLink(value: TodayRoute.day(day)) { list(rows).contentShape(.rect) }.buttonStyle(.plain).padding(.top, 12).accessibilityHint(tr("查看和调整"))
        }
    }

    private func runningView(_ workout: Workout) -> some View {
        let start = workout.startedAt, sets = (workout.entries ?? []).flatMap { $0.sets ?? [] }
        let step = TrainingFlow.next(in: workout), isFinishing = FinishFlow.shared.isFinishing(workout)
        let rows = workout.sortedEntries.map { entry in
            let sets = entry.sortedSets, shown = TrainingFlow.pending(entry) ?? sets.last
            return TodayRow(id: "\(entry.persistentModelID.hashValue)", title: entry.title, detail: tr("\(sets.filter(\.isCompleted).count) / \(sets.count) 组") + (shown.map { " · " + SpokenSetWriter.summary([$0.values], mode: entry.mode, unit: unit) } ?? ""),
                            load: GearLoad(exercise: entry.exercise, kg: shown?.weightKg, unit: unit))
        }
        return VStack(alignment: .leading, spacing: 0) {
            title(isFinishing ? tr("\(workout.displayName)，练完了") : workout.displayName, "")
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text(tr("已经练了 \(durationText(timeline.date.timeIntervalSince(start))) · \(sets.filter(\.isCompleted).count) / \(sets.count) 组")).font(.body.monospacedDigit()).foregroundStyle(Color.ink2)
            }
            .padding(.top, 4)
            if let step { GearStage(load: GearLoad(exercise: step.entry.exercise, kg: step.set.weightKg, unit: unit), height: 92).padding(.top, 20) }
            Button(isFinishing ? tr("看总结") : tr("回到训练")) { session.presented = workout }.buttonStyle(.main).padding(.top, 12)
            list(rows).padding(.top, 12)
        }
    }

    private func doneView(_ workout: Workout) -> some View {
        let entry = MomentCard.mainEntry(workout)
        let rows = workout.sortedEntries.map { entry in
            let best = MomentCard.best(entry) ?? entry.sortedSets.last
            return TodayRow(id: "\(entry.persistentModelID.hashValue)", title: entry.title, detail: tr("\(entry.sets?.count ?? 0) 组") + (best.map { " · " + SpokenSetWriter.summary([$0.values], mode: entry.mode, unit: unit) } ?? ""),
                            load: GearLoad(exercise: entry.exercise, kg: best?.weightKg, unit: unit))
        }
        return VStack(alignment: .leading, spacing: 0) {
            title(tr("\(workout.displayName)，练完了"), tr("\(workout.completedSets.count) 组 · \(PlanText.seconds(max(60, Int(workout.duration) / 60 * 60)))"))
            if let entry { GearStage(load: GearLoad(exercise: entry.exercise, kg: MomentCard.best(entry)?.weightKg, unit: unit), height: 92).padding(.top, 20) }
            if AccountConfig.isAvailable { Button(tr("看朋友圈")) { session.tab = .moments }.buttonStyle(.quiet).padding(.top, 12) }
            NavigationLink(value: TodayRoute.workout(workout.id)) { list(rows).contentShape(.rect) }.buttonStyle(.plain).padding(.top, 12)
        }
    }

    private var freeView: some View {
        let next = programs.first?.nextDay
        return VStack(alignment: .leading, spacing: 0) {
            title(tr("今天没安排"), next.map { tr("下次是\($0.date.relativePlanText)，\($0.displayTitle)") } ?? tr("自由练，或者选个模板"))
            GearStage(load: GearLoad(kind: .barbell, kg: BarWeight.current(for: .barbell, unit: unit), unit: unit), height: 92).padding(.top, 20)
            Button(tr("自由训练")) { request = .free }.buttonStyle(.main).padding(.top, 12)
            if !startable.isEmpty {
                SmallHeader(tr("从模板开始"))
                ForEach(startable.prefix(4)) { routine in
                    Button { request = .routine(routine) } label: {
                        let first = routine.sortedItems.first
                        PlainRow(title: routine.displayName, detail: tr("\(routine.sortedItems.count) 个动作 · 约 \(PlanMath.minutes(routine.sortedItems.map(\.planned))) 分钟")) {
                            GearThumb(first?.exercise, kg: first?.exercise.flatMap { last[$0.refKey]?.weightKg }, unit: unit)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("开始\(routine.displayName)"))
                }
            }
            if programs.isEmpty {
                NavigationLink(value: TodayRoute.plans) { PlainRow(title: tr("选一个计划"), detail: tr("每天练什么都排好")) { Image(systemName: "calendar").font(.title3).foregroundStyle(Color.ink).frame(width: 44) } }.buttonStyle(.plain).padding(.top, startable.isEmpty ? 16 : 0)
            } else if next == nil, let program = programs.first {
                NavigationLink(value: TodayRoute.program(program)) { PlainRow(title: tr("计划全部完成"), detail: tr("开始下一周期")) { Image(systemName: "checkmark").font(.title3).foregroundStyle(Color.ink).frame(width: 44) } }.buttonStyle(.plain)
            }
        }
    }

    private func list(_ rows: [TodayRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) { ForEach(rows) { row in PlainRow(title: row.title, detail: row.detail, height: 54) { GearThumb(row.load) } } }
    }

    // MARK: 数据

    /// 最近用过的排前面
    private var startable: [Routine] {
        let order = RoutineService.recent(routines.map(\.name), usedNames: recent.map(\.name))
        return order.map { routines[$0] }.filter { !$0.sortedItems.isEmpty }
    }

    private func row(_ item: PlannedExercise) -> TodayRow {
        let exercise = exercises.first { $0.refKey == item.exerciseKey }, mode = exercise?.mode ?? .weightReps
        let work = item.sets.filter { $0.kind != .warmup }, reps = work.first?.reps ?? 0
        let planned = work.map(\.weightKg).max() ?? 0
        let kg = TrainingFlow.prefill(planned > 0 ? planned : last[item.exerciseKey]?.weightKg ?? 0, unit: unit, isBarbell: exercise?.equipment == .barbell)
        let values = SetValues(weightKg: kg, reps: reps, durationSeconds: work.first?.durationSeconds ?? 0, distanceMeters: work.first?.distanceMeters ?? 0)
        return TodayRow(id: item.id.uuidString, title: exercise?.displayName ?? tr("已删除的动作"), detail: tr("\(work.count) 组") + " · " + SpokenSetWriter.summary([values], mode: mode, unit: unit),
                        load: GearLoad(exercise: exercise, kg: kg > 0 || mode != .weightReps ? kg : nil, unit: unit))
    }

    private var neededKeys: [String] {
        if case .due(let day) = state { return day.items.map(\.exerciseKey) }
        if case .free = state { return startable.prefix(4).compactMap { $0.sortedItems.first?.exercise?.refKey } }
        return []
    }
    private func loadLast() {
        let keys = neededKeys
        guard !keys.isEmpty else { return }
        let byKey = Dictionary(exercises.map { ($0.refKey, $0) }) { a, _ in a }
        var found: [String: SetValues] = [:]
        for key in keys { found[key] = WorkoutService.lastSets(byKey[key]).first?.values }
        last = found
    }
}
