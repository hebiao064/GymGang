import Foundation

/// 某个区间的全部统计结果。纯计算，对数据只遍历一遍。
struct StatsReport {
    struct Totals: Equatable {
        var workouts = 0
        var sets = 0
        var volumeKg = 0.0
        var seconds = 0.0

        mutating func add(_ w: StatsData.WorkoutRow) {
            workouts += 1
            sets += w.sets
            volumeKg += w.volumeKg
            seconds += w.seconds
        }
    }

    struct BucketTotals: Identifiable {
        let start: Date
        let end: Date
        var totals = Totals()
        var id: Date { start }
    }

    struct Contribution: Identifiable {
        let exercise: String
        let name: String
        let isPrimary: Bool
        /// 折算后的有效组数
        var sets: Double
        var id: String { exercise }
    }

    struct MuscleLoad: Identifiable {
        let muscle: Muscle
        let sets: Double
        let weekly: Double
        /// 从多到少
        let contributions: [Contribution]
        var id: Muscle { muscle }
    }

    struct ExerciseStat: Identifiable {
        let id: String
        let name: String
        let muscle: Muscle?
        var sessions = 0
        var sets = 0
        var volumeKg = 0.0
        var firstOneRepMax = 0.0
        var bestOneRepMax = 0.0
        /// 有估算 1RM 的训练次数
        var oneRepMaxSessions = 0

        /// 周期内最高减去周期内第一次；至少练过两次才有
        var gainKg: Double? { oneRepMaxSessions >= 2 ? bestOneRepMax - firstOneRepMax : nil }
        var gainRatio: Double? { gainKg.map { $0 / firstOneRepMax } }
    }

    struct Cardio: Equatable {
        var sessions = 0
        var seconds = 0
        var meters = 0.0
    }

    let period: StatsPeriod
    /// 用来算每周平均的周数：从区间开始和第一次训练中较晚的一天算起，至少 1 周
    let weeks: Double
    private(set) var totals = Totals()
    private(set) var previous: Totals?
    private(set) var buckets: [BucketTotals]
    private(set) var muscles: [MuscleLoad] = []
    private(set) var exercises: [ExerciseStat] = []
    private(set) var cardio = Cardio()
    /// 区间内的记录，按动作分组，从旧到新
    private(set) var entries: [String: [StatsData.Entry]] = [:]

    /// 单独统计的身体部位；「全身」动作只在练过时出现，有氧不计组数
    static let bodyMuscles = Muscle.allCases.filter { $0 != .fullBody && $0 != .cardio }
    static let weeklyTarget = 10.0...20.0

    init(_ data: StatsData, period: StatsPeriod, calendar: Calendar = .training) {
        self.period = period
        let firstDay = data.workouts.first.map { calendar.startOfDay(for: $0.start) } ?? period.start
        let days = calendar.dateComponents([.day], from: max(period.start, firstDay), to: period.end).day ?? 0
        weeks = max(1, Double(days) / 7)
        buckets = period.buckets(calendar: calendar).map { BucketTotals(start: $0.start, end: $0.end) }
        if period.previous != nil { previous = Totals() }

        var bucket = 0
        for w in data.workouts {
            if let p = period.previous, w.start >= p.start, w.start < p.end { previous?.add(w) }
            guard period.contains(w.start) else { continue }
            totals.add(w)
            while bucket < buckets.count - 1, w.start >= buckets[bucket].end { bucket += 1 }
            buckets[bucket].totals.add(w)
        }

        var contributions: [Muscle: [String: Contribution]] = [:]
        var stats: [String: ExerciseStat] = [:]
        var lastWorkout: [String: Int] = [:]
        var lastOneRepMax: [String: Int] = [:]
        var lastCardio = -1
        for e in data.entries where period.contains(data.date(of: e)) {
            guard let info = data.exercises[e.exercise] else { continue }
            entries[e.exercise, default: []].append(e)

            var stat = stats[e.exercise] ?? ExerciseStat(id: e.exercise, name: info.name, muscle: info.muscle)
            // 同一次训练里重复加了同一个动作，只算一次
            if lastWorkout.updateValue(e.workout, forKey: e.exercise) != e.workout { stat.sessions += 1 }
            stat.sets += e.sets
            stat.volumeKg += e.volumeKg
            if e.bestOneRepMax > 0 {
                if lastOneRepMax.updateValue(e.workout, forKey: e.exercise) != e.workout { stat.oneRepMaxSessions += 1 }
                if stat.oneRepMaxSessions == 1 { stat.firstOneRepMax = max(stat.firstOneRepMax, e.bestOneRepMax) }
                stat.bestOneRepMax = max(stat.bestOneRepMax, e.bestOneRepMax)
            }
            stats[e.exercise] = stat

            if info.mode == .cardio {
                cardio.seconds += e.cardioSeconds
                cardio.meters += e.cardioMeters
                if e.workout != lastCardio { cardio.sessions += 1 }
                lastCardio = e.workout
            }
            for (muscle, factor) in Self.muscleFactors(info) where e.sets > 0 {
                contributions[muscle, default: [:]][e.exercise, default: Contribution(exercise: e.exercise, name: info.name, isPrimary: factor == 1, sets: 0)].sets += Double(e.sets) * factor
            }
        }

        let weeks = weeks
        muscles = contributions.map { muscle, byExercise in
            let list = byExercise.values.sorted { ($0.sets, $1.name) > ($1.sets, $0.name) }
            let sets = list.reduce(0) { $0 + $1.sets }
            return MuscleLoad(muscle: muscle, sets: sets, weekly: sets / weeks, contributions: list)
        }
        .sorted { ($0.sets, $1.muscle.rawValue) > ($1.sets, $0.muscle.rawValue) }
        exercises = stats.values.sorted { $0.name < $1.name }
    }

    /// 一组动作对各肌群的折算：主要肌群 1 组，辅助肌群 0.5 组；有氧不计
    static func muscleFactors(_ info: StatsData.ExerciseInfo) -> [(Muscle, Double)] {
        guard info.mode != .cardio, let primary = info.muscle, primary != .cardio else { return [] }
        return [(primary, 1)] + Set(info.secondary).subtracting([primary, .cardio]).map { ($0, 0.5) }
    }

    /// 本期相对上期的变化比例；上期没有数据时为空
    func change(_ value: KeyPath<Totals, Double>) -> Double? {
        guard let previous, previous[keyPath: value] > 0 else { return nil }
        return totals[keyPath: value] / previous[keyPath: value] - 1
    }

    // MARK: 排行

    enum Ranking: String, CaseIterable, Identifiable {
        case volume, sessions, gain
        var id: String { rawValue }
        var title: String {
            switch self {
            case .volume: tr("容量")
            case .sessions: tr("训练次数")
            case .gain: tr("1RM 进步")
            }
        }
    }

    func ranked(by ranking: Ranking) -> [ExerciseStat] {
        switch ranking {
        case .volume: exercises.filter { $0.volumeKg > 0 }.sorted { ($0.volumeKg, $1.name) > ($1.volumeKg, $0.name) }
        case .sessions: exercises.sorted { ($0.sessions, $0.sets, $1.name) > ($1.sessions, $1.sets, $0.name) }
        // 小于显示精度的差别不算进步
        case .gain: exercises.filter { ($0.gainKg ?? 0) >= 0.05 }.sorted { ($0.gainRatio ?? 0, $1.name) > ($1.gainRatio ?? 0, $0.name) }
        }
    }
}

extension StatsReport.Totals {
    // 供 KeyPath 统一取值
    var workoutCount: Double { Double(workouts) }
    var setCount: Double { Double(sets) }
}

// MARK: - 重点动作

/// 重点动作的走势。能估算 1RM 就用 1RM，否则按记录方式退回到次数、时长或距离。
struct KeyLiftTrend {
    enum Metric { case oneRepMax, reps, seconds, meters }
    struct Point: Identifiable {
        let date: Date
        var value: Double
        var id: Date { date }
    }

    let metric: Metric
    let points: [Point]

    init(entries: [StatsData.Entry], mode: TrackingMode, data: StatsData) {
        let metric: Metric = switch mode {
        case .weightReps, .bodyweight, .assisted: entries.contains { $0.bestOneRepMax > 0 } ? .oneRepMax : .reps
        case .duration: .seconds
        case .cardio: entries.contains { $0.cardioMeters > 0 } ? .meters : .seconds
        }
        var points: [Point] = []
        for e in entries {
            let value: Double = switch metric {
            case .oneRepMax: e.bestOneRepMax
            case .reps: Double(e.bestReps)
            case .seconds: Double(mode == .cardio ? e.cardioSeconds : e.bestSeconds)
            case .meters: e.cardioMeters
            }
            guard value > 0 else { continue }
            let date = data.date(of: e)
            if points.last?.date == date {
                points[points.count - 1].value = max(points[points.count - 1].value, value)
            } else {
                points.append(Point(date: date, value: value))
            }
        }
        self.metric = metric
        self.points = points
    }

    var current: Double? { points.last?.value }
    /// 周期内最后一次减第一次
    var change: Double? {
        guard points.count >= 2, let first = points.first, let last = points.last else { return nil }
        return last.value - first.value
    }
}

// MARK: - 恢复

/// 肌群恢复估算：一次训练需要 24 小时 + 每个有效组 4 小时，最多 96 小时，期间线性恢复。
/// 多次训练叠加时取恢复得最慢的一次。
struct MuscleRecovery: Identifiable {
    static let maxHours = 96.0
    let muscle: Muscle
    /// 0...1
    var progress = 1.0
    var lastTrained: Date?
    /// 最近一次训练的有效组数
    var lastSets = 0.0
    /// 预计完全恢复的时刻，已恢复时为空
    var readyAt: Date?
    var id: Muscle { muscle }

    static func hoursNeeded(sets: Double) -> Double { min(maxHours, 24 + 4 * sets) }

    /// 所有身体部位，恢复最慢的在前
    static func all(_ data: StatsData, now: Date = Date()) -> [MuscleRecovery] {
        var result = Dictionary(uniqueKeysWithValues: StatsReport.bodyMuscles.map { ($0, MuscleRecovery(muscle: $0)) })
        var pending = Set(StatsReport.bodyMuscles)
        var i = data.entries.count - 1
        while i >= 0 {
            // 每次取出同一场训练的全部动作
            let n = data.entries[i].workout
            var sets: [Muscle: Double] = [:]
            while i >= 0, data.entries[i].workout == n {
                let e = data.entries[i]
                if let info = data.exercises[e.exercise], e.sets > 0 {
                    for (muscle, factor) in StatsReport.muscleFactors(info) { sets[muscle, default: 0] += Double(e.sets) * factor }
                }
                i -= 1
            }
            let end = min(data.workouts[n].end, now)
            let hours = now.timeIntervalSince(end) / 3600
            if hours >= maxHours, pending.isEmpty { break }
            for (muscle, count) in sets {
                guard var item = result[muscle] else { continue }
                if pending.remove(muscle) != nil {
                    item.lastTrained = data.workouts[n].start
                    item.lastSets = count
                }
                let needed = hoursNeeded(sets: count)
                if hours < needed {
                    item.progress = min(item.progress, hours / needed)
                    item.readyAt = max(item.readyAt ?? .distantPast, end.addingTimeInterval(needed * 3600))
                }
                result[muscle] = item
            }
        }
        return StatsReport.bodyMuscles.compactMap { result[$0] }.enumerated()
            .sorted { ($0.element.progress, $0.offset) < ($1.element.progress, $1.offset) }
            .map(\.element)
    }
}
