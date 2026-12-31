import SwiftData
import SwiftUI

enum TrainingRoute: Hashable { case day(ProgramDay), workout(UUID), routines, program(Program), template(PlanTemplate), guide, past, calendar }

/// 「训练」：今天练什么，一个按钮开始；下面是模板
struct TrainingHomeView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var today = Calendar.training.startOfDay(for: Date())

    var body: some View {
        TrainingHome(today: today)
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle(tr("训练", "tab"))
            // 不用 NavigationLink { 页面 }：那样打开的页面如果自己还会再打开下一页，会不停重画
            .navigationDestination(for: TrainingRoute.self) { route in
                switch route {
                case .day(let day): ProgramDayView(day: day)
                case .workout(let id): HistoryWorkoutPage(id: id)
                case .routines: RoutinesHomeView().pushed(tr("我的模板", "list"))
                case .program(let program): ActiveProgramView(program: program).pushed(program.displayName)
                case .template(let template): PlanTemplateView(template: template).pushed(template.displayName)
                case .guide: PlanGuideView().pushed(tr("怎么选计划"))
                case .past: PastProgramsView()
                case .calendar: HistoryView(day: nil).rebuildsAfterRestore().pushed(tr("记录"))
                }
            }
            .onAppear(perform: refresh)
            // 过期的计划在 RootView 里顺延过了，这里只看是不是到了第二天
            .onChange(of: phase) { if phase == .active { today = Calendar.training.startOfDay(for: Date()) } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in refresh() }
    }

    private func refresh() {
        today = Calendar.training.startOfDay(for: Date())
        ProgramService.sync(in: context)
    }
}

private struct TrainingHome: View {
    @Environment(\.modelContext) private var context
    @Environment(Session.self) private var session
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Query(filter: #Predicate<Workout> { $0.endedAt == nil }) private var unfinished: [Workout]
    private var running: [Workout] { unfinished.filter { !FinishFlow.shared.isDiscarding($0) } }
    @Query(filter: #Predicate<Program> { $0.isActive }, sort: \Program.createdAt, order: .reverse) private var programs: [Program]
    @Query(sort: [SortDescriptor(\Routine.order), SortDescriptor(\Routine.createdAt)]) private var routines: [Routine]
    @Query private var thisWeek: [Workout]
    @Query private var recent: [Workout]
    let today: Date
    private let weekDates: [Date]
    @State private var shelf: Shelf?
    @State private var request: StartRequest?
    @State private var skipping: ProgramDay?
    @State private var previewing: Routine?
    @State private var editing: Routine?
    @State private var building = false
    @State private var problem: String?
    @State private var importing = false
    /// 屏幕不高：卡片矮一点，下面还看得到两个模板
    @State private var isShort = false
    /// 最矮的那种（iPhone SE）：再省掉模板上面那行标题，「自由训练」在 ＋ 里也有
    @State private var isTiny = false
    /// 预览关掉以后再做
    @State private var afterPreview: (() -> Void)?

    /// 模板的几个来源
    private enum Shelf: Hashable { case mine, favorites, friends, official }

    init(today: Date) {
        self.today = today
        let cal = Calendar.training
        let start = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        weekDates = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        let end = cal.date(byAdding: .day, value: 7, to: start) ?? today
        _thisWeek = Query(filter: #Predicate<Workout> { $0.endedAt != nil && $0.startedAt >= start && $0.startedAt < end }, sort: \.startedAt)
        var descriptor = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = 60
        _recent = Query(descriptor)
    }

    private enum Status {
        case running(Workout), due(ProgramDay), done(Workout), free
        var isFree: Bool { if case .free = self { true } else { false } }
    }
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
        let state = state
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(tr("训练", "tab"), showsMark: true) {
                    let month = Calendar.training.component(.month, from: today)
                    NavigationLink(value: TrainingRoute.calendar) {
                        HStack(spacing: 6) {
                            Text(MonthText.short(month)).sized(16, .semibold, as: .callout)
                            Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
                        }
                        .foregroundStyle(Color.ink).frame(minHeight: 44).contentShape(.rect)
                        .lineLimit(1).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("训练日历"))
                    .accessibilityIdentifier("calendar")
                    addMenu.padding(.leading, 6)
                }
                week(state)
                if running.isEmpty, let lost = AccountStore.shared.lostWorkout { LostWorkoutCard(lost: lost).padding(.top, 10) }
                Group {
                    switch state {
                    case .running(let workout): runningCard(workout)
                    case .due(let day): dueCard(day)
                    case .done(let workout): doneCard(workout)
                    case .free: freeCard
                    }
                }
                .padding(.top, isShort ? 4 : 10)
                if !isTiny {
                    SectionHead(tr("训练模板")) {
                        // 今天没安排时，上面的大按钮就是它
                        if running.isEmpty, !state.isFree { Button { request = .free } label: { LinkLabel(title: tr("自由训练"), symbol: "bolt") }.buttonStyle(.plain).accessibilityIdentifier("freeWorkout") }
                    }
                    .padding(.top, 11)
                }
                // 有自己模板的人先看模板，新用户先看官方的
                let shown = shelf ?? (routines.isEmpty ? .official : .mine)
                HStack(spacing: 8) {
                    TextTabs(title: tr("模板"), options: [(.mine, tr("我的", "templates")), (.favorites, tr("收藏", "list")), (.friends, tr("朋友")), (.official, tr("官方"))], selection: Binding(get: { shown }, set: { shelf = $0 }))
                    // 换到别的来源时只是看不见，标签不会跟着左右挪
                    let canManage = shown == .mine && !routines.isEmpty
                    NavigationLink(value: TrainingRoute.routines) { LinkLabel(title: tr("管理"), goes: true) }.buttonStyle(.plain).opacity(canManage ? 1 : 0).disabled(!canManage).accessibilityHidden(!canManage).accessibilityLabel(tr("管理全部模板"))
                }
                .padding(.bottom, 3)
                switch shown {
                case .mine: mine
                case .favorites: FavoriteShelf()
                case .friends: FriendShelf()
                case .official: PlanShelf(building: $building)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
            .answersTouchesAtOnce()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.bottom } action: { (isShort, isTiny) = ($0 < 790, $0 < 690) }
        .environment(\.isTinyHome, isTiny)
        .figuresMove()
        .pageBackground()
        .startsTraining($request)
        .problemAlert($problem)
        .navigationDestination(isPresented: $building) { PlanBuilderView().pushed(tr("智能定制")) }
        .routineImporter(isPresented: $importing) { shelf = .mine }
        .sheet(item: $previewing, onDismiss: {
            session.sheetClosed(in: context)
            afterPreview?()
            afterPreview = nil
        }) { routine in
            RoutineSheet(routine: routine) { blocked in
                afterPreview = { request = blocked }
                previewing = nil
            } onEdit: { afterPreview = { RoutineService.removeEmptyDrafts(in: context) } }
        }
        .sheet(item: $editing, onDismiss: { RoutineService.removeEmptyDrafts(in: context) }) { routine in NextFrame(color: .page) { RoutineEditorView(routine: routine) } }
        .alert(tr("跳过「\(skipping?.displayTitle ?? "")」？"), isPresented: Binding(get: { skipping != nil }, set: { if !$0 { skipping = nil } }), presenting: skipping) { day in
            Button(tr("取消"), role: .cancel) {}
            Button(tr("跳过")) { ProgramService.setStatus(.skipped, for: day, in: context) }
        } message: { _ in Text(tr("之后可以在计划里恢复。")) }
    }

    // MARK: 顶部

    private var addMenu: some View {
        Menu {
            if running.isEmpty {
                Button(tr("自由训练"), systemImage: "play") { request = .free }
                Divider()
            }
            Button(tr("新建模板"), systemImage: "square.and.pencil", action: create)
            Button(tr("智能定制计划"), systemImage: "wand.and.stars") { building = true }
            Button(tr("从文件导入模板"), systemImage: "square.and.arrow.down") { importing = true }
        } label: { RoundKey(symbol: "plus", kind: .blue) }
            .menuOrder(.fixed)
            .accessibilityLabel(tr("新建"))
            .accessibilityIdentifier("new")
    }

    private func create() {
        shelf = .mine
        editing = RoutineService.create(name: trKey("新模板"), in: context)
    }

    /// 橙点是练过的日子，今天是浅蓝底，灰点是计划里还没到的
    private func week(_ state: Status) -> some View {
        let cal = Calendar.training
        let done = Dictionary(grouping: thisWeek) { cal.startOfDay(for: $0.startedAt) }
        let planned = Dictionary((programs.first?.days ?? []).filter { $0.status == .pending }.map { (cal.startOfDay(for: $0.date), $0.displayTitle) }) { a, _ in a }
        return HStack(spacing: 0) {
            ForEach(weekDates, id: \.self) { date in
                let day = cal.startOfDay(for: date), isToday = day == today, workouts = done[day] ?? []
                let trained = workouts.last?.displayName, plan = isToday ? todayName(state) ?? planned[day] : day > today ? planned[day] : nil
                let column = VStack(spacing: 2) {
                    Text(WeekdayText.letter(cal.component(.weekday, from: date))).sized(13, isToday ? .bold : .regular, as: .footnote).foregroundStyle(isToday ? Color.link : .ink2)
                    Text("\(cal.component(.day, from: date))").sized(19, .bold, as: .title3).monospacedDigit().foregroundStyle(isToday ? Color.link : .ink)
                    Circle().fill(trained != nil ? (isToday ? Color.done : .trainedDot) : isToday ? .link : plan != nil ? .ink3 : .clear).frame(width: 5, height: 5).padding(.top, 2)
                }
                .frame(minWidth: 44, minHeight: 69)
                .background { if isToday { RoundedRectangle(cornerRadius: 20).fill(Color.highlight) } }
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
                Group {
                    if let workout = workouts.last { NavigationLink(value: TrainingRoute.workout(workout.id)) { column }.buttonStyle(.plain) } else { column }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(date.formatted(.dateTime.month().day().weekday().locale(.app)) + (isToday ? tr("，今天") : ""))
                .accessibilityValue(trained.map { tr("练了\($0)") } ?? plan.map { tr("计划\($0)") } ?? tr("没有训练"))
                .accessibilityAddTraits(workouts.isEmpty ? [] : .isButton)
            }
        }
        // 第一列和最后一列的字和页面边对齐
        .padding(.horizontal, -4)
        .frame(minHeight: isTiny ? 66 : isShort ? 71 : 77)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func todayName(_ state: Status) -> String? {
        switch state {
        case .running(let workout): workout.displayName
        case .due(let day): day.displayTitle
        default: nil
        }
    }

    // MARK: 今天这一次，四种情况

    private func minutes(_ count: Int) -> some View { Label(tr("约 \(count) 分钟"), systemImage: "clock").labelStyle(TimeLabel()) }

    private func runningCard(_ workout: Workout) -> some View {
        // 先取出开始时间：每秒刷新时训练可能刚被放弃删除，不能再读它
        let start = workout.startedAt, step = TrainingFlow.next(in: workout), isFinishing = FinishFlow.shared.isFinishing(workout)
        let entries = workout.sortedEntries, exercise = step?.entry.exercise ?? entries.last?.exercise
        let groups = SetDots.groups(workout), all = groups.joined()
        return TodayCard(title: workout.displayName, summary: tr("\(entries.count) 个动作 · \(all.count) 组"),
                         line: isFinishing ? tr("练完了") : step.map { "\($0.entry.title) · \(TrainingFlow.title($0.set, in: $0.entry))" } ?? "", count: tr("\(all.count { $0 == .done }) / \(all.count) 组"), groups: groups,
                         subject: exercise.flatMap { MotionSubject($0) }, load: GearLoad(exercise: exercise, kg: step?.set.weightKg, unit: unit), isShort: isShort,
                         button: (isFinishing ? tr("看总结") : tr("继续训练"), isFinishing ? tr("看总结") : tr("继续：\(workout.displayName)"), true, { session.presented = workout })) {
            Text(tr("正在练")).sized(15, .semibold, as: .subheadline).foregroundStyle(Color.link)
        } time: {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in Label(durationText(timeline.date.timeIntervalSince(start)), systemImage: "timer").labelStyle(TimeLabel()).monospacedDigit() }
                .accessibilityLabel(tr("训练时长"))
        }
    }

    private func dueCard(_ day: ProgramDay) -> some View {
        let items = day.items, first = items.first
        // 第一格是蓝的：从这里开始
        let groups = items.enumerated().map { index, item in item.sets.indices.map { index == 0 && $0 == 0 ? SetDots.Dot.now : .left } }, count = groups.reduce(0) { $0 + $1.count }
        let name = first.flatMap { item in PlanMath.catalog[item.exerciseKey].map { trName($0.name) } } ?? ""
        return TodayCard(title: day.displayTitle, summary: tr("\(items.count) 个动作 · \(count) 组"), line: name.isEmpty ? "" : tr("先练\(name)"), count: tr("0 / \(count) 组"), groups: groups,
                         subject: first.flatMap { MotionSubject(key: $0.exerciseKey) }, load: GearLoad(kind: .barbell, kg: BarWeight.current(for: .barbell, unit: unit), unit: unit), isShort: isShort, route: .day(day),
                         button: (tr("开始训练"), tr("开始\(day.displayTitle)"), !items.isEmpty, { request = .day(day) })) {
            Menu {
                Button(tr("顺延到明天"), systemImage: "calendar.badge.plus") { ProgramService.move(day, to: PlanSchedule.shift(today, days: 1), withFollowing: true, in: context) }
                Button(tr("跳过这次"), systemImage: "forward") { skipping = day }
            } label: {
                HStack(spacing: 6) {
                    Text(day.isOverdue ? tr("原定 \(day.date.relativePlanText)") : tr("今日计划"))
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .sized(15, .semibold, as: .subheadline).foregroundStyle(Color.link).frame(minWidth: 50, minHeight: 41).contentShape(.rect)
            }
            .accessibilityLabel(tr("改今天的安排"))
        } time: { minutes(PlanMath.minutes(items)) }
    }

    private func doneCard(_ workout: Workout) -> some View {
        let entry = MomentCard.mainEntry(workout), next = programs.first?.nextDay, groups = SetDots.groups(workout).map { $0.map { $0 == .done ? SetDots.Dot.done : .left } }
        let sets = workout.completedSets.count
        return NavigationLink(value: TrainingRoute.workout(workout.id)) {
            TodayCard(title: workout.displayName, summary: tr("\(groups.count { $0.contains(.done) }) 个动作 · \(sets) 组"), line: next.map { tr("下次是\($0.date.relativePlanText)，\($0.displayTitle)") } ?? "", count: tr("\(sets) / \(groups.joined().count) 组"), groups: groups,
                      subject: entry?.exercise.flatMap { MotionSubject($0) }, load: GearLoad(exercise: entry?.exercise, kg: entry.flatMap { MomentCard.best($0) }?.weightKg, unit: unit), isShort: isShort) {
                Label(tr("练完了"), systemImage: "checkmark").sized(15, .semibold, as: .subheadline).foregroundStyle(Color.doneInk)
            } time: { Label(PlanText.seconds(max(60, Int(workout.duration) / 60 * 60)), systemImage: "clock").labelStyle(TimeLabel()) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var freeCard: some View {
        let next = programs.first?.nextDay
        // 放最近一次练的第一个动作；还没练过就放卧推
        let last = recent.first?.sortedEntries.lazy.compactMap { $0.exercise.flatMap { MotionSubject($0) } }.first
        return VStack(alignment: .leading, spacing: 0) {
            TodayCard(title: tr("自由训练"), summary: next.map { tr("下次是\($0.date.relativePlanText)，\($0.displayTitle)") } ?? tr("边练边加动作"), subject: last ?? MotionSubject(key: "bench_press"), isShort: isShort,
                      button: (tr("开始训练"), tr("开始自由训练"), true, { request = .free })) {
                Text(tr("今天没安排")).sized(15, .semibold, as: .subheadline).foregroundStyle(Color.ink2)
            } time: { EmptyView() }
            if next == nil, let program = programs.first {
                NavigationLink(value: TrainingRoute.program(program)) { LinkLabel(title: tr("计划全部完成，开始下一周期"), goes: true) }.buttonStyle(.plain)
            }
        }
    }

    // MARK: 我的模板

    @ViewBuilder private var mine: some View {
        if routines.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("把常练的动作存成模板，下次一点就能开始。")).font(.subheadline).foregroundStyle(Color.ink2)
                Button(tr("新建模板"), action: create).buttonStyle(.quiet)
            }
            .padding(.top, 8)
        } else {
            let lastDates = Dictionary(recent.map { ($0.name, $0.startedAt) }) { a, _ in a }
            LazyVStack(spacing: 0) {
                ForEach(routines) { routine in
                    let items = routine.sortedItems, first = items.first
                    Button { if items.isEmpty { editing = routine } else { previewing = routine } } label: {
                        TemplateRow(title: routine.displayName, detail: [items.isEmpty ? tr("还没有动作") : tr("\(items.count) 个动作"), lastDates[routine.name].map(ago)].compactMap { $0 }.joined(separator: " · "), badge: SharedRoutineStore.shared.isShared(routine) == false ? tr("仅自己") : "",
                                   subject: items.lazy.compactMap { $0.exercise.flatMap { MotionSubject($0) } }.first, load: GearLoad(exercise: first?.exercise, kg: first.flatMap { $0.weightKg > 0 ? $0.weightKg : nil }, unit: unit))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if !items.isEmpty { Button(tr("开始"), systemImage: "play") { request = .routine(routine) } }
                        Button(tr("编辑"), systemImage: "pencil") { editing = routine }
                        ShareRoutineButton(routine: routine) { problem = $0 }
                    }
                }
            }
        }
    }

    private func ago(_ date: Date) -> String {
        let cal = Calendar.training
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: today).day ?? 0
        return days <= 0 ? tr("今天练过") : days == 1 ? tr("昨天练过") : tr("\(days) 天前练过")
    }
}

private struct TimeLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.imageScale(.medium)
            configuration.title
        }
    }
}
