import Foundation

/// 发给云端模型的全部内容。只有这些：说的话、正在练的训练、长期计划、动作名单。没有录音、身体数据、姓名和账号。
/// 改了说明要重新测一遍准确率。l10n: 给模型看的，不是界面文字
struct CloudPrompt {
    /// 每次都一样，放在前面才能走缓存
    var system: String
    var user: String

    /// 反问之后，把上一句和问题一起带上
    struct Earlier { var said: String, question: String }

    @MainActor
    init(_ text: String, earlier: Earlier? = nil, interpreter: VoiceInterpreter, program: Program?, rest: RestTimer.Rest?, unit: WeightUnit, now: Date = Date()) {
        system = Self.rules + "\n\n" + Self.catalog(interpreter.library)
        user = Self.state(interpreter, program: program, rest: rest, unit: unit, now: now) + "\n\n"
        if let earlier { user += "用户刚才说：\(earlier.said)\n你问了：\(earlier.question)\n现在用户回答，请把两句话合起来理解。\n" }
        user += "用户说：" + String(text.prefix(500))
    }

    // MARK: - 说明

    static let rules = """
        你是健身 App 的语音助手。用户在训练中说了一句话，由语音识别转成文字，可能有错字、同音字、缺标点，或把数字写错（例如写成时间）。把它变成 App 要执行的操作，按说话顺序全部列出。

        规则：
        - 只做用户明确要求的事。和别人聊天、自言自语、说别人的成绩、说愿望、说了又收回的，都不执行：actions 为空。
        - 缺少必要信息，或有两种以上合理理解且后果不同，就只返回一个 ask，不要猜。
        - 改长期计划用 plan.* 操作；改今天的训练用不带 plan 的操作。没提到计划、以后、星期几或训练日名字的，都是改今天的训练，直接做，不要问；说了「今天」的也是。只有原话表明是长期或计划里的改动才用 plan.*。只有一种情况要问是只改今天还是以后都改：用星期几或训练日名字来说，那天正好是今天，又没说「今天」「以后」「计划」这类话。
        - log 是已经做完的组；add 是要加进今天训练但还没做的动作。
        - 动作名只能用清单里「=」前面的名字。用户没说动作时，指当前动作。
        - 重量照用户说的数字和单位填，不要自己换算：unit 是 kg、lb 或 jin（斤），没说单位填 none；说的是每边挂多少片时 perSide 为 true，weight 填一边的合计。没说重量就填 -1，由 App 补上。
        - correct 改的是最近做完的那组，只填要改的，其余填 -1。
        - 没说的字段：数字填 -1，unit 填 none。时间换算成秒。day 填 周一 到 周日，对所有天生效填 全部。

        每个操作都有这些字段，用不到的填空字符串、空数组或 -1：
        - exercise：动作；replace 和 plan.replace 时是被换掉的动作。
        - to：replace 和 plan.replace 时是换成的动作；plan.moveDay 时是挪到哪天。
        - day：plan.* 时是哪天；plan.moveDay 时是原来哪天。
        - sets：log 时每做完一组写一项；correct、add、plan.set、plan.add 时最多写一项，放重量和次数。计时动作填 seconds，有氧填 seconds 和 meters，其他动作这两项填 -1。
        - number：add、plan.set、plan.add 时是组数；addSets 时是加几组；setRest、extendRest 时是秒数；log 时是 RPE。
        - note：log 时是 warmup、failure、drop 或空；history 时是 last 或 best；ask 时是要问的话，用用户说的语言，一句话问清楚。
        """

    /// 顺序固定：换了顺序就走不了缓存，也会让模型写字段的先后变掉
    static let schema: String = {
        let kinds = CloudCommand.Kind.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
        let row = #"{"type":"object","properties":{"weight":{"type":"number"},"unit":{"type":"string","enum":["kg","lb","jin","none"]},"perSide":{"type":"boolean"},"reps":{"type":"integer"},"seconds":{"type":"integer"},"meters":{"type":"number"}},"required":["weight","unit","perSide","reps","seconds","meters"],"additionalProperties":false}"#
        return #"{"type":"object","properties":{"actions":{"type":"array","items":{"type":"object","properties":{"do":{"type":"string","enum":["# + kinds
            + #"]},"exercise":{"type":"string"},"to":{"type":"string"},"day":{"type":"string"},"sets":{"type":"array","items":"# + row
            + #"},"number":{"type":"number"},"note":{"type":"string"}},"required":["do","exercise","to","day","sets","number","note"],"additionalProperties":false}}},"required":["actions"],"additionalProperties":false}"#
    }()

    @MainActor private static func catalog(_ library: [Exercise]) -> String {
        let order = Dictionary(uniqueKeysWithValues: ExerciseCatalog.items.enumerated().map { ($1.key, $0) })
        let sorted = library.sorted { (order[$0.seedKey] ?? .max, $0.name) < (order[$1.seedKey] ?? .max, $1.name) }
        return "动作清单（名字 = 英文名）：\n" + sorted.map { e in e.isCustom ? e.name : "\(e.name) = \(AppLanguage.english[e.name] ?? e.name)" }.joined(separator: "\n")
    }

    // MARK: - 现在练到哪了

    static let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    static func weekday(_ date: Date) -> String { weekdays[Calendar.training.component(.weekday, from: date) - 1] }

    @MainActor private static func state(_ interpreter: VoiceInterpreter, program: Program?, rest: RestTimer.Rest?, unit: WeightUnit, now: Date) -> String {
        let unitName = switch unit {
        case .kg: "kg"
        case .lb: "lb"
        case .jin: "jin（斤）"
        }
        let bar = unit.number(BarWeight.current(for: .barbell, unit: unit))
        var lines = ["今天是\(weekday(now))。单位 \(unitName)。杠铃杆 \(bar) \(unitName)。哑铃重量按单只算。", "正在练「\(interpreter.workout?.name ?? "")」："]
        for (i, entry) in (interpreter.workout?.sortedEntries ?? []).enumerated() {
            let sets = entry.sortedSets, done = sets.filter(\.isCompleted), planned = sets.filter { !$0.isCompleted }
            func text(_ sets: [SetEntry]) -> [String] { sets.map { value($0.values, entry.mode, unit) } }
            var line = "\(i + 1). \(entry.exercise?.name ?? entry.exerciseName)：\(sets.count) 组"
            if !planned.isEmpty {
                let all = text(planned)
                line += "，计划 " + (Set(all).count == 1 ? all[0] : all.joined(separator: "、"))
            }
            if !done.isEmpty { line += "；已完成 \(done.count) 组（\(text(done).joined(separator: "、"))）" }
            line += "；每组休息 \(entry.restSeconds) 秒"
            if entry === interpreter.current {
                if let rest { line += "，正在休息" + (rest.isCountUp ? "" : "，还剩 \(max(0, Int(rest.end.timeIntervalSince(now)))) 秒") }
                line += " ← 当前动作"
            }
            lines.append(line)
        }
        lines.append(plan(program, running: interpreter.workout?.programDayID, byKey: Dictionary(interpreter.library.map { ($0.refKey, $0) }, uniquingKeysWith: { a, _ in a }), unit: unit))
        return lines.joined(separator: "\n")
    }

    @MainActor private static func plan(_ program: Program?, running: UUID?, byKey: [String: Exercise], unit: WeightUnit) -> String {
        guard let program else { return "没有启用长期计划。" }
        var seen: Set<String> = [], lines = ["长期计划「\(program.name)」："]
        for day in program.sortedDays.sorted(by: { $0.date < $1.date }) where day.status == .pending && day.id != running {
            let head = "\(weekday(day.date)) \(day.title)"
            guard seen.insert(head).inserted else { continue }
            lines.append("\(head)：" + day.items.map { item in
                let exercise = byKey[item.exerciseKey], mode = exercise?.mode ?? .weightReps
                let one = value(SetValues(weightKg: item.weightKg, reps: item.reps, durationSeconds: item.durationSeconds, distanceMeters: item.distanceMeters), mode, unit)
                return "\(exercise?.name ?? item.exerciseKey) \(item.workSets) 组 \(one)"
            }.joined(separator: "、"))
        }
        return lines.count == 1 ? "长期计划「\(program.name)」已经全部练完。" : lines.joined(separator: "\n")
    }

    /// 60×10；没定重量时只写次数
    private static func value(_ set: SetValues, _ mode: TrackingMode, _ unit: WeightUnit) -> String {
        let weight = unit.number(set.weightKg)
        switch mode {
        case .weightReps: return set.weightKg > 0 ? "\(weight)×\(set.reps)" : "\(set.reps) 次"
        case .bodyweight: return set.weightKg > 0 ? "负重 \(weight)×\(set.reps)" : "自重×\(set.reps)"
        case .assisted: return "辅助 \(weight)×\(set.reps)"
        case .duration: return "\(set.durationSeconds) 秒" + (set.weightKg > 0 ? " 负重 \(weight)" : "")
        case .cardio: return "\(set.durationSeconds) 秒 \(Int(set.distanceMeters)) 米"
        }
    }
}
