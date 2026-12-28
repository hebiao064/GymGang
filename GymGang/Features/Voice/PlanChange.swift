import Foundation
import SwiftData

/// 用语音改长期计划：先列出改前改后，用户确认了才写进去。只改还没练的日子，正在练的这次不动。
@MainActor
struct PlanChange {
    struct Row: Hashable {
        /// 「周一 · 推日」
        var day: String
        /// 新加的没有改前，删掉的没有改后
        var before: String?
        var after: String?
    }
    fileprivate struct Edit { let day: ProgramDay, oldItems: [PlannedExercise], newItems: [PlannedExercise], oldDate: Date, newDate: Date }

    let program: String
    let rows: [Row]
    /// 要用户留意的情况
    let warnings: [String]
    fileprivate let edits: [Edit]
    /// 会影响以后多少次训练
    var count: Int { edits.count }

    /// 锁屏和 Siri 上只说一句
    var summary: String {
        rows.map { row in
            switch (row.before, row.after) {
            case let (before?, after?): "\(row.day)\(tr("：", "separator"))\(before) → \(after)"
            case let (nil, after?): "\(row.day)\(tr("：", "separator"))\(tr("加上 \(after)"))"
            case let (before?, nil): "\(row.day)\(tr("：", "separator"))\(tr("去掉 \(before)"))"
            default: row.day
            }
        }.joined(separator: tr("；", "separator"))
    }

    /// 确认之后写进计划，返回怎么撤销。等确认时计划被改过就不写，返回 nil。
    func apply(in context: ModelContext) -> (() -> Bool)? {
        guard edits.allSatisfy({ $0.day.isAvailable && $0.day.status == .pending && $0.day.items == $0.oldItems && $0.day.date == $0.oldDate }) else { return nil }
        for edit in edits { (edit.day.items, edit.day.date) = (edit.newItems, edit.newDate) }
        ProgramService.commit(context)
        let edits = edits
        return {
            guard edits.allSatisfy({ $0.day.isAvailable && $0.day.status == .pending && $0.day.items == $0.newItems && $0.day.date == $0.newDate }) else { return false }
            for edit in edits { (edit.day.items, edit.day.date) = (edit.oldItems, edit.oldDate) }
            ProgramService.commit(context)
            return true
        }
    }
}

/// 一句话里可能改好几处，依次算在一起，最后一次确认
@MainActor
struct PlanEditor {
    private let program: Program, resolver: CloudResolver, today: Date
    /// 原话，用来分清哪些数是用户说的
    private let said: String
    private let days: [ProgramDay], byKey: [String: Exercise]
    private var items: [UUID: [PlannedExercise]], dates: [UUID: Date]
    private var rows: [PlanChange.Row] = [], warnings: [String] = []

    init(_ program: Program, resolver: CloudResolver, said: String = "", today: Date = Date()) {
        (self.program, self.resolver, self.said, self.today) = (program, resolver, said, Calendar.training.startOfDay(for: today))
        let running = resolver.interpreter.workout?.programDayID
        days = program.sortedDays.filter { $0.status == .pending && $0.id != running }.sorted { ($0.date, $0.order) < ($1.date, $1.order) }
        items = Dictionary(uniqueKeysWithValues: days.map { ($0.id, $0.items) })
        dates = Dictionary(uniqueKeysWithValues: days.map { ($0.id, $0.date) })
        byKey = Dictionary(resolver.interpreter.library.map { ($0.refKey, $0) }, uniquingKeysWith: { a, _ in a })
    }

    var change: PlanChange? {
        let edits = days.compactMap { day -> PlanChange.Edit? in
            let old = day.items, new = items[day.id] ?? old, date = dates[day.id] ?? day.date
            return old == new && date == day.date ? nil : .init(day: day, oldItems: old, newItems: new, oldDate: day.date, newDate: date)
        }
        return edits.isEmpty ? nil : PlanChange(program: program.displayName, rows: rows, warnings: warnings, edits: edits)
    }

    mutating func apply(_ command: CloudCommand) throws {
        if command.kind == .planMoveDay { return try move(command) }
        let weekday = try weekday(command.day), on = weekday.map(days(on:)) ?? days
        guard !on.isEmpty else { throw VoiceError.message(tr("计划里没有以后的\(weekday.map(WeekdayText.short) ?? tr("训练"))了")) }
        let exercise = try resolver.exercise(command.exercise)
        func has(_ day: ProgramDay, _ exercise: Exercise) -> Bool { items[day.id]?.contains { $0.exerciseKey == exercise.refKey } == true }
        var with = on.filter { has($0, exercise) }
        // 周一的训练挪走了、别的又挪了过来：说的动作在挪走的那次里，就改那次。没说加几组的是想新加一个动作，按现在的周一算
        if with.isEmpty, command.kind != .planAdd || command.number > 0, let weekday { with = days(originallyOn: weekday).filter { has($0, exercise) } }

        if command.kind == .planAdd, with.isEmpty {
            // 「以后都加」没说哪天时，不能每个训练日都塞一份
            guard weekday != nil || Set(on.map(\.title)).count == 1 else { throw VoiceQuestion(text: tr("加到星期几？")) }
            let new = try updated(PlannedExercise(default: exercise), exercise, command)
            for day in on { items[day.id]!.append(new) }
            return rows.append(.init(day: title(on), before: nil, after: text(new)))
        }
        guard let first = with.first, let old = items[first.id]!.first(where: { $0.exerciseKey == exercise.refKey }) else {
            throw VoiceQuestion(text: tr("计划里没找到\(exercise.displayName)，你说的是哪个动作？"))
        }
        switch command.kind {
        case .planRemove:
            guard with.allSatisfy({ items[$0.id]!.count > 1 }) else { throw VoiceError.message(tr("那天只有这一个动作，请到计划页修改")) }
            for day in with { items[day.id]!.removeAll { $0.exerciseKey == exercise.refKey } }
            with.forEach { tidySupersets($0.id) }
            rows.append(.init(day: title(with), before: text(old), after: nil))
        case .planReplace:
            let new = try resolver.exercise(command.to)
            guard new !== exercise else { throw VoiceQuestion(text: tr("换成哪个动作？")) }
            guard !with.contains(where: { has($0, new) }) else { throw VoiceError.message(tr("那天已经有\(new.displayName)了")) }
            edit(with, exercise) { old in
                var item = old.replaced(by: PlannedExercise(default: new), from: exercise.mode, to: new.mode)
                // 沿用了原动作的休息时，和训练中换动作一样处理
                if item.restSeconds == old.restSeconds { item.restSeconds = new.rest(replacing: exercise, old.restSeconds, inSuperset: !old.supersetID.isEmpty) }
                return item
            }
            let item = items[first.id]!.first { $0.exerciseKey == new.refKey }
            // 休息也变了就写出来，让用户确认时看得到
            let showsRest = item?.restSeconds != old.restSeconds
            rows.append(.init(day: title(with), before: text(old, rest: showsRest), after: item.map { text($0, rest: showsRest) }))
        case .planAdd where command.number > 0:
            // 已经有这个动作，「加一组」是在原来的组数上加
            let all = with.map { items[$0.id]!.first { $0.exerciseKey == exercise.refKey }! }, new = try adding(to: all, exercise, command, shown: shown(with, exercise))
            if Set(all.map(\.sets)).count > 1 { warnings.append(tr("这个动作每周的安排不一样，每次都在原来的组数上加。")) }
            for (day, item) in zip(with, new) { items[day.id]![items[day.id]!.firstIndex { $0.exerciseKey == exercise.refKey }!] = item }
            rows.append(.init(day: title(with), before: text(old), after: text(new[0])))
        default:
            guard command.number > 0 || command.sets.first.map({ $0 != .init() }) == true else { throw VoiceQuestion(text: tr("要改成多少组、多少次？")) }
            // 有的周可能已经是这样，拿第一个真的会变的来说
            let all = with.flatMap { items[$0.id]!.filter { $0.exerciseKey == exercise.refKey } }
            guard let old = try all.first(where: { try updated($0, exercise, command) != $0 }) else { return }
            let new = try updated(old, exercise, command)
            if Set(all.map(\.sets)).count > 1 { warnings.append(tr("这个动作每周的安排原来不一样，说到的部分会改成一样。")) }
            for day in with { for i in items[day.id]!.indices where items[day.id]![i].exerciseKey == exercise.refKey { items[day.id]![i] = try updated(items[day.id]![i], exercise, command) } }
            rows.append(.init(day: title(with), before: text(old), after: text(new)))
        }
    }

    // MARK: - 细节

    private mutating func move(_ command: CloudCommand) throws {
        guard let from = try weekday(command.day), let to = try weekday(command.to), from != to else { throw VoiceQuestion(text: tr("从星期几挪到星期几？")) }
        let on = days.filter { weekday(of: $0) == from }
        // 一周从周一开始算
        let delta = (to + 5) % 7 - (from + 5) % 7
        let moved = on.filter { PlanSchedule.shift(dates[$0.id]!, days: delta) >= today }
        guard !moved.isEmpty else { throw VoiceError.message(tr("计划里没有以后的\(WeekdayText.short(from))了")) }
        let rest = Set(days.filter { day in !moved.contains { $0 === day } }.compactMap { dates[$0.id] })
        for day in moved { dates[day.id] = PlanSchedule.shift(dates[day.id]!, days: delta) }
        if moved.count < on.count { warnings.append(tr("这周的已经来不及挪，从下周开始。")) }
        if moved.contains(where: { rest.contains(dates[$0.id]!) }) { warnings.append(tr("\(WeekdayText.short(to))原来也有训练，那天会有两次。")) }
        rows.append(.init(day: names(moved), before: WeekdayText.short(from), after: WeekdayText.short(to)))
    }

    private mutating func edit(_ days: [ProgramDay], _ exercise: Exercise, _ change: (PlannedExercise) -> PlannedExercise) {
        for day in days { items[day.id] = items[day.id]!.map { $0.exerciseKey == exercise.refKey ? change($0) : $0 } }
    }

    private mutating func tidySupersets(_ id: UUID) {
        for (i, group) in Supersets.normalized(items[id]!.map(\.supersetID)).enumerated() where items[id]![i].supersetID != group { items[id]![i].supersetID = group }
    }

    /// 只改说到的，热身组不动
    private func updated(_ item: PlannedExercise, _ exercise: Exercise, _ command: CloudCommand) throws -> PlannedExercise {
        var item = item
        if let sets = try resolver.count(command.number, 1...20) { item.workSets = sets }
        guard let row = command.sets.first else { return item }
        let said = try resolver.values(row, base: .init(), mode: exercise.mode, context: VoiceInterpreter.context(for: exercise))
        if row.weight >= 0 { item.weightKg = said.weightKg }
        if said.reps > 0 { item.reps = said.reps }
        if said.durationSeconds > 0 { item.durationSeconds = said.durationSeconds }
        if said.distanceMeters > 0 { item.distanceMeters = said.distanceMeters }
        return item
    }

    /// 多做几组，原来的组和其他设置不变
    private func adding(to all: [PlannedExercise], _ exercise: Exercise, _ command: CloudCommand, shown: [PlannedExercise]) throws -> [PlannedExercise] {
        guard let count = try resolver.count(command.number, 1...20), all.allSatisfy({ $0.workSets + count <= 20 }) else { throw VoiceQuestion(text: tr("数字好像不对，再说一次？")) }
        let row = command.sets.first ?? .init(), numbers = SpokenSetParser.numbers(said)
        let values = try resolver.values(row, base: .init(), mode: exercise.mode, context: VoiceInterpreter.context(for: exercise))
        // 模型常把它看到的数值也填上。和那些不同，或者原话里有这个数，才是用户说的。说到的只用在新加的组上。
        func isSaid(_ value: Double, _ spoken: Double..., now: (PlannedExercise) -> Double) -> Bool {
            value > 0 && (!shown.contains { abs(now($0) - value) < 0.1 } || numbers.contains { n in spoken.contains { abs($0 - n) < 0.01 } })
        }
        let weight = isSaid(values.weightKg, row.weight) { $0.weightKg }, reps = isSaid(Double(values.reps), row.reps) { Double($0.reps) }
        let time = isSaid(Double(values.durationSeconds), row.seconds, row.seconds / 60) { Double($0.durationSeconds) }, distance = isSaid(values.distanceMeters, row.meters, row.meters / 1000) { $0.distanceMeters }
        return all.map { item in
            var item = item
            item.workSets += count
            for i in item.sets.indices.suffix(count) {
                if weight { item.sets[i].weightKg = values.weightKg }
                if reps { item.sets[i].reps = values.reps }
                if time { item.sets[i].durationSeconds = values.durationSeconds }
                if distance { item.sets[i].distanceMeters = values.distanceMeters }
            }
            return item
        }
    }
    /// 模型看到的安排：每个训练日只给它看第一次。这句话前面刚改过的也算。
    private func shown(_ days: [ProgramDay], _ exercise: Exercise) -> [PlannedExercise] {
        var seen: Set<String> = []
        return days.filter { seen.insert(CloudPrompt.weekday($0.date) + $0.title).inserted }.flatMap { day in
            [day.items, items[day.id] ?? []].compactMap { $0.first { $0.exerciseKey == exercise.refKey } }
        }
    }

    /// 说的「周一」是哪几次。前面刚把周一挪走、那天空了，或者只剩来不及挪的，指的就还是原来周一的训练。
    private func days(on weekday: Int) -> [ProgramDay] {
        let now = days.filter { self.weekday(of: $0) == weekday }, original = days(originallyOn: weekday)
        return now.allSatisfy { day in original.contains { $0 === day } } ? original : now
    }
    private func days(originallyOn weekday: Int) -> [ProgramDay] { days.filter { Calendar.training.component(.weekday, from: $0.date) == weekday } }
    private func weekday(of day: ProgramDay) -> Int { Calendar.training.component(.weekday, from: dates[day.id] ?? day.date) }

    /// nil 表示所有天
    private func weekday(_ name: String) throws -> Int? {
        if name.isEmpty || name == "全部" { return nil }   // l10n: 模型的回答，不是界面文字
        guard let i = CloudPrompt.weekdays.firstIndex(of: name) else { throw VoiceQuestion(text: tr("是星期几？")) }
        return i + 1
    }

    /// 「周一 · 推日」；不止一个星期几时只说训练日的名字
    private func title(_ days: [ProgramDay]) -> String {
        let weekdays = Set(days.map(weekday(of:)))
        guard weekdays.count == 1, let weekday = weekdays.first else { return names(days) }
        return "\(WeekdayText.short(weekday)) · \(names(days))"
    }
    private func names(_ days: [ProgramDay]) -> String {
        var seen: Set<String> = []
        let names = days.map(\.displayTitle).filter { seen.insert($0).inserted }
        return names.prefix(3).joined(separator: " / ") + (names.count > 3 ? "…" : "")
    }
    private func text(_ item: PlannedExercise, rest: Bool = false) -> String {
        let exercise = byKey[item.exerciseKey]
        return "\(exercise?.displayName ?? "") \(item.summary(mode: exercise?.mode ?? .weightReps, unit: resolver.unit, rest: rest))"
    }
}
