import Accessibility
import Foundation
import SwiftData
import UIKit

/// 现在该做哪一组，怎么称呼它。训练页、锁屏和通知共用
@MainActor
enum TrainingFlow {
    struct Step {
        let entry: WorkoutEntry
        let set: SetEntry
    }

    /// 接下来要做的一组；都做完了返回 nil
    static func next(in workout: Workout) -> Step? {
        guard let entry = VoiceLogger.shared.current(in: workout), let set = pending(entry) else { return nil }
        return Step(entry: entry, set: set)
    }
    static func pending(_ entry: WorkoutEntry) -> SetEntry? { entry.sortedSets.first { !$0.isCompleted } }
    /// 刚做完的那一组
    static func lastDone(_ sets: [SetEntry]) -> SetEntry? { sets.filter(\.isCompleted).max { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) } }

    /// 是不是刚刚按下「完成」。隔一会儿再打开这一页，就不用再演一遍
    static func isJustDone(_ set: SetEntry?) -> Bool { (set?.completedAt).map { abs($0.timeIntervalSinceNow) < 1 } ?? false }

    /// 每个动作都做完了。不会自动结束，由用户决定加动作还是结束
    static func isAllDone(_ workout: Workout) -> Bool {
        let entries = workout.entries ?? []
        return !entries.isEmpty && entries.allSatisfy { pending($0) == nil }
    }

    /// 换算成手机和手表共用的样子
    static func member(_ entry: WorkoutEntry) -> SupersetRule.Member {
        .init(superset: entry.supersetID, steps: entry.sortedSets.map { .init(isWarmup: $0.kind == .warmup, isDone: $0.isCompleted, at: $0.completedAt) })
    }
    /// 刚从一个没做完的动作换过来做了一组时，换过来之前的那个。在手表上做的也算
    static func partner(in workout: Workout) -> WorkoutEntry? {
        let entries = workout.sortedEntries
        return SupersetRule.partner(entries.map(member), declinedAt: VoiceLogger.shared.unpairedAt).map { entries[$0.partner] }
    }

    /// 休息到一半换了接下来的动作，锁屏和通知上写的也跟着换；没有要做的了就不用再休息
    static func retitle(_ timer: RestTimer, in workout: Workout) {
        if isAllDone(workout) { return timer.stop() }
        if timer.current != nil, let step = next(in: workout) { timer.retitle(step.entry.title, next: position(step)) } else { LiveActivityController.refresh(timer.current) }
    }

    /// 锁屏上写什么：接下来的一组；都做完了就提醒还能加动作
    static func status(_ workout: Workout) -> (exercise: String, detail: String)? {
        if let step = next(in: workout) { return (step.entry.title, position(step)) }
        return isAllDone(workout) ? (tr("都做完了"), tr("点开加动作或结束")) : nil
    }

    /// 「减一组」会减掉哪一组：最后一组没做的。做完的不减，正在计时的不减，至少留一组
    static func removable(_ entry: WorkoutEntry) -> SetEntry? {
        let sets = entry.sortedSets
        guard sets.count > 1 else { return nil }
        return sets.last { !$0.isCompleted && $0 !== SetStopwatch.shared.set }
    }

    /// 和它轮着做的全部动作，连它自己，按训练里的顺序；没有是空的
    static func superset(_ entry: WorkoutEntry) -> [WorkoutEntry] {
        guard !entry.supersetID.isEmpty, let members = entry.workout?.sortedEntries.filter({ $0.supersetID == entry.supersetID }), members.count > 1 else { return [] }
        return members
    }

    /// 「第 3 组」「热身第 1 组」。热身单独数，正式组从 1 数起
    static func title(_ set: SetEntry, in entry: WorkoutEntry) -> String { set.kind.name(index(set, in: entry)) }
    static func index(_ set: SetEntry, in entry: WorkoutEntry) -> Int {
        let all = entry.sortedSets
        return all.firstIndex { $0 === set }.map { SetKind.number($0, in: all.map(\.kind)) } ?? 1
    }
    /// 第几个正式组，从 0 数，和上次比时用。热身组不比，没有这个数
    static func workIndex(_ set: SetEntry, in entry: WorkoutEntry) -> Int? { set.kind == .warmup ? nil : index(set, in: entry) - 1 }

    /// 「共 5 组」；有热身时分开写「热身 2 组，正式 5 组」
    static func total(_ entry: WorkoutEntry) -> String {
        let all = (entry.sets ?? []).count, warmups = (entry.sets ?? []).count { $0.kind == .warmup }
        return warmups == 0 ? tr("共 \(all) 组") : warmups == all ? tr("热身 \(all) 组") : tr("热身 \(warmups) 组，正式 \(all - warmups) 组")
    }

    /// 锁屏和通知上的一行：「第 3 组，共 5 组」「热身第 1 组，共 2 组」。递减、力竭写在后面
    static func position(_ step: Step) -> String {
        let kind = step.set.kind, count = (step.entry.sets ?? []).count { ($0.kind == .warmup) == (kind == .warmup) }
        return tr("\(title(step.set, in: step.entry))，\(kind == .drop || kind == .failure ? tr("共 \(count) 组 · \(kind.title)") : tr("共 \(count) 组"))")
    }

    /// 后面还有哪个动作没做完；超级组里的几个算同一个
    static func following(_ entry: WorkoutEntry, in workout: Workout) -> WorkoutEntry? {
        let entries = workout.sortedEntries
        guard let i = entries.firstIndex(where: { $0 === entry }) else { return nil }
        return (entries[(i + 1)...] + entries[..<i]).first { ($0.supersetID.isEmpty || $0.supersetID != entry.supersetID) && pending($0) != nil }
    }

    /// 「第 3 组记上了，60 kg × 8」。画面上不弹这句，只念给开着读屏的人听
    static func logged(_ set: SetEntry, unit: WeightUnit) -> String {
        guard let entry = set.entry else { return "" }
        return tr("\(title(set, in: entry))记上了，\(SpokenSetWriter.summary([set.values], mode: entry.mode, unit: unit))")
    }
    static func announce(_ set: SetEntry, unit: WeightUnit) {
        guard set.isCompleted, UIAccessibility.isVoiceOverRunning else { return }
        var text = AttributedString(logged(set, unit: unit))
        // 换到下一页时读屏会念新页面，这句要先念完
        text.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(text).post()
    }

    /// 改这一组的重量，后面计划同样重量的组跟着改。改已经做完的组时不影响别的
    static func setWeight(_ kg: Double, of set: SetEntry) {
        let old = set.weightKg
        guard kg != old else { return }
        if !set.isCompleted {
            for next in set.entry?.sets ?? [] where next.order > set.order && !next.isCompleted && next.kind == set.kind && abs(next.weightKg - old) < 0.001 { next.weightKg = kg }
        }
        set.weightKg = kg
    }

    /// 点一下加减号之后是多少 kg。训练页和语音里的「加一点」都按这个动作的刻度走
    static func nudged(_ kg: Double, up: Bool, _ exercise: Exercise?, unit: WeightUnit, step: Double) -> Double {
        let isBarbell = exercise?.equipment == .barbell && exercise?.mode != .assisted
        let bar = isBarbell ? unit.fromKg(BarWeight.current(for: .barbell, unit: unit)) : 0, value = unit.fromKg(kg)
        // 杠铃从空杆开始加
        return unit.toKg(up && value < bar - 0.01 ? bar : LoadStep.moved(value, up: up, step: step, floor: bar))
    }

    /// 换过几次磅和公斤。撤销语音记的组时，用来分清重量是换算过还是用户改的
    private(set) static var conversions = 0

    /// 换单位后，还没做的组换成杠上真能装出来的重量；做完的不动
    static func convertPending(in workout: Workout, from old: WeightUnit, to new: WeightUnit) {
        guard (old == .lb) != (new == .lb) else { return }
        conversions += 1
        for entry in workout.entries ?? [] {
            for set in entry.sets ?? [] where !set.isCompleted && set.weightKg > 0 { set.weightKg = converted(set.weightKg, entry.exercise, entry.mode, from: old, to: new) }
        }
        try? workout.modelContext?.save()
    }
    /// 没做的一组换单位后是多少 kg
    static func converted(_ kg: Double, _ exercise: Exercise?, _ mode: TrackingMode, from old: WeightUnit, to new: WeightUnit) -> Double {
        guard (old == .lb) != (new == .lb), mode.usesReps, kg > 0 else { return kg }
        return loadable(kg, from: old, to: new, isBarbell: exercise?.equipment == .barbell)
    }
    nonisolated static func loadable(_ kg: Double, from old: WeightUnit, to new: WeightUnit, isBarbell: Bool) -> Double {
        let (from, to): (WeightUnit, WeightUnit) = (old == .lb ? .lb : .kg, new == .lb ? .lb : .kg)
        return to.toKg(LoadStep.converted(from.fromKg(kg), toPounds: new == .lb, isBarbell: isBarbell))
    }

    /// 上次用的是另一种单位的片：上次 60 kg，这次用磅，就带出 135 lb
    nonisolated static func prefill(_ kg: Double, unit: WeightUnit, isBarbell: Bool) -> Double {
        func isRound(_ value: Double, _ step: Double) -> Bool { abs(value / step - (value / step).rounded()) < 0.002 }
        let pounds = WeightUnit.lb.fromKg(kg)
        guard kg > 0 else { return kg }
        if unit == .lb { return isRound(kg, 1.25) && !isRound(pounds, 0.5) ? loadable(kg, from: .kg, to: .lb, isBarbell: isBarbell) : kg }
        return isRound(pounds, 2.5) && !isRound(kg, 0.25) ? loadable(kg, from: .lb, to: .kg, isBarbell: isBarbell) : kg
    }
}
