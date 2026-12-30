import SwiftData
import SwiftUI

/// 历史页的月份和选中日期。单独放一个对象，点选日期时不用重新查询和统计。
@MainActor @Observable
final class HistoryNavigator {
    private(set) var month = Calendar.training.monthStart(Date())
    /// 最近一次翻页是否向后，决定切换动画方向
    private(set) var isForward = true
    private(set) var day: Date?
    var isAdding = false

    init(day: Date? = nil) { if let day { select(day) } }

    func shift(_ months: Int) {
        guard let next = Calendar.training.date(byAdding: .month, value: months, to: month) else { return }
        isForward = months > 0
        day = nil
        month = next
    }

    func showMonth(of date: Date) {
        let target = Calendar.training.monthStart(date)
        guard target != month else { return }
        isForward = target > month
        day = nil
        month = target
    }

    /// 再点一次取消选中
    func toggle(_ date: Date) {
        let date = Calendar.training.startOfDay(for: date)
        if day == date { day = nil } else { select(date) }
    }

    func select(_ date: Date) {
        showMonth(of: date)
        day = Calendar.training.startOfDay(for: date)
    }
}

/// 全部记录，从「我的」打开；可以直接翻到某一天
struct HistoryView: View {
    private struct Request: Equatable { var month: Date; var version: Int }

    @Environment(\.modelContext) private var context
    @State private var nav: HistoryNavigator
    /// 当前月前后各两个月的训练，翻到相邻月份时可以立刻显示
    @State private var sessions: [HistorySession] = []
    @State private var loaded: DateInterval?
    @State private var version = 0
    /// 补录表单创建好、等表单关闭后打开编辑页的训练
    @State private var created: Workout?
    @State private var editing: Workout?
    /// 编辑页关闭后要收尾的训练
    @State private var backfilled: Workout?

    init(day: Date? = nil) { _nav = State(initialValue: HistoryNavigator(day: day)) }

    var body: some View {
        @Bindable var nav = nav
        HistoryMonthView(month: nav.month, sessions: sessions, isLoaded: isLoaded)
            .environment(nav)
            .navigationTitle(tr("记录"))
            .navigationBarTitleDisplayMode(.inline)
            .task(id: Request(month: nav.month, version: version)) { await load() }
            .onDataSaved { version += 1 }
            .sheet(isPresented: $nav.isAdding, onDismiss: openEditor) {
                HistoryBackfillSheet(day: nav.day) { created = $0 }
            }
            .sheet(item: $editing, onDismiss: finishBackfill) { WorkoutEditorView(workout: $0) }
    }

    /// 日历和上月对比需要的数据是否都在内存里
    private var isLoaded: Bool {
        guard let loaded, let from = Calendar.training.date(byAdding: .month, value: -1, to: nav.month) else { return false }
        let to = Calendar.training.date(byAdding: .month, value: 1, to: nav.month) ?? nav.month
        return loaded.start <= from && loaded.end >= to
    }

    private func load() async {
        // 连续保存时（比如训练中逐组打勾）合并成一次
        if loaded != nil { try? await Task.sleep(for: .milliseconds(120)) }
        guard !Task.isCancelled else { return }
        if context.hasChanges { try? context.save() }
        let cal = Calendar.training
        guard let from = cal.date(byAdding: .month, value: -2, to: nav.month), let to = cal.date(byAdding: .month, value: 3, to: nav.month) else { return }
        let window = DateInterval(start: from, end: to)
        let result = await HistoryLoader.sessions(context.container, in: window)
        guard !Task.isCancelled else { return }
        sessions = result
        loaded = window
    }

    private func openEditor() {
        guard let workout = created else { return }
        created = nil
        backfilled = workout
        editing = workout
        nav.select(workout.startedAt)
    }

    private func finishBackfill() {
        guard let workout = backfilled else { return }
        backfilled = nil
        guard !workout.isDeleted, workout.modelContext != nil else { return }
        HistoryActions.finishBackfill(workout, in: context)
        // 编辑时可能改过日期；没加动作的已被删除，不能再读
        if !workout.isDeleted, workout.modelContext != nil { nav.select(workout.startedAt) }
    }
}

/// 把一个月的训练和计划整理成日历需要的样子
private struct HistoryMonthView: View {
    let month: Date
    let sessions: [HistorySession]
    let isLoaded: Bool
    @Query private var plans: [ProgramDay]

    init(month: Date, sessions: [HistorySession], isLoaded: Bool) {
        self.month = month
        self.sessions = sessions
        self.isLoaded = isLoaded
        let cal = Calendar.training
        let to = HistoryMath.grid(for: month).last.flatMap { cal.date(byAdding: .day, value: 1, to: $0) } ?? month
        let today = cal.startOfDay(for: Date())
        let pending = ProgramDay.Status.pending.rawValue
        _plans = Query(filter: #Predicate<ProgramDay> { $0.statusRaw == pending && $0.date >= today && $0.date < to }, sort: \.date)
    }

    var body: some View {
        let period = HistoryPeriod(.month, containing: month)
        HistoryMonthPage(
            month: month, days: days,
            totals: HistoryTotals(sessions.filter { period.interval.has($0.start) }),
            previous: HistoryTotals(sessions.filter { period.previous.has($0.start) }),
            previousName: period.isSamePeriod ? tr("上月同期") : tr("上月"), isLoaded: isLoaded)
    }

    private var days: [Date: HistoryDay] {
        var days = HistoryMath.byDay(sessions).mapValues { HistoryDay(sessions: $0) }
        for plan in plans where !plan.isDeleted && plan.modelContext != nil && plan.program?.isActive == true {
            let count = plan.items.count
            guard count > 0 else { continue }
            days[Calendar.training.startOfDay(for: plan.date), default: HistoryDay()].plans.append(
                HistoryPlan(id: plan.id, date: plan.date, title: plan.title.isEmpty ? tr("训练日") : plan.displayTitle, programName: plan.program?.displayName ?? "", exerciseCount: count))
        }
        return days
    }
}

private struct HistoryMonthPage: View {
    @Environment(HistoryNavigator.self) private var nav
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let month: Date
    let days: [Date: HistoryDay]
    let totals: HistoryTotals
    let previous: HistoryTotals
    let previousName: String
    let isLoaded: Bool
    @State private var managing = false
    @State private var opened: Extra?
    private enum Extra: String, Identifiable { case stats, reports, search; var id: String { rawValue } }

    private var isCurrentMonth: Bool { Calendar.training.isDate(month, equalTo: Date(), toGranularity: .month) }
    private var isThisYear: Bool { Calendar.training.isDate(month, equalTo: Date(), toGranularity: .year) }
    private var plannedCount: Int {
        days.reduce(0) { $0 + (Calendar.training.isDate($1.key, equalTo: month, toGranularity: .month) ? $1.value.plans.count : 0) }
    }
    /// 没选哪天时列出这个月的全部训练，新的在前
    private var sessions: [HistorySession] {
        days.filter { Calendar.training.isDate($0.key, equalTo: month, toGranularity: .month) }.flatMap(\.value.sessions).sorted { $0.start > $1.start }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let parts = Calendar.training.dateComponents([.year, .month], from: month)
                PageTitle(isThisYear ? MonthText.short(parts.month ?? 1) : MonthText.year(parts.year ?? 0, parts.month ?? 1)) { buttons }
                HistoryCalendar(month: month, days: days, selected: nav.day) { day in withAnimation(.snappy) { nav.toggle(day) } }
                    .id(month)
                    .transition(.asymmetric(insertion: .move(edge: nav.isForward ? .trailing : .leading).combined(with: .opacity), removal: .opacity))
                    .contentShape(.rect)
                    .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                        let dx = drag.translation.width
                        guard abs(dx) > 60, abs(dx) > abs(drag.translation.height) * 2 else { return }
                        move(dx < 0 ? 1 : -1)
                    })
                    .card(padding: 10)
                    .tray()
                    .padding(.top, 4)
                if let day = nav.day {
                    HistoryDaySection(day: day, data: days[day] ?? HistoryDay()).padding(.top, 14)
                } else if month <= Date() {
                    if isCurrentMonth { DiscardedRows() }
                    stats.redacted(reason: isLoaded ? [] : .placeholder).padding(.top, 22)
                    if !sessions.isEmpty {
                        SmallHeader(tr("训练", "count"))
                        ForEach(sessions) { SessionRow(session: $0) }
                    }
                    KeyLiftRows()
                } else {
                    Text(plannedCount == 0 ? tr("这个月还没有安排训练") : tr("这个月安排了 \(plannedCount) 次训练")).font(.subheadline).foregroundStyle(Color.ink2).padding(.top, 22)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 20)
        }
        .pageBackground()
        .sheet(isPresented: $managing) { HistoryManageView(month: month) }
        .navigationDestination(item: $opened) { page in
            switch page {
            case .stats: StatsView().pushed(tr("统计"), .automatic)
            case .reports: ReportsView().pushed(tr("训练报告"))
            case .search: HistorySearchView()
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            if !isCurrentMonth { Button(tr("回到本月")) { withAnimation(.snappy) { nav.showMonth(of: Date()) } }.font(.callout).foregroundStyle(Color.link).frame(minHeight: 44).padding(.trailing, 4) }
            IconButton(tr("上个月"), "chevron.left") { move(-1) }
            IconButton(tr("下个月"), "chevron.right") { move(1) }
            Menu {
                Button(tr("统计"), systemImage: "chart.bar") { opened = .stats }
                Button(tr("月报与年报"), systemImage: "doc.text") { opened = .reports }
                Button(tr("搜索训练"), systemImage: "magnifyingglass") { opened = .search }
                Divider()
                Button(tr("补录训练", "action"), systemImage: "plus") { nav.isAdding = true }
                Button(tr("管理"), systemImage: "checklist") { managing = true }
            } label: { Image(systemName: "ellipsis").font(.title3.weight(.medium)).foregroundStyle(Color.ink).frame(width: 48, height: 48).contentShape(.rect) }
                .accessibilityLabel(tr("更多"))
        }
        .padding(.trailing, -12)
    }

    private var stats: some View {
        HStack(alignment: .top, spacing: 0) {
            stat("\(totals.days)", "", tr("训练天数"), Double(totals.days), Double(previous.days))
            stat(HistoryText.compact(totals.duration / 3600), tr("小时", "axis"), tr("总时长"), totals.duration, previous.duration)
            stat(unit.fromKg(totals.volumeKg).formatted(.number.precision(.fractionLength(0)).locale(.app)), unit.label, tr("总重量"), totals.volumeKg, previous.volumeKg)
        }
    }
    private func stat(_ value: String, _ unit: String, _ label: String, _ now: Double, _ before: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.din(26, relativeTo: .title2))
                if !unit.isEmpty { Text(unit).font(.footnote).foregroundStyle(Color.ink2) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            Text(label).font(.footnote).foregroundStyle(Color.ink2)
            if before > 0, now > 0 {
                let change = Int(((now - before) / before * 100).rounded())
                Text(change == 0 ? tr("和\(previousName)持平") : tr("比\(previousName) \(change > 0 ? "+" : "−")\(abs(change))%")).font(.caption.monospacedDigit()).foregroundStyle(Color.ink2).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func move(_ months: Int) { withAnimation(.snappy) { nav.shift(months) } }
}

/// 7 天内放弃的，做过几组才有。点一下存回记录
private struct DiscardedRows: View {
    @Environment(\.modelContext) private var context
    private var trash: DiscardedWorkouts { .shared }
    @State private var failed = false

    var body: some View {
        let items = trash.items()
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SmallHeader(tr("放弃的训练"), tr("留 \(DiscardedWorkouts.days) 天"))
                ForEach(items) { item in
                    let workout = item.workout
                    PlainRow(title: workout.displayName, detail: [HistoryText.day(workout.startedAt), HistoryText.time(workout.startedAt), tr("\(workout.doneSets.count) 组")].joined(separator: " · ")) {
                        Image(systemName: "trash").font(.title3).foregroundStyle(Color.ink2).frame(width: 44).accessibilityHidden(true)
                    } trailing: {
                        Button(tr("找回")) { withAnimation(.snappy) { failed = !trash.restore(item, in: context) } }
                            .font(.callout.weight(.semibold)).foregroundStyle(Color.link).buttonStyle(.plain)
                            .frame(minWidth: 56, minHeight: 44, alignment: .trailing).contentShape(.rect)
                            .accessibilityLabel(tr("找回\(workout.displayName)"))
                    }
                }
            }
            .alert(tr("没有找回来，再试一次"), isPresented: $failed) { Button(tr("好")) {} }
        }
    }
}

/// 一次训练：主项的器械、名称、日期
private struct SessionRow: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let session: HistorySession
    var showsDate = true

    var body: some View {
        NavigationLink { HistoryWorkoutPage(id: session.id) } label: {
            PlainRow(title: session.name, detail: [showsDate ? HistoryText.day(session.start) : HistoryText.time(session.start), tr("\(session.setCount) 组"), HistoryText.hours(session.duration)].joined(separator: " · ")) {
                GearThumb(load)
            }
        }
        .buttonStyle(.plain)
    }
    private var load: GearLoad {
        func gear(_ lift: HistoryLift) -> Equipment { PlanMath.catalog[lift.key]?.equipment ?? .other }
        let lift = session.lifts.first { gear($0) == .barbell && $0.mode == .weightReps } ?? session.lifts.first
        return GearLoad(mode: lift?.mode ?? .weightReps, equipment: lift.map(gear) ?? .other, kg: lift?.workingSets.map(\.weightKg).max(), unit: unit)
    }
}

/// 重点动作的估算 1RM 和变化
private struct KeyLiftRows: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Query(filter: #Predicate<Exercise> { $0.isKeyLift && !$0.isArchived }, sort: [SortDescriptor(\Exercise.keyLiftOrder), SortDescriptor(\Exercise.name)]) private var lifts: [Exercise]
    @State private var values: [UUID: (now: Double, before: Double, kg: Double)] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SmallHeader(tr("重点动作"))
            if lifts.isEmpty {
                Button { KeyLifts.addBigThree(in: context) } label: { PlainRow(title: tr("添加三大项"), detail: tr("在这里看估算 1RM 的变化")) { Image(systemName: "plus").font(.title3).foregroundStyle(Color.ink).frame(width: 44) } }.buttonStyle(.plain)
            }
            ForEach(lifts) { lift in
                let value = values[lift.id]
                NavigationLink { ExerciseDetailView(exercise: lift) } label: {
                    PlainRow(title: lift.displayName, detail: value.map(text) ?? tr("还没有记录")) { GearThumb(lift, kg: value?.kg, unit: unit) }
                }
                .buttonStyle(.plain)
            }
        }
        .task(id: lifts.map(\.id)) { load() }
        .onDataSaved { load() }
    }

    private func text(_ value: (now: Double, before: Double, kg: Double)) -> String {
        let step = unit == .lb ? 5.0 : 2.5
        func rounded(_ kg: Double) -> Double { (unit.fromKg(kg) / step).rounded() * step }
        let now = rounded(value.now), change = value.before > 0 ? now - rounded(value.before) : 0
        let head = tr("估算 1RM \(PlateRack.text(now)) \(unit.label)")
        return change == 0 ? head : change > 0 ? tr("\(head)，比上月多 \(PlateRack.text(change))") : tr("\(head)，比上月少 \(PlateRack.text(-change))")
    }

    /// 最近一个月最好的一次，和再往前一个月比
    private func load() {
        let now = Date(), month: TimeInterval = 30 * 86400
        var result: [UUID: (now: Double, before: Double, kg: Double)] = [:]
        for lift in lifts where lift.mode == .weightReps {
            let entries = lift.finishedEntries
            func best(_ list: [WorkoutEntry]) -> Double { list.map { Stats.bestOneRepMax(($0.sets ?? []).filter(\.isCompleted).map(\.record)) }.max() ?? 0 }
            func age(_ entry: WorkoutEntry) -> TimeInterval { now.timeIntervalSince(entry.workout?.startedAt ?? .distantPast) }
            let recent = entries.filter { age($0) < month }, shown = recent.isEmpty ? Array(entries.prefix(1)) : recent
            guard best(shown) > 0 else { continue }
            result[lift.id] = (best(shown), best(entries.filter { age($0) >= month && age($0) < 2 * month }), shown.first.flatMap(MomentCard.best)?.weightKg ?? 0)
        }
        values = result
    }
}

/// 选中那天的训练和计划
private struct HistoryDaySection: View {
    @Environment(HistoryNavigator.self) private var nav
    let day: Date
    let data: HistoryDay

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(HistoryText.day(day)) {
                if day <= Date() {
                    Button(tr("补录")) { nav.isAdding = true }.frame(minWidth: 44, minHeight: 44)
                }
            }
            if data.sessions.isEmpty && data.plans.isEmpty {
                Text(day <= Date() ? tr("这天没有训练记录") : tr("这天没有安排训练")).font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(data.sessions) { SessionRow(session: $0, showsDate: false) }
            ForEach(data.plans) { plan in
                NavigationLink { HistoryPlanPage(id: plan.id) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr("计划 · \(plan.title)")).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                            Text([plan.programName, tr("\(plan.exerciseCount) 个动作")].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .padding(12)
                    .contentShape(.rect)
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4])).foregroundStyle(.tertiary) }
                }
                .buttonStyle(.plain)
            }
        }
    }
}
