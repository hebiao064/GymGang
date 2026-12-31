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
        /// 同一处改动，后面几周的安排不一样，另写一行
        var isLaterWeek = false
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
        rows.filter { !$0.isLaterWeek }.map { row in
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
    /// 原话，按说到的动作分段，用来分清哪些数是用户说的
    private let segments: [(exercise: Exercise?, text: String)]
    private let days: [ProgramDay], byKey: [String: Exercise]
    private var items: [UUID: [PlannedExercise]], dates: [UUID: Date]
    private var rows: [PlanChange.Row] = [], warnings: [String] = []

    init(_ program: Program, resolver: CloudResolver, said: String = "", today: Date = Date()) {
        (self.program, self.resolver, self.today) = (program, resolver, Calendar.training.startOfDay(for: today))
        segments = Self.segments(said, resolver.interpreter)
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
        return edits.isEmpty ? nil : PlanChange(program: program.displayName, rows: rows, warnings: warnings + crowded, edits: edits)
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
            edit(with, exercise) { $0.replacing(exercise, with: new) }
            let item = items[first.id]!.first { $0.exerciseKey == new.refKey }
            // 休息也变了就写出来，让用户确认时看得到
            let showsRest = item?.restSeconds != old.restSeconds
            rows.append(.init(day: title(with), before: text(old, rest: showsRest), after: item.map { text($0, rest: showsRest) }))
        default:
            guard command.number > 0 || command.sets.first.map({ $0 != .init() }) == true else { throw VoiceQuestion(text: tr("要改成多少组、多少次？")) }
            let numbers = numbers(about: exercise), all = with.map { day in items[day.id]!.first { $0.exerciseKey == exercise.refKey }! }
            // 已经有这个动作，「加一组」是在原来的组数上加。模型常把它写成改后一共几组，以原话为准
            let shown = shown(with, exercise), count = try resolver.count(command.number, 1...20), said = numbers.mine.extraSets
            let isTotal = said.map { said in shown.contains { $0.workSets + said == count } } == true
            let extra = isTotal || count == nil || count == said ? said : command.kind == .planAdd ? count : nil
            let change = try changing(shown, exercise, command, numbers, extra: extra), new = all.map(change)
            guard all.allSatisfy({ extra == nil || $0.workSets + extra! <= 20 }) else { throw VoiceQuestion(text: tr("数字好像不对，再说一次？")) }
            if Set(all.map(\.sets)).count > 1 {
                if extra != nil { warnings.append(tr("这个动作每周的安排不一样，每次都在原来的组数上加。")) }
                else if Set(new.map(\.sets)).count < Set(all.map(\.sets)).count { warnings.append(tr("这个动作每周的安排原来不一样，说到的部分会改成一样。")) }
            }
            // 同一天排了两次的，改数值两处都改，加组只加在第一处
            if extra == nil { edit(with, exercise, change) } else { for (day, item) in zip(with, new) { items[day.id]![items[day.id]!.firstIndex { $0.exerciseKey == exercise.refKey }!] = item } }
            report(with, all, new)
        }
    }

    // MARK: - 细节

    private mutating func move(_ command: CloudCommand) throws {
        guard let from = try weekday(command.day), let to = try weekday(command.to), from != to else { throw VoiceQuestion(text: tr("从星期几挪到星期几？")) }
        // 「周二和周四对调」分两步：第二步挪的是原来就在周四的，不是刚挪过来的。都挪过了才算借来放一下的那次
        let here = days.filter { weekday(of: $0) == from }, still = here.filter { dates[$0.id] == $0.date }, on = still.isEmpty ? here : still
        // 一周从周一开始算
        let delta = (to + 5) % 7 - (from + 5) % 7
        let moved = on.filter { PlanSchedule.shift(dates[$0.id]!, days: delta) >= today }
        guard !moved.isEmpty else { throw VoiceError.message(tr("计划里没有以后的\(WeekdayText.short(from))了")) }
        for day in moved { dates[day.id] = PlanSchedule.shift(dates[day.id]!, days: delta) }
        if moved.count < on.count { warnings.append(tr("这周的已经来不及挪，从下周开始。")) }
        rows.append(.init(day: names(moved), before: WeekdayText.short(from), after: WeekdayText.short(to)))
    }

    /// 全部挪完以后，原来不在一起的训练凑到了同一天
    private var crowded: [String] {
        let together = Dictionary(grouping: days) { dates[$0.id] ?? $0.date }.values.filter { Set($0.map(\.date)).count > 1 }
        return Set(together.map { weekday(of: $0[0]) }).sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { tr("\(WeekdayText.short($0))会有两次训练。") }
    }

    private mutating func edit(_ days: [ProgramDay], _ exercise: Exercise, _ change: (PlannedExercise) -> PlannedExercise) {
        for day in days { items[day.id] = items[day.id]!.map { $0.exerciseKey == exercise.refKey ? change($0) : $0 } }
    }

    private mutating func tidySupersets(_ id: UUID) {
        for (i, group) in Supersets.normalized(items[id]!.map(\.supersetID)).enumerated() where items[id]![i].supersetID != group { items[id]![i].supersetID = group }
    }

    /// 改前改后。有的周已经是这样就不写；各周不一样时分开写，看得出每周会变成什么样
    private mutating func report(_ days: [ProgramDay], _ old: [PlannedExercise], _ new: [PlannedExercise]) {
        var groups: [(before: String, after: String, days: [ProgramDay])] = []
        for (day, (old, new)) in zip(days, zip(old, new)) where old != new {
            let (before, after) = (text(old), text(new))
            if let i = groups.firstIndex(where: { $0.before == before && $0.after == after }) { groups[i].days.append(day) } else { groups.append((before, after, [day])) }
        }
        for (i, group) in groups.enumerated() {
            rows.append(.init(day: title(days) + (groups.count > 1 ? " · " + weeks(group.days.map(\.week)) : ""), before: group.before, after: group.after, isLaterWeek: i > 0))
        }
    }
    /// 「第 1–3、5 周」
    private func weeks(_ weeks: [Int]) -> String {
        var ranges: [ClosedRange<Int>] = []
        for week in Set(weeks).sorted() { if let last = ranges.last, last.upperBound + 1 == week { ranges[ranges.count - 1] = last.lowerBound...week } else { ranges.append(week...week) } }
        return tr("第 \(ranges.map { $0.count > 1 ? "\($0.lowerBound)–\($0.upperBound)" : "\($0.lowerBound)" }.joined(separator: tr("、"))) 周")
    }

    /// 新加进计划的动作：说到的照说的，热身组不动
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

    /// 怎么改计划里已有的动作。每周、每组不一样的地方，没说到的都留着。
    /// extra：在原来的基础上加几组；没有就按模型给的总组数
    private func changing(_ shown: [PlannedExercise], _ exercise: Exercise, _ command: CloudCommand, _ numbers: (mine: SpokenSetParser.SaidNumbers, others: [SpokenSetParser.Number], isSame: Bool), extra: Int?) throws -> (PlannedExercise) -> PlannedExercise {
        let row = command.sets.first ?? .init(), total = extra == nil ? try resolver.count(command.number, 1...20) : nil
        let values = try resolver.values(row, base: .init(), mode: exercise.mode, context: VoiceInterpreter.context(for: exercise))
        enum Scope { case all, added, no }
        // 模型常把它看到的数值也填上。原话里有这个数，或者和看到的不同，才是用户说的。
        // 单位要对得上：12 个只能是次数。别的动作的数不算，除非说了「也一样」
        func scope(_ value: Double, _ spoken: [Double], _ unit: SpokenSetParser.Unit, now: (PlannedSet) -> Double) -> Scope {
            func has(_ list: [SpokenSetParser.Number]) -> Bool { list.contains { n in (n.unit ?? unit) == unit && spoken.contains { abs($0 - n.value) < 0.01 } } }
            guard value > 0 else { return .no }
            // 只说了加几组，整句没有别的数：模型填的是从别处抄来的，照原来的最后一组加
            if extra != nil, !segments.isEmpty, numbers.mine.all.isEmpty, numbers.mine.added.isEmpty, numbers.others.isEmpty { return .no }
            if has(numbers.mine.added) { return .added }
            if has(numbers.mine.all) { return .all }
            if shown.contains(where: { $0.sets.contains { $0.kind != .warmup && abs(now($0) - value) < 0.1 } }) || has(numbers.others) && !numbers.isSame { return .no }
            return extra == nil ? .all : .added
        }
        let weight: Scope = row.weight == 0 ? .all : scope(values.weightKg, [row.weight], .weight) { $0.weightKg }
        let reps = scope(Double(values.reps), [row.reps], .reps) { Double($0.reps) }
        let time = scope(Double(values.durationSeconds), [row.seconds, row.seconds / 60], .time) { Double($0.durationSeconds) }
        let distance = scope(values.distanceMeters, [row.meters, row.meters / 1000], .distance) { $0.distanceMeters }
        return { item in
            var item = item
            if let total { item.workSets = total }
            if let extra { item.workSets += extra }
            for i in item.sets.indices where item.sets[i].kind != .warmup {
                let isNew = i >= item.sets.count - (extra ?? 0)
                func applies(_ scope: Scope) -> Bool { scope == .all || scope == .added && isNew }
                if applies(weight) { item.sets[i].weightKg = values.weightKg }
                if applies(reps) { item.sets[i].reps = values.reps }
                if applies(time) { item.sets[i].durationSeconds = values.durationSeconds }
                if applies(distance) { item.sets[i].distanceMeters = values.distanceMeters }
            }
            return item
        }
    }

    /// 说到这个动作的那几段里的数，和说别的动作的数。没提到它的名字时看整句
    private func numbers(about exercise: Exercise) -> (mine: SpokenSetParser.SaidNumbers, others: [SpokenSetParser.Number], isSame: Bool) {
        var mine = segments.filter { $0.exercise === exercise }
        // 只说了「夹胸」，模型认成了绳索夹胸
        if mine.isEmpty { mine = segments.filter { segment in segment.exercise.map { e in exercise.spokenNames.contains { name in e.spokenNames.contains { ExerciseNames.extra(name, in: $0) != nil || ExerciseNames.extra($0, in: name) != nil } } } ?? false } }
        let isNamed = !mine.isEmpty
        if !isNamed { mine = segments }
        let others = isNamed ? segments.filter { segment in !mine.contains { $0.text == segment.text } }.flatMap { let said = SpokenSetParser.saidNumbers($0.text); return said.all + said.added } : []
        let text = mine.map(\.text).joined(separator: ", ")
        return (SpokenSetParser.saidNumbers(text), others, text.range(of: #"也|一样|相同|\bsame\b|\btoo\b|\bas well\b"#, options: [.regularExpression, .caseInsensitive]) != nil)   // l10n: 要听懂的说法
    }

    /// 把一句话按说到的动作分段：「卧推改成 30 公斤 12 个，绳索夹胸加一组」分成两段。没提到动作的半句跟着前面那个
    private static func segments(_ said: String, _ interpreter: VoiceInterpreter) -> [(exercise: Exercise?, text: String)] {
        var result: [(exercise: Exercise?, text: String)] = []
        func add(_ exercise: Exercise?, _ text: String) {
            if let last = result.last, exercise == nil || last.exercise == nil || last.exercise === exercise { result[result.count - 1] = (exercise ?? last.exercise, last.text + ", " + text) } else { result.append((exercise, text)) }
        }
        for clause in said.split(whereSeparator: { "，。；、,;/\n".contains($0) }).map(String.init) {   // l10n: 断句用的标点
            var masked = clause, found: [(at: Int, exercise: Exercise)] = []
            for _ in 0..<6 {
                guard let mention = interpreter.mention(in: masked), let exercise = mention.exercise ?? mention.entry?.exercise, let range = masked.range(of: mention.said) else { break }
                found.append((masked.distance(from: masked.startIndex, to: range.lowerBound), exercise))
                masked.replaceSubrange(range, with: String(repeating: " ", count: mention.said.count))
            }
            found.sort { $0.at < $1.at }
            // 名字前面的话归第一个动作：「加一组卧推」
            if found.isEmpty { add(nil, clause) }
            for (i, one) in found.enumerated() {
                let start = i == 0 ? 0 : one.at, end = i + 1 < found.count ? found[i + 1].at : clause.count
                add(one.exercise, String(clause.dropFirst(start).prefix(end - start)))
            }
        }
        return result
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
        let mode = exercise?.mode ?? .weightReps, name = exercise?.displayName ?? ""
        // 各组不一样时一组一组写
        guard let sets = item.setsText(mode: mode, unit: resolver.unit) else { return "\(name) \(item.summary(mode: mode, unit: resolver.unit, rest: rest))" }
        return "\(name) \(item.countText(rest: rest)) · \(sets)"
    }
}
