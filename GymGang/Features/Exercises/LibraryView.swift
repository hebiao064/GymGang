import SwiftData
import SwiftUI

private enum LibraryRoute: Hashable { case search, muscle(Muscle), exercise(Exercise) }

/// 练一个部位时常说的分法
private enum MuscleGroup: CaseIterable {
    case chest, back, legs, shoulders, arms, core, other
    var title: String {
        switch self {
        case .chest: Muscle.chest.title
        case .back: Muscle.back.title
        case .legs: Muscle.legs.title
        case .shoulders: Muscle.shoulders.title
        case .arms: tr("手臂")
        case .core: Muscle.core.title
        case .other: tr("其他", "muscle")
        }
    }
    var muscles: [Muscle] {
        switch self {
        case .chest: [.chest]
        case .back: [.back, .traps]
        case .legs: [.legs, .glutes, .calves]
        case .shoulders: [.shoulders]
        case .arms: [.biceps, .triceps, .forearms]
        case .core: [.core]
        case .other: Muscle.allCases.filter { muscle in !Self.allCases.contains { $0 != .other && $0.muscles.contains(muscle) } }
        }
    }
}

/// 一个动作最近一年练得怎么样
struct ExerciseUse: Equatable, Sendable {
    /// 最近 90 天练过几次
    var count = 0
    var bestKg = 0.0
    var last = SetValues()
    /// 最近几次每次最重的一组，从旧到新
    var trend: [Double] = []

    /// sessions 从新到旧或从旧到新都行
    static func load(_ sessions: [HistorySession], now: Date = Date()) -> [String: ExerciseUse] {
        var result: [String: ExerciseUse] = [:]
        for session in sessions.sorted(by: { $0.start < $1.start }) {
            for lift in session.lifts {
                guard let top = lift.workingSets.max(by: { ($0.weightKg, $0.reps) < ($1.weightKg, $1.reps) }) else { continue }
                var use = result[lift.key] ?? .init()
                if now.timeIntervalSince(session.start) < 90 * 86400 { use.count += 1 }
                use.bestKg = max(use.bestKg, top.weightKg)
                use.last = SetValues(weightKg: top.weightKg, reps: top.reps, durationSeconds: top.seconds, distanceMeters: top.meters)
                use.trend = Array((use.trend + [top.weightKg]).suffix(8))
                result[lift.key] = use
            }
        }
        return result
    }
}

/// 「动作库」：按部位看动作，上次做了多少
struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Query(filter: #Predicate<Exercise> { !$0.isArchived && !$0.isHidden }) private var exercises: [Exercise]
    @State private var group = MuscleGroup.chest
    @State private var uses: [String: ExerciseUse] = [:]
    @State private var version = 0
    private static let shown = 10

    var body: some View {
        let all = sorted(exercises.filter { group.muscles.contains($0.muscle) }), top = all.first.flatMap { (uses[$0.refKey]?.count ?? 0) > 0 ? $0 : nil }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(tr("动作库")) { NavigationLink(value: LibraryRoute.search) { SquareKey(symbol: "magnifyingglass") }.buttonStyle(.plain).accessibilityLabel(tr("搜索动作")) }.padding(.leading, 6)
                TextTabs(title: tr("部位"), options: MuscleGroup.allCases.map { ($0, $0.title) }, selection: $group, font: .body).padding(.horizontal, 6).padding(.bottom, 8)
                if let top, let use = uses[top.refKey] { NavigationLink(value: LibraryRoute.exercise(top)) { hero(top, use) }.buttonStyle(.plain) }
                SmallHeader(tr("\(group.title)的动作"), tr("\(all.count) 个", "exercises"))
                VStack(spacing: 0) {
                    let rows = all.filter { $0 !== top }.prefix(Self.shown)
                    ForEach(rows) { exercise in
                        if exercise !== rows.first { Divider() }
                        NavigationLink(value: LibraryRoute.exercise(exercise)) { row(exercise) }.buttonStyle(.plain)
                    }
                    if all.count > rows.count + 1 {
                        Divider()
                        NavigationLink(value: LibraryRoute.muscle(group.muscles[0])) { Text(tr("看全部")).font(.subheadline.weight(.medium)).foregroundStyle(Color.link).frame(maxWidth: .infinity, minHeight: 46).contentShape(.rect) }.buttonStyle(.plain).accessibilityIdentifier("allExercises")
                    }
                }
                .padding(.vertical, -8)
                .card(padding: 12)
                .tray()
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 20)
        }
        .pageBackground()
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle(tr("动作库"))
        // 不用 NavigationLink { 页面 }：那样打开的页面如果自己还会再打开下一页，会不停重画
        .navigationDestination(for: LibraryRoute.self) { route in
            switch route {
            case .search: ExerciseListView(muscle: nil, searches: true)
            case .muscle(let muscle): ExerciseListView(muscle: muscle)
            case .exercise(let exercise): ExerciseDetailView(exercise: exercise)
            }
        }
        .task(id: version) { await load() }
        .onDataSaved { version += 1 }
    }

    /// 练得最多的排前面，没练过的按动作库原来的顺序
    private func sorted(_ items: [Exercise]) -> [Exercise] {
        let base = ExerciseStore.sorted(items)
        return base.enumerated().sorted { a, b in
            let x = uses[a.element.refKey]?.count ?? 0, y = uses[b.element.refKey]?.count ?? 0
            return x == y ? a.offset < b.offset : x > y
        }.map(\.element)
    }

    private func hero(_ exercise: Exercise, _ use: ExerciseUse) -> some View {
        StageCard(subject: MotionSubject(exercise), load: GearLoad(exercise: exercise, kg: use.bestKg, unit: unit), figure: 204, minHeight: 184) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("练得最多")).font(.subheadline).foregroundStyle(Color.ink2)
                Text(exercise.displayName).font(.title3.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(2)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(use.bestKg > 0 ? unit.number(use.bestKg) : "\(use.last.reps)").font(.din(44, relativeTo: .largeTitle)).foregroundStyle(Color.ink)
                    Text(use.bestKg > 0 ? unit.label : tr("次", "reps")).font(.footnote).foregroundStyle(Color.ink2)
                }
                .padding(.top, 8)
                if use.trend.count > 1, use.bestKg > 0 { TrendBlocks(values: use.trend).padding(.top, 6) }
            }
            .frame(maxWidth: 180, alignment: .leading)
        }
        .tray()
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func row(_ exercise: Exercise) -> some View {
        let use = uses[exercise.refKey]
        return PlainRow(title: exercise.displayName, detail: [exercise.subMuscle?.title ?? exercise.muscle.title, exercise.equipment.title].joined(separator: tr("，"))) { ExerciseThumb(exercise: exercise, size: 48) } trailing: {
            if let use { Text(use.last.weightKg > 0 && exercise.mode == .weightReps ? "\(unit.number(use.last.weightKg))×\(use.last.reps)" : SpokenSetWriter.summary([use.last], mode: exercise.mode, unit: unit)).font(.din(16, relativeTo: .callout)).foregroundStyle(Color.ink2).lineLimit(1).accessibilityLabel(tr("上次 \(SpokenSetWriter.summary([use.last], mode: exercise.mode, unit: unit))")) }
        }
    }

    private func load() async {
        if !uses.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
        guard !Task.isCancelled else { return }
        if context.hasChanges { try? context.save() }
        let now = Date()
        let sessions = await HistoryLoader.sessions(context.container, in: DateInterval(start: now.addingTimeInterval(-365 * 86400), end: now.addingTimeInterval(86400)))
        guard !Task.isCancelled else { return }
        uses = await Task.detached { ExerciseUse.load(sessions) }.value
    }
}

/// 一小排方块：最近几次的最好成绩，最后一次是蓝的
private struct TrendBlocks: View {
    let values: [Double]
    var body: some View {
        let low = values.min() ?? 0, span = max((values.max() ?? 0) - low, 0.01)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                VStack(spacing: 2) {
                    ForEach(0..<(3 + Int(((value - low) / span * 4).rounded())), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1.5).fill(index == values.count - 1 ? Color.brand : .ghost).frame(width: 7, height: 4)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
