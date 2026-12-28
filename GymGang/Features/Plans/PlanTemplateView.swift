import SwiftData
import SwiftUI

/// 内置计划详情
struct PlanTemplateView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Query private var exercises: [Exercise]
    @Query(filter: #Predicate<Program> { $0.isActive }, sort: \Program.createdAt, order: .reverse) private var programs: [Program]
    let template: PlanTemplate
    /// 力量周期结束后再次开始时大于 1
    var cycle = 1

    @State private var maxes = StrengthCycle.Maxes()
    @State private var week = 1
    @State private var activating = false
    @State private var activated: Program?
    @State private var request: StartRequest?
    @State private var savedTitle: String?

    private var draft: PlanDraft {
        var draft = template.draft
        if template.isStrengthCycle { draft.progression = .strengthCycle(maxes) }
        return draft
    }

    var body: some View {
        let byKey = Dictionary(exercises.map { ($0.refKey, $0) }, uniquingKeysWith: { a, _ in a })
        let days = draft.days(week: week).map { PlanDay(id: $0.id, title: $0.title, items: $0.items.map { $0.resolvingRest(byKey) }) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                hero
                if template.isStrengthCycle { maxCard }
                VStack(alignment: .leading, spacing: 14) {
                    info(tr("适合人群"), trName(template.audience))
                    info(tr("每周安排"), trName(template.schedule))
                    info(tr("所需器材"), trName(template.equipment))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("注意事项")).font(.headline)
                        ForEach(template.notes, id: \.self) { note in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•").accessibilityHidden(true)
                                Text(trName(note))
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                .card()
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("每周练到的肌群")).font(.headline)
                    Text(tr("按组数统计，辅助发力的肌群算半组")).font(.caption).foregroundStyle(.secondary)
                    MuscleSetsView(sets: PlanMath.muscleSets(days.flatMap { $0.items.shares(byKey) }))
                }
                .card()
                SectionTitle(tr("训练内容")).padding(.top, 4)
                if template.isStrengthCycle {
                    ChipPicker(options: (1...StrengthCycle.weeks).map { ($0, tr("第 \($0) 周 \(StrengthCycle.phase(week: $0))")) }, selection: $week)
                }
                ForEach(Array(days.enumerated()), id: \.offset) { i, day in
                    PlanDayCard(number: i + 1, day: day, byKey: byKey) {
                        Menu(tr("\(day.displayTitle)选项"), systemImage: "ellipsis.circle") {
                            Button(tr("只练这一天"), systemImage: "play") { request = .planned(day.title, day.items) }
                            Button(tr("存为个人模板"), systemImage: "square.stack.3d.up") {
                                RoutineService.create(name: day.title, folder: template.name, items: day.items, in: context)
                                savedTitle = day.displayTitle
                            }
                        }
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .frame(minWidth: 44, minHeight: 44)
                    }
                }
            }
            .padding(16)
        }
        .pageBackground()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(template.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { KeyboardDismissToolbar() }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if template.isStrengthCycle, !maxes.isComplete { Text(tr("先填写三个动作的 1RM")).font(.caption).foregroundStyle(.secondary) }
                WideButton(title: programs.first?.sourceKey == template.key ? tr("重新启用计划") : tr("启用计划")) { activating = true }
                    .disabled(template.isStrengthCycle && !maxes.isComplete)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
        .sheet(isPresented: $activating) { ActivatePlanView(draft: draft, cycle: cycle) { activated = $0 } }
        .navigationDestination(item: $activated) { ActiveProgramView(program: $0) }
        .startsTraining($request)
        .alert(tr("已存为模板"), isPresented: Binding(get: { savedTitle != nil }, set: { if !$0 { savedTitle = nil } }), presenting: savedTitle) { _ in
            Button(tr("好")) {}
        } message: { Text(tr("「\($0)」放在个人模板的「\(template.displayName)」文件夹里。")) }
        .onAppear(perform: prefillMaxes)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(template.level.title).font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 4).background(.white.opacity(0.2), in: .capsule)
                    Text(template.displayName).font(.title.bold())
                    Text(trName(template.tagline)).font(.subheadline).opacity(0.85)
                }
                Spacer(minLength: 8)
                MuscleMapView(intensity: PlanMath.intensity(template.weeklySets)).frame(width: 110, height: 120).accessibilityHidden(true)
            }
            HStack {
                heroTile(tr("\(template.sessionsPerWeek) 次"), tr("每周"))
                heroTile(tr("\(template.weeks) 周"), tr("周期", "length"))
                heroTile(tr("\(averageMinutes) 分钟"), tr("单次约"))
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(LinearGradient(colors: template.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.colorScheme, .dark)
        .clipShape(.rect(cornerRadius: 22))
    }

    private var averageMinutes: Int {
        let all = template.days.map { PlanMath.minutes($0.items) }
        return all.isEmpty ? 0 : (all.reduce(0, +) / all.count + 2) / 5 * 5
    }
    private func heroTile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.caption).opacity(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func info(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(text).foregroundStyle(.secondary)
        }
    }

    private var maxCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("你的 1RM（\(unit.label)）")).font(.headline)
            Text(tr("只能做一次的最大重量。有训练记录时已按最近成绩估算，可以修改。")).font(.caption).foregroundStyle(.secondary)
            ForEach([(tr("深蹲"), $maxes.squat), (tr("卧推"), $maxes.bench), (tr("硬拉"), $maxes.deadlift)], id: \.0) { name, value in
                HStack {
                    Text(name)
                    Spacer()
                    WeightField(kg: value).frame(width: 100)
                }
                .frame(minHeight: 44)
            }
        }
        .card()
    }

    private func prefillMaxes() {
        guard template.isStrengthCycle, maxes == .init() else { return }
        maxes.step = StrengthCycle.step(for: unit)
        func estimate(_ key: String) -> Double {
            guard let exercise = exercises.first(where: { $0.seedKey == key }) else { return 0 }
            let records = exercise.finishedEntries.prefix(20).flatMap(\.sortedSets).filter { $0.isCompleted && $0.reps <= 10 }.map(\.record)
            return (Stats.bestOneRepMax(records) / maxes.step).rounded(.down) * maxes.step
        }
        maxes.squat = estimate("squat")
        maxes.bench = estimate("bench_press")
        maxes.deadlift = estimate("deadlift")
    }
}

/// 一天的训练内容
struct PlanDayCard<Trailing: View>: View {
    var number: Int
    let day: PlanDay
    let byKey: [String: Exercise]
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("第 \(number) 天 · \(day.displayTitle)")).font(.headline)
                    Text(tr("\(day.items.count) 个动作 · \(day.workSets) 组 · 约 \(PlanMath.minutes(day.items)) 分钟")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                trailing
            }
            // 力量周期的内容每次重新计算，用位置作标识才不会反复重建
            ForEach(Array(day.items.enumerated()), id: \.offset) { _, item in
                if let exercise = byKey[item.exerciseKey] {
                    NavigationLink { ExerciseDetailView(exercise: exercise) } label: { PlannedRow(item: item, exercise: exercise) }.buttonStyle(.plain)
                } else {
                    PlannedRow(item: item, exercise: nil)
                }
            }
        }
        .card()
    }
}

/// 启用计划：开始日期、训练日、周数
struct ActivatePlanView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let draft: PlanDraft
    let cycle: Int
    let onActivated: (Program) -> Void

    @State private var start = Calendar.training.startOfDay(for: Date())
    @State private var weekdays: Set<Int>
    @State private var weeks: Int
    @State private var deload: Bool
    @State private var autoPostpone = true
    @State private var replacing: Program?

    init(draft: PlanDraft, cycle: Int = 1, onActivated: @escaping (Program) -> Void) {
        self.draft = draft
        self.cycle = cycle
        self.onActivated = onActivated
        _weekdays = State(initialValue: PlanSchedule.defaultWeekdays(draft.base.count))
        _weeks = State(initialValue: draft.weeks)
        _deload = State(initialValue: draft.deloadEvery > 0)
    }

    private var sessions: Int { draft.base.count }

    var body: some View {
        let dates = PlanSchedule.dates(from: start, weekdays: weekdays, count: sessions * weeks)
        NavigationStack {
            Form {
                Section {
                    DatePicker(tr("开始日期"), selection: $start, in: Calendar.training.startOfDay(for: Date())..., displayedComponents: .date)
                    if draft.isStrengthCycle {
                        LabeledContent(tr("周数"), value: tr("\(weeks) 周"))
                    } else {
                        Stepper(value: $weeks, in: 1...24) { LabeledContent(tr("周数"), value: tr("\(weeks) 周")) }
                    }
                }
                Section {
                    WeekdayPicker(selection: $weekdays).listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                } header: {
                    Text(tr("每周训练日"))
                } footer: {
                    if weekdays.count < sessions {
                        Text(tr("计划一周有 \(sessions) 次训练，你选了 \(weekdays.count) 天，会按顺序往后排，总时间更长。"))
                    } else if weekdays.count > sessions {
                        Text(tr("比计划建议的每周 \(sessions) 次更密，请留意恢复。"))
                    }
                }
                Section {
                    if draft.deloadEvery > 0 {
                        Toggle(tr("安排减量周"), isOn: $deload)
                    }
                    Toggle(tr("自动顺延"), isOn: $autoPostpone)
                } footer: {
                    Text((draft.deloadEvery > 0 ? tr("减量周每 \(draft.deloadEvery) 周一次，组数约减三分之一。") : "") + tr("自动顺延：有一天没练，后面的训练整体往后推，间隔不变。"))
                }
                Section(tr("日程")) {
                    LabeledContent(tr("总次数", "workouts"), value: tr("\(dates.count) 次"))
                    if let first = dates.first, let last = dates.last {
                        LabeledContent(tr("第一次"), value: first.relativePlanText)
                        LabeledContent(tr("预计结束"), value: last.formatted(.dateTime.year().month().day().locale(.app)))
                    }
                }
            }
            .navigationTitle(tr("启用计划"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("启用")) { if let old = ProgramService.active(in: context), !old.progress.isFinished { replacing = old } else { activate() } }
                }
            }
            .alert(tr("替换正在进行的计划？"), isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }), presenting: replacing) { _ in
                Button(tr("取消"), role: .cancel) {}
                Button(tr("替换"), role: .destructive, action: activate)
            } message: { old in
                Text(tr("「\(old.displayName)」还剩 \(old.progress.pending) 次训练。替换后它会移到「以前的计划」，训练记录保留，之后可以重新启用。"))
            }
        }
    }

    private func activate() {
        var draft = draft
        draft.weeks = weeks
        if !deload { draft.deloadEvery = 0 }
        let program = ProgramService.activate(draft, start: start, weekdays: weekdays, autoPostpone: autoPostpone, cycle: cycle, in: context)
        dismiss()
        onActivated(program)
    }
}
