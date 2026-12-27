import SwiftData
import SwiftUI

/// 启用后的计划：进度、按周查看、停用、下一周期。以前的计划也用它查看。
struct ActiveProgramView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let program: Program

    @State private var week: Int?
    @State private var request: StartRequest?
    @State private var confirmStop = false
    @State private var confirmResume = false
    @State private var rescheduling = false
    @State private var nextCycle = false

    var body: some View {
        if program.isAvailable { content } else { ContentUnavailableView(tr("计划已删除"), systemImage: "calendar.badge.minus") }
    }

    private var content: some View {
        let progress = program.progress
        let days = program.sortedDays
        let weeks = Array(Set(days.map(\.week))).sorted()
        let shown = week ?? program.currentWeek
        return List {
            Section { header(progress, days) }
            if program.isActive, progress.isFinished { finished(progress) }
            if program.isActive, !program.autoPostpone { overdue(days) }
            Section {
                weekBar(shown, weeks, days.filter { $0.week == shown })
                ForEach(days.filter { $0.week == shown }) { day in
                    NavigationLink { ProgramDayView(day: day) } label: { ProgramDayRow(day: day, isNext: program.isActive && day.id == program.nextDay?.id) }
                }
            }
        }
        .navigationTitle(program.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 停用且已练完的计划没有可用的选项
            if program.isActive || progress.pending > 0 { ToolbarItem(placement: .topBarTrailing) { menu(progress) } }
        }
        .safeAreaInset(edge: .bottom) {
            if program.isActive, let next = program.nextDay {
                let today = Calendar.training.isDateInToday(next.date)
                WideButton(title: today ? tr("开始今天的「\(next.displayTitle)」") : next.isOverdue ? tr("补练「\(next.displayTitle)」") : tr("提前练「\(next.displayTitle)」"), systemImage: "play.fill") { request = .day(next) }
                    .disabled(next.items.isEmpty)
                    .padding(.horizontal, 16).padding(.vertical, 10).background(.bar)
            }
        }
        .startsTraining($request)
        .onAppear { ProgramService.sync(in: context) }
        .alert(tr("停用这个计划？"), isPresented: $confirmStop) {
            Button(tr("取消"), role: .cancel) {}
            Button(tr("停用"), role: .destructive) {
                ProgramService.deactivate(program, in: context)
                dismiss()
            }
        } message: { Text(tr("计划会移到「以前的计划」，进度和训练记录都保留，之后可以重新启用。")) }
        .alert(tr("重新启用这个计划？"), isPresented: $confirmResume) {
            Button(tr("取消"), role: .cancel) {}
            Button(tr("启用", "resume")) { ProgramService.resume(program, in: context) }
        } message: {
            if let current = ProgramService.active(in: context) {
                Text(tr("正在进行的「\(current.displayName)」会停用。没练完的 \(progress.pending) 次从今天接着排。"))
            } else {
                Text(tr("没练完的 \(progress.pending) 次从今天接着排。"))
            }
        }
        .sheet(isPresented: $rescheduling) { RescheduleView(program: program) }
        // 开始下一周期后，这里的旧计划已停用，返回上一页
        .sheet(isPresented: $nextCycle, onDismiss: { if !program.isAvailable || !program.isActive { dismiss() } }) { NextCycleView(program: program) }
    }

    // MARK: 顶部

    private func header(_ progress: Program.Progress, _ days: [ProgramDay]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !program.summary.isEmpty { Text(trName(program.summary)).font(.subheadline).foregroundStyle(.secondary) }
            HStack {
                Text(program.cycle > 1 ? tr("第 \(program.cycle) 周期 · 共 \(program.weeks) 周") : tr("共 \(program.weeks) 周"))
                Spacer()
                Text(progress.fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            .font(.headline)
            ProgressView(value: progress.fraction).accessibilityLabel(tr("计划进度"))
            HStack {
                StatTile(value: "\(progress.done)", label: tr("已完成"))
                StatTile(value: "\(progress.skipped)", label: tr("已跳过"))
                StatTile(value: "\(progress.pending)", label: tr("剩余"))
            }
            if let last = days.filter({ $0.status == .pending }).map(\.date).max() {
                Text(tr("预计 \(last.formatted(.dateTime.year().month().day().locale(.app))) 结束")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }

    private func finished(_ progress: Program.Progress) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label(tr("这个周期练完了"), systemImage: "trophy.fill").font(.title3.bold()).foregroundStyle(Color.accentColor)
                Text(tr("共完成 \(progress.done) 次训练") + (progress.skipped > 0 ? tr("，跳过 \(progress.skipped) 次") : "") + tr("。休息几天后可以接着练下一周期。")).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
            if program.sourceKey == StrengthCycle.key, let template = ProgramLibrary.template(StrengthCycle.key) {
                NavigationLink(tr("用新的 1RM 开始下一周期")) { PlanTemplateView(template: template, cycle: program.cycle + 1) }.frame(minHeight: 44)
            } else {
                Button(tr("开始下一周期"), systemImage: "arrow.clockwise") { nextCycle = true }.frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder
    private func overdue(_ days: [ProgramDay]) -> some View {
        let count = days.filter(\.isOverdue).count
        if count > 0 {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(tr("有 \(count) 次训练过期未练"), systemImage: "calendar.badge.exclamationmark").font(.headline).foregroundStyle(.orange)
                    Text(tr("可以把没练的训练整体顺延到今天，或在单日里跳过。")).font(.subheadline).foregroundStyle(.secondary)
                    Button(tr("顺延到今天")) {
                        ProgramService.postpone(program)
                        ProgramService.commit(context)
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func weekBar(_ shown: Int, _ weeks: [Int], _ days: [ProgramDay]) -> some View {
        HStack {
            weekButton(tr("上一周"), "chevron.left", weeks.last { $0 < shown })
            VStack(spacing: 2) {
                Text(tr("第 \(shown) 周")).font(.headline)
                if let first = days.map(\.date).min(), let last = days.map(\.date).max() {
                    Text("\(first.planDayText) – \(last.planDayText)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            weekButton(tr("下一周"), "chevron.right", weeks.first { $0 > shown })
        }
    }
    private func weekButton(_ title: String, _ image: String, _ target: Int?) -> some View {
        Button { week = target } label: { Image(systemName: image).fontWeight(.semibold).frame(width: 44, height: 44).contentShape(.rect) }
            .buttonStyle(.borderless)
            .disabled(target == nil)
            .accessibilityLabel(title)
    }

    private func menu(_ progress: Program.Progress) -> some View {
        Menu(tr("计划选项"), systemImage: "ellipsis.circle") {
            if program.isActive {
                Toggle(tr("自动顺延"), isOn: Binding(get: { program.autoPostpone }, set: {
                    program.autoPostpone = $0
                    try? context.save()
                    ProgramService.sync(in: context)
                }))
                if progress.pending > 0 { Button(tr("重新安排训练日"), systemImage: "calendar") { rescheduling = true } }
                Button(tr("停用计划"), systemImage: "stop.circle", role: .destructive) { confirmStop = true }
            } else if progress.pending > 0 {
                Button(tr("重新启用"), systemImage: "play.circle") { confirmResume = true }
            }
        }
    }
}

struct ProgramDayRow: View {
    let day: ProgramDay
    var isNext = false

    var body: some View {
        let items = day.items
        HStack(spacing: 12) {
            Image(systemName: icon.name).font(.title2).foregroundStyle(icon.color).accessibilityLabel(statusText)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(day.displayTitle).font(.headline)
                    if isNext { Text(tr("下一次")).font(.caption2.bold()).fixedSize().foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2).background(Color.accentColor, in: .capsule) }
                }
                Text(tr("\(day.date.relativePlanText) · \(items.count) 个动作 · 约 \(PlanMath.minutes(items)) 分钟")).font(.subheadline).foregroundStyle(.secondary)
                if day.isOverdue { Text(tr("已过期")).font(.caption).foregroundStyle(.orange) }
            }
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }

    private var icon: (name: String, color: Color) {
        switch day.status {
        case .done: ("checkmark.circle.fill", .accentColor)
        case .skipped: ("forward.circle", .secondary)
        case .pending: ("circle.dashed", .secondary)
        }
    }
    private var statusText: String {
        switch day.status {
        case .done: tr("已完成")
        case .skipped: tr("已跳过")
        case .pending: tr("未练")
        }
    }
}

/// 没练的训练重新选星期几
private struct RescheduleView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let program: Program
    @State private var start = Calendar.training.startOfDay(for: Date())
    @State private var weekdays: Set<Int>

    init(program: Program) {
        self.program = program
        _weekdays = State(initialValue: program.weekdayGuess)
    }

    var body: some View {
        let count = program.progress.pending
        NavigationStack {
            Form {
                Section { DatePicker(tr("从哪天开始"), selection: $start, in: Calendar.training.startOfDay(for: Date())..., displayedComponents: .date) }
                Section(tr("每周训练日")) { WeekdayPicker(selection: $weekdays).listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)) }
                Section {
                    LabeledContent(tr("重新安排"), value: tr("\(count) 次"))
                    if let last = PlanSchedule.dates(from: start, weekdays: weekdays, count: count).last {
                        LabeledContent(tr("预计结束"), value: last.formatted(.dateTime.year().month().day().locale(.app)))
                    }
                } footer: { Text(tr("只改还没练的训练，顺序不变，单独改过的日期会被覆盖。")) }
            }
            .navigationTitle(tr("重新安排训练日"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("保存")) {
                        ProgramService.reschedule(program, from: start, weekdays: weekdays, in: context)
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct NextCycleView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let program: Program
    @State private var start = Calendar.training.date(byAdding: .day, value: 2, to: Calendar.training.startOfDay(for: Date())) ?? Date()
    @State private var weekdays: Set<Int>
    @State private var increase = 0.025

    init(program: Program) {
        self.program = program
        _weekdays = State(initialValue: program.weekdayGuess)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(tr("整体加重"), selection: $increase) {
                        Text(tr("不加重")).tag(0.0)
                        Text("+2.5%").tag(0.025)
                        Text("+5%").tag(0.05)
                    }
                    .pickerStyle(.segmented)
                } header: { Text(tr("重量")) } footer: {
                    Text(tr("以上次训练用的重量为准，向上取到方便配重的数值。没有重量记录的动作不受影响。"))
                }
                Section {
                    DatePicker(tr("开始日期"), selection: $start, in: Calendar.training.startOfDay(for: Date())..., displayedComponents: .date)
                }
                Section(tr("每周训练日")) { WeekdayPicker(selection: $weekdays).listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)) }
                Section {
                    LabeledContent(tr("周期"), value: tr("第 \(program.cycle + 1) 周期"))
                    if let last = PlanSchedule.dates(from: start, weekdays: weekdays, count: program.progress.total).last {
                        LabeledContent(tr("预计结束"), value: last.formatted(.dateTime.year().month().day().locale(.app)))
                    }
                } footer: { Text(tr("沿用本周期的训练内容，包括你改过的动作。")) }
            }
            .navigationTitle(tr("下一周期"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("开始")) {
                        ProgramService.startNextCycle(of: program, start: start, weekdays: weekdays, increase: increase, unit: unit, in: context)
                        dismiss()
                    }
                }
            }
        }
    }
}

/// 停用或已结束的计划
struct PastProgramsView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Program> { !$0.isActive }, sort: \Program.createdAt, order: .reverse) private var programs: [Program]
    @State private var deleting: Program?

    var body: some View {
        List(programs) { program in
            let progress = program.progress
            NavigationLink { ActiveProgramView(program: program) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(program.displayName + (program.cycle > 1 ? tr(" · 第 \(program.cycle) 周期") : "")).font(.headline)
                    Text(tr("\(program.startDate.formatted(.dateTime.year().month().day().locale(.app))) 开始 · 完成 \(progress.done)/\(progress.total) 次")).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
            }
            .swipeActions { Button(tr("删除"), systemImage: "trash") { deleting = program }.tint(.red) }
        }
        .overlay { if programs.isEmpty { ContentUnavailableView(tr("没有以前的计划"), systemImage: "clock.arrow.circlepath") } }
        .navigationTitle(tr("以前的计划"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(tr("删除「\(deleting?.displayName ?? "")」？"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { program in
            Button(tr("取消"), role: .cancel) {}
            Button(tr("删除"), role: .destructive) {
                context.delete(program)
                ProgramService.commit(context)
            }
        } message: { _ in Text(tr("计划安排会被删除，训练记录不受影响。")) }
    }
}
