import Charts
import SwiftData
import SwiftUI

// MARK: - 开始训练

enum StartRequest {
    case free
    case routine(Routine)
    case day(ProgramDay)
    /// 不启用计划，只练某一天的内容
    case planned(String, [PlannedExercise])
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
                if let workout = context.activeWorkout { running = workout } else { start(request) }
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

    private func start(_ request: StartRequest) {
        RestTimer.requestPermission()
        session.presented = switch request {
        case .free: WorkoutService.start(routine: nil, in: context)
        case .routine(let routine): WorkoutService.start(routine: routine, in: context)
        case .day(let day): WorkoutService.start(name: day.title, planned: day.items, programDay: day, in: context)
        case .planned(let name, let items): WorkoutService.start(name: name, planned: items, in: context)
        }
    }
}

extension View {
    /// 设置 request 即开始训练；已有进行中的训练时提示继续
    func startsTraining(_ request: Binding<StartRequest?>) -> some View { modifier(StartTrainingModifier(request: request)) }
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
            .foregroundStyle(.white)
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color.accentColor, in: .rect(cornerRadius: 18))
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
            HStack(spacing: 12) {
                Button { resume() } label: { Text(tr("接着练")).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                Button { confirmsDrop = true } label: { Text(tr("不要了")).frame(maxWidth: .infinity) }.buttonStyle(.bordered)
            }
            .controlSize(.large)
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
    /// 固定的深色渐变，深浅色模式下白字都清楚
    var colors: [Color] {
        let hue: Double = switch categories.first ?? .beginner {
        case .muscleMale: 0.61
        case .muscleFemale: 0.90
        case .fatLoss: 0.05
        case .focus: 0.48
        case .strength: 0.72
        case .beginner: 0.38
        }
        return [Color(hue: hue, saturation: 0.62, brightness: 0.55), Color(hue: hue, saturation: 0.75, brightness: 0.20)]
    }
    var weeklySets: [Muscle: Double] {
        PlanMath.muscleSets(days.flatMap(\.items).compactMap { item in
            PlanMath.catalog[item.exerciseKey].map { MuscleShare(muscle: $0.muscle, secondary: $0.secondary, sets: item.workSets) }
        })
    }
}

/// 大字 + 渐变 + 肌群图
struct PlanCover: View {
    let template: PlanTemplate
    var isActive = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(trName(template.glyph, "glyph"))
                // 英文是两个字母，字号小一点才不会压到人体图
                .font(.system(size: AppLanguage.current == .zh ? 52 : 40, weight: .heavy, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [.white, .white.opacity(0.45)], startPoint: .top, endPoint: .bottom))
                .accessibilityHidden(true)
            Spacer(minLength: 12)
            if isActive {
                Text(tr("使用中")).font(.caption2.bold()).padding(.horizontal, 8).padding(.vertical, 3).background(.white.opacity(0.25), in: .capsule)
            }
            Text(template.displayName).font(.headline).multilineTextAlignment(.leading)
            Text(trName(template.tagline)).font(.caption).opacity(0.85).multilineTextAlignment(.leading)
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 190, maxHeight: .infinity, alignment: .leading)
        .background(alignment: .topTrailing) {
            MuscleMapView(intensity: PlanMath.intensity(template.weeklySets))
                // 375pt 宽的屏幕上卡片约 165pt，再宽会盖住大字
                .frame(width: 92, height: 110)
                .opacity(0.55)
                .padding(.top, 10)
                .padding(.trailing, 4)
                .accessibilityHidden(true)
        }
        .background(LinearGradient(colors: template.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.colorScheme, .dark)
        .clipShape(.rect(cornerRadius: 18))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 列表零件

/// 计划里的一个动作：缩略图、名称、组数说明
struct PlannedRow: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let item: PlannedExercise
    let exercise: Exercise?
    var showsNote = true

    var body: some View {
        HStack(spacing: 12) {
            ExerciseThumb(exercise: exercise, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(exercise?.displayName ?? tr("已删除的动作")).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                    if !item.supersetID.isEmpty { SupersetBadge() }
                }
                Text(item.summary(mode: exercise?.mode ?? .weightReps, unit: unit, rest: true))
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                if showsNote, !item.note.isEmpty { Text(item.note).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading) }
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
                        .foregroundStyle(on ? Color.white : .primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(on ? Color.accentColor : Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(WeekdayText.short(day))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// 占满整行的操作按钮
struct WideButton: View {
    let title: String
    var systemImage: String?
    var isProminent = true
    let action: () -> Void
    var body: some View {
        Group {
            if isProminent { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
        }
        .buttonBorderShape(.roundedRectangle(radius: 14))
        .controlSize(.large)
    }
    private var button: some View {
        Button(action: action) {
            // 不用 Label：列表里它的图标会被染成主题色，在同色按钮上看不见
            HStack(spacing: 8) {
                if let systemImage { Image(systemName: systemImage).accessibilityHidden(true) }
                Text(title)
            }
                .font(.headline).frame(maxWidth: .infinity)
        }
    }
}

// MARK: - 编辑一个动作

/// 组数、次数、重量等输入，模板和计划共用
struct PlanItemFields: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let exercise: Exercise?
    @Binding var item: PlannedExercise
    private var mode: TrackingMode { exercise?.mode ?? .weightReps }

    var body: some View {
        Stepper(value: $item.workSets, in: 1...20) { LabeledContent(tr("组数"), value: tr("\(item.workSets) 组")) }
        if mode != .cardio {
            Stepper(value: $item.warmupSets, in: 0...10) { LabeledContent(tr("热身组", "plural"), value: item.warmupSets == 0 ? tr("无") : tr("\(item.warmupSets) 组")) }
        }
        if item.isUniform {
            if mode.usesReps {
                Stepper(value: $item.reps, in: 1...100) { LabeledContent(tr("每组次数"), value: tr("\(item.reps) 次", "reps")) }
            } else {
                Stepper(value: $item.durationSeconds, in: mode == .cardio ? 0...86400 : 5...7200, step: mode == .cardio || item.durationSeconds >= 300 ? 60 : 5) {
                    LabeledContent(tr("每组时长"), value: PlanText.seconds(item.durationSeconds))
                }
            }
            if mode == .cardio {
                field(tr("距离（km）")) { DecimalField(title: tr("距离，单位千米"), value: kilometers, fraction: 2) }
            } else {
                field(weightTitle) { WeightField(kg: $item.weightKg) }
            }
        } else {
            // 每组重量或次数不同（如力量周期），逐组修改
            ForEach(Array(item.sets.enumerated()), id: \.offset) { i, set in
                HStack(spacing: 8) {
                    Text(set.kind == .normal ? tr("第 \(i + 1 - item.warmupSets) 组") : set.kind.title).foregroundStyle(.secondary)
                    Spacer()
                    WeightField(kg: Binding(get: { item.sets.indices.contains(i) ? item.sets[i].weightKg : 0 }, set: { if item.sets.indices.contains(i) { item.sets[i].weightKg = $0 } })).frame(width: 80)
                    Text("\(unit.label) ×").foregroundStyle(.secondary)
                    RepsField(reps: Binding(get: { item.sets.indices.contains(i) ? item.sets[i].reps : 0 }, set: { if item.sets.indices.contains(i) { item.sets[i].reps = $0 } })).frame(width: 60)
                }
                .frame(minHeight: 44)
            }
        }
        let recommended = exercise?.recommendedRest
        if mode != .cardio || recommended != nil {
            Picker(tr("休息"), selection: $item.restSeconds) {
                Text(tr("不计时")).tag(0)
                ForEach(RestAdvice.options(RestPicker.choices, including: item.restSeconds, recommended), id: \.self) {
                    Text(RestAdvice.label(PlanText.seconds($0), $0, recommended: recommended)).tag($0)
                }
            }
            .frame(minHeight: 44)
        }
        TextField(tr("备注，训练时会显示"), text: $item.note, axis: .vertical).frame(minHeight: 44)
    }

    private var weightTitle: String {
        switch mode {
        case .assisted: tr("辅助重量（\(unit.label)）")
        case .bodyweight, .duration: tr("额外负重（\(unit.label)）")
        default: tr("重量（\(unit.label)）")
        }
    }
    private var kilometers: Binding<Double> {
        Binding { item.distanceMeters / 1000 } set: { item.distanceMeters = $0 * 1000 }
    }
    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer()
            content().frame(width: 96)
        }
        .frame(minHeight: 44)
    }
}

/// 数字键盘没有回车键，统一加一个收起按钮
struct KeyboardDismissToolbar: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button(tr("收起键盘")) { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
    }
}
