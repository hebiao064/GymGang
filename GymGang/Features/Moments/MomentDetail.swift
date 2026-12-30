import SwiftData
import SwiftUI

// 动态里的训练明细：每个动作做了几组，每组多重、几次。

extension Workout {
    /// 做过的动作，按训练顺序；同一个超级组的放在一起，只有一个动作做了的不算超级组。总结页和发出去的动态都按这个来
    var doneGroups: [[WorkoutEntry]] { HistoryMath.grouped(sortedEntries.filter { ($0.sets ?? []).contains(where: \.isCompleted) }, id: \.supersetID) }
}

extension MomentExercise {
    /// 做完的每一组，按训练顺序。没做的组、备注、感受都不带；离谱的数先收进服务器的范围，一个数不对不至于整条发不出去
    @MainActor static func list(_ workout: Workout) -> [MomentExercise]? {
        func number(_ value: Double, _ limit: Double) -> Double { value.isFinite ? min(max(0, value), limit) : 0 }
        var room = 300, places = 50, superset = 0
        func make(_ entry: WorkoutEntry) -> MomentExercise? {
            let mode = entry.mode, done = entry.sortedSets.filter(\.isCompleted).prefix(min(room, 100))
            guard !done.isEmpty else { return nil }
            room -= done.count
            return MomentExercise(key: entry.exercise?.seedKey ?? "", name: SharedRoutine.Content.line(entry.exercise?.name ?? entry.exerciseName, or: trKey("未命名动作")),
                                  equipment: (entry.exercise?.equipment ?? .other).rawValue, mode: mode.rawValue, sets: done.map { set in
                // 只带这种动作用得到的数。自重动作的 weightKg 本来就只是另外加的
                MomentSet(weightKg: mode == .cardio ? 0 : number(set.weightKg, 5000), reps: mode.usesReps ? min(max(0, set.reps), 100_000) : 0, durationSeconds: mode.usesReps ? 0 : min(max(0, set.durationSeconds), 86_400),
                          distanceMeters: mode == .cardio ? number(set.distanceMeters, 1_000_000) : 0, isWarmup: set.kind == .warmup)
            })
        }
        let all = workout.doneGroups.flatMap { group in
            var members = Array(group.compactMap(make).prefix(places))
            places -= members.count
            if members.count > 1 {
                superset += 1
                for i in members.indices { members[i].superset = superset }
            }
            return members
        }
        return all.isEmpty ? nil : all
    }

    var gear: Equipment { Equipment(rawValue: equipment) ?? .other }
    var tracking: TrackingMode { TrackingMode(rawValue: mode) ?? .weightReps }
}

extension MomentCard {
    /// 连着几组一样的合成一行
    struct SetRow: Equatable { var text: String, count: Int, isWarmup: Bool }

    func rows(_ exercise: MomentExercise, _ unit: WeightUnit) -> [SetRow] {
        exercise.sets.reduce(into: []) { rows, set in
            let text = text(set, of: exercise, unit)
            if let last = rows.last, last.text == text, last.isWarmup == set.isWarmup { rows[rows.count - 1].count += 1 } else { rows.append(SetRow(text: text, count: 1, isWarmup: set.isWarmup)) }
        }
    }
    private func text(_ set: MomentSet, of exercise: MomentExercise, _ unit: WeightUnit) -> String {
        if exercise.tracking == .weightReps, set.weightKg <= 0 { return tr("\(set.reps) 次", "reps") }
        return HistoryText.set(HistorySet(weightKg: shownWeight(set.weightKg, gear: exercise.gear, unit), reps: set.reps, seconds: set.durationSeconds, meters: set.distanceMeters), mode: exercise.tracking, unit: unit)
    }
}

/// 列表里的训练卡片点一下进详情。详情页里的不能点，下面就是明细，卡片上还是主要动作的重量
struct MomentCardButton: View {
    let card: MomentCard
    var isCompact = false
    let open: (() -> Void)?
    var body: some View {
        if let open { Button(action: open) { MomentCardView(card: card, isCompact: isCompact) }.buttonStyle(.plain).accessibilityIdentifier("momentCard") } else { MomentCardView(card: card, isCompact: isCompact, isDetail: !isCompact) }
    }
}

/// 详情页里卡片下面的部分：总数，再逐个动作列出每一组。以前发的动态没有明细，只有总数
struct MomentDetail: View {
    struct Loading { var isLoading: Bool, retry: () -> Void }
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let card: MomentCard
    var loading: Loading?
    let open: (MomentRoute) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SummaryStats(sets: card.sets, seconds: card.seconds, volumeKg: card.volumeKg, unit: unit).padding(.horizontal, 4).padding(.vertical, 16)
            if let exercises = card.exercises {
                let groups = HistoryMath.grouped(exercises) { MomentMove($0).supersetID }
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                    if group.count > 1 {
                        VStack(alignment: .leading, spacing: 12) {
                            SupersetTitle(members: group.map { trName($0.name) })
                            ForEach(Array(group.enumerated()), id: \.offset) { i, exercise in
                                if i > 0 { Divider() }
                                link(exercise)
                            }
                        }
                        .padding(14)
                        .background(Color.row, in: .rect(cornerRadius: 20))
                        .overlay(alignment: .leading) { Capsule().fill(Color.brand).frame(width: 3).padding(.vertical, 20) }
                    } else { link(group[0], isAlone: true) }
                }
            } else if card.hasExercises == true, let loading {
                HStack(spacing: 10) {
                    if loading.isLoading { ProgressView(); Text(tr("正在读取…")) } else {
                        Text(tr("每组的重量和次数没有读到"))
                        Spacer(minLength: 0)
                        Button(tr("重试"), action: loading.retry).buttonStyle(.plain).foregroundStyle(Color.link).frame(minWidth: 44, minHeight: 44)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Color.ink2)
                .frame(minHeight: 44)
                .padding(.horizontal, 10)
            }
        }
        .foregroundStyle(Color.ink)
    }

    /// 对方自己建的动作，和这个版本还没有的动作，只看名称。isAlone 时自己是一张卡片，不在超级组里
    @ViewBuilder private func link(_ exercise: MomentExercise, isAlone: Bool = false) -> some View {
        Group {
            if PlanMath.catalog[exercise.key] != nil {
                Button { open(.exercise(exercise.key)) } label: { card(row(exercise, canOpen: true), if: isAlone) }.buttonStyle(.plain).accessibilityHint(tr("查看动作详情"))
            } else { card(row(exercise, canOpen: false), if: isAlone).accessibilityElement(children: .combine) }
        }
        .accessibilityIdentifier("momentExercise")
    }
    @ViewBuilder private func card(_ row: some View, if isAlone: Bool) -> some View {
        if isAlone { row.padding(.vertical, 12).overlay(alignment: .bottom) { Color.hairline.frame(height: 0.75) }.contentShape(.rect) } else { row.contentShape(.rect) }
    }

    private func row(_ exercise: MomentExercise, canOpen: Bool) -> some View {
        let isLarge = typeSize.isAccessibilitySize, layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            // 没有示范的动作画器械
            FigureThumb(MotionSubject(key: exercise.key), load: GearLoad(mode: exercise.tracking, equipment: exercise.gear, kg: nil, unit: unit, isStandard: true), width: 78, height: 71)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(trName(exercise.name)).font(.headline).multilineTextAlignment(.leading)
                        Text(MomentMove(exercise).setsText).font(.footnote).foregroundStyle(Color.ink2)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if canOpen { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.sleeve).accessibilityHidden(true) }
                }
                .frame(minHeight: isLarge ? 0 : 38)
                VStack(alignment: .leading, spacing: 5) { ForEach(Array(card.rows(exercise, unit).enumerated()), id: \.offset) { _, row in line(row) } }
            }
        }
    }

    /// 「80 kg × 5　3 组 ▪▪▪」，一个点就是一组
    private func line(_ row: MomentCard.SetRow) -> some View {
        let note = row.isWarmup ? row.count > 1 ? tr("热身 \(row.count) 组") : tr("热身") : row.count > 1 ? tr("\(row.count) 组") : ""
        let dots = HStack(spacing: 8) {
            if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(Color.ink2) }
            SetDots(groups: [Array(repeating: row.isWarmup ? .warmup : .past, count: min(row.count, 8))], spacing: 3).fixedSize()
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { Text(styled(row)); Spacer(minLength: 8); dots }
            VStack(alignment: .leading, spacing: 3) { Text(styled(row)).fixedSize(horizontal: false, vertical: true); dots }
        }
    }
    private func styled(_ row: MomentCard.SetRow) -> AttributedString { .numerals(row.text, size: 20, unit: .footnote, color: row.isWarmup ? .ink2 : .ink) }
}

/// 超级组上面的小标题。读屏念出有哪几个动作
struct SupersetTitle: View {
    let members: [String]
    var body: some View {
        Label(tr("超级组"), systemImage: "link").font(.caption.weight(.semibold)).foregroundStyle(Color.link)
            .accessibilityElement(children: .ignore).accessibilityLabel(SupersetRule.spoken(members)).accessibilityAddTraits([.isHeader, .isStaticText])
    }
}

/// 发动态的地方说明会带上什么
struct MomentDetailNote: View {
    var body: some View { Text(tr("点开能看到每组的重量和次数")) }
}

/// 从明细点进来的动作
struct MomentExercisePage: View {
    @Query private var exercises: [Exercise]
    init(key: String) { _exercises = Query(filter: #Predicate<Exercise> { $0.seedKey == key }) }
    var body: some View {
        if let exercise = exercises.first { ExerciseDetailView(exercise: exercise) } else { ContentUnavailableView(tr("动作已删除"), systemImage: "dumbbell") }
    }
}
