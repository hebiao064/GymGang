import Foundation
import SwiftData

/// 朋友能看到的训练模板。只有这些字段会离开手机：没有备注和图片。
/// 要加字段，先改 Server/src/routines.ts 和两处隐私说明。
struct SharedRoutine: Codable, Hashable, Identifiable, Sendable {
    /// 一组。热身组的重量是 0 表示按正式组算
    struct Each: Codable, Hashable, Sendable { var reps: Int, weightKg: Double, durationSeconds: Int, distanceMeters: Double }
    struct Item: Codable, Hashable, Sendable {
        /// 内置动作的编号，自己建的动作为空。名称存原名，看的人用自己的语言显示
        var key = "", name = "", muscle = "", subMuscle = "", secondary: [String] = [], equipment = "", mode = ""
        var sets = 1, warmupSets = 0, reps = 0
        /// 正式组每组的重量，没填的组是 0；都没填就是空的
        var weightsKg: [Double] = []
        var durationSeconds = 0
        var distanceMeters: Double = 0
        var restSeconds = 0
        /// 同一个数字的是一个超级组，0 表示没有
        var superset = 0
        /// 上面几个数说不清每一组时才有，比如 60×10、70×8、80×5。热身组在前，一组一项；0.9.0 以前的 App 不认识，只看上面的
        var each: [Each]? = nil

        /// 一组一组列出来，热身组在前
        var allSets: [PlannedSet] {
            get {
                func kind(_ i: Int) -> SetKind { i < warmupSets ? .warmup : .normal }
                if let each, each.count == warmupSets + sets {
                    return each.enumerated().map { PlannedSet(reps: $1.reps, weightKg: $1.weightKg, kind: kind($0), durationSeconds: $1.durationSeconds, distanceMeters: $1.distanceMeters) }
                }
                return (0..<max(0, warmupSets) + max(1, sets)).map { i in
                    let work = i - max(0, warmupSets)
                    return PlannedSet(reps: reps, weightKg: weightsKg.indices.contains(work) ? weightsKg[work] : 0, kind: kind(i), durationSeconds: durationSeconds, distanceMeters: distanceMeters)
                }
            }
            set {
                let work = newValue.filter { $0.kind != .warmup }, first = work.first ?? PlannedSet()
                (sets, warmupSets, reps, durationSeconds, distanceMeters) = (max(1, work.count), newValue.count - work.count, first.reps, first.durationSeconds, first.distanceMeters)
                weightsKg = work.contains { $0.weightKg > 0 } ? work.map(\.weightKg) : []
                each = nil
                if allSets != newValue { each = newValue.map { Each(reps: $0.reps, weightKg: $0.weightKg, durationSeconds: $0.durationSeconds, distanceMeters: $0.distanceMeters) } }
            }
        }
    }
    struct Content: Codable, Hashable, Sendable { var name: String, items: [Item] }

    /// 模板在对方手机上的编号，不同的人可能相同
    var routineID: String
    var owner: MomentPerson
    var at: Int
    var content: Content
    var id: String { "\(owner.id)/\(routineID)" }
    var displayName: String { trName(content.name) }

    static func == (a: Self, b: Self) -> Bool { a.routineID == b.routineID && a.owner == b.owner && a.content == b.content }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension SharedRoutine {
    private enum Keys: String, CodingKey { case id, owner, at, name, items }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        try self.init(routineID: c.decode(String.self, forKey: .id), owner: c.decode(MomentPerson.self, forKey: .owner), at: c.decode(Int.self, forKey: .at),
                      content: Content(name: c.decode(String.self, forKey: .name), items: c.decode([Item].self, forKey: .items)))
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(routineID, forKey: .id)
        try c.encode(owner, forKey: .owner)
        try c.encode(at, forKey: .at)
        try c.encode(content.name, forKey: .name)
        try c.encode(content.items, forKey: .items)
    }
}

// MARK: - 自己的模板给朋友看什么

extension SharedRoutine.Content {
    /// 只看怎么练，用来认出一样的模板：不看重量；内置动作只看编号，两边 App 版本不同时说明可能不一样
    var plan: [SharedRoutine.Item] {
        items.map { item in
            var plan = item.key.isEmpty ? item : .init(key: item.key, restSeconds: item.restSeconds, superset: item.superset)
            plan.allSets = item.allSets.map { var set = $0; set.weightKg = 0; return set }
            return plan
        }
    }

    /// 超出服务器范围的先收进来，一个离谱的数字不至于让整个模板传不上去
    @MainActor
    init(_ routine: Routine) {
        var groups: [String: Int] = [:]
        name = Self.line(routine.name, or: trKey("未命名模板"))
        items = routine.sortedItems.filter { $0.exercise != nil }.prefix(50).compactMap { item in
            guard let exercise = item.exercise else { return nil }
            if !item.supersetID.isEmpty, groups[item.supersetID] == nil { groups[item.supersetID] = groups.count + 1 }
            var shared = SharedRoutine.Item(key: exercise.seedKey, name: Self.line(exercise.name, or: trKey("未命名动作")), muscle: exercise.muscleRaw, subMuscle: exercise.subMuscleRaw, secondary: Array(exercise.secondary.map(\.rawValue).prefix(13)),
                         equipment: exercise.equipmentRaw, mode: exercise.modeRaw,
                         restSeconds: min(max(0, item.restSeconds), 3600), superset: groups[item.supersetID] ?? 0)
            let all = item.planned.sets
            shared.allSets = (all.filter { $0.kind == .warmup }.prefix(10) + all.filter { $0.kind != .warmup }.prefix(20)).map(Self.inRange)
            return shared
        }
    }

    private static func inRange(_ set: PlannedSet) -> PlannedSet {
        func limit(_ value: Double, _ top: Double) -> Double { value.isFinite ? min(max(0, value), top) : 0 }
        return PlannedSet(reps: min(max(0, set.reps), 999), weightKg: limit(set.weightKg, 2000), kind: set.kind, durationSeconds: min(max(0, set.durationSeconds), 86_400), distanceMeters: limit(set.distanceMeters, 1_000_000))
    }

    static func line(_ text: String, or fallback: String) -> String {
        var result = "", count = 0
        for character in text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines) {
            count += character.unicodeScalars.count
            if count > 60 { break }
            result.append(character)
        }
        return result.isEmpty ? fallback : result
    }
}

// MARK: - 变成自己的

/// 把朋友的模板变成自己的模板或一次训练。朋友的重量只在预览里看，自己练时按自己上次的填，没练过就留空
@MainActor
enum SharedRoutineLibrary {
    /// 一行：怎么练，预览里怎么写（带朋友的重量），用自己库里的哪个动作
    struct Line { var item: PlannedExercise, shown: PlannedExercise, exercise: Exercise }

    /// 自己有同名同类的就用自己的。没有的现做一个，adds 时才放进动作库
    static func lines(_ routine: SharedRoutine, adds: Bool = false, in context: ModelContext) -> [Line] {
        var all = ((try? context.fetch(FetchDescriptor<Exercise>())) ?? []).filter { !$0.isArchived }
        let byKey = Dictionary(all.filter { !$0.isCustom }.map { ($0.seedKey, $0) }) { a, _ in a }
        let supersets = Dictionary(routine.content.items.map { ($0.superset, $0.superset > 0 ? UUID().uuidString : "") }) { a, _ in a }
        let ids = Supersets.normalized(routine.content.items.map { supersets[$0.superset] ?? "" })
        return zip(routine.content.items, ids).map { item, superset in
            let exercise = byKey[item.key] ?? all.first { isSame($0, item) } ?? {
                let new = make(item)
                if adds { context.insert(new) }
                all.append(new)
                return new
            }()
            let shown = PlannedExercise(exercise.refKey, sets: item.allSets, rest: item.restSeconds, supersetID: superset)
            var plan = shown
            for i in plan.sets.indices { plan.sets[i].weightKg = 0 }
            return Line(item: plan, shown: shown, exercise: exercise)
        }
    }

    private static func isSame(_ exercise: Exercise, _ item: SharedRoutine.Item) -> Bool {
        func clean(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return exercise.muscleRaw == item.muscle && exercise.equipmentRaw == item.equipment && exercise.modeRaw == item.mode && clean(exercise.name) == clean(item.name)
    }
    private static func make(_ item: SharedRoutine.Item) -> Exercise {
        let exercise = Exercise(name: item.name.trimmingCharacters(in: .whitespacesAndNewlines), muscle: .chest, equipment: .other)
        (exercise.muscleRaw, exercise.subMuscleRaw, exercise.secondaryRaw, exercise.equipmentRaw, exercise.modeRaw) = (item.muscle, item.subMuscle, item.secondary.joined(separator: ","), item.equipment, item.mode)
        return exercise
    }

    /// 存一份自己的。排在最后，不动别的模板的顺序：重新编号会让它们都算刚改过，盖掉另一台设备上的修改
    static func save(_ routine: SharedRoutine, in context: ModelContext) -> Routine {
        let names = Set(((try? context.fetch(FetchDescriptor<Routine>())) ?? []).map(\.name))
        let mine = Routine(name: RoutineTransfer.uniqueName(routine.content.name, existing: names))
        mine.order = RoutineService.nextOrder(in: context)
        context.insert(mine)
        for line in lines(routine, adds: true, in: context) { RoutineService.add(line.exercise, line.item, to: mine, in: context) }
        try? context.save()
        AppEvents.refresh(in: context)
        return mine
    }

    /// 不存，直接练。朋友自己建的动作这时才放进动作库
    static func plan(_ routine: SharedRoutine, in context: ModelContext) -> [PlannedExercise] {
        let items = lines(routine, adds: true, in: context).map(\.item)
        try? context.save()
        return items
    }
}

/// 收藏的官方计划：存在设置里，不用登录，跟着备份和同步走
enum FavoritePlans {
    static let key = "training.favoritePlans"
    private static func keys(_ saved: String) -> [String] { saved.split(separator: ",").map(String.init) }
    static func contains(_ key: String, in saved: String) -> Bool { keys(saved).contains(key) }
    static func toggled(_ key: String, in saved: String) -> String {
        let keys = keys(saved)
        return (keys.contains(key) ? keys.filter { $0 != key } : [key] + keys).joined(separator: ",")
    }
    static func templates(_ saved: String) -> [PlanTemplate] { keys(saved).compactMap(ProgramLibrary.template) }
}

// MARK: - 接口

struct SharedRoutinePage: Decodable, Sendable { var routines: [SharedRoutine], next: Int? }
/// 自己给朋友看的。hidden 是单个关掉的
struct MyRoutines: Decodable, Sendable { var on: Bool, hidden: [String], routines: [SharedRoutine] }

/// 测试时用内存代替服务器
protocol SharedRoutineCloud: Sendable {
    func myRoutines() async throws -> MyRoutines
    func setSharing(_ on: Bool) async throws -> MyRoutines
    func setSharing(_ id: String, _ on: Bool) async throws
    func upload(_ content: SharedRoutine.Content, id: String) async throws -> SharedRoutine
    func remove(_ id: String) async throws
    func friendRoutines(before: Int?) async throws -> SharedRoutinePage
    func routines(of user: String) async throws -> [SharedRoutine]
    func routine(_ id: String, of user: String) async throws -> SharedRoutine
    func favoriteRoutines() async throws -> [SharedRoutine]
    func setFavorite(_ id: String, of user: String, _ on: Bool) async throws
}

extension AccountAPI: SharedRoutineCloud {
    private struct List: Decodable { var routines: [SharedRoutine] }

    func myRoutines() async throws -> MyRoutines { try decode(try await send("GET", "moments/routines/mine")) }
    func setSharing(_ on: Bool) async throws -> MyRoutines { try await json("PUT", "moments/routines/mine", ["on": on], as: MyRoutines.self) }
    func setSharing(_ id: String, _ on: Bool) async throws { _ = try await send("PUT", "moments/routines/\(id)", body: try JSONEncoder().encode(["on": on])) }
    func upload(_ content: SharedRoutine.Content, id: String) async throws -> SharedRoutine { try await json("PUT", "moments/routines/\(id)", content, as: SharedRoutine.self) }
    func remove(_ id: String) async throws { _ = try await send("DELETE", "moments/routines/\(id)") }

    func friendRoutines(before: Int?) async throws -> SharedRoutinePage { try decode(try await send("GET", "moments/routines?limit=30" + (before.map { "&before=\($0)" } ?? ""))) }
    func routines(of user: String) async throws -> [SharedRoutine] { (try decode(try await send("GET", "moments/people/\(user)/routines")) as List).routines }
    func routine(_ id: String, of user: String) async throws -> SharedRoutine { try decode(try await send("GET", "moments/people/\(user)/routines/\(id)")) }
    func favoriteRoutines() async throws -> [SharedRoutine] { (try decode(try await send("GET", "moments/routines/favorites")) as List).routines }
    func setFavorite(_ id: String, of user: String, _ on: Bool) async throws { _ = try await send(on ? "PUT" : "DELETE", "moments/people/\(user)/routines/\(id)/favorite") }
}
