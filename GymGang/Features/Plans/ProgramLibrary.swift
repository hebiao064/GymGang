import Foundation

/// 内置计划。计划内容在 ProgramLibraryData.swift。
struct PlanTemplate: Identifiable, Hashable {
    enum Category: String, CaseIterable, Identifiable {
        case muscleMale, muscleFemale, fatLoss, focus, strength, beginner
        var id: String { rawValue }
        var title: String {
            switch self {
            case .muscleMale: tr("增肌·男")
            case .muscleFemale: tr("增肌·女")
            case .fatLoss: tr("减脂塑形")
            case .focus: tr("部位专攻")
            case .strength: tr("力量")
            case .beginner: tr("新手")
            }
        }
    }
    enum Level: Int, CaseIterable, Identifiable {
        case beginner, intermediate, advanced
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .beginner: tr("新手")
            case .intermediate: tr("进阶")
            case .advanced: tr("高阶")
            }
        }
    }

    let key: String
    let name: String
    /// 卡片上的大字
    let glyph: String
    let tagline: String
    let categories: [Category]
    let level: Level
    let weeks: Int
    let days: [PlanDay]
    let equipment: String
    /// 适合人群
    let audience: String
    /// 每周安排
    let schedule: String
    /// 注意事项
    let notes: [String]
    var progression = Progression.steady

    var id: String { key }
    var displayName: String { trName(name) }
    var sessionsPerWeek: Int { days.count }
    var isStrengthCycle: Bool { key == StrengthCycle.key }

    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    func hash(into hasher: inout Hasher) { hasher.combine(key) }

    var draft: PlanDraft {
        // 三周一轮的计划每轮之后减量一周，不然减量会落在一轮中间
        let deload = isStrengthCycle || level == .beginner ? 0 : progression != .steady ? 4 : level == .intermediate ? 6 : 5
        return PlanDraft(sourceKey: key, name: name, summary: tagline, weeks: weeks, base: days, progression: progression, deloadEvery: deload)
    }
}

enum ProgramLibrary {
    static func template(_ key: String) -> PlanTemplate? { all.first { $0.key == key } }

    static func templates(in category: PlanTemplate.Category) -> [(level: PlanTemplate.Level, items: [PlanTemplate])] {
        PlanTemplate.Level.allCases.compactMap { level in
            let items = all.filter { $0.level == level && $0.categories.contains(category) }
            return items.isEmpty ? nil : (level, items)
        }
    }

    /// 解析一周的安排。每行一天：`标题: 动作 组数x次数/休息秒数, …`
    /// 次数后缀 s 表示秒，m 表示分钟；省略休息时用动作的推荐值；结尾 *A 表示同字母的相邻动作组成超级组，要写明休息。
    static func parse(_ text: String) -> [PlanDay] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else {
                assertionFailure("计划格式错误：\(line)")
                return nil
            }
            let items = parts[1].split(separator: ",").compactMap { item($0.trimmingCharacters(in: .whitespaces)) }
            return PlanDay(title: parts[0].trimmingCharacters(in: .whitespaces), items: items)
        }
    }

    static func item(_ text: String) -> PlannedExercise? {
        let pattern = #/([a-z_]+) (\d+)x(\d+)([sm]?)(?:\/(\d+))?(?:\*([A-Z]))?/#
        guard let m = text.wholeMatch(of: pattern), PlanMath.catalog[String(m.1)] != nil, let sets = Int(m.2), let amount = Int(m.3) else {
            assertionFailure("动作格式错误：\(text)")
            return nil
        }
        let set = switch m.4 {
        case "s": PlannedSet(reps: 0, durationSeconds: amount)
        case "m": PlannedSet(reps: 0, durationSeconds: amount * 60)
        default: PlannedSet(reps: amount)
        }
        let key = String(m.1), rest = m.5.flatMap { Int($0) }
        var item = PlannedExercise(key, sets: Array(repeating: set, count: sets), rest: rest ?? RestAdvice.builtIn(key).defaultSeconds, supersetID: m.6.map(String.init) ?? "")
        item.followsDefaultRest = rest == nil
        return item
    }
}
