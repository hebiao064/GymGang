import SwiftData
import SwiftUI

enum DietPage: Hashable { case water, fasting, trends, customize, foods }

enum DietSheet: Identifiable {
    case add(Meal, FoodPickerStart)
    case quick(Meal)
    case edit(FoodLog)
    case copy(Meal)
    case date
    case goal
    var id: String {
        switch self {
        case .add(let meal, let start): "add\(meal.id)\(start)"
        case .quick: "quick"
        case .edit(let log): "edit\(log.id)"
        case .copy(let meal): "copy\(meal.id)"
        case .date: "date"
        case .goal: "goal"
        }
    }
}

struct DietHomeView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var day = Calendar.training.startOfDay(for: Date())
    @State private var today = Calendar.training.startOfDay(for: Date())
    @State private var page: DietPage?
    @State private var sheet: DietSheet?
    /// 等编辑页关闭后再删，避免界面读取已删除的记录
    @State private var pendingDelete: FoodLog?

    var body: some View {
        DietDayList(day: day, today: today, onSelectDay: { day = $0 }, page: $page, sheet: $sheet)
            .navigationTitle(tr("饮食"))
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(tr("趋势"), systemImage: "chart.bar.xaxis") { page = .trends }
                    Menu(tr("更多"), systemImage: "ellipsis.circle") {
                        Button(tr("每日目标"), systemImage: "target") { sheet = .goal }
                        Button(tr("我的食物"), systemImage: "square.and.pencil") { page = .foods }
                        Button(tr("自定义页面"), systemImage: "slider.horizontal.3") { page = .customize }
                    }
                }
            }
            .navigationDestination(item: $page) { page in
                switch page {
                case .water: WaterView(day: day)
                case .fasting: FastingView()
                case .trends: DietTrendsView()
                case .customize: DietCustomizeView()
                case .foods: MyFoodsView()
                }
            }
            .sheet(item: $sheet, onDismiss: deletePending) { sheet in
                switch sheet {
                case .add(let meal, let start): FoodPickerView(meal: meal, day: day, start: start)
                case .quick(let meal): QuickKcalView(day: day, meal: meal)
                case .edit(let log): FoodLogEditView(log: log) { pendingDelete = log }
                case .copy(let meal): CopyMealView(day: day, meal: meal) { day = $0 }
                case .date: DietDatePicker(day: $day)
                case .goal: DietGoalView()
                }
            }
            // 过了零点自动跳到新的一天
            .onChange(of: phase) { if phase == .active { rollOver() } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in rollOver() }
    }

    private func rollOver() {
        let now = Calendar.training.startOfDay(for: Date())
        guard now != today else { return }
        if day == today { day = now }
        today = now
    }

    private func deletePending() {
        guard let log = pendingDelete else { return }
        pendingDelete = nil
        DietService.delete([log], in: context)
    }
}

private struct DietDatePicker: View {
    @Binding var day: Date
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            DatePicker(tr("日期"), selection: Binding(get: { day }, set: { day = Calendar.training.startOfDay(for: $0) }), in: ...Date.now, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .padding(.horizontal)
                .frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle(tr("选择日期"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("完成")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 某一天的内容。day 传值而不是绑定，这样换日期时才会重建查询。
private struct DietDayList: View {
    let day: Date
    let today: Date
    let onSelectDay: (Date) -> Void
    @Binding var page: DietPage?
    @Binding var sheet: DietSheet?

    @Environment(\.modelContext) private var context
    @AppStorage(DietPref.meals) private var mealsData = Data()
    @AppStorage(DietPref.shortcuts) private var shortcutsRaw = ""
    @AppStorage(DietPref.cups) private var cupsRaw = DietPref.defaultCups
    @AppStorage(Pref.waterGoalMl) private var waterGoal = 2000.0
    @Query private var logs: [FoodLog]
    @Query private var water: [WaterLog]
    @Query(filter: #Predicate<FastingSession> { $0.endedAt == nil }, sort: \FastingSession.startedAt, order: .reverse) private var fasts: [FastingSession]
    @Query(filter: #Predicate<FoodItem> { $0.category == "drink" }) private var drinks: [FoodItem]
    @State private var notice: String?

    init(day: Date, today: Date, onSelectDay: @escaping (Date) -> Void, page: Binding<DietPage?>, sheet: Binding<DietSheet?>) {
        self.day = day
        self.today = today
        self.onSelectDay = onSelectDay
        _page = page
        _sheet = sheet
        let (start, end) = DietService.dayRange(day)
        _logs = Query(filter: #Predicate { $0.date >= start && $0.date < end }, sort: \.date)
        _water = Query(filter: #Predicate { $0.date >= start && $0.date < end }, sort: \.date)
    }

    private var meals: [Meal] { Meal.decode(mealsData) }
    private var waterMl: Double { water.reduce(0) { $0 + $1.ml } }
    private var suggested: Meal { Meal.suggested(hour: Calendar.training.component(.hour, from: Date()), in: meals) }
    /// 已被删掉的餐次如果还有记录，接在后面显示
    private var shownMeals: [Meal] {
        let known = Set(meals.map(\.id))
        var extra: [Meal] = []
        for log in logs where !known.contains(log.meal) && !extra.contains(where: { $0.id == log.meal }) {
            extra.append(Meal(id: log.meal, name: Meal.title(log.meal, in: meals)))
        }
        return meals + extra
    }

    var body: some View {
        let byMeal = Dictionary(grouping: logs, by: \.meal)
        let drinkIDs = Set(drinks.map(\.id))
        List {
            Section {
                VStack(spacing: 12) { dateBar; searchBar }.plainRow()
            }
            Section { DietSummaryCard(nutrition: logs.map(\.nutrition).sum(), waterMl: waterMl) { sheet = .goal } }
            shortcuts
            if let fast = fasts.first, day == today {
                Section { Button { page = .fasting } label: { FastingRow(session: fast) }.buttonStyle(.plain) }
            }
            ForEach(shownMeals) { meal in mealSection(meal, byMeal[meal.id] ?? [], drinkIDs) }
            waterSection
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(14)
        .contentMargins(.top, 4, for: .scrollContent)
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button(tr("好")) {} }
    }

    // MARK: 顶部

    private var dateBar: some View {
        HStack {
            Button(tr("前一天"), systemImage: "chevron.left") { move(-1) }.frame(minWidth: 44, minHeight: 44)
            Spacer()
            Button { sheet = .date } label: {
                HStack(spacing: 6) {
                    Text(dateTitle).font(.headline)
                    Image(systemName: "calendar").font(.subheadline)
                }
                .frame(minHeight: 44)
            }
            .tint(.primary)
            .accessibilityHint(tr("点按选择日期"))
            Spacer()
            Button(tr("后一天"), systemImage: "chevron.right") { move(1) }.frame(minWidth: 44, minHeight: 44).disabled(day >= today)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }

    private var dateTitle: String {
        let text = day.formatted(.dateTime.month().day().weekday(.abbreviated).locale(.app))
        if day == today { return tr("今天 · \(text)") }
        if day == Calendar.training.day(today, offset: -1) { return tr("昨天 · \(text)") }
        return text
    }

    private func move(_ days: Int) {
        let next = Calendar.training.day(day, offset: days)
        if next <= today { onSelectDay(next) }
    }

    private var searchBar: some View {
        HStack(spacing: 0) {
            Button { sheet = .add(suggested, .search) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    Text(tr("搜索食物")).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .padding(.leading, 14)
                .frame(minHeight: 46)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Button { sheet = .add(suggested, .scan) } label: {
                Image(systemName: "barcode.viewfinder").font(.title3).frame(width: 48, height: 46).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(tr("扫码找食物"))
        }
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
    }

    @ViewBuilder private var shortcuts: some View {
        let items = OrderedChoice<DietShortcut>.decode(shortcutsRaw).filter(\.isOn).map(\.item)
        if !items.isEmpty {
            Section {
                HStack(spacing: 8) {
                    ForEach(items) { item in
                        Button { open(item) } label: {
                            VStack(spacing: 6) {
                                Image(systemName: item.icon).font(.title3).foregroundStyle(Color.accentColor).frame(minHeight: 24)
                                Text(item.title).font(.caption).lineLimit(1).minimumScaleFactor(0.6)
                            }
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .plainRow()
            }
        }
    }

    private func open(_ item: DietShortcut) {
        switch item {
        case .search: sheet = .add(suggested, .search)
        case .scan: sheet = .add(suggested, .scan)
        case .quick: sheet = .quick(suggested)
        case .water: page = .water
        case .fasting: page = .fasting
        }
    }

    // MARK: 餐次

    private func mealSection(_ meal: Meal, _ items: [FoodLog], _ drinkIDs: Set<UUID>) -> some View {
        Section {
            ForEach(items) { log in
                Button { sheet = .edit(log) } label: { FoodLogRow(log: log, unit: log.foodID.map(drinkIDs.contains) == true ? tr("毫升") : tr("克")) }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(tr("删除"), systemImage: "trash", role: .destructive) { DietService.delete([log], in: context) }
                    }
                    .accessibilityHint(tr("点按修改"))
            }
            Button { sheet = .add(meal, .browse) } label: {
                Label(tr("添加食物"), systemImage: "plus").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(.rect)
            }
        } header: {
            mealHeader(meal, items)
        }
    }

    private func mealHeader(_ meal: Meal, _ items: [FoodLog]) -> some View {
        HStack(spacing: 8) {
            Text(meal.displayName).font(.headline).foregroundStyle(.primary).lineLimit(1)
            Spacer()
            if !items.isEmpty {
                Text(tr("\(DietText.int(items.map(\.nutrition).sum().kcal)) 千卡")).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            Menu {
                Button(tr("复制到另一天"), systemImage: "doc.on.doc") { sheet = .copy(meal) }.disabled(items.isEmpty)
                Button(tr("从前一天复制"), systemImage: "arrow.down.doc") { copyFromPreviousDay(meal) }
                Button(tr("快速记热量"), systemImage: "flame") { sheet = .quick(meal) }
            } label: {
                Image(systemName: "ellipsis").font(.headline).frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel(tr("\(meal.displayName)更多操作"))
        }
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 4))
    }

    private func copyFromPreviousDay(_ meal: Meal) {
        let source = DietService.logs(on: Calendar.training.day(day, offset: -1), meal: meal.id, in: context)
        if source.isEmpty { notice = tr("前一天的\(meal.displayName)没有记录") } else { DietService.copy(source, to: day, meal: meal, in: context) }
    }

    // MARK: 饮水

    private var waterSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Button { page = .water } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(tr("饮水")).font(.headline)
                            Spacer()
                            Text(waterGoal > 0 ? tr("\(DietText.int(waterMl)) / \(DietText.int(waterGoal)) 毫升") : tr("\(DietText.int(waterMl)) 毫升"))
                                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                        }
                        ProgressBar(progress: waterGoal > 0 ? min(1, waterMl / waterGoal) : 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                CupButtons(cups: DietPref.cups(cupsRaw)) { DietService.addWater($0, day: day, in: context) }
            }
            .padding(.vertical, 4)
        } footer: {
            Text(foodReferenceNote)
        }
    }
}

private extension View {
    /// 列表里不带白底和边距的行
    func plainRow() -> some View {
        listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
    }
}

private struct FoodLogRow: View {
    let log: FoodLog
    let unit: String
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(log.displayName).lineLimit(2)
                if log.protein + log.carbs + log.fat > 0 { MacroLine(nutrition: log.nutrition) }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(tr("\(DietText.int(log.kcal)) 千卡")).font(.subheadline.monospacedDigit().weight(.medium))
                if log.grams > 0 { Text("\(DietText.one(log.grams)) \(unit)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .layoutPriority(1)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// 热量环 + 营养素。第一项显示成大圆环，其余按用户选的样式排列。
private struct DietSummaryCard: View {
    let nutrition: Nutrition
    let waterMl: Double
    let onSetGoal: () -> Void

    @AppStorage(DietPref.rings) private var ringsRaw = ""
    @AppStorage(DietPref.ringStyle) private var usesRings = false
    @AppStorage(Pref.kcalGoal) private var kcalGoal = 0.0
    @AppStorage(Pref.proteinGoal) private var proteinGoal = 0.0
    @AppStorage(Pref.carbsGoal) private var carbsGoal = 0.0
    @AppStorage(Pref.fatGoal) private var fatGoal = 0.0
    @AppStorage(Pref.waterGoalMl) private var waterGoal = 2000.0
    @Environment(\.dynamicTypeSize) private var typeSize

    private func goal(_ m: DietMetric) -> Double {
        switch m {
        case .kcal: kcalGoal
        case .protein: proteinGoal
        case .carbs: carbsGoal
        case .fat: fatGoal
        case .water: waterGoal
        }
    }
    private func value(_ m: DietMetric) -> Double { m.value(nutrition, waterMl: waterMl) }
    private func progress(_ m: DietMetric) -> Double {
        guard goal(m) > 0 else { return 0 }
        let p = value(m) / goal(m)
        // 蛋白质和饮水多一点不需要提醒
        return m == .water || m == .protein ? min(1, p) : p
    }

    var body: some View {
        let items = OrderedChoice<DietMetric>.decode(ringsRaw, hiddenByDefault: DietPref.ringsHiddenByDefault).filter(\.isOn).map(\.item)
        VStack(spacing: 16) {
            if let first = items.first {
                let rest = Array(items.dropFirst())
                let stacked = usesRings || typeSize.isAccessibilitySize || rest.isEmpty
                let layout = stacked ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 20))
                layout {
                    bigRing(first)
                    if usesRings {
                        HStack(alignment: .top, spacing: 12) { ForEach(rest) { smallRing($0) } }
                    } else if !rest.isEmpty {
                        VStack(spacing: 14) { ForEach(rest) { bar($0) } }
                    }
                }
            }
            if kcalGoal <= 0 {
                Button(tr("设置每日目标"), action: onSetGoal).buttonStyle(.bordered).controlSize(.regular).frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func bigRing(_ m: DietMetric) -> some View {
        let left = goal(m) - value(m)
        let caption = goal(m) <= 0 ? tr("已摄入") : (m == .water ? (left > 0 ? tr("还差") : tr("多喝了")) : (left >= 0 ? tr("还可吃") : tr("超出")))
        return ProgressRing(progress: progress(m), lineWidth: 13) {
            VStack(spacing: 2) {
                Text(caption).font(.caption).foregroundStyle(.secondary)
                Text(DietText.int(goal(m) > 0 ? abs(left) : value(m))).font(.title.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.4)
                Text(goal(m) > 0 ? tr("已\(m == .water ? tr("喝") : tr("吃")) \(DietText.int(value(m)))") : m.unit).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        // 圆环大小固定，字号到这一档为止
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(width: 148, height: 148)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(m.title)
        .accessibilityValue(spoken(m))
    }

    private func smallRing(_ m: DietMetric) -> some View {
        VStack(spacing: 6) {
            ProgressRing(progress: progress(m), lineWidth: 7) {
                Text(DietText.int(value(m))).font(.footnote.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.4)
            }
            .frame(width: 66, height: 66)
            Text(m.title).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            Text(goal(m) > 0 ? "/ \(DietText.int(goal(m))) \(m.unit)" : m.unit).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(m.title)
        .accessibilityValue(spoken(m))
    }

    private func bar(_ m: DietMetric) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(m.title).font(.subheadline)
                Spacer(minLength: 4)
                Text(goal(m) > 0 ? "\(DietText.int(value(m))) / \(DietText.int(goal(m))) \(m.unit)" : "\(DietText.int(value(m))) \(m.unit)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            ProgressBar(progress: progress(m))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(m.title)
        .accessibilityValue(spoken(m))
    }

    private func spoken(_ m: DietMetric) -> String {
        goal(m) > 0 ? tr("\(DietText.int(value(m)))，目标 \(DietText.int(goal(m))) \(m.unit)") : "\(DietText.int(value(m))) \(m.unit)"
    }
}
