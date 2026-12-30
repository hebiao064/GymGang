import SwiftData
import SwiftUI

enum TrainingRoute: Hashable { case day(ProgramDay), workout(UUID), routines, program(Program), template(PlanTemplate), guide, past }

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
        let state = state
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(tr("训练", "tab")).padding(.leading, 6)
                week(state).padding(.top, 4)
                if running.isEmpty, let lost = AccountStore.shared.lostWorkout { LostWorkoutCard(lost: lost).tray().padding(.top, 16) }
                Group {
                    switch state {
                    case .running(let workout): runningCard(workout)
                    case .due(let day): dueCard(day)
                    case .done(let workout): doneCard(workout)
                    case .free: freeCard
                    }
                }
                .tray()
                .padding(.top, 16)
                // 有自己模板的人先看模板，新用户先看官方的
                let shown = shelf ?? (routines.isEmpty ? .official : .mine)
                TextTabs(title: tr("模板"), options: [(.mine, tr("我的", "templates")), (.favorites, tr("收藏", "list")), (.friends, tr("朋友")), (.official, tr("官方"))], selection: Binding(get: { shown }, set: { shelf = $0 })).padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 4)
                switch shown {
                case .mine: mine
                case .favorites: FavoriteShelf()
                case .friends: FriendShelf()
                case .official: PlanShelf(building: $building)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 20)
            .answersTouchesAtOnce()
        }
        .figuresMove()
        .pageBackground()
        // 和右下角的话筒对称，同一条底线
        .overlay {
            // 别的页面在上面打字时，这个键留在原处。让它跟着键盘走，被盖住的玻璃会留下一个结束不了的动画
            ZStack(alignment: .bottomLeading) {
                Color.clear.allowsHitTesting(false)
                addMenu.padding(FloatingKey.margin)
            }
            .ignoresSafeArea(.keyboard)
        }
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
        } label: { FloatingKey(symbol: "plus", color: .ink) }
            .menuOrder(.fixed)
            .floats()
            .accessibilityLabel(tr("新建"))
            .accessibilityIdentifier("new")
    }

    private func create() {
        shelf = .mine
        editing = RoutineService.create(name: trKey("新模板"), in: context)
    }

    /// 每天练了几组就有几个点，今天没做完的是灰点
    private func week(_ state: Status) -> some View {
        let cal = Calendar.training
        let done = Dictionary(grouping: thisWeek) { cal.startOfDay(for: $0.startedAt) }
        let planned = Dictionary((programs.first?.days ?? []).filter { $0.status == .pending }.map { (cal.startOfDay(for: $0.date), $0.displayTitle) }) { a, _ in a }
        return HStack(spacing: 0) {
            ForEach(weekDates, id: \.self) { date in
                let day = cal.startOfDay(for: date), isToday = day == today, workouts = done[day] ?? []
                let trained = workouts.last?.displayName, plan = day >= today ? planned[day] : nil
                let name = isToday ? todayName(state) ?? trained ?? plan : trained ?? plan
                let past = workouts.flatMap { Array(repeating: isToday ? SetDots.Dot.done : .past, count: $0.completedSets.count) }
                let column = VStack(spacing: 5) {
                    DayDots(dots: past + (isToday ? todayDots(state) : []))
                    Text(name.map { String($0.prefix(1)) } ?? "·").font(.footnote.weight(trained != nil || isToday ? .semibold : .regular)).foregroundStyle(trained != nil || isToday ? Color.ink : .ink3)
                    Text(WeekdayText.letter(cal.component(.weekday, from: date))).font(.caption2.weight(isToday ? .semibold : .regular)).foregroundStyle(isToday ? Color.link : .ink3)
                }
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
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func todayName(_ state: Status) -> String? {
        switch state {
        case .running(let workout): workout.displayName
        case .due(let day): day.displayTitle
        default: nil
        }
    }
    private func todayDots(_ state: Status) -> [SetDots.Dot] {
        switch state {
        case .running(let workout): SetDots.groups(workout).flatMap { $0 }
        case .due(let day): Array(repeating: .left, count: day.items.reduce(0) { $0 + $1.sets.count })
        default: []
        }
    }

    // MARK: 今天这一次，四种情况

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).font(.title2.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader).accessibilityIdentifier("todayTitle")
            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Color.ink2).lineLimit(2) }
        }
        .foregroundStyle(Color.ink)
        // 右边是人偶
        .frame(maxWidth: 190, alignment: .leading)
    }

    private func runningCard(_ workout: Workout) -> some View {
        // 先取出开始时间：每秒刷新时训练可能刚被放弃删除，不能再读它
        let start = workout.startedAt, step = TrainingFlow.next(in: workout), isFinishing = FinishFlow.shared.isFinishing(workout)
        let exercise = step?.entry.exercise ?? workout.sortedEntries.last?.exercise
        return StageCard(subject: exercise.flatMap { MotionSubject($0) }, load: GearLoad(exercise: exercise, kg: step?.set.weightKg, unit: unit), moves: true) {
            VStack(alignment: .leading, spacing: 8) {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in Text(durationText(timeline.date.timeIntervalSince(start))).font(.din(15, relativeTo: .subheadline)).foregroundStyle(Color.link) }
                    .accessibilityLabel(tr("训练时长"))
                title(workout.displayName, isFinishing ? tr("练完了") : step.map { tr("\($0.entry.title)，\(TrainingFlow.title($0.set, in: $0.entry))") } ?? "")
                SetDots(groups: SetDots.groups(workout), size: 10, spacing: 5).frame(maxWidth: 210, alignment: .leading).padding(.top, 6)
            }
        } action: {
            Button(isFinishing ? tr("看总结") : tr("继续")) { session.presented = workout }.buttonStyle(.main).accessibilityLabel(isFinishing ? tr("看总结") : tr("继续：\(workout.displayName)"))
        }
    }

    private func dueCard(_ day: ProgramDay) -> some View {
        let items = day.items, first = items.first
        return StageCard(subject: first.flatMap { MotionSubject(key: $0.exerciseKey) }, load: GearLoad(kind: .barbell, kg: BarWeight.current(for: .barbell, unit: unit), unit: unit), moves: true) {
            VStack(alignment: .leading, spacing: 8) {
                Menu {
                    Button(tr("顺延到明天"), systemImage: "calendar.badge.plus") { ProgramService.move(day, to: PlanSchedule.shift(today, days: 1), withFollowing: true, in: context) }
                    Button(tr("跳过这次"), systemImage: "forward") { skipping = day }
                } label: {
                    HStack(spacing: 4) {
                        Text(day.isOverdue ? tr("原定 \(day.date.relativePlanText)") : tr("今天"))
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                    }
                    .font(.subheadline).foregroundStyle(Color.link).frame(minHeight: 30).contentShape(.rect)
                }
                .accessibilityLabel(tr("改今天的安排"))
                NavigationLink(value: TrainingRoute.day(day)) {
                    VStack(alignment: .leading, spacing: 14) {
                        title(day.displayTitle, tr("\(items.count) 个动作，约 \(PlanMath.minutes(items)) 分钟"))
                        SetDots(groups: items.map { $0.sets.map { _ in .left } }, size: 10, spacing: 5).frame(maxWidth: 210, alignment: .leading)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(tr("查看和调整"))
            }
        } action: {
            Button(tr("开始")) { request = .day(day) }.buttonStyle(.main).disabled(items.isEmpty).accessibilityLabel(tr("开始\(day.displayTitle)"))
        }
    }

    private func doneCard(_ workout: Workout) -> some View {
        let entry = MomentCard.mainEntry(workout), next = programs.first?.nextDay
        return NavigationLink(value: TrainingRoute.workout(workout.id)) {
            StageCard(subject: entry?.exercise.flatMap { MotionSubject($0) }, load: GearLoad(exercise: entry?.exercise, kg: entry.flatMap { MomentCard.best($0) }?.weightKg, unit: unit), minHeight: 168, moves: true) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(tr("练完了"), systemImage: "checkmark").font(.subheadline.weight(.medium)).foregroundStyle(Color.doneInk)
                    title(workout.displayName, tr("\(PlanText.seconds(max(60, Int(workout.duration) / 60 * 60)))，\(workout.completedSets.count) 组"))
                    SetDots(groups: SetDots.groups(workout), size: 10, spacing: 5).frame(maxWidth: 210, alignment: .leading).padding(.top, 6)
                    if let next { Text(tr("下次是\(next.date.relativePlanText)，\(next.displayTitle)")).font(.footnote).foregroundStyle(Color.ink2).padding(.top, 6) }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var freeCard: some View {
        let next = programs.first?.nextDay
        // 放最近一次练的第一个动作；还没练过就放卧推
        let last = recent.first?.sortedEntries.lazy.compactMap { $0.exercise.flatMap { MotionSubject($0) } }.first
        return StageCard(subject: last ?? MotionSubject(key: "bench_press"), moves: true) {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("今天没安排")).font(.subheadline).foregroundStyle(Color.ink2)
                title(tr("自由训练"), next.map { tr("下次是\($0.date.relativePlanText)，\($0.displayTitle)") } ?? tr("边练边加动作"))
                if next == nil, let program = programs.first {
                    NavigationLink(value: TrainingRoute.program(program)) { Text(tr("计划全部完成，开始下一周期")).font(.subheadline.weight(.medium)).foregroundStyle(Color.link).frame(minHeight: 40) }.buttonStyle(.plain)
                }
            }
        } action: {
            Button(tr("开始")) { request = .free }.buttonStyle(.main).accessibilityLabel(tr("开始自由训练"))
        }
    }

    // MARK: 我的模板

    @ViewBuilder private var mine: some View {
        if routines.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("把常练的动作存成模板，下次一点就能开始。")).font(.subheadline).foregroundStyle(Color.ink2)
                Button(tr("新建模板"), action: create).buttonStyle(.quiet)
            }
            .card().tray()
        } else {
            let lastDates = Dictionary(recent.map { ($0.name, $0.startedAt) }) { a, _ in a }
            TileTray {
                ForEach(routines) { routine in
                    let items = routine.sortedItems, first = items.first
                    Button { if items.isEmpty { editing = routine } else { previewing = routine } } label: {
                        FigureTile(title: routine.displayName, detail: [items.isEmpty ? tr("还没有动作") : tr("\(items.count) 个动作"), lastDates[routine.name].map(ago)].compactMap { $0 }.joined(separator: tr("，")), badge: SharedRoutineStore.shared.isShared(routine) == false ? tr("仅自己") : "",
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
            NavigationLink(value: TrainingRoute.routines) { Text(tr("管理全部模板")).font(.subheadline).foregroundStyle(Color.link).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }.buttonStyle(.plain).padding(.top, 4)
        }
    }

    private func ago(_ date: Date) -> String {
        let cal = Calendar.training
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: today).day ?? 0
        return days <= 0 ? tr("今天练过") : days == 1 ? tr("昨天练过") : tr("\(days) 天前练过")
    }
}
