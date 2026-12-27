import Foundation

/// 间歇训练方案，时长单位都是秒
struct IntervalPlan: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var displayName: String { trName(name) }
    var prepare = 10
    var work = 30
    var rest = 15
    var rounds = 8
    var sets = 1
    var setRest = 60

    static let builtIn = [
        IntervalPlan(id: "tabata", name: "Tabata", work: 20, rest: 10, rounds: 8),
        IntervalPlan(id: "hiit", name: "HIIT", work: 40, rest: 20, rounds: 10),
        IntervalPlan(id: "emom", name: "EMOM", work: 60, rest: 0, rounds: 10),
        IntervalPlan(id: "custom", name: trKey("自定义"), work: 30, rest: 15, rounds: 6, sets: 2),
    ]
    var isBuiltIn: Bool { Self.builtIn.contains { $0.id == id } }

    /// 每组最后一轮后面不再休息；组与组之间用组间休息，没设组间休息就沿用轮间休息
    var phases: [IntervalPhase] {
        var list: [IntervalPhase] = []
        func add(_ kind: IntervalPhase.Kind, _ seconds: Int, _ round: Int, _ set: Int) {
            guard seconds > 0 else { return }
            list.append(IntervalPhase(kind: kind, seconds: seconds, round: round, set: set, start: (list.last?.end ?? 0)))
        }
        add(.prepare, prepare, 1, 1)
        for set in 1...max(1, sets) {
            for round in 1...max(1, rounds) {
                add(.work, work, round, set)
                if round < rounds { add(.rest, rest, round, set) }
            }
            if set < sets { add(setRest > 0 ? .setRest : .rest, setRest > 0 ? setRest : rest, rounds, set) }
        }
        return list
    }
    var totalSeconds: Int { phases.last?.end ?? 0 }

    var summary: String {
        var text = tr("运动\(spokenDuration(work))")
        if rest > 0 { text += tr("，休息\(spokenDuration(rest))") }
        text += tr("，\(rounds) 轮")
        if sets > 1 { text += tr(" × \(sets) 组") }
        return text
    }
}

struct IntervalPhase: Equatable {
    enum Kind: String { case prepare, work, rest, setRest }
    var kind: Kind
    var seconds: Int
    var round: Int
    var set: Int
    /// 从开始算起的秒数
    var start: Int
    var end: Int { start + seconds }

    var title: String {
        switch kind {
        case .prepare: tr("准备")
        case .work: tr("运动")
        case .rest: tr("休息")
        case .setRest: tr("组间休息")
        }
    }
}

/// 某一时刻走到哪个阶段
struct IntervalPosition: Equatable {
    var index: Int
    var phase: IntervalPhase
    var remaining: TimeInterval
    var secondsLeft: Int { Int(remaining.rounded(.up)) }
    /// 当前阶段的完成比例
    var progress: Double { phase.seconds > 0 ? 1 - remaining / Double(phase.seconds) : 1 }
}

enum IntervalMath {
    /// 由已进行的时间推算当前阶段；nil 表示全部完成
    static func position(in phases: [IntervalPhase], elapsed: TimeInterval) -> IntervalPosition? {
        let t = max(0, elapsed)
        guard let index = phases.firstIndex(where: { t < Double($0.end) }) else { return nil }
        return IntervalPosition(index: index, phase: phases[index], remaining: Double(phases[index].end) - t)
    }

    enum Cue: Equatable { case tick, phase }

    /// 从上一刻走到这一刻该不该提示。刚进入新阶段才提示切换，从后台回来落在阶段中间则不补响。
    static func cue(from old: IntervalPosition?, to new: IntervalPosition) -> Cue? {
        if old?.index != new.index { return Double(new.phase.seconds) - new.remaining < 1 ? .phase : nil }
        return old?.secondsLeft != new.secondsLeft && (1...3).contains(new.secondsLeft) ? .tick : nil
    }

    struct Reminder: Equatable { var at: TimeInterval; var title: String; var body: String }

    /// 后台要发的通知。系统限制总数，放不下时舍掉靠后的阶段，但一定保留最后的「训练完成」。
    static func reminders(for plan: IntervalPlan, after elapsed: TimeInterval, limit: Int) -> [Reminder] {
        let phases = plan.phases
        guard limit > 0, let end = phases.last?.end, Double(end) > elapsed else { return [] }
        let changes = phases.dropFirst().filter { Double($0.start) > elapsed }.prefix(limit - 1).map {
            Reminder(at: Double($0.start), title: $0.title, body: tr("第 \($0.round)/\(plan.rounds) 轮，\(spokenDuration($0.seconds).trimmingCharacters(in: .whitespaces))"))
        }
        return changes + [Reminder(at: Double(end), title: tr("训练完成"), body: plan.displayName)]
    }
}

/// 用户保存的方案，存在 UserDefaults
struct IntervalPlanStore {
    static let key = "intervalPlans"
    static let lastKey = "intervalLastPlan"
    var defaults = UserDefaults.standard

    func load() -> [IntervalPlan] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        if let plans = try? JSONDecoder().decode([IntervalPlan].self, from: data) { return plans }
        // 读不出来时先留一份原始数据，避免之后保存新方案把它覆盖掉
        defaults.set(data, forKey: Self.key + ".unreadable")
        return []
    }
    func save(_ plans: [IntervalPlan]) {
        guard let data = try? JSONEncoder().encode(plans) else { return }
        defaults.set(data, forKey: Self.key)
    }

    /// 上次用的参数，下次打开时还原
    var last: IntervalPlan? {
        defaults.data(forKey: Self.lastKey).flatMap { try? JSONDecoder().decode(IntervalPlan.self, from: $0) }
    }
    func saveLast(_ plan: IntervalPlan) {
        if let data = try? JSONEncoder().encode(plan) { defaults.set(data, forKey: Self.lastKey) }
    }
}
