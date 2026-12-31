import Foundation

/// 云端模型给出的一个操作。字段是 CloudPrompt.schema 规定的；用不到的是空字符串、空数组或 -1。
struct CloudCommand: Decodable, Equatable {
    enum Kind: String, Decodable, CaseIterable {
        case log, correct, add, addSets, replace, remove, setRest, extendRest, skipRest, undo, finish, history
        case planReplace = "plan.replace", planSet = "plan.set", planAdd = "plan.add", planRemove = "plan.remove", planMoveDay = "plan.moveDay"
        case ask
        var changesPlan: Bool { rawValue.hasPrefix("plan.") }
    }
    struct Row: Decodable, Equatable {
        var weight = -1.0, unit = "none", perSide = false, reps = -1.0, seconds = -1.0, meters = -1.0
    }
    var kind: Kind
    var exercise = "", to = "", day = ""
    var sets: [Row] = []
    var number = -1.0
    var note = ""

    private enum CodingKeys: String, CodingKey { case kind = "do", exercise, to, day, sets, number, note }
}

struct CloudAnswer: Decodable { var actions: [CloudCommand] }

/// 没把握时要问用户的话
struct VoiceQuestion: Error { var text: String }

/// 把云端的回答变成 App 的动作。模型只说做什么，数值是否合理、动作在不在都在这里核对。
@MainActor
struct CloudResolver {
    let interpreter: VoiceInterpreter
    let unit: WeightUnit
    /// 原话。没说要加，就不能当成要加
    var said = ""

    private var entries: [WorkoutEntry] { interpreter.workout?.sortedEntries ?? [] }

    func action(_ command: CloudCommand) throws -> VoiceAction {
        switch command.kind {
        case .log:
            guard !command.exercise.isEmpty else { return .log(try result(command, for: try current()), try current()) }
            let exercise = try exercise(command.exercise)
            guard let entry = entry(exercise) else { return .logNew(try result(command, mode: exercise.mode, context: VoiceInterpreter.context(for: exercise), planned: []), exercise) }
            return .log(try result(command, for: entry), entry)

        case .correct:
            // 点了名却没练的要问清楚，不能当成没点名去改刚做完的那一组
            let named = command.exercise.isEmpty ? nil : try existing(command.exercise)
            // 刚填好的那组还没做，「不对，应该是 75」改的是它
            if let set = interpreter.fixesFilled(said, named), let entry = set.entry {
                let values = try values(command.sets.first ?? .init(), base: set.values, mode: entry.mode, context: SpokenSetWriter.context(for: entry))
                guard values != set.values || SpokenDone.says(said) else { throw VoiceQuestion(text: tr("改成多少重量、多少次？")) }
                return .log(.init(sets: [values]), entry)
            }
            guard let set = interpreter.lastDone(named), let entry = set.entry else { throw VoiceError.nothingDone }
            var values = try values(command.sets.first ?? .init(), base: set.values, mode: entry.mode, context: SpokenSetWriter.context(for: entry))
            if (1...10).contains(command.number) { values.rpe = command.number }
            guard values != set.values else { throw VoiceQuestion(text: tr("改成多少重量、多少次？")) }
            return .correct(values, set)

        case .add:
            let exercise = try exercise(command.exercise), count = try count(command.number, 1...20)
            if let entry = entry(exercise) {
                // 「深蹲 3 组 10 个 35 磅」没说要加：填进这个动作还没做的组
                if !interpreter.logsRightAway, !interpreter.saysAdd(said), let row = command.sets.first, row != .init() {
                    var each = command
                    each.sets = Array(repeating: row, count: count ?? 1)
                    each.number = -1
                    return .log(try result(each, for: entry), entry)
                }
                guard let count else { throw VoiceQuestion(text: tr("训练里已经有\(exercise.displayName)了，要再加几组？")) }
                return .addSets(count, entry)
            }
            guard count != nil || command.sets.first.map({ $0 != .init() }) == true else { return .add(exercise, plan: [], startsNow: false, isGuess: false) }
            let context = VoiceInterpreter.context(for: exercise)
            let one = try values(command.sets.first ?? .init(), base: context.planned ?? .init(), mode: exercise.mode, context: context)
            return .add(exercise, plan: Array(repeating: one, count: count ?? interpreter.defaultSets(exercise)), startsNow: false, isGuess: false)

        case .addSets:
            let count = try count(command.number, 1...10) ?? 1
            guard !command.exercise.isEmpty else { return .addSets(count, try current()) }
            let exercise = try exercise(command.exercise)
            return entry(exercise).map { .addSets(count, $0) } ?? .add(exercise, plan: Array(repeating: VoiceInterpreter.context(for: exercise).planned ?? .init(), count: count), startsNow: false, isGuess: false)

        case .replace:
            let old = try existing(command.exercise), new = try exercise(command.to)
            guard old.exercise !== new else { throw VoiceQuestion(text: tr("换成哪个动作？")) }
            return .replace(old, new)

        case .remove: return .remove(try existing(command.exercise))
        case .setRest:
            guard let seconds = try count(command.number, 5...1800) else { throw VoiceQuestion(text: tr("每组休息多久？")) }
            return .setRest(seconds, try existing(command.exercise))
        case .extendRest: return .extendRest(try count(command.number, 5...1800) ?? 30)
        case .skipRest: return .skipRest
        case .undo: return .undo
        case .finish: return .finishWorkout
        case .history:
            guard let exercise = try command.exercise.isEmpty ? current().exercise : exercise(command.exercise) else { throw VoiceError.changed }
            return .history(exercise, best: command.note == "best")
        case .ask: throw VoiceQuestion(text: command.note)
        case .planReplace, .planSet, .planAdd, .planRemove, .planMoveDay: throw VoiceError.changed
        }
    }

    // MARK: - 哪个动作

    /// 答案里写的是动作清单里的名字；写得不完全一样时找最接近的
    func exercise(_ name: String) throws -> Exercise {
        guard !name.isEmpty else { throw VoiceQuestion(text: tr("是哪个动作？")) }
        let key = name.lowercased()
        func isNamed(_ exercise: Exercise) -> Bool { exercise.name.lowercased() == key || exercise.displayName.lowercased() == key }
        if let exercise = entries.compactMap(\.exercise).first(where: isNamed) ?? interpreter.library.first(where: isNamed) { return exercise }
        if let near = interpreter.exerciseNamed(name), !near.isGuess { return near.exercise }
        throw VoiceQuestion(text: tr("没找到「\(name)」，换个叫法再说一次？"))
    }
    private func current() throws -> WorkoutEntry {
        guard let current = interpreter.current else { throw VoiceError.noExercise }
        return current
    }
    /// 训练里有两个一样的动作时，先算正在做的
    private func entry(_ exercise: Exercise) -> WorkoutEntry? {
        if let current = interpreter.current, current.exercise === exercise { return current }
        let same = entries.filter { $0.exercise === exercise }
        return same.first { ($0.sets ?? []).contains { !$0.isCompleted } } ?? same.first
    }
    private func existing(_ name: String) throws -> WorkoutEntry {
        guard !name.isEmpty else { return try current() }
        let exercise = try exercise(name)
        guard let entry = entry(exercise) else { throw VoiceQuestion(text: tr("这次训练里没有\(exercise.displayName)，你说的是哪个动作？")) }
        return entry
    }

    // MARK: - 数值

    /// 没说是 -1；说了但不合理就再问一次
    func count(_ number: Double, _ range: ClosedRange<Int>) throws -> Int? {
        guard number > 0 else { return nil }
        guard let value = Int(exactly: number.rounded()), range.contains(value) else { throw VoiceQuestion(text: tr("数字好像不对，再说一次？")) }
        return value
    }

    private func result(_ command: CloudCommand, for entry: WorkoutEntry) throws -> SpokenSetParser.Result {
        try result(command, mode: entry.mode, context: SpokenSetWriter.context(for: entry), planned: entry.sortedSets.filter { !$0.isCompleted }.map(\.values))
    }

    /// 没说的重量和次数：先看这句话里前一组说的，再看这一组计划的
    private func result(_ command: CloudCommand, mode: TrackingMode, context: SpokenSetParser.Context, planned: [SetValues]) throws -> SpokenSetParser.Result {
        guard (1...20).contains(command.sets.count) else { throw VoiceQuestion(text: tr("这组做了多少？")) }
        var sets: [SetValues] = [], saidWeight: Double?
        for (i, row) in command.sets.enumerated() {
            var base = i < planned.count ? planned[i] : planned.last ?? context.last ?? context.planned ?? .init()
            base.rpe = 0
            if let saidWeight { base.weightKg = saidWeight }
            var values = try values(row, base: base, mode: mode, context: context)
            if row.weight >= 0 { saidWeight = values.weightKg }
            if (1...10).contains(command.number) { values.rpe = command.number }
            guard values.isFilled(mode) else { throw VoiceQuestion(text: tr("这组做了多少？")) }
            sets.append(values)
        }
        return .init(sets: sets, kind: SetKind(rawValue: command.note))
    }

    func values(_ row: CloudCommand.Row, base: SetValues, mode: TrackingMode, context: SpokenSetParser.Context) throws -> SetValues {
        var values = base
        if row.weight >= 0 { values.weightKg = try kg(row, context) }
        if let reps = try count(row.reps, 1...1000), mode.usesReps { values.reps = reps }
        if !mode.usesReps {
            if let seconds = try count(row.seconds, 1...86400) { values.durationSeconds = seconds }
            if row.meters > 0 { values.distanceMeters = min(row.meters, 1_000_000) }
        }
        return values
    }

    func kg(_ row: CloudCommand.Row, _ context: SpokenSetParser.Context) throws -> Double {
        let said: WeightUnit = switch row.unit {
        case "kg": .kg
        case "lb": .lb
        case "jin": .jin
        default: unit
        }
        var kg = said.toKg(row.weight)
        if row.perSide, !context.isHandheld { kg = kg * 2 + context.barKg }
        guard (0...1000).contains(kg) else { throw VoiceQuestion(text: tr("数字好像不对，再说一次？")) }
        return kg
    }
}
