import SwiftData
import SwiftUI

/// 「今天」页的训练部分：今日计划、继续训练、快速开始
struct TodayTrainingView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var today = Calendar.training.startOfDay(for: Date())

    var body: some View {
        TodayContent(today: today)
            .navigationTitle(tr("今天"))
            .onAppear(perform: refresh)
            .onChange(of: phase) { if phase == .active { refresh() } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in refresh() }
    }

    private func refresh() {
        today = Calendar.training.startOfDay(for: Date())
        ProgramService.sync(in: context)
    }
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

    @State private var request: StartRequest?
    @State private var skipping: ProgramDay?

    init(today: Date) {
        self.today = today
        let cal = Calendar.training
        let start = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        weekDates = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        let end = cal.date(byAdding: .day, value: 7, to: start) ?? today
        _thisWeek = Query(filter: #Predicate<Workout> { $0.endedAt != nil && $0.startedAt >= start && $0.startedAt < end })
        var descriptor = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = 20
        _recent = Query(descriptor)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                dateHeader
                if let workout = running.first { RunningWorkoutCard(workout: workout) } else if let lost = AccountStore.shared.lostWorkout { LostWorkoutCard(lost: lost) }
                planSection
                weekStrip
                quickStart
                if let last = recent.first { lastWorkout(last) }
                NavigationLink { IntervalTimerView() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "timer").font(.title2).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("间歇计时")).font(.headline)
                            Text(tr("HIIT、Tabata 倒计时")).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .card()
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
        .pageBackground()
        .startsTraining($request)
        .alert(tr("跳过「\(skipping?.title ?? "")」？"), isPresented: Binding(get: { skipping != nil }, set: { if !$0 { skipping = nil } }), presenting: skipping) { day in
            Button(tr("取消"), role: .cancel) {}
            Button(tr("跳过")) { ProgramService.setStatus(.skipped, for: day, in: context) }
        } message: { _ in Text(tr("之后可以在计划里恢复。")) }
    }

    private var dateHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(today, format: .dateTime.month().day()).font(.largeTitle.bold())
            Text(today, format: .dateTime.weekday(.wide)).font(.title3).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: 今日计划

    @ViewBuilder
    private var planSection: some View {
        if let program = programs.first {
            let cal = Calendar.training
            let days = program.sortedDays
            let due = days.filter { $0.status == .pending && cal.isDate($0.date, inSameDayAs: today) }
            let doneToday = days.contains { $0.status == .done && cal.isDate($0.date, inSameDayAs: today) }
            if !due.isEmpty {
                ForEach(due) { day in todayCard(day, program) }
            } else {
                restCard(program, doneToday: doneToday)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("还没有训练计划")).font(.headline)
                Text(tr("启用一个计划后，这里会直接告诉你今天练什么。")).font(.subheadline).foregroundStyle(.secondary)
                Button(tr("去选计划")) { session.tab = .plans }.buttonStyle(.bordered).buttonBorderShape(.capsule).frame(minHeight: 44)
            }
            .card()
        }
    }

    private func todayCard(_ day: ProgramDay, _ program: Program) -> some View {
        let items = day.items
        let byKey = Dictionary(exercises.map { ($0.refKey, $0) }, uniquingKeysWith: { a, _ in a })
        let isRunning = running.contains { $0.programDayID == day.id }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("今日计划")).font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                    Text(day.displayTitle).font(.title2.bold())
                    Text(tr("\(program.displayName) · 第 \(day.week) 周")).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Menu(tr("今日计划选项"), systemImage: "ellipsis.circle") {
                    Button(tr("顺延到明天"), systemImage: "calendar.badge.plus") {
                        ProgramService.move(day, to: PlanSchedule.shift(today, days: 1), withFollowing: true, in: context)
                    }
                    Button(tr("跳过这次"), systemImage: "forward") { skipping = day }
                }
                .labelStyle(.iconOnly).font(.title3).frame(minWidth: 44, minHeight: 44)
                .disabled(isRunning)
            }
            NavigationLink { ProgramDayView(day: day) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(items.prefix(6)) { item in
                        HStack(alignment: .firstTextBaseline) {
                            Text(byKey[item.exerciseKey]?.displayName ?? tr("已删除的动作")).lineLimit(1)
                            Spacer(minLength: 12)
                            Text(item.summary(mode: byKey[item.exerciseKey]?.mode ?? .weightReps, unit: unit))
                                .foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .font(.subheadline)
                    }
                    HStack {
                        Text(items.count > 6 ? tr("还有 \(items.count - 6) 个动作 · 约 \(PlanMath.minutes(items)) 分钟") : tr("约 \(PlanMath.minutes(items)) 分钟"))
                        Spacer()
                        Text(tr("查看和调整")).foregroundStyle(Color.accentColor)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(minHeight: 28)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if !isRunning { WideButton(title: tr("开始今日训练"), systemImage: "play.fill") { request = .day(day) }.disabled(items.isEmpty) }
        }
        .card()
    }

    private func restCard(_ program: Program, doneToday: Bool) -> some View {
        let next = program.nextDay
        // 只有关掉自动顺延时才会过期
        let overdue = !doneToday && next?.isOverdue == true
        return VStack(alignment: .leading, spacing: 10) {
            Label(doneToday ? tr("今天的计划练完了") : next == nil ? tr("计划全部完成") : overdue ? tr("有训练过期未练") : tr("今天休息"),
                  systemImage: doneToday || next == nil ? "checkmark.circle.fill" : overdue ? "calendar.badge.exclamationmark" : "moon.zzz.fill")
                .font(.title3.bold())
            if let next {
                NavigationLink { ProgramDayView(day: next) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(next.isOverdue ? tr("补练：\(next.displayTitle)") : tr("下一次：\(next.displayTitle)")).font(.headline)
                            Text(tr("\(next.isOverdue ? tr("原定 ") : "")\(next.date.relativePlanText) · \(program.displayName) 第 \(next.week) 周")).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink(tr("开始下一周期")) { ActiveProgramView(program: program) }.frame(minHeight: 44)
            }
        }
        .card()
    }

    // MARK: 本周

    private var weekStrip: some View {
        let cal = Calendar.training
        let trained = Set(thisWeek.map { cal.startOfDay(for: $0.startedAt) })
        let planned = Set((programs.first?.days ?? []).filter { $0.status == .pending }.map { cal.startOfDay(for: $0.date) })
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("本周")).font(.headline)
                Spacer()
                Text(tr("练了 \(trained.count) 天")).font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                ForEach(weekDates, id: \.self) { date in
                    let day = cal.startOfDay(for: date)
                    let done = trained.contains(day)
                    let isToday = day == today
                    let isPlanned = !done && day >= today && planned.contains(day)
                    VStack(spacing: 6) {
                        Text(isToday ? tr("今") : WeekdayText.letter(cal.component(.weekday, from: date)))
                            .font(.caption.weight(isToday ? .bold : .regular)).foregroundStyle(isToday ? Color.accentColor : .secondary)
                        ZStack {
                            Circle().fill(done ? Color.accentColor : Color(.tertiarySystemFill))
                            if isPlanned { Circle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [4, 3])) }
                            if done { Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(.white) } else {
                                Text("\(cal.component(.day, from: date))").font(.footnote.monospacedDigit()).foregroundStyle(day > today ? .secondary : .primary)
                            }
                        }
                        .frame(width: 34, height: 34)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(date.formatted(.dateTime.month().day().weekday().locale(.app)) + (isToday ? tr("，今天") : ""))
                    .accessibilityValue(done ? tr("已训练") : isPlanned ? tr("计划训练") : tr("没有训练"))
                }
            }
        }
        .card()
    }

    // MARK: 快速开始

    private var quickStart: some View {
        let order = RoutineService.recent(routines.map(\.name), usedNames: recent.map(\.name))
        let top = order.map { routines[$0] }.filter { !$0.sortedItems.isEmpty }.prefix(3)
        return VStack(alignment: .leading, spacing: 4) {
            Text(tr("快速开始")).font(.headline).padding(.bottom, 6)
            if running.isEmpty {
                WideButton(title: tr("开始自由训练"), systemImage: "play.fill", isProminent: false) { request = .free }.padding(.bottom, 6)
            }
            ForEach(top) { routine in
                Button { request = .routine(routine) } label: {
                    HStack(spacing: 12) {
                        ExerciseThumb(exercise: routine.sortedItems.first?.exercise, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(routine.displayName).font(.body.weight(.medium)).lineLimit(1)
                            MuscleLine(sets: PlanMath.muscleSets(routine.shares))
                        }
                        Spacer()
                        Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                    }
                    .frame(minHeight: 52)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("开始\(routine.displayName)"))
            }
            if routines.isEmpty {
                Text(tr("把常练的动作存成模板，这里就能一点开始。")).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    // MARK: 上次训练

    private func lastWorkout(_ workout: Workout) -> some View {
        let shares = workout.sortedEntries.compactMap { entry in
            entry.exercise.map { MuscleShare(muscle: $0.muscle, secondary: $0.secondary, sets: (entry.sets ?? []).count) }
        }
        return NavigationLink { WorkoutDetailView(workout: workout) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(tr("上次训练")).font(.headline)
                    Spacer()
                    Text(workout.startedAt.relativePlanText).font(.subheadline).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(workout.displayName).font(.title3.bold()).lineLimit(2).multilineTextAlignment(.leading)
                    MuscleLine(sets: PlanMath.muscleSets(shares))
                }
                HStack {
                    StatTile(value: durationText(workout.duration), label: tr("时长"))
                    StatTile(value: "\(workout.completedSets.count)", label: tr("组数"))
                    StatTile(value: unit.volume(workout.volumeKg), label: tr("容量"))
                }
            }
            .card()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
