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

/// 历史页根视图
struct HistoryView: View {
    private struct Request: Equatable { var month: Date; var version: Int }

    @Environment(\.modelContext) private var context
    @State private var nav = HistoryNavigator()
    /// 当前月前后各两个月的训练，翻到相邻月份时可以立刻显示
    @State private var sessions: [HistorySession] = []
    @State private var loaded: DateInterval?
    @State private var version = 0
    /// 补录表单创建好、等表单关闭后打开编辑页的训练
    @State private var created: Workout?
    @State private var editing: Workout?
    /// 编辑页关闭后要收尾的训练
    @State private var backfilled: Workout?

    var body: some View {
        @Bindable var nav = nav
        HistoryMonthView(month: nav.month, sessions: sessions, isLoaded: isLoaded)
            .environment(nav)
            .navigationTitle(tr("历史"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { HistorySearchView() } label: { Label(tr("搜索训练"), systemImage: "magnifyingglass") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(tr("补录训练", "action"), systemImage: "plus") { nav.isAdding = true }
                }
            }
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
    let month: Date
    let days: [Date: HistoryDay]
    let totals: HistoryTotals
    let previous: HistoryTotals
    let previousName: String
    let isLoaded: Bool
    @State private var managing = false

    private var isCurrentMonth: Bool { Calendar.training.isDate(month, equalTo: Date(), toGranularity: .month) }
    private var plannedCount: Int {
        days.reduce(0) { $0 + (Calendar.training.isDate($1.key, equalTo: month, toGranularity: .month) ? $1.value.plans.count : 0) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    calendar
                    if let day = nav.day { HistoryDaySection(day: day, data: days[day] ?? HistoryDay()).id("day") }
                    if month <= Date() {
                        VStack(alignment: .leading, spacing: 14) {
                            SectionTitle(isCurrentMonth ? tr("本月汇总") : tr("\(MonthText.short(Calendar.training.component(.month, from: month)))汇总"))
                            HistoryTotalsGrid(totals: totals, previous: previous, previousName: previousName)
                                .redacted(reason: isLoaded ? [] : .placeholder)
                        }
                        .card()
                    } else {
                        // 还没到的月份没有可汇总的，和上月比只会显示 −100%
                        Text(plannedCount == 0 ? tr("这个月还没有安排训练") : tr("这个月安排了 \(plannedCount) 次训练"))
                            .font(.subheadline).foregroundStyle(.secondary).card()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .onChange(of: nav.day) { _, day in
                guard day != nil else { return }
                // 等当天列表排好版再滚动，露出列表的同时尽量保留日历
                Task {
                    try? await Task.sleep(for: .milliseconds(60))
                    withAnimation { proxy.scrollTo("day", anchor: .bottom) }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { if !isCurrentMonth { backButton } }
        .pageBackground()
        .sheet(isPresented: $managing) { HistoryManageView(month: month) }
    }

    private var calendar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                HistoryPager(title: HistoryText.month(month), unit: tr("月")) { move($0) }
                Spacer(minLength: 0)
                NavigationLink(tr("月/年报")) { ReportsView() }.fixedSize().frame(minHeight: 44)
                Divider().frame(height: 16).padding(.horizontal, 4)
                Button(tr("管理")) { managing = true }.fixedSize().frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .lineLimit(1)
            HistoryCalendar.weekdays
            Divider()
            HistoryCalendar(month: month, days: days, selected: nav.day) { day in withAnimation(.snappy) { nav.toggle(day) } }
                .id(month)
                .transition(.asymmetric(insertion: .move(edge: nav.isForward ? .trailing : .leading).combined(with: .opacity), removal: .opacity))
        }
        // 七列小格子放不下特大字号
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 18))
        .contentShape(.rect)
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            let dx = drag.translation.width
            guard abs(dx) > 60, abs(dx) > abs(drag.translation.height) * 2 else { return }
            move(dx < 0 ? 1 : -1)
        })
    }

    private func move(_ months: Int) { withAnimation(.snappy) { nav.shift(months) } }

    private var backButton: some View {
        let isPast = month < Date()
        return Button { withAnimation(.snappy) { nav.showMonth(of: Date()) } } label: {
            HStack(spacing: 8) {
                if !isPast { Image(systemName: "arrow.left") }
                Text(tr("回到本月"))
                if isPast { Image(systemName: "arrow.right") }
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 20)
            .frame(minHeight: 44)
            .background(.regularMaterial, in: .capsule)
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        }
        .buttonStyle(.borderless)
        .padding(.bottom, 8)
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
            ForEach(data.sessions) { session in
                NavigationLink { HistoryWorkoutPage(id: session.id) } label: {
                    HStack {
                        HistoryRow(session: session)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                if session.id != data.sessions.last?.id { Divider() }
            }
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
        .card()
    }
}
