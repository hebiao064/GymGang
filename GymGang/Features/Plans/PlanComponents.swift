import Charts
import SwiftData
import SwiftUI

// MARK: - 开始训练

enum StartRequest {
    case free
    /// 自由训练，先练这个动作
    case exercise(Exercise)
    case routine(Routine)
    case day(ProgramDay)
    /// 不启用计划，只练某一天的内容
    case planned(String, [PlannedExercise])
    /// 朋友的模板，不先存
    case shared(SharedRoutine)
}

private struct StartTrainingModifier: ViewModifier {
    @Environment(\.modelContext) private var context
    @Environment(Session.self) private var session
    @Binding var request: StartRequest?
    @State private var running: Workout?

    func body(content: Content) -> some View {
        content
            .onChange(of: request != nil) {
                guard let request else { return }
                self.request = nil
                if let workout = context.activeWorkout { running = workout } else { session.start(request, in: context) }
            }
            // 提前或补练完回来，计划日期要对齐到今天
            .onChange(of: session.presented == nil) { _, closed in if closed { ProgramService.sync(in: context) } }
            .alert(tr("还有一次训练没结束"), isPresented: Binding(get: { running != nil }, set: { if !$0 { running = nil } }), presenting: running) { workout in
                Button(tr("继续训练")) { session.presented = workout }
                Button(tr("取消"), role: .cancel) {}
            } message: { workout in
                Text(tr("「\(workout.displayName)」还在进行中，完成或放弃后才能开始新的训练。"))
            }
    }
}

extension Session {
    /// 所有开练都走这里，同时只能有一场。已经有一场在练就打开它：语音可能晚一步到，那时用户已经自己点开始了
    func start(_ request: StartRequest, in context: ModelContext) {
        if let last = context.activeWorkout {
            guard FinishFlow.shared.isFinishing(last) else {
                if presented == nil { presented = last }
                return
            }
            FinishFlow.shared.complete(last, in: context, .save)
        }
        askPermission()
        presented = switch request {
        case .free: WorkoutService.start(routine: nil, in: context)
        case .exercise(let exercise): WorkoutService.start(with: exercise, in: context)
        case .routine(let routine): WorkoutService.start(routine: routine, in: context)
        case .day(let day): WorkoutService.start(name: day.title, planned: day.items, programDay: day, in: context)
        case .planned(let name, let items): WorkoutService.start(name: name, planned: items, in: context)
        case .shared(let routine): WorkoutService.start(name: routine.content.name, planned: SharedRoutineLibrary.plan(routine, in: context), in: context)
        }
    }
}

extension View {
    /// 设置 request 即开始训练；已有进行中的训练时提示继续
    func startsTraining(_ request: Binding<StartRequest?>) -> some View { modifier(StartTrainingModifier(request: request)) }
    /// 用在弹窗里：训练页直接从弹窗上面升起来，关掉训练页时弹窗一起收走。
    /// 有一场没练完的就不开始，交给 busy：关掉弹窗再问。弹窗的 onDismiss 里要调用 session.sheetClosed
    func startsTrainingOverSheet(_ request: Binding<StartRequest?>, busy: @escaping (StartRequest) -> Void) -> some View { modifier(StartOverSheetModifier(request: request, busy: busy)) }
}

private struct StartOverSheetModifier: ViewModifier {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(Session.self) private var session
    @Binding var request: StartRequest?
    let busy: (StartRequest) -> Void
    @State private var started: Workout?
    @State private var isClosing = false

    func body(content: Content) -> some View {
        content
            .onChange(of: request != nil) {
                guard let request else { return }
                self.request = nil
                guard !isClosing else { return }
                if context.activeWorkout != nil { return busy(request) }
                session.isOverSheet = true
                session.start(request, in: context)
                started = session.presented
            }
            .fullScreenCover(item: $started) { ActiveWorkoutView(workout: $0) }
            .onChange(of: session.presented) { _, workout in
                guard session.isOverSheet, !isClosing, workout !== started else { return }
                // 只关弹窗，上面的训练页跟着一起收，中间不会露出弹窗。
                // 还没收完又要打开训练，也等收完由首页来开
                isClosing = true
                dismiss()
            }
    }
}

/// 「继续：推日」
struct RunningWorkoutCard: View {
    @Environment(Session.self) private var session
    let workout: Workout

    var body: some View {
        // 先取出开始时间：每秒刷新时训练可能刚被放弃删除，不能再读它
        let start = workout.startedAt
        Button { session.presented = workout } label: {
            HStack(spacing: 12) {
                Image(systemName: "figure.strengthtraining.traditional").font(.title2).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("继续：\(workout.displayName)")).font(.headline).lineLimit(2)
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        Text(tr("已进行 \(durationText(timeline.date.timeIntervalSince(start)))")).font(.subheadline.monospacedDigit()).opacity(0.85)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.up").font(.headline).accessibilityHidden(true)
            }
            .foregroundStyle(Color.onBrand)
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background { KeyCap(fill: .brand, radius: 18) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// 换了手机或重装后，接着练原来没练完的那场
struct LostWorkoutCard: View {
    @Environment(Session.self) private var session
    @State private var isBusy = false
    @State private var confirmsDrop = false
    let lost: LostWorkout

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("没练完的训练")).font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                Text(trName(lost.row.name)).font(.title3.bold())
                Text(tr("\(momentText(lost.row.startedAt)) 开始，已完成 \(lost.sets) 组。来自其他设备的自动备份。")).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) {
                Button(tr("接着练")) { resume() }.buttonStyle(MainButtonStyle(height: 46))
                Button(tr("不要了")) { confirmsDrop = true }.buttonStyle(MainButtonStyle(.quiet, height: 46))
            }
            .disabled(isBusy)
        }
        .card()
        .confirmationDialog(tr("删除这场没练完的训练？"), isPresented: $confirmsDrop, titleVisibility: .visible) {
            Button(tr("删除"), role: .destructive) { Task { await AccountStore.shared.dropLostWorkout() } }
        } message: { Text(tr("云端的这份备份会删除，无法恢复。")) }
    }

    private func resume() {
        isBusy = true
        Task {
            session.presented = await AccountStore.shared.resumeLostWorkout()
            isBusy = false
        }
    }
}

// MARK: - 计划卡片

extension PlanTemplate {
    /// 封面上的动作。很多计划第一天都是卧推，按名字错开挑一天
    @MainActor var cover: MotionSubject? {
        guard !days.isEmpty else { return nil }
        let start = Int(key.unicodeScalars.reduce(0) { $0 + $1.value }) % days.count
        return (days[start...] + days[..<start]).lazy.flatMap(\.items).compactMap { MotionSubject(key: $0.exerciseKey) }.first
    }
    var weeklySets: [Muscle: Double] {
        PlanMath.muscleSets(days.flatMap(\.items).compactMap { item in
            PlanMath.catalog[item.exerciseKey].map { MuscleShare(muscle: $0.muscle, secondary: $0.secondary, sets: item.workSets) }
        })
    }
}

/// 一个官方计划，列表里的一行
struct PlanCover: View {
    let template: PlanTemplate
    var isActive = false
    var body: some View { TemplateRow(title: template.displayName, detail: tr("每周 \(template.sessionsPerWeek) 次，") + trName(template.tagline), badge: isActive ? tr("使用中") : "", subject: template.cover) }
}

// MARK: - 列表零件

/// 计划里的一个动作：缩略图、名称、组数说明。各组不一样时一组一组写出来
struct PlannedRow: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let item: PlannedExercise
    let exercise: Exercise?
    /// 下面已经展开了每一组
    var isExpanded = false

    var body: some View {
        let item = item.loaded(unit, for: exercise), mode = exercise?.mode ?? .weightReps, sets = item.setsText(mode: mode, unit: unit)
        HStack(spacing: 12) {
            ExerciseThumb(exercise: exercise, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(exercise?.displayName ?? tr("已删除的动作")).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                    if !item.supersetID.isEmpty { SupersetBadge() }
                }
                Text(sets == nil && !isExpanded ? item.summary(mode: mode, unit: unit, rest: true) : item.countText(rest: true))
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                if let sets, !isExpanded { Text(sets).font(.subheadline.weight(.medium).monospacedDigit()).foregroundStyle(Color.ink).multilineTextAlignment(.leading) }
                let note = PlanNote.official(item.note)
                if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 48)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct SupersetBadge: View {
    var body: some View {
        Text(tr("超级组")).font(.caption2.bold()).foregroundStyle(Color.accentColor).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 2).background(Color.accentColor.opacity(0.14), in: .capsule)
    }
}

/// 「胸 · 三头 · 肩」
struct MuscleLine: View {
    let sets: [Muscle: Double]
    var limit = 4
    var body: some View {
        let names = PlanMath.ranked(sets).prefix(limit).map(\.muscle.title)
        if !names.isEmpty {
            Text(names.joined(separator: " · ")).font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
        }
    }
}

/// 肌群图 + 每周组数条形图
struct MuscleSetsView: View {
    let sets: [Muscle: Double]
    var unitText = tr("组")

    var body: some View {
        let rows = Array(PlanMath.ranked(sets).prefix(8))
        VStack(spacing: 16) {
            MuscleMapView(intensity: PlanMath.intensity(sets)).frame(height: 200).frame(maxWidth: .infinity)
            Chart(rows, id: \.muscle) { row in
                BarMark(x: .value(tr("组数"), row.sets), y: .value(tr("肌群"), row.muscle.title), height: .fixed(12))
                    .foregroundStyle(Color.accentColor)
                    .clipShape(.rect(cornerRadii: .init(bottomTrailing: 4, topTrailing: 4)))
                    .annotation(position: .trailing, spacing: 6) {
                        Text(row.sets.formatted(.number.precision(.fractionLength(0...1)).locale(.app))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(row.muscle.title)
                    .accessibilityValue("\(row.sets.formatted(.number.precision(.fractionLength(0...1)).locale(.app))) \(unitText)")
            }
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(preset: .aligned, position: .leading) { _ in AxisValueLabel().font(.caption) } }
            .chartYScale(domain: rows.map(\.muscle.title))
            // 给最长的条留出数值的位置
            .chartXScale(domain: 0...max(1, (rows.first?.sets ?? 1) * 1.15))
            .frame(height: CGFloat(rows.count) * 28)
        }
    }
}

/// 周一到周日多选
struct WeekdayPicker: View {
    @Binding var selection: Set<Int>
    var body: some View {
        HStack(spacing: 4) {
            ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                let on = selection.contains(day)
                Button {
                    if on { if selection.count > 1 { selection.remove(day) } } else { selection.insert(day) }
                } label: {
                    Text(WeekdayText.letter(day))
                        .font(.body.weight(on ? .bold : .regular))
                        .foregroundStyle(on ? Color.onBrand : .ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(on ? Color.brand : .well, in: .rect(cornerRadius: 12))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(WeekdayText.short(day))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

// MARK: - 编辑一个动作

/// 每一组和休息，模板和计划共用
struct PlanItemFields: View {
    let id: AnyHashable
    let exercise: Exercise?
    @Binding var item: PlannedExercise
    let focus: FocusState<SetCell?>.Binding
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SetTable(id: id, exercise: exercise, item: $item, focus: focus)
            let recommended = exercise?.recommendedRest
            if exercise?.mode != .cardio || recommended != nil {
                // 字很大时一行放不下，分两行
                let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
                row {
                    Text(tr("组间休息")).frame(maxWidth: .infinity, alignment: .leading)
                    Picker(tr("组间休息"), selection: $item.restSeconds) {
                        Text(tr("不计时")).tag(0)
                        ForEach(RestAdvice.options(RestPicker.choices, including: item.restSeconds, recommended), id: \.self) {
                            Text(RestAdvice.label(PlanText.seconds($0), $0, recommended: recommended)).tag($0)
                        }
                    }
                    .labelsHidden()
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
                }
                .frame(minHeight: 44)
                // 最后一行，上下留的空一样多
                .padding(.bottom, -6)
            }
        }
        .font(.callout)
    }
}

/// 数字键盘没有回车键，键盘上面一排的最右边统一放「确认」
struct KeyboardDismissToolbar: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            KeyboardConfirm()
        }
    }
}

/// 收起键盘。数是边打边存的，不用另外存
struct KeyboardConfirm: View {
    var body: some View { Button(tr("确认")) { TrainingKeyboard.hide() }.fontWeight(.semibold).accessibilityIdentifier("hideKeyboard") }
}
