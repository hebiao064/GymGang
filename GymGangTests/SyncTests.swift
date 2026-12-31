import SwiftData
import XCTest
@testable import GymGang

/// 规则和 Server/src/sync.ts 相同的内存版云端。
/// 设了环境变量 GYMGANG_SERVER 时改用真实服务器跑同一套测试
private actor FakeCloud: SyncCloud {
    private var seq = 0
    private var rows: [String: SyncRemote] = [:]
    private var blobs: [String: Data] = [:]
    private var grants: [String: String] = [:], instance = UUID().uuidString
    /// 放得下多少条记录和图片
    private var limit = Int.max

    func pull(since: Int) throws -> SyncPage {
        let all = rows.values.filter { $0.rev > since }.sorted { $0.rev < $1.rev }, page = all.prefix(40)
        return SyncPage(records: Array(page), next: page.last?.rev ?? since, more: all.count > page.count, grants: grants, instance: instance, seq: seq)
    }
    func push(_ changes: [SyncChange]) throws -> [SyncOutcome] {
        changes.map { c in
            if SyncKind.optional.contains(where: { $0.rawValue == c.kind }), grants[c.kind] == nil { return SyncOutcome(kind: c.kind, id: c.id, status: "kind_disabled") }
            let key = "\(c.kind)/\(c.id)", old = rows[key]
            if let old, old.rev > c.base {
                if old.body == c.body { return SyncOutcome(kind: c.kind, id: c.id, status: "ok", rev: old.rev) }
                return SyncOutcome(kind: c.kind, id: c.id, status: "conflict", record: .init(rev: old.rev, at: old.at, body: old.body))
            }
            if old == nil, c.body == nil { return SyncOutcome(kind: c.kind, id: c.id, status: "ok", rev: seq) }
            guard c.blobs.allSatisfy({ blobs[$0] != nil }) else { return SyncOutcome(kind: c.kind, id: c.id, status: "missing_blobs") }
            if c.body != nil, old?.body == nil, used >= limit { return SyncOutcome(kind: c.kind, id: c.id, status: "quota_exceeded") }
            seq += 1
            rows[key] = SyncRemote(kind: c.kind, id: c.id, rev: seq, at: c.at, body: c.body)
            return SyncOutcome(kind: c.kind, id: c.id, status: "ok", rev: seq)
        }
    }
    func missing(_ shas: [String]) -> [String] { shas.filter { blobs[$0] == nil } }
    func upload(_ data: Data, sha: String, kind: SyncKind) throws {
        if SyncKind.optional.contains(kind), grants[kind.rawValue] == nil { throw AccountError(code: "kind_disabled") }
        if used >= limit { throw AccountError(code: "quota_exceeded") }
        blobs[sha] = data
    }
    func download(_ sha: String) -> Data? { blobs[sha] }
    func setOptional(_ kinds: Set<SyncKind>) {
        let names = Set(kinds.map(\.rawValue))
        rows = rows.filter { row in grants[row.value.kind] == nil || names.contains(row.value.kind) }
        grants = Dictionary(uniqueKeysWithValues: names.map { ($0, grants[$0] ?? UUID().uuidString) })
    }

    // 以下模拟服务器出的状况
    private var used: Int { rows.values.count { $0.body != nil } + blobs.count }
    private var saved: (seq: Int, rows: [String: SyncRemote], blobs: [String: Data], grants: [String: String])?
    func reset() { (seq, rows, instance) = (0, [:], UUID().uuidString) }
    func makeBackup() { saved = (seq, rows, blobs, grants) }
    func restoreBackup(changesInstance: Bool = true) {
        if let saved { (seq, rows, blobs, grants) = saved }
        if changesInstance { instance = UUID().uuidString }
    }
    func setLimit(_ n: Int?) { limit = n.map { used + $0 } ?? .max }
    func loseBlobs() { blobs = [:] }
    var bodies: [String: String] { rows.compactMapValues(\.body) }
    var blobCount: Int { blobs.count }
}

/// 第几次请求断网
private actor CutCloud: SyncCloud {
    let base: any SyncCloud
    private var left: Int
    init(_ base: any SyncCloud, after n: Int) { (self.base, left) = (base, n) }
    private func use() throws { left -= 1; if left < 0 { throw AccountError.offline } }
    func pull(since: Int) async throws -> SyncPage { try use(); return try await base.pull(since: since) }
    func push(_ changes: [SyncChange]) async throws -> [SyncOutcome] { try use(); return try await base.push(changes) }
    func missing(_ shas: [String]) async throws -> [String] { try use(); return try await base.missing(shas) }
    func upload(_ data: Data, sha: String, kind: SyncKind) async throws { try use(); try await base.upload(data, sha: sha, kind: kind) }
    func download(_ sha: String) async throws -> Data? { try use(); return try await base.download(sha) }
}

/// 随机断网：请求没到，或者到了但回应丢了
private struct FlakyCloud: SyncCloud {
    final class Dice: @unchecked Sendable {
        private let lock = NSLock()
        private var random: SeededRandom, chance: Double
        init(seed: UInt64, chance: Double) { (random, self.chance) = (SeededRandom(seed), chance) }
        func fails() -> Bool { lock.withLock { Double.random(in: 0..<1, using: &random) < chance } }
    }
    let base: any SyncCloud, dice: Dice
    private func call<T: Sendable>(_ work: () async throws -> T) async throws -> T {
        if dice.fails() { throw AccountError.offline }
        let result = try await work()
        if dice.fails() { throw AccountError.offline }
        return result
    }
    func pull(since: Int) async throws -> SyncPage { try await call { try await base.pull(since: since) } }
    func push(_ changes: [SyncChange]) async throws -> [SyncOutcome] { try await call { try await base.push(changes) } }
    func missing(_ shas: [String]) async throws -> [String] { try await call { try await base.missing(shas) } }
    func upload(_ data: Data, sha: String, kind: SyncKind) async throws { try await call { try await base.upload(data, sha: sha, kind: kind) } }
    func download(_ sha: String) async throws -> Data? { try await call { try await base.download(sha) } }
}

private struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state }
}

/// 一台手机
@MainActor
private final class Device {
    let container: ModelContainer
    var state = SyncState(), preferences: [String: Data] = [:], backups = 0
    /// 这台手机的时间，测试里手动拨
    var clock = Date(timeIntervalSince1970: 1_750_000_000)
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, schema: AppSchema.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        for item in ExerciseCatalog.items.prefix(12) {
            let e = Exercise(name: item.name, muscle: item.muscle, equipment: item.equipment, seedKey: item.key)
            container.mainContext.insert(e)
        }
        try container.mainContext.save()
    }

    @discardableResult
    func sync(_ cloud: any SyncCloud, receives: Bool = true) async throws -> SyncResult {
        if context.hasChanges { try context.save() }
        let box = Box(), clock = clock
        let engine = SyncEngine(cloud: cloud, container: container, save: { box.state = $0 }, backup: { box.backups += 1 }, applyPreferences: { box.preferences.merge($0) { $1 } }, now: { clock }, appVersion: "1")
        var state = state
        // 中途断网时，进度停在最后一次保存的地方，已经写好的设置留着
        defer { self.state = box.state ?? self.state; backups += box.backups; preferences.merge(box.preferences) { $1 } }
        let result = try await engine.run(&state, preferences: preferences, receives: receives)
        box.state = state
        return result
    }
    private final class Box: @unchecked Sendable { var state: SyncState?, backups = 0, preferences: [String: Data] = [:] }

    func all<T: PersistentModel>(_ type: T.Type) throws -> [T] { try ModelContext(container).fetch(FetchDescriptor<T>()) }
    /// 全部内容，用来比较两台手机是否一致
    func contents(_ optional: Set<SyncKind>? = nil) throws -> [String: String] {
        var hashes: [String: String] = [:]
        let snapshot = try SyncSnapshot(ModelContext(container), optional: optional ?? state.optional, preferences: preferences, photoHashes: &hashes)
        return Dictionary(uniqueKeysWithValues: snapshot.records.map { ($0.key.text, $0.value.body) })
    }
    /// 像打开着的页面那样，一直拿着读过的对象
    private var held: [any PersistentModel] = []
    func holdEverything() throws {
        func all<T: PersistentModel>(_ type: T.Type) throws { held += try context.fetch(FetchDescriptor<T>()) }
        held = []
        try all(Workout.self); try all(WorkoutEntry.self); try all(SetEntry.self); try all(Exercise.self); try all(Routine.self); try all(RoutineItem.self)
        try all(Program.self); try all(ProgramDay.self); try all(BodyMetric.self); try all(ProgressPhoto.self)
    }
    /// 像用户在界面上那样改一条已有的数据
    func edit<T: PersistentModel>(_ type: T.Type, _ change: (T) throws -> Void) throws {
        try change(XCTUnwrap(context.fetch(FetchDescriptor<T>()).first))
        try context.save()
    }

    @discardableResult
    func addWorkout(_ name: String, day: Int = 0, entries: Int = 2, sets: Int = 3) throws -> UUID {
        let exercises = try context.fetch(FetchDescriptor<Exercise>(sortBy: [SortDescriptor(\.seedKey)]))
        let w = Workout(name: name, startedAt: Date(timeIntervalSince1970: 1_700_000_000.123 + Double(day) * 86400))
        w.endedAt = w.startedAt.addingTimeInterval(3600.5)
        context.insert(w)
        for i in 0..<entries {
            let e = WorkoutEntry(order: i, exercise: exercises[i % exercises.count])
            context.insert(e)
            e.workout = w
            for j in 0..<sets {
                let s = SetEntry(order: j, weightKg: 60.1 + Double(j) * 2.5, reps: 8)
                (s.isCompleted, s.completedAt) = (true, w.startedAt)
                context.insert(s)
                s.entry = e
            }
        }
        try context.save()
        return w.id
    }

    /// 每种内容都放一点
    func fill() throws {
        let bench = try XCTUnwrap(context.fetch(FetchDescriptor<Exercise>(sortBy: [SortDescriptor(\.seedKey)])).first)
        (bench.note, bench.isFavorite) = ("肩胛收紧", true)
        let custom = Exercise(name: "自创动作", muscle: .back, equipment: .cable)
        custom.imageData = Data("picture".utf8)
        context.insert(custom)
        let routine = Routine(name: "推日")
        context.insert(routine)
        for (i, e) in [bench, custom].enumerated() { let item = RoutineItem(order: i, exercise: e); context.insert(item); item.routine = routine }
        let program = Program(name: "计划", startDate: clock, weeks: 2)
        context.insert(program)
        for i in 0..<3 {
            let day = ProgramDay(order: i, week: 1, title: "第 \(i) 天", date: clock.addingTimeInterval(Double(i) * 86400), items: [PlannedExercise(custom.refKey, 3, 10)])
            context.insert(day)
            day.program = program
        }
        for i in 0..<3 { try addWorkout("训练 \(i)", day: i) }
        context.insert(BodyMetric(date: clock, kind: .weight, value: 71.35))
        context.insert(ProgressPhoto(date: clock, pose: "front", imageData: Data("body".utf8)))
        preferences = ["unit": Data("lb".utf8)]
        try context.save()
    }
}

/// 服务器一分钟只让登录 30 次，碰到了就等一会儿再试
@MainActor
private func waitingForLimit<T>(_ signIn: () async throws -> T) async throws -> T {
    for _ in 0..<30 {
        do { return try await signIn() } catch let error as AccountError where error.code == "rate_limited" { try await Task.sleep(for: .seconds(2)) }
    }
    return try await signIn()
}

@MainActor
final class SyncTests: XCTestCase {
    private var cloud: (any SyncCloud)!

    override func setUp() async throws {
        if let server = ProcessInfo.processInfo.environment["GYMGANG_SERVER"], let url = URL(string: server) {
            var api = AccountAPI(server: url)
            api.token = try await waitingForLimit { [api] in try await api.signIn(.init(provider: "dev", fields: ["name": String(UUID().uuidString.prefix(30))]), device: "test").token }
            cloud = api
        } else { cloud = FakeCloud() }
    }
    private func setOptional(_ kinds: Set<SyncKind>) async throws {
        if let fake = cloud as? FakeCloud { await fake.setOptional(kinds) } else { _ = try await (cloud as? AccountAPI)?.setOptional(kinds) }
    }
    /// 两台都同步到不再有变化
    private func settle(_ devices: Device..., file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<3 { for d in devices { try await d.sync(cloud) } }
        for d in devices {
            let result = try await d.sync(cloud)
            XCTAssertEqual([result.sent, result.received], [0, 0], "内容没变就不该再传来传去", file: file, line: line)
            same(try d.contents(), try devices[0].contents(), file: file, line: line)
        }
    }
    /// 不一致时只列出不同的几条
    private func same(_ a: [String: String], _ b: [String: String], _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let keys = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted()
        XCTAssertTrue(keys.isEmpty, "\(message) \(keys.count) 条不同：\n" + keys.prefix(3).map { "\($0)\n  \(a[$0] ?? "没有")\n  \(b[$0] ?? "没有")" }.joined(separator: "\n"), file: file, line: line)
    }

    func testBuiltInIDsStayStableAcrossAppRenames() {
        XCTAssertEqual(SyncCoding.stableID("squat").uuidString, "BE6C7214-5AE2-CF0F-EB36-9460540E0E32")
    }

    func testEverythingReachesANewPhone() async throws {
        let a = try Device(), b = try Device()
        try await setOptional(Set(SyncKind.optional))
        try a.fill()
        try await a.sync(cloud)
        let result = try await b.sync(cloud)
        XCTAssertGreaterThan(result.received, 8)
        same(try a.contents(), try b.contents())
        try await settle(a, b)

        XCTAssertEqual(try b.all(Exercise.self).first { $0.isCustom }?.imageData, Data("picture".utf8))
        XCTAssertEqual(try b.all(ProgressPhoto.self).first?.imageData, Data("body".utf8))
        XCTAssertEqual(try b.all(Routine.self).first?.sortedItems.map { $0.exercise?.name }.last, "自创动作")
        let workout = try XCTUnwrap(b.all(Workout.self).first)
        XCTAssertEqual(workout.sortedEntries.map(\.sortedSets.count), [3, 3])
        XCTAssertNotNil(workout.sortedEntries.first?.exercise)
        XCTAssertEqual(b.preferences["unit"], Data("lb".utf8))
        XCTAssertEqual(b.backups, 0, "新手机上没有数据，不用备份")
    }

    func testEditsAndDeletesTravel() async throws {
        let a = try Device(), b = try Device()
        try a.fill()
        try await settle(a, b)
        try b.edit(Workout.self) { w in
            w.note = "状态不错"
            let entries = w.sortedEntries
            entries[0].sortedSets[1].weightKg = 100
            w.modelContext?.delete(entries[1])
        }
        try b.edit(Routine.self) { $0.modelContext?.delete($0) }
        try b.edit(Exercise.self) { e in
            for e in try e.modelContext!.fetch(FetchDescriptor<Exercise>()) where !e.isCustom { (e.note, e.isFavorite) = ("", false) }
        }
        try await settle(b, a)
        let edited = try XCTUnwrap(a.all(Workout.self).first { $0.note == "状态不错" })
        XCTAssertEqual(edited.sortedEntries.map { $0.sortedSets.map(\.weightKg) }, [[60.1, 100, 65.1]])
        XCTAssertTrue(try a.all(Routine.self).isEmpty)
        XCTAssertEqual(try a.all(RoutineItem.self).count, 0)
        XCTAssertFalse(try a.all(Exercise.self).contains { $0.isFavorite }, "取消收藏也要传过去")
        // 清空后又改回来
        try a.edit(Exercise.self) { e in e.modelContext!.insert(Exercise(name: "x", muscle: .back, equipment: .cable)); e.note = "又写了" }
        try await settle(a, b)
        XCTAssertTrue(try b.all(Exercise.self).contains { $0.note == "又写了" })
    }

    func testTwoPhonesWithTheirOwnDataMerge() async throws {
        let a = try Device(), b = try Device()
        try a.addWorkout("A 的训练")
        try b.addWorkout("B 的训练", day: 1)
        try a.edit(Exercise.self) { e in try self.first(e).note = "A 的备注" }
        try b.edit(Exercise.self) { e in try self.first(e).isFavorite = true }
        try await a.sync(cloud)
        try await b.sync(cloud)
        XCTAssertEqual(b.backups, 1, "合并前先备份")
        try await settle(a, b)
        XCTAssertEqual(try Set(a.all(Workout.self).map(\.name)), ["A 的训练", "B 的训练"])
        let e = try first(XCTUnwrap(ModelContext(a.container).fetch(FetchDescriptor<Exercise>()).first))
        XCTAssertEqual([e.note, "\(e.isFavorite)"], ["A 的备注", "true"], "两边各填的内容都保留")
    }
    private func first(_ e: Exercise) throws -> Exercise { try XCTUnwrap(XCTUnwrap(e.modelContext).fetch(FetchDescriptor<Exercise>(sortBy: [SortDescriptor(\.seedKey)])).first) }

    func testConflicts() async throws {
        let a = try Device(), b = try Device()
        try a.addWorkout("原名")
        try await settle(a, b)

        // 都改了同一条：后改的留下，不看谁先同步
        try a.edit(Workout.self) { $0.name = "A 后改" }
        try b.edit(Workout.self) { $0.name = "B 先改" }
        a.clock += 100
        b.clock += 50
        try await a.sync(cloud, receives: false)
        try await settle(b, a)
        XCTAssertEqual(try b.all(Workout.self).first?.name, "A 后改")

        // 反过来：先改的已经传上去了，后改的那台再同步
        a.clock += 100
        b.clock = a.clock + 50
        try a.edit(Workout.self) { $0.name = "A 先改" }
        try b.edit(Workout.self) { $0.name = "B 后改" }
        try await a.sync(cloud)
        try await settle(b, a)
        XCTAssertEqual(try a.all(Workout.self).first?.name, "B 后改")

        // 断网时就改好的，按改的时间算，不按传上去的时间算
        try a.edit(Workout.self) { $0.name = "A 断网时改" }
        a.clock += 100
        do { try await a.sync(FlakyCloud(base: cloud, dice: .init(seed: 1, chance: 1))); XCTFail("应该断网") } catch is AccountError {}
        b.clock = a.clock + 100
        try b.edit(Workout.self) { $0.name = "B 更晚改" }
        try await b.sync(cloud)
        a.clock += 1000
        try await settle(a, b)
        XCTAssertEqual(try a.all(Workout.self).first?.name, "B 更晚改")

        // 一边删、一边改：改的留下
        a.clock += 100
        b.clock = a.clock + 100
        try a.edit(Workout.self) { $0.note = "补充" }
        try b.edit(Workout.self) { $0.modelContext?.delete($0) }
        try await b.sync(cloud)
        try await settle(a, b)
        XCTAssertEqual(try b.all(Workout.self).first?.note, "补充")

        // 反过来，删的先同步还是改的先同步，结果一样
        try b.edit(Workout.self) { $0.note = "再改" }
        try a.edit(Workout.self) { $0.modelContext?.delete($0) }
        try await b.sync(cloud)
        try await settle(a, b)
        XCTAssertEqual(try a.all(Workout.self).first?.note, "再改")

        // 两边都删
        for d in [a, b] { try d.edit(Workout.self) { $0.modelContext?.delete($0) } }
        try await settle(a, b)
        XCTAssertTrue(try a.all(Workout.self).isEmpty)
    }

    /// A 练完了今天的，B 打开时还不知道，自动把计划往后顺延
    func testAutoPostponeDoesNotUndoFinishedDays() async throws {
        let a = try Device(), b = try Device()
        try a.fill()
        try await settle(a, b)
        try a.edit(Program.self) { p in (p.sortedDays[0].status, p.sortedDays[0].workoutID) = (.done, UUID()) }
        try await a.sync(cloud)
        b.clock += 86400
        try b.edit(Program.self) { p in for d in p.sortedDays { d.date += 86400 } }
        try await settle(b, a)
        for d in [a, b] { XCTAssertEqual(try d.all(Program.self).first?.sortedDays.map(\.status), [.done, .pending, .pending]) }
        // 两边各练完不同的一天，都要保留
        try a.edit(Program.self) { $0.sortedDays[1].status = .done }
        try b.edit(Program.self) { $0.sortedDays[2].status = .skipped }
        try await settle(a, b)
        XCTAssertEqual(try b.all(Program.self).first?.sortedDays.map(\.status), [.done, .done, .skipped])
    }

    func testOnlyOneActiveProgram() async throws {
        let a = try Device(), b = try Device()
        try await setOptional(Set(SyncKind.optional))
        b.clock += 60
        try a.fill()
        try b.fill()
        try a.edit(Program.self) { $0.createdAt = Date(timeIntervalSince1970: 1) }
        try b.edit(Program.self) { $0.name = "新计划" }
        try await settle(a, b)
        XCTAssertEqual(try a.all(Program.self).filter(\.isActive).map(\.name), ["新计划"])
    }

    func testHealthDataStaysOnThePhone() async throws {
        let a = try Device(), b = try Device()
        let id = try a.addWorkout("自己练的")
        try a.edit(Workout.self) { $0.averageHeartRate = 133 }
        let imported = Workout(name: "跑步"), weight = BodyMetric(date: a.clock, kind: .weight, value: 70)
        (imported.endedAt, imported.source, weight.source) = (a.clock, "health", "health")
        a.context.insert(imported)
        a.context.insert(weight)
        // 训练里记下的体重来自「健康」，热量来自手表
        try a.edit(Workout.self) { _ in
            let mine = try XCTUnwrap(a.context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first)
            a.context.setBodyWeight(of: mine)
            XCTAssertEqual(mine.bodyWeightKg, 70)
            mine.calories = 236
        }
        try await settle(a, b)
        if let fake = cloud as? FakeCloud {
            let body = await fake.bodies["workout/\(id)"] ?? ""
            XCTAssertTrue(body.contains(#""bodyWeightKg":0,"calories":0"#), body)
        }
        XCTAssertEqual(try b.all(Workout.self).map(\.id), [id])
        XCTAssertEqual(try b.all(Workout.self).first?.averageHeartRate, 0)
        XCTAssertTrue(try b.all(BodyMetric.self).isEmpty)
        try b.edit(Workout.self) { $0.note = "x" }
        try await settle(b, a)
        let kept = try XCTUnwrap(a.all(Workout.self).first { $0.id == id })
        XCTAssertEqual([kept.averageHeartRate, kept.calories, kept.bodyWeightKg], [133, 236, 70], "别处的修改不清掉本机的")
        // 在另一台上手动填的体重可以同步
        try b.edit(Workout.self) { $0.bodyWeightKg = 72 }
        try await settle(b, a)
        XCTAssertEqual(try a.all(Workout.self).first { $0.id == id }?.bodyWeightKg, 72)
        XCTAssertEqual(try a.all(Workout.self).count, 2)
    }

    func testPrivateKindsNeedConsentAndTurningOffKeepsLocalData() async throws {
        let a = try Device(), b = try Device()
        try a.fill()
        try await settle(a, b, ignoringPrivate: true)
        XCTAssertTrue(try b.all(ProgressPhoto.self).isEmpty)
        try await setOptional([.photo, .cycle])
        try await settle(a, b, ignoringPrivate: true)
        XCTAssertEqual(try b.all(ProgressPhoto.self).count, 1)
        try await setOptional([.cycle])
        try await settle(a, b, ignoringPrivate: true)
        for d in [a, b] { XCTAssertEqual(try d.all(ProgressPhoto.self).count, 1, "只从云端删，手机上的都在") }
        let c = try Device()
        try await c.sync(cloud)
        XCTAssertTrue(try c.all(ProgressPhoto.self).isEmpty)
    }

    /// 旧版 App 传上去的饮食、经期和学员：新手机照样收下来；本机的不上传，本机没有的也不通知云端删
    func testRetiredKindsStayInTheCloud() async throws {
        let day = Date(timeIntervalSince1970: 1_700_000_000), a = try Device(), b = try Device()
        let rice = SyncCoding.stableID("rice"), log = UUID(), cycle = UUID(), client = UUID()
        let old: [SyncRecord] = [
            .init(key: .init(kind: .food, id: "rice"), body: #"{"row":{"barcode":"","brand":"","carbs":0,"category":"","fat":0,"fiber":0,"id":"\#(rice)","isArchived":false,"isFavorite":true,"kcal":0,"name":"","protein":0,"seedKey":"rice","servingGrams":0,"servingName":"","sodiumMg":0,"useCount":3}}"#, hash: ""),
            .make(BackupFile.FoodLogRow(id: log, date: day, meal: "lunch", foodID: rice, name: "米饭", grams: 150, kcal: 174, protein: 4, carbs: 39, fat: 0, healthKitID: "")),
            .make(BackupFile.WaterRow(id: UUID(), date: day, ml: 250, healthKitID: "")),
            .make(BackupFile.FastingRow(id: UUID(), startedAt: day, targetHours: 16, endedAt: nil)),
            .make(BackupFile.CycleRow(id: cycle, date: day, flow: 2, symptoms: "", note: "")),
            .make(BackupFile.ClientRow(id: client, name: "学员", phone: "", goal: "", note: "", createdAt: day, isArchived: false, packages: [], lessons: [])),
        ]
        try await setOptional(Set(SyncKind.optional))
        let sent = try await cloud.push(old.map { SyncChange(kind: $0.key.kind.rawValue, id: $0.key.id, base: 0, at: 1, body: $0.body, blobs: []) })
        XCTAssertEqual(Set(sent.map(\.status)), ["ok"])
        func inCloud() async throws -> [String: String] {
            Dictionary(uniqueKeysWithValues: try await cloud.pull(since: 0).records.filter { r in SyncKind(rawValue: r.kind).map(SyncKind.retired.contains) == true }.compactMap { r in r.body.map { ("\(r.kind)/\(r.id)", $0) } })
        }
        let before = try await inCloud()
        XCTAssertEqual(before.count, 6)

        // 这台上原来就有自己的，还没传过
        a.context.insert(WaterLog(date: day, ml: 100))
        a.context.insert(CycleDay(date: day.addingTimeInterval(86400 * 9), flow: 1))
        for d in [a, b, a] { try await d.sync(cloud) }
        XCTAssertEqual(try b.all(FoodLog.self).map(\.foodID), [try XCTUnwrap(b.all(FoodItem.self).first).id])
        XCTAssertEqual(try [b.all(WaterLog.self).count, b.all(FastingSession.self).count, b.all(CycleDay.self).count, b.all(Client.self).count], [1, 1, 1, 1])
        XCTAssertEqual(try [a.all(WaterLog.self).count, a.all(CycleDay.self).count], [2, 2], "本机的都在")

        // 本机改了、删了，云端的都不动
        try b.edit(CycleDay.self) { $0.flow = 3 }
        try b.edit(FoodLog.self) { b.context.delete($0) }
        try b.edit(Client.self) { b.context.delete($0) }
        let result = try await b.sync(cloud)
        XCTAssertEqual(result.sent, 0)
        let after = try await inCloud()
        same(after, before)
    }
    private func settle(_ a: Device, _ b: Device, ignoringPrivate: Bool) async throws {
        for _ in 0..<2 { for d in [a, b] { try await d.sync(cloud) } }
        same(try a.contents([]), try b.contents([]))
    }

    func testUnfinishedWorkoutIsLeftAlone() async throws {
        let a = try Device(), b = try Device()
        let id = try a.addWorkout("要继续练的")
        try await settle(a, b)
        try a.edit(Workout.self) { $0.endedAt = nil }
        try await a.sync(cloud, receives: false)
        try await b.sync(cloud)
        XCTAssertEqual(try b.all(Workout.self).map(\.id), [id], "正在练不等于删掉了")
        try b.edit(Workout.self) { $0.modelContext?.delete($0) }
        try await b.sync(cloud)
        try await a.sync(cloud)
        XCTAssertEqual(try a.all(Workout.self).count, 1, "正在练的不能被别的手机删掉")
        try a.edit(Workout.self) { $0.endedAt = $0.startedAt.addingTimeInterval(60) }
        try await settle(a, b)
        XCTAssertEqual(try b.all(Workout.self).count, 1)
    }

    // MARK: 没练完的训练

    private func find(_ d: Device, after minutes: Double) -> LostWorkout? { LostWorkout.find(in: d.state, context: d.context, now: d.clock.addingTimeInterval(minutes * 60)) }
    private func drafts() async throws -> [SyncRemote] {
        var next = 0, all: [SyncRemote] = [], more = true
        while more { let page = try await cloud.pull(since: next); all += page.records; (next, more) = (page.next, page.more) }
        return all.filter { $0.kind == "draft" && $0.body != nil }
    }

    func testUnfinishedWorkoutCanContinueOnANewPhone() async throws {
        let a = try Device(), b = try Device()
        try a.addWorkout("练到一半")
        try a.edit(Workout.self) { w in
            (w.endedAt, w.calories, w.averageHeartRate, w.isBodyWeightFromHealth, w.bodyWeightKg) = (nil, 320, 141, true, 70)
            guard let last = w.sortedEntries.last?.sortedSets.last else { return XCTFail() }
            (last.isCompleted, last.completedAt) = (false, nil)
        }
        // 训练中只上传，不拉取
        let result = try await a.sync(cloud, receives: false)
        XCTAssertEqual(result.sent, 1, "只算设置那一条，草稿不算")
        let uploaded = try await drafts()
        XCTAssertEqual(uploaded.count, 1)
        // UUID 也可能包含这几位数字，直接校验上传的字段。
        let body = try XCTUnwrap(uploaded.first?.body)
        let row = try XCTUnwrap(SyncCoding.decode(SyncBody<BackupFile.WorkoutRow>.self, body)?.row)
        XCTAssertEqual([row.calories, row.averageHeartRate, row.bodyWeightKg], [0, 0, 0], "从「健康」来的内容不能上传")
        XCTAssertNil(row.isBodyWeightFromHealth)

        try await b.sync(cloud)
        XCTAssertEqual(try b.all(Workout.self).count, 0, "用户没同意前不能放进数据库")
        XCTAssertNil(find(b, after: 5), "可能还在另一台上练")
        let lost = try XCTUnwrap(find(b, after: 20))
        XCTAssertEqual([lost.row.name, "\(lost.sets)"], ["练到一半", "5"])

        let resumed = try XCTUnwrap(lost.restore(in: b.context))
        XCTAssertNil(resumed.endedAt)
        XCTAssertNotEqual(resumed.id.uuidString, lost.id)
        XCTAssertEqual(resumed.sortedEntries.map { $0.sortedSets.map(\.isCompleted) }, [[true, true, true], [true, true, false]])
        XCTAssertEqual(resumed.sortedEntries.flatMap(\.sortedSets).map(\.weightKg), try a.all(Workout.self)[0].sortedEntries.flatMap(\.sortedSets).map(\.weightKg))
        b.state.dropDraft(lost.id)
        try await b.sync(cloud, receives: false)
        let drafts1 = try await drafts()
        XCTAssertEqual(drafts1.map(\.id), [resumed.id.uuidString], "原来的草稿换成新的")
        XCTAssertNil(find(b, after: 20))

        // 旧手机找回来了，手里还是没练完的那场
        a.clock += 3600
        b.clock += 3600
        try b.edit(Workout.self) { $0.endedAt = $0.startedAt.addingTimeInterval(4000) }
        try a.edit(Workout.self) { $0.endedAt = $0.startedAt.addingTimeInterval(2000) }
        try await settle(a, b)
        XCTAssertEqual(try a.all(Workout.self).count, 2, "两边各算一场，谁也不覆盖谁")
        let drafts2 = try await drafts()
        XCTAssertEqual(drafts2.count, 0)
    }

    func testDraftFollowsTheWorkout() async throws {
        let a = try Device(), b = try Device()
        try a.addWorkout("推日")
        try a.edit(Workout.self) { $0.endedAt = nil }
        try a.edit(Workout.self) { w in w.sortedEntries.flatMap(\.sortedSets).forEach { $0.isCompleted = false } }
        try await a.sync(cloud, receives: false)
        let drafts3 = try await drafts()
        XCTAssertEqual(drafts3.count, 0, "一组都没做的不用存")

        try a.edit(SetEntry.self) { $0.isCompleted = true }
        try await a.sync(cloud, receives: false)
        let first = try await drafts()
        a.clock += 60
        try a.edit(SetEntry.self) { $0.reps = 12 }
        try await a.sync(cloud, receives: false)
        let second = try await drafts()
        XCTAssertEqual([first.count, second.count], [1, 1], "一直是同一份")
        XCTAssertGreaterThan(second[0].rev, first[0].rev)
        try await a.sync(cloud, receives: false)
        let drafts4 = try await drafts()
        XCTAssertEqual(drafts4.map(\.rev), second.map(\.rev), "没改就不再传")

        // 练完后草稿自动删掉，另一台只看到练完的
        try await b.sync(cloud)
        XCTAssertNotNil(find(b, after: 30))
        a.clock += 60
        try a.edit(Workout.self) { $0.endedAt = $0.startedAt.addingTimeInterval(3000) }
        try await a.sync(cloud, receives: false)
        let drafts5 = try await drafts()
        XCTAssertEqual(drafts5.count, 0)
        try await settle(a, b)
        XCTAssertNil(find(b, after: 30))
        XCTAssertEqual(try b.all(Workout.self).count, 1)
    }

    func testDraftEdgeCases() async throws {
        let a = try Device(), b = try Device()
        try a.addWorkout("腿日")
        try a.edit(Workout.self) { $0.endedAt = nil }
        try await a.sync(cloud)
        try await b.sync(cloud)
        // 那边点了「不要了」，这边其实还在练：重新存一份
        b.state.dropDraft(try XCTUnwrap(find(b, after: 30)).id)
        try await b.sync(cloud)
        let drafts6 = try await drafts()
        XCTAssertEqual(drafts6.count, 0)
        a.clock += 60
        try a.edit(SetEntry.self) { $0.reps = 5 }
        for _ in 0..<2 { try await a.sync(cloud, receives: false) }
        let drafts7 = try await drafts()
        XCTAssertEqual(drafts7.count, 1)
        XCTAssertEqual(try a.all(Workout.self).filter { $0.endedAt == nil }.count, 1, "正在练的不受影响")

        // 同步进度丢了：不会把自己的草稿当成别人的
        a.state = SyncState()
        try await a.sync(cloud)
        XCTAssertNil(find(a, after: 30))
        // 进度丢了之后才练完：云端剩下的草稿会清掉
        a.state = SyncState()
        a.clock += 60
        try a.edit(Workout.self) { $0.endedAt = $0.startedAt.addingTimeInterval(3000) }
        for _ in 0..<2 { try await a.sync(cloud) }
        let drafts8 = try await drafts()
        XCTAssertEqual(drafts8.count, 0)
        XCTAssertNil(find(a, after: 30))

        // 放弃训练
        try a.edit(Workout.self) { $0.endedAt = nil }
        a.clock += 60
        try await a.sync(cloud)
        let drafts9 = try await drafts()
        XCTAssertEqual(drafts9.count, 1)
        try a.edit(Workout.self) { $0.modelContext?.delete($0) }
        try await a.sync(cloud)
        let drafts10 = try await drafts()
        XCTAssertEqual(drafts10.count, 0)
    }

    func testWhenToUpload() {
        let now = Date()
        XCTAssertEqual(SyncSchedule.draftWait(since: now.addingTimeInterval(-20), now: now), 40, accuracy: 0.01)
        XCTAssertEqual(SyncSchedule.draftWait(since: .distantPast, now: now), 0)
        XCTAssertEqual(SyncSchedule.draftWait(since: now.addingTimeInterval(5000), now: now), 60, "手机时间往回拨过也不会一直等")
        XCTAssertEqual((1...8).map { SyncSchedule.retry(after: $0, spread: 1) }, [15, 30, 60, 120, 240, 480, 600, 600])
        XCTAssertTrue((1...50).allSatisfy { (12...18).contains(SyncSchedule.retry(after: 1)) && $0 > 0 })
        for code in ["offline", "server", "internal", "rate_limited"] { XCTAssertTrue(SyncSchedule.canRetry(AccountError(code: code))) }
        for code in ["quota_exceeded", "signed_out", "bad_request"] { XCTAssertFalse(SyncSchedule.canRetry(AccountError(code: code))) }
        XCTAssertTrue(SyncSchedule.canRetry(CocoaError(.fileReadUnknown)))
    }

    func testLosingProgressOrDatabaseNeverDeletesTheCloud() async throws {
        let a = try Device(), b = try Device()
        try a.fill()
        try await settle(a, b)
        let before = try a.contents()
        // 数据库重建了，进度文件还在
        let fresh = try Device()
        fresh.state = a.state
        fresh.state.storeID = "另一个数据库"
        try await settle(fresh, b)
        same(try b.contents(), before)
        // 进度丢了，数据库还在
        b.state = SyncState()
        try await settle(b, fresh)
        same(try b.contents(), before)
    }

    func testServerRestoredFromOldBackup() async throws {
        guard let fake = cloud as? FakeCloud else { throw XCTSkip("要能重置云端") }
        let a = try Device(), b = try Device()
        try a.fill()
        try await settle(a, b)
        await fake.reset()
        try await settle(a, b)
        let c = try Device()
        try await c.sync(cloud)
        same(try c.contents(), try a.contents(), "手机会把数据补回云端")
    }

    /// 服务器用昨晚的备份恢复：备份之后的内容由手机补回去，不能用旧内容盖掉手机上的
    func testRestoredBackupKeepsNewerContent() async throws {
        guard cloud is FakeCloud else { throw XCTSkip("要能恢复云端") }
        for changesInstance in [true, false] {
            cloud = FakeCloud()
            let fake = cloud as! FakeCloud
            let a = try Device(), b = try Device()
            try a.fill()
            try await settle(a, b)
            await fake.makeBackup()
            for d in [a, b] { d.clock += 1000 }
            try a.edit(Workout.self) { $0.name = "备份后改的" }
            let new = try a.addWorkout("备份后练的", day: 9)
            try a.edit(Program.self) { $0.sortedDays[0].status = .done }
            a.preferences["unit"] = Data("kg".utf8)
            // 只上传过，还没再拉取
            try await a.sync(cloud, receives: false)
            await fake.restoreBackup(changesInstance: changesInstance)
            // 恢复后别的手机先传了东西，版本号又追上来了
            if changesInstance { for i in 0..<30 { try b.addWorkout("B \(i)", day: 20 + i, entries: 1, sets: 1) } }
            try await settle(b, a)
            for d in [a, b] {
                XCTAssertTrue(try d.all(Workout.self).contains { $0.id == new }, "备份后练的不能丢")
                XCTAssertTrue(try d.all(Workout.self).contains { $0.name == "备份后改的" })
                XCTAssertEqual(try d.all(Program.self).first?.sortedDays[0].status, .done)
                XCTAssertEqual(d.preferences["unit"], Data("kg".utf8))
            }
        }
    }

    /// 新手机第一次同步时在任何一步断网，设置和数据都不能丢，备份也只留一份
    func testInterruptedFirstSyncLosesNothing() async throws {
        guard cloud is FakeCloud else { throw XCTSkip("只需要在内存里跑") }
        for cut in 0..<12 {
            cloud = FakeCloud()
            let a = try Device(), b = try Device()
            try a.fill()
            a.preferences = ["unit": Data("lb".utf8), "kcalGoal": Data("2500".utf8)]
            try await a.sync(cloud)
            try b.addWorkout("B 自己的", day: 40)
            b.preferences = ["unit": Data("kg".utf8)]
            for _ in 0..<3 { do { try await b.sync(CutCloud(cloud, after: cut)) } catch is AccountError {} }
            try await settle(b, a)
            XCTAssertEqual(a.preferences, ["unit": Data("lb".utf8), "kcalGoal": Data("2500".utf8)], "第 \(cut) 步")
            XCTAssertEqual(b.backups, 1)
            XCTAssertEqual(try a.all(Workout.self).count, 4)
        }
    }

    /// 页面开着时收到别处的修改，之后再改别的字段，不能把旧内容写回去
    func testOpenScreensDoNotWriteBackOldValues() async throws {
        let a = try Device(), b = try Device()
        try a.fill()
        try await settle(a, b)
        try a.holdEverything()
        let day = try XCTUnwrap(a.context.fetch(FetchDescriptor<Program>()).first).sortedDays[0]
        let workout = try XCTUnwrap(a.context.fetch(FetchDescriptor<Workout>()).first), id = workout.id
        let set = workout.sortedEntries[0].sortedSets[0]
        _ = (day.date, workout.note, set.weightKg)
        b.clock += 100
        try b.edit(Program.self) { $0.sortedDays[0].status = .done }
        try b.edit(Workout.self) { _ in
            let w = try XCTUnwrap(b.context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first)
            (w.note, w.sortedEntries[0].sortedSets[0].weightKg) = ("B 写的心得", 99)
        }
        try await b.sync(cloud)
        try await a.sync(cloud)
        XCTAssertEqual([day.status == .done, workout.note == "B 写的心得", set.weightKg == 99], [true, true, true], "页面上马上能看到")
        a.clock += 200
        day.date += 86400
        workout.feeling = 5
        set.reps = 3
        try a.context.save()
        try await settle(a, b)
        let w = try XCTUnwrap(b.all(Workout.self).first { $0.id == id })
        XCTAssertEqual([w.note, "\(w.feeling)", "\(w.sortedEntries[0].sortedSets[0].weightKg)", "\(w.sortedEntries[0].sortedSets[0].reps)"], ["B 写的心得", "5", "99.0", "3"])
        XCTAssertEqual(try b.all(Program.self).first?.sortedDays[0].status, .done)
    }

    /// 正在看的训练在别处删掉了：页面要能知道，不能崩溃
    func testDeletingWhatIsOnScreen() async throws {
        let a = try Device(), b = try Device()
        try a.fill()
        try await settle(a, b)
        try a.holdEverything()
        let workout = try XCTUnwrap(a.context.fetch(FetchDescriptor<Workout>()).first), id = workout.id
        XCTAssertTrue(workout.isAvailable)
        let w = try XCTUnwrap(b.context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first)
        b.context.delete(w)
        try await settle(b, a)
        XCTAssertFalse(workout.isAvailable)
        _ = (workout.name, workout.sortedEntries.count)
    }

    /// 首台手机登录空账号后，也要能收到别处的删除
    func testFirstPhoneReceivesDeletes() async throws {
        let a = try Device(), b = try Device()
        for i in 0..<3 { try a.addWorkout("\(i)", day: i) }
        try await a.sync(cloud)
        try await b.sync(cloud)
        try b.edit(Workout.self) { b.context.delete($0) }
        try await settle(b, a)
        XCTAssertEqual(try a.all(Workout.self).count, 2)
    }

    func testTurningPhotosOffAndOnUploadsThemAgain() async throws {
        let a = try Device(), b = try Device()
        try await setOptional([.photo, .cycle])
        try a.fill()
        try await a.sync(cloud)
        // 期间手机没有同步过，不知道关过
        try await setOptional([])
        try await setOptional([.photo, .cycle])
        try await a.sync(cloud)
        try await b.sync(cloud)
        XCTAssertEqual(try b.all(ProgressPhoto.self).count, 1)
        // 训练中只传不收时，刚关掉的分类不影响其他内容
        try await setOptional([.cycle])
        a.context.insert(ProgressPhoto(date: a.clock, pose: "side", imageData: Data("new".utf8)))
        let id = try a.addWorkout("训练", day: 5)
        try await a.sync(cloud, receives: false)
        try await b.sync(cloud)
        XCTAssertTrue(try b.all(Workout.self).contains { $0.id == id })
        XCTAssertEqual(try b.all(ProgressPhoto.self).count, 1)
    }

    /// 一台改动作安排，另一台只是自动顺延
    func testProgramEditsSurvivePostponing() async throws {
        let a = try Device(), b = try Device()
        try a.fill()
        try await settle(a, b)
        let items = try JSONEncoder().encode([PlannedExercise("新动作", 5, 5)])
        try a.edit(Program.self) { ($0.sortedDays[1].itemsData, $0.sortedDays[1].title) = (items, "改过的一天") }
        a.clock += 50
        do { try await a.sync(CutCloud(cloud, after: 0)) } catch is AccountError {}
        b.clock += 100
        try b.edit(Program.self) { p in for d in p.sortedDays { d.date += 86400 } }
        try b.edit(Program.self) { $0.name = "B 改的名字" }
        let dates = try b.all(Program.self).first?.sortedDays.map(\.date)
        try await b.sync(cloud)
        try await settle(a, b)
        for d in [a, b] {
            let p = try XCTUnwrap(d.all(Program.self).first)
            XCTAssertEqual([p.name, p.sortedDays[1].title], ["B 改的名字", "改过的一天"])
            XCTAssertEqual(p.sortedDays[1].itemsData, items)
            XCTAssertEqual(p.sortedDays.map(\.date), dates)
        }
        // 练完又取消，也是一种修改
        try a.edit(Program.self) { $0.sortedDays[0].status = .done }
        try await settle(a, b)
        try b.edit(Program.self) { $0.sortedDays[0].status = .pending }
        try a.edit(Program.self) { $0.sortedDays[2].title = "x" }
        try await a.sync(cloud)
        try await settle(b, a)
        XCTAssertEqual(try a.all(Program.self).first?.sortedDays.map(\.status), [.pending, .pending, .pending])
        XCTAssertEqual(try b.all(Program.self).first?.sortedDays[2].title, "x")
    }

    // MARK: - 两台都动过同一个模板

    private func addRoutine(_ name: String, _ keys: [String], order: Int, to d: Device) throws {
        let byKey = d.context.exercisesByKey(), routine = Routine(name: name)
        routine.order = order
        d.context.insert(routine)
        for key in keys { RoutineService.add(try XCTUnwrap(byKey[key], key), PlannedExercise(key, sets: [PlannedSet(reps: 10, weightKg: 60), PlannedSet(reps: 8, weightKg: 70)], rest: 90), to: routine, in: d.context) }
        try d.context.save()
    }
    private func routine(_ name: String, _ d: Device) throws -> Routine { try XCTUnwrap(d.context.fetch(FetchDescriptor<Routine>()).first { $0.name == name }, name) }
    /// 按顺序列出每个模板，和里面每个动作的安排
    private func routines(_ d: Device) throws -> [String] {
        try ModelContext(d.container).fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order)])).map { r in
            "\(r.name)：" + r.sortedItems.map { i in "\(i.exercise?.refKey ?? "?") \(i.planned.sets.map { "\(SetValues.number($0.weightKg))×\($0.reps)" }.joined(separator: " ")) 歇\(i.restSeconds)" }.joined(separator: "，")
        }
    }

    /// 一台给模板乙加了动作；另一台还没拉到，只复制了甲，或拖了一下顺序。乙只是挪了位置，新加的动作要留着
    func testReorderingKeepsWhatTheOtherPhoneAdded() async throws {
        for path in ["直接完整同步", "先只上传", "手动排序", "刚升级"] {
            if cloud is FakeCloud { cloud = FakeCloud() } else if path != "直接完整同步" { continue }
            let a = try Device(), b = try Device(), keys = a.context.exercisesByKey().keys.sorted()
            for (i, name) in ["甲", "乙"].enumerated() { try addRoutine(name, [keys[i]], order: i, to: a) }
            try await settle(a, b)
            if path == "刚升级" {
                // 旧版本没记模板上次同步时的样子，升级后同步一次就补上
                for d in [a, b] { d.state.bases = [:] }
                for d in [a, b] { try await d.sync(cloud) }
            }
            a.clock += 60
            RoutineService.add(try XCTUnwrap(a.context.exercisesByKey()[keys[5]]), PlannedExercise(keys[5], sets: [PlannedSet(reps: 12, weightKg: 20), PlannedSet(reps: 6, weightKg: 30)], rest: 45), to: try routine("乙", a), in: a.context)
            try await a.sync(cloud)
            b.clock += 600
            if path == "手动排序" { for (i, name) in ["乙", "甲"].enumerated() { try routine(name, b).order = i } } else { RoutineService.duplicate(try routine("甲", b), in: b.context) }
            if path == "先只上传" { try await b.sync(cloud, receives: false) }
            try await b.sync(cloud)
            try await settle(b, a)
            let c = try Device()
            try await c.sync(cloud)
            let first = "\(keys[0]) 60×10 70×8 歇90", second = "乙：\(keys[1]) 60×10 70×8 歇90，\(keys[5]) 20×12 30×6 歇45"
            let expected = path == "手动排序" ? [second, "甲：" + first] : ["甲：" + first, "甲 副本：" + first, second]
            for d in [a, b, c] { XCTAssertEqual(try routines(d), expected, path) }
        }
    }

    /// 两台改了同一个模板的不同地方：各留各的。改了同一处，留后改的；这边删掉的动作那边改过，就留着
    func testRoutineEditsOnTwoPhonesCombine() async throws {
        let a = try Device(), b = try Device(), keys = a.context.exercisesByKey().keys.sorted()
        try addRoutine("甲", Array(keys[0..<5]), order: 0, to: a)
        try await settle(a, b)
        a.clock += 60
        let mine = try routine("甲", a)
        // 休息时间一次性换成推荐值，就是每个动作只改休息
        for item in mine.sortedItems { item.restSeconds = 180 }
        RoutineService.add(try XCTUnwrap(a.context.exercisesByKey()[keys[7]]), PlannedExercise(keys[7], sets: [PlannedSet(reps: 5)], rest: 60), to: mine, in: a.context)
        try await a.sync(cloud)
        b.clock += 600
        let theirs = try routine("甲", b), items = theirs.sortedItems
        theirs.name = "甲，改名"
        items[1].take(PlannedExercise(keys[1], sets: [PlannedSet(reps: 3, weightKg: 100), PlannedSet(reps: 2, weightKg: 110)], rest: 90))
        items[2].restSeconds = 30
        RoutineService.move(theirs, from: [4], to: 0)
        RoutineService.remove(items[3], from: theirs, in: b.context)
        try await settle(b, a)
        let plain = "60×10 70×8"
        let expected = ["甲，改名：\(keys[4]) \(plain) 歇180，\(keys[0]) \(plain) 歇180，\(keys[1]) 100×3 110×2 歇180，\(keys[2]) \(plain) 歇30，\(keys[3]) \(plain) 歇180，\(keys[7]) 0×5 歇60"]
        for d in [a, b] { XCTAssertEqual(try routines(d).map { $0.replacingOccurrences(of: "，\(keys[3]) \(plain) 歇180", with: "") }, expected.map { $0.replacingOccurrences(of: "，\(keys[3]) \(plain) 歇180", with: "") }) }
        XCTAssertTrue(try routines(a)[0].contains(keys[3]), "那边改过休息，不能跟着删")

        // 两边都没再改那个动作，删掉就是删掉
        for d in [a, b] { d.clock += 6000 }
        RoutineService.remove(try XCTUnwrap(routine("甲，改名", a).sortedItems.first { $0.exercise?.refKey == keys[0] }), from: try routine("甲，改名", a), in: a.context)
        try await a.sync(cloud)
        try routine("甲，改名", b).note = "备注"
        try await settle(b, a)
        for d in [a, b] { XCTAssertFalse(try routines(d)[0].contains(keys[0])) }
        XCTAssertEqual(try routine("甲，改名", a).note, "备注")
    }

    func testDifferentSettingsChangedOnTwoPhones() async throws {
        let a = try Device(), b = try Device()
        a.preferences = ["unit": Data("kg".utf8), "goal": Data("2000".utf8)]
        try await settle(a, b)
        a.preferences["goal"] = Data("2500".utf8)
        b.preferences["unit"] = Data("lb".utf8)
        try await a.sync(cloud)
        b.clock += 100
        try await settle(b, a)
        XCTAssertEqual(a.preferences, ["unit": Data("lb".utf8), "goal": Data("2500".utf8)])
    }

    // MARK: - 旧的休息时长换成推荐值

    /// 和 AccountStore 里一样：先同步，再换
    private func upgradedSync(_ d: Device, _ defaults: UserDefaults) async throws -> Bool {
        let before = defaults.integer(forKey: Pref.defaultRest)
        let result = try await oldSync(d, defaults)
        return await RestReset.run(after: .init(keys: result.keys, uniformBefore: before), in: d.context, defaults: defaults, now: d.clock)
    }
    @discardableResult
    private func oldSync(_ d: Device, _ defaults: UserDefaults) async throws -> SyncResult {
        d.preferences = SyncPreferences.export(optional: [], from: defaults)
        let result = try await d.sync(cloud)
        SyncPreferences.apply(d.preferences, to: defaults)
        return result
    }
    private func withDefaults(_ body: (UserDefaults, UserDefaults) async throws -> Void) async throws {
        let names = ["rest-reset-sync-a", "rest-reset-sync-b"], old = Set(BackupStore.list().map(\.url))
        names.forEach { UserDefaults().removePersistentDomain(forName: $0) }
        defer {
            names.forEach { UserDefaults().removePersistentDomain(forName: $0) }
            for item in BackupStore.list() where !old.contains(item.url) { try? BackupStore.delete(item) }
        }
        try await body(XCTUnwrap(UserDefaults(suiteName: names[0])), XCTUnwrap(UserDefaults(suiteName: names[1])))
    }
    private func addRoutine(_ name: String, rest: Int, to d: Device) throws {
        let routine = Routine(name: name), item = RoutineItem(order: 0, exercise: try XCTUnwrap(d.context.exercisesByKey()["bench_press"]), restSeconds: rest)
        d.context.insert(routine)
        d.context.insert(item)
        item.routine = routine
        try d.context.save()
    }
    private func item(_ name: String, _ d: Device) throws -> RoutineItem {
        try XCTUnwrap(d.context.fetch(FetchDescriptor<Routine>()).first { $0.name == name }?.sortedItems.first, name)
    }
    private func bench(_ d: Device) throws -> Exercise { try XCTUnwrap(d.context.exercisesByKey()["bench_press"]) }

    /// 换好的值能传上去、不会被旧值盖回来；另一台没拉下来的改动不丢；另一台升级后不再换，之后手动设的留着
    func testRestResetReachesTheOtherPhoneOnce() async throws {
        XCTAssertTrue(BackupPreferences.isIncluded(RestReset.accountKey))
        XCTAssertFalse(BackupPreferences.isIncluded(RestReset.phoneKey))
        try await withDefaults { da, db in
            let a = try Device(), b = try Device()
            da.set(90, forKey: Pref.defaultRest)
            try bench(a).defaultRest = 240
            try addRoutine("旧模板", rest: 90, to: a)
            for _ in 0..<2 { try await oldSync(a, da); try await oldSync(b, db) }
            XCTAssertEqual([db.integer(forKey: Pref.defaultRest), try bench(b).defaultRest, try item("旧模板", b).restSeconds], [90, 240, 90])

            // b 改了组数，a 还没拉下来就升级了
            b.clock += 60
            try item("旧模板", b).sets = 6
            try await oldSync(b, db)
            a.clock += 120
            let first = try await upgradedSync(a, da)
            XCTAssertTrue(first)
            XCTAssertEqual([try item("旧模板", a).sets, try item("旧模板", a).restSeconds, try bench(a).defaultRest, da.integer(forKey: Pref.defaultRest)], [6, 180, 0, 0])

            // 之后手动设的
            a.clock += 60
            try bench(a).defaultRest = 100
            da.set(75, forKey: Pref.defaultRest)
            let again = try await upgradedSync(a, da)
            XCTAssertFalse(again)

            b.clock += 300
            let second = try await upgradedSync(b, db)
            XCTAssertFalse(second, "账号里的已经换过")
            for (d, defaults) in [(a, da), (b, db)] {
                let ran = try await upgradedSync(d, defaults)
                XCTAssertFalse(ran)
                XCTAssertEqual([try item("旧模板", d).sets, try item("旧模板", d).restSeconds, try bench(d).defaultRest, defaults.integer(forKey: Pref.defaultRest)], [6, 180, 100, 75])
            }
            try await settle(a, b)
        }
    }

    /// 没登录时已经换过、之后又自己设了；再登录一个还是旧值的账号：只换从账号拉下来的
    func testSigningInAfterRestReset() async throws {
        try await withDefaults { old, mine in
            let a = try Device(), b = try Device()
            old.set(90, forKey: Pref.defaultRest)
            try bench(a).defaultRest = 240
            try addRoutine("账号里的", rest: 90, to: a)
            try await oldSync(a, old)

            try addRoutine("手机里的", rest: 90, to: b)
            await RestReset.run(in: b.context, defaults: mine, now: b.clock)
            XCTAssertEqual(try item("手机里的", b).restSeconds, 180)
            try item("手机里的", b).restSeconds = 210
            mine.set(75, forKey: Pref.defaultRest)

            b.clock += 60
            let ran = try await upgradedSync(b, mine)
            XCTAssertTrue(ran)
            XCTAssertEqual([try item("账号里的", b).restSeconds, try item("手机里的", b).restSeconds, try bench(b).defaultRest, mine.integer(forKey: Pref.defaultRest)], [180, 210, 0, 75])
            try await oldSync(b, mine)
            try await oldSync(a, old)
            XCTAssertEqual([try item("账号里的", a).restSeconds, try item("手机里的", a).restSeconds, try bench(a).defaultRest, old.integer(forKey: Pref.defaultRest)], [180, 210, 0, 75])
        }
    }

    func testFullCloudStillAcceptsDeletes() async throws {
        guard let fake = cloud as? FakeCloud else { throw XCTSkip("要能限制空间") }
        try await setOptional([.photo])
        let a = try Device()
        for i in 0..<5 { a.context.insert(ProgressPhoto(date: a.clock, pose: "front", imageData: Data("\(i)".utf8))) }
        try await a.sync(cloud)
        await fake.setLimit(0)
        for p in try a.context.fetch(FetchDescriptor<ProgressPhoto>()).prefix(3) { a.context.delete(p) }
        for i in 0..<5 { try a.addWorkout("\(i)", day: i) }
        do { try await a.sync(cloud); XCTFail("要告诉用户空间满了") } catch let error as AccountError { XCTAssertEqual(error.code, "quota_exceeded") } catch { throw error }
        let bodies = await fake.bodies
        XCTAssertEqual(bodies.keys.filter { $0.hasPrefix("photo/") }.count, 2)
        XCTAssertEqual(bodies.keys.filter { $0.hasPrefix("workout/") }.count, 3, "腾出来的地方马上能用")
        await fake.setLimit(nil)
        try await a.sync(cloud)
        let all = await fake.bodies
        XCTAssertEqual(all.keys.filter { $0.hasPrefix("workout/") }.count, 5)
    }

    /// 云端丢了图片：不影响其他内容，本机的图不清空，有原图的手机会补传
    func testLostImagesHeal() async throws {
        guard let fake = cloud as? FakeCloud else { throw XCTSkip("要能弄丢图片") }
        try await setOptional([.photo])
        let a = try Device(), b = try Device()
        try a.fill()
        try await a.sync(cloud)
        await fake.loseBlobs()
        try await b.sync(cloud)
        XCTAssertEqual(try b.all(Workout.self).count, 3)
        XCTAssertTrue(try b.all(ProgressPhoto.self).isEmpty)
        for d in [a, b] { d.clock += 8 * 86400 }
        try await a.sync(cloud)
        let count = await fake.blobCount
        XCTAssertEqual(count, 2, "照片和动作配图；食物不再上传")
        try await b.sync(cloud)
        XCTAssertEqual(try b.all(ProgressPhoto.self).first?.imageData, Data("body".utf8))
        XCTAssertEqual(try b.all(Exercise.self).first { $0.isCustom }?.imageData, Data("picture".utf8))
        try await settle(a, b)
    }

    func testRecordsFromNewerVersionsAreReadAfterUpdating() async throws {
        guard cloud is FakeCloud else { throw XCTSkip("真实服务器不收未知分类") }
        let a = try Device(), source = try Device()
        try source.addWorkout("新格式")
        let good = try XCTUnwrap(source.contents().first { $0.key.hasPrefix("workout/") })
        let id = String(good.key.dropFirst(8))
        _ = try await cloud.push([SyncChange(kind: "workout", id: id, base: 0, at: 1, body: "{\"row\":{\"shape\":2}}", blobs: []), SyncChange(kind: "mood", id: "m", base: 0, at: 1, body: "{}", blobs: [])])
        try await a.sync(cloud)
        XCTAssertEqual(a.state.skipped, ["workout/\(id)", "mood/m"])
        XCTAssertTrue(try a.all(Workout.self).isEmpty)
        let again = try await a.sync(cloud)
        XCTAssertEqual(again.sent, 0, "看不懂也不能覆盖云端")
        a.state.appVersion = "0"
        try await a.sync(cloud)
        XCTAssertEqual(a.state.skipped, ["workout/\(id)", "mood/m"], "升级后重新读过一遍")
    }

    /// 三台手机随机增删改、随机断网，最后必须完全一致，而且没人删过的都还在
    func testRandomEditsWithBadNetworkConverge() async throws {
        // 加大力度时用环境变量指定种子范围，如 GYMGANG_SEEDS=1-50
        let range = (ProcessInfo.processInfo.environment["GYMGANG_SEEDS"] ?? "1-6").split(separator: "-").compactMap { UInt64($0) }
        for seed in range[0]...range[1] {
            try await setUp()
            try await setOptional(Set(SyncKind.optional))
            var random = SeededRandom(seed)
            let devices = [try Device(), try Device(), try Device()]
            let flaky = FlakyCloud(base: cloud, dice: .init(seed: seed, chance: 0.15))
            var kept: Set<UUID> = []
            try devices[0].fill()
            for step in 0..<45 {
                let d = devices.randomElement(using: &random)!
                d.clock += Double.random(in: 1...500, using: &random)
                let context = d.context
                func pick<T: PersistentModel>(_ type: T.Type) throws -> T? { try context.fetch(FetchDescriptor<T>()).sorted { "\($0.persistentModelID)" < "\($1.persistentModelID)" }.randomElement(using: &random) }
                switch Int.random(in: 0..<13, using: &random) {
                case 0, 1: kept.insert(try d.addWorkout("第 \(step) 步", day: step, entries: Int.random(in: 1...3, using: &random)))
                case 2: if let w = try pick(Workout.self) { w.note = "改于 \(step)" }
                case 3: if let s = try pick(SetEntry.self) { s.reps = step }
                case 4: if let e = try pick(WorkoutEntry.self), (e.workout?.entries?.count ?? 0) > 1 { context.delete(e) }
                case 5: if let w = try pick(Workout.self), !kept.contains(w.id) { context.delete(w) }
                case 6: if let e = try pick(Exercise.self) { e.note = Bool.random(using: &random) ? "" : "备注 \(step)" }
                case 7: if let m = try pick(BodyMetric.self), Bool.random(using: &random) { m.value += 1 } else { context.insert(BodyMetric(date: d.clock, kind: .waist, value: 80)) }
                case 8: if let day = try pick(ProgramDay.self) { day.status = .done }
                case 9: if let r = try pick(Routine.self) { context.delete(r) } else { context.insert(Routine(name: "模板 \(step)")) }
                case 10, 11:
                    // 开始一场，或把正在练的练完
                    if let w = context.activeWorkout { w.endedAt = w.startedAt.addingTimeInterval(Double(step + 1)) } else {
                        let id = try d.addWorkout("正在练 \(step)", day: step)
                        kept.insert(id)
                        try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first?.endedAt = nil
                    }
                default: context.insert(ProgressPhoto(date: d.clock, pose: "side", imageData: Data("照片 \(seed) \(step)".utf8)))
                }
                try context.save()
                // 半数情况下页面还开着，手里是之前读到的对象
                if seed % 2 == 0 { try d.holdEverything() }
                for d in devices where Int.random(in: 0..<3, using: &random) == 0 {
                    do { try await d.sync(flaky, receives: Int.random(in: 0..<4, using: &random) > 0) } catch is AccountError {}
                }
            }
            for d in devices { d.clock += 1000; if let w = d.context.activeWorkout { w.endedAt = w.startedAt.addingTimeInterval(999) } }
            try await settle(devices[0], devices[1], devices[2])
            let left = try await drafts()
            XCTAssertEqual(left.count, 0, "都练完了，不该剩下草稿，种子 \(seed)")
            for d in devices { XCTAssertTrue(try kept.isSubset(of: Set(d.all(Workout.self).map(\.id))), "没人删过的训练不能丢，种子 \(seed)") }
        }
    }

    func testLargeHistoryIsFastEnough() async throws {
        let a = try Device(), b = try Device()
        for i in 0..<600 { try a.addWorkout("训练 \(i)", day: i, entries: 5, sets: 4) }
        func time(_ work: () async throws -> Void) async rethrows -> Double { let t = Date(); try await work(); return Date().timeIntervalSince(t) }
        let first = try await time { try await a.sync(cloud) }, idle = try await time { try await a.sync(cloud, receives: false) }, restore = try await time { try await b.sync(cloud) }
        var hashes: [String: String] = [:]
        let read = try await time { _ = try SyncSnapshot(ModelContext(a.container), optional: [], preferences: [:], photoHashes: &hashes) }
        print("600 次训练（1.2 万组）：首次上传 \(first) 秒，没有改动时 \(idle) 秒，新手机下载 \(restore) 秒，读一遍 \(read) 秒")
        same(try a.contents(), try b.contents())
        XCTAssertLessThan(idle, 6)
    }

    func testBuiltInExercisesUntouchedAreNotUploaded() async throws {
        let a = try Device()
        try await a.sync(cloud)
        XCTAssertEqual(Array(a.state.marks.keys), ["prefs/main"])
    }

    func testPreferencesRoundTrip() throws {
        let name = "sync-test-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name)), other = try XCTUnwrap(UserDefaults(suiteName: name + "b"))
        defer { defaults.removePersistentDomain(forName: name); other.removePersistentDomain(forName: name + "b") }
        defaults.set(2200.5, forKey: "training.test")
        defaults.set(true, forKey: "cycleEnabled")
        defaults.set("secret", forKey: "somethingElse")
        var values = SyncPreferences.export(optional: Set(SyncKind.optional), from: defaults)
        XCTAssertNil(values["cycleEnabled"], "有没有开过经期不再上传")
        XCTAssertNil(values["somethingElse"])
        values["somethingElse"] = values["training.test"]
        SyncPreferences.apply(values, to: other)
        XCTAssertEqual(other.double(forKey: "training.test"), 2200.5)
        XCTAssertNil(other.persistentDomain(forName: name + "b")?["somethingElse"], "云端不能写任意设置")
    }
}

// MARK: - 退出登录后恢复备份

/// 退出登录后在本机替换数据，再登录时不能删掉云端和其他手机上的训练。
/// 走完整登录流程的几个要先开本机开发服务器，再设环境变量 GYMGANG_SERVER，地址要和 App 连的一样
@MainActor
final class SignedOutRestoreTests: XCTestCase {
    private var savedFiles: [String: Data]?, oldBackups: Set<URL> = [], savedSettings: [String: Any] = [:]
    /// 登录后会换一次休息时长，记在 App 自己的设置里
    private let settings = [RestReset.accountKey, RestReset.phoneKey, Pref.defaultRest]

    override func setUp() async throws {
        guard AccountStore.shared.profile == nil else { throw XCTSkip("这个模拟器上登录着账号，不去动它") }
        let names = [AccountFiles.profile, AccountFiles.sync]
        savedFiles = Dictionary(uniqueKeysWithValues: names.compactMap { name in (try? Data(contentsOf: AccountFiles.folder.appending(path: name))).map { (name, $0) } })
        names.forEach(AccountFiles.delete)
        oldBackups = Set(BackupStore.list().map(\.url))
        for key in settings {
            savedSettings[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
    override func tearDown() async throws {
        guard let savedFiles else { return }
        AccountKeychain.delete()
        [AccountFiles.profile, AccountFiles.sync].forEach(AccountFiles.delete)
        for (name, data) in savedFiles { try data.write(to: AccountFiles.folder.appending(path: name)) }
        for item in BackupStore.list() where !oldBackups.contains(item.url) { try BackupStore.delete(item) }
        for key in settings { UserDefaults.standard.set(savedSettings[key], forKey: key) }
    }

    private func names(_ d: Device) throws -> [String] { try d.all(Workout.self).map(\.name).sorted() }
    private func file(_ d: Device) throws -> BackupFile { try BackupService.makeFile(from: ModelContext(d.container), includesImages: true) }
    private func rename(_ id: UUID, _ name: String, on d: Device) throws {
        try XCTUnwrap(d.context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first).name = name
        try d.context.save()
    }
    private func delete(_ id: UUID, on d: Device) throws {
        d.context.delete(try XCTUnwrap(d.context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first))
        try d.context.save()
    }

    /// 不用服务器：退出时留下进度 → 替换 → 重启 App → 过了三个月才登录，中途还断过网
    func testReplacingNeverDeletesTheCloud() async throws {
        for cut in 0..<6 {
            let cloud = FakeCloud(), a = try Device(), b = try Device()
            let first = try a.addWorkout("甲", day: 0)
            for d in [a, b, a] { try await d.sync(cloud) }
            let backup = try file(a)
            // 备份之后，另一台改了甲，这台练了乙
            for d in [a, b] { d.clock += 1000 }
            try rename(first, "甲，改过", on: b)
            try a.addWorkout("乙", day: 1)
            for d in [a, b, a] { try await d.sync(cloud) }
            XCTAssertEqual(try names(a), ["乙", "甲，改过"])

            a.state.userID = "账号"
            AccountFiles.write(a.state, AccountFiles.sync)
            _ = try await BackupActions.restore(backup, mode: .replace, in: a.context, account: AccountStore())
            XCTAssertEqual(try names(a), ["甲"], "本机变成备份里的样子")
            a.state = try XCTUnwrap(AccountFiles.read(SyncState.self, AccountFiles.sync))
            XCTAssertEqual(a.state.userID, "账号", "登录别的账号时还要能认出来")

            try a.addWorkout("丙", day: 2)
            for d in [a, b] { d.clock += 90 * 86400 }
            do { try await a.sync(CutCloud(cloud, after: cut)) } catch is AccountError {}
            for d in [a, b, a, b] { try await d.sync(cloud) }
            for d in [a, b] { XCTAssertEqual(try names(d), ["丙", "乙", "甲，改过"], "第 \(cut) 步断网") }
            let bodies = await cloud.bodies
            XCTAssertEqual(bodies.keys.filter { $0.hasPrefix("workout/") }.count, 3)
        }
    }

    /// 没替换成：数据没变，退出期间的修改和删除登录后照常上传
    func testFailedReplaceKeepsProgress() async throws {
        let cloud = FakeCloud(), a = try Device(), b = try Device()
        let first = try a.addWorkout("甲", day: 0), backup = try file(a), second = try a.addWorkout("乙", day: 1)
        for d in [a, b, a] { try await d.sync(cloud) }
        a.state.userID = "账号"
        AccountFiles.write(a.state, AccountFiles.sync)
        let before = try XCTUnwrap(AccountFiles.read(SyncState.self, AccountFiles.sync))
        for d in [a, b] { d.clock += 1000 }
        try rename(first, "甲，退出后改的", on: a)
        try delete(second, on: a)

        // 开始替换之后，又从手表或 Siri 开始了一次训练，写数据库时会拒绝
        let store = AccountStore(), restoring = Task { try await BackupActions.restore(backup, mode: .replace, in: a.context, account: store) }
        while !UIApplication.shared.isIdleTimerDisabled { await Task.yield() }
        let running = Workout(name: "进行中")
        a.context.insert(running)
        try a.context.save()
        do {
            _ = try await restoring.value
            XCTFail("应该失败")
        } catch { XCTAssertTrue(error is BackupService.RestoreError, "\(error)") }
        a.context.delete(running)
        try a.context.save()
        XCTAssertEqual(try names(a), ["甲，退出后改的"])
        a.state = try XCTUnwrap(AccountFiles.read(SyncState.self, AccountFiles.sync))
        XCTAssertEqual(a.state, before)

        for d in [a, b, a] { try await d.sync(cloud) }
        XCTAssertEqual([try names(a), try names(b)], [["甲，退出后改的"], ["甲，退出后改的"]])

        // 写到一半 App 被杀，分不清写没写成：进度这时已经清了，下次登录只合并
        AccountFiles.write(before, AccountFiles.sync)
        let during = try await store.replaceLocally { AccountFiles.read(SyncState.self, AccountFiles.sync) }
        XCTAssertEqual(during?.userID, "账号")
        XCTAssertEqual(during?.marks.isEmpty, true)
    }

    /// 旧版本的进度读不出来，就认不出数据属于哪个账号
    func testOldProgressStillReads() throws {
        var state = SyncState(userID: "账号")
        state.tracksReplace = true
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "tracksReplace"))
        let old = try JSONDecoder().decode(SyncState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.userID, "账号")
        XCTAssertNil(old.tracksReplace)
    }

    /// 0.2.0 写的进度，那时还没有后来加的几项
    private func makeOldest(_ state: SyncState) throws -> Data {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        for key in ["drafts", "tracksReplace", "restoredAt"] { json.removeValue(forKey: key) }
        return try JSONSerialization.data(withJSONObject: json)
    }

    /// 从 0.2.0 升级，离线改过的成绩还没上传：读得出进度，才知道是这边改过，不会被云端的旧成绩盖掉
    func testUpgradingFromTheFirstFormatKeepsOfflineEdits() async throws {
        let cloud = FakeCloud(), a = try Device(), b = try Device()
        try a.addWorkout("甲", day: 0, entries: 1, sets: 1)
        for d in [a, b, a] { try await d.sync(cloud) }
        a.state.userID = "账号"
        let before = a.state
        try a.edit(SetEntry.self) { ($0.weightKg, $0.reps) = (85, 6) }
        a.state = try JSONDecoder().decode(SyncState.self, from: makeOldest(a.state))
        XCTAssertEqual([a.state.userID, a.state.storeID, a.state.instance, a.state.appVersion], ["账号", before.storeID, before.instance, before.appVersion])
        XCTAssertEqual(a.state.cursor, before.cursor)
        XCTAssertEqual(a.state.marks, before.marks)
        XCTAssertEqual(a.state.drafts, [:])
        a.clock += 60
        for _ in 0..<2 {
            for d in [a, b] { try await d.sync(cloud) }
            for d in [a, b] { XCTAssertEqual(try d.all(SetEntry.self).map { [$0.weightKg, Double($0.reps)] }, [[85, 6]]) }
        }
    }

    /// 只有一个空壳也读得出来；内容坏了要和「没有进度」分得开，不能当成新手机
    func testUnreadableProgressIsNotANewPhone() throws {
        XCTAssertEqual(try JSONDecoder().decode(SyncState.self, from: Data("{}".utf8)), SyncState())
        XCTAssertEqual(AccountFiles.progress(), .none)
        AccountFiles.write(SyncState(userID: "账号"), AccountFiles.sync)
        XCTAssertEqual(AccountFiles.progress(), .saved(SyncState(userID: "账号")))
        for broken in [#"{"userID":"账号","marks":{"workout/1":{"rev":"三"}}}"#, #"{"userID":"账"#, ""] {
            try Data(broken.utf8).write(to: AccountFiles.folder.appending(path: AccountFiles.sync))
            XCTAssertEqual(AccountFiles.progress(), .unreadable, broken)
        }
    }

    // MARK: 恢复以后又改过

    private func routine(_ name: String, on d: Device) throws -> Routine { try XCTUnwrap(d.context.fetch(FetchDescriptor<Routine>()).first { $0.name == name }, name) }
    private func signOut(_ d: Device) {
        d.state.userID = "账号"
        AccountFiles.write(d.state, AccountFiles.sync)
    }
    private func restore(_ backup: BackupFile, _ mode: BackupService.Mode, on d: Device) async throws {
        _ = try await BackupActions.restore(backup, mode: mode, in: d.context, account: AccountStore())
        d.state = try XCTUnwrap(AccountFiles.read(SyncState.self, AccountFiles.sync))
        XCTAssertEqual(d.state.userID, "账号")
    }

    /// 退出后用备份替换，接着又改了、删了备份里就有的：登录后照用户最后改的。没再动过的以云端为准，云端删掉的留着
    func testEditsAfterReplacingSurviveSigningIn() async throws {
        for (step, cut) in [Int?.none, 2, 4, 6].enumerated() {
            let cloud = FakeCloud(), a = try Device(), b = try Device()
            let old = try a.addWorkout("甲", day: 0), removed = try a.addWorkout("乙", day: 1), gone = try a.addWorkout("丁", day: 3), later = try a.addWorkout("戊", day: 4)
            for name in ["模板一", "模板二"] {
                let r = Routine(name: name)
                a.context.insert(r)
                RoutineService.add(try XCTUnwrap(a.context.exercisesByKey().values.min { $0.seedKey < $1.seedKey }), PlannedExercise("x", 3, 10), to: r, in: a.context)
            }
            for d in [a, b, a] { try await d.sync(cloud) }
            let backup = try file(a)
            // 备份之后又改过、都同步好了，再退出
            for d in [a, b] { d.clock += 1000 }
            try rename(old, "甲，云端新的", on: b)
            try rename(removed, "乙，云端新的", on: b)
            try delete(gone, on: b)
            try routine("模板二", on: b).note = "云端新的"
            for d in [b, a, b] { try await d.sync(cloud) }
            signOut(a)
            try await restore(backup, .replace, on: a)
            XCTAssertEqual(try names(a), ["丁", "乙", "戊", "甲"])

            try routine("模板一", on: a).name = "模板一，恢复后改的"
            try delete(removed, on: a)
            try delete(later, on: a)
            try a.addWorkout("丙", day: 2)
            // 这边删了戊，另一台在恢复之后还改过它：留着
            b.clock = Date().addingTimeInterval(3600)
            try rename(later, "戊，另一台后改的", on: b)
            try await b.sync(cloud)

            a.clock = Date().addingTimeInterval(7200)
            if let cut { do { try await a.sync(CutCloud(cloud, after: cut)) } catch is AccountError {} }
            if step == 1 { try await a.sync(cloud, receives: false) }
            for d in [a, b, a, b] { try await d.sync(cloud) }
            for d in [a, b] {
                XCTAssertEqual(try names(d), ["丁", "丙", "戊，另一台后改的", "甲，云端新的"], "\(step)")
                XCTAssertEqual(try d.all(Routine.self).map { "\($0.name) \($0.note) \($0.sortedItems.count)" }.sorted(), ["模板一，恢复后改的  1", "模板二 云端新的 1"])
            }
        }
    }

    /// 取消过的收藏、隐藏、备注和单独休息时长，不会从旧备份回到别的手机上
    func testOldSettingsDoNotComeBack() async throws {
        let cloud = FakeCloud(), a = try Device(), b = try Device()
        func exercises(_ d: Device) throws -> [Exercise] { try d.context.fetch(FetchDescriptor<Exercise>(sortBy: [SortDescriptor(\.seedKey)])) }
        func settings(_ d: Device) throws -> [String] { try exercises(d).prefix(3).map { "\($0.isFavorite) \($0.isHidden) \($0.isKeyLift) \($0.defaultRest) \($0.note) \($0.imageData != nil)" } }
        for e in try exercises(a).prefix(3) { (e.isFavorite, e.isHidden, e.isKeyLift, e.defaultRest, e.note, e.imageData) = (true, true, true, 240, "旧备注", Data("旧图".utf8)) }
        for d in [a, b, a] { try await d.sync(cloud) }
        let backup = try file(a)
        for d in [a, b] { d.clock += 1000 }
        // 第一个全部取消，第二个只剩备注，第三个没动
        for (i, e) in try exercises(a).prefix(2).enumerated() { (e.isFavorite, e.isHidden, e.isKeyLift, e.defaultRest, e.note, e.imageData) = (false, false, false, 0, i == 0 ? "" : "新备注", nil) }
        for d in [a, b, a] { try await d.sync(cloud) }
        let expected = ["false false false 0  false", "false false false 0 新备注 false", "true true true 240 旧备注 true"]
        XCTAssertEqual(try settings(b), expected)
        signOut(a)
        try await restore(backup, .replace, on: a)
        XCTAssertEqual(try settings(a), Array(repeating: expected[2], count: 3))
        a.clock += 1000
        for d in [a, b, a, b] { try await d.sync(cloud) }
        XCTAssertEqual([try settings(a), try settings(b)], [expected, expected])
    }

    /// 退出后用「合并」找回误删的：别的手机改过的以那边为准；哪里都没有的照样找回来；退出期间自己改的不动
    func testMergedOldCopiesDoNotOverwriteNewerOnes() async throws {
        for hasPulled in [false, true] {
            let cloud = FakeCloud(), a = try Device(), b = try Device()
            let first = try a.addWorkout("甲", day: 0), second = try a.addWorkout("乙", day: 1), third = try a.addWorkout("丙", day: 2)
            for d in [a, b, a] { try await d.sync(cloud) }
            let backup = try file(a)
            for d in [a, b] { d.clock += 1000 }
            try delete(third, on: b)
            try rename(first, "甲，另一台改过", on: b)
            try await b.sync(cloud)
            if hasPulled { for d in [a, b] { try await d.sync(cloud) } }
            signOut(a)
            try delete(first, on: a)
            try rename(second, "乙，退出后改的", on: a)
            if !hasPulled { try delete(third, on: a) }
            let note = try XCTUnwrap(a.context.fetch(FetchDescriptor<Exercise>(sortBy: [SortDescriptor(\.seedKey)])).first)
            note.note = "退出后写的"
            try a.context.save()
            try await restore(backup, .merge, on: a)
            XCTAssertEqual(try names(a), ["丙", "乙，退出后改的", "甲"])
            for d in [a, b] { d.clock += 1000 }
            for d in [a, b, a, b] { try await d.sync(cloud) }
            for d in [a, b] {
                XCTAssertEqual(try names(d), ["丙", "乙，退出后改的", "甲，另一台改过"], "\(hasPulled)")
                XCTAssertEqual(try d.all(Exercise.self).filter { !$0.note.isEmpty }.map(\.note), ["退出后写的"])
            }
        }
    }

    // MARK: 完整登录流程
    // MARK: 完整登录流程

    /// 用假账号直接连服务器，当作另一台手机
    private func api(_ name: String) async throws -> AccountAPI {
        guard let server = ProcessInfo.processInfo.environment["GYMGANG_SERVER"].flatMap(URL.init), server == AccountConfig.server else { throw XCTSkip("没有开发服务器") }
        var api = AccountAPI(server: server)
        api.token = try await waitingForLimit { [api] in try await api.signIn(credential(name), device: "test").token }
        return api
    }
    private func credential(_ name: String) -> AccountAPI.Credential { .init(provider: "dev", fields: ["name": name]) }
    private func account(_ name: String) -> String { "\(name)-\(UUID().uuidString.prefix(8))" }
    /// 每次都新建，等于重启了 App
    private func launch(_ d: Device) async -> AccountStore {
        let store = AccountStore()
        store.start(d.container)
        if store.profile != nil { _ = await store.sync().value }
        return store
    }
    private func signIn(_ name: String, on d: Device) async throws -> AccountStore {
        let store = await launch(d)
        try await waitingForLimit { try await store.signIn(credential(name)) }
        _ = await store.sync().value
        return store
    }
    private func cloudNames(_ api: AccountAPI) async throws -> [String] {
        let d = try Device()
        try await d.sync(api)
        return try names(d)
    }
    /// 登录、同步好甲和乙再退出。返回只有甲的备份
    private func prepare(_ name: String, _ a: Device, _ b: Device, _ cloud: AccountAPI, signsOut: Bool = true) async throws -> (store: AccountStore, backup: BackupFile, first: UUID, second: UUID) {
        let store = try await signIn(name, on: a), first = try a.addWorkout("甲", day: 0), backup = try file(a), second = try a.addWorkout("乙", day: 1)
        _ = await store.sync().value
        try await b.sync(cloud)
        XCTAssertEqual(try names(b), ["乙", "甲"])
        if signsOut { try await store.signOut(everywhere: false) }
        return (store, backup, first, second)
    }

    func testSameAccount() async throws {
        let name = account("same"), cloud = try await api(name), a = try Device(), b = try Device()
        let (store, backup, _, _) = try await prepare(name, a, b, cloud)
        _ = try await BackupActions.restore(backup, mode: .replace, in: a.context, account: store)
        XCTAssertEqual(try names(a), ["甲"])

        let again = try await signIn(name, on: a)
        XCTAssertNil(again.awaitingMerge)
        for _ in 0..<2 {
            _ = await again.sync().value
            try await b.sync(cloud)
            let kept = try await cloudNames(cloud)
            XCTAssertEqual([try names(a), try names(b), kept], Array(repeating: ["乙", "甲"], count: 3))
        }
    }

    func testAnotherAccount() async throws {
        let one = account("one"), two = account("two"), cloud = try await api(one), other = try await api(two), a = try Device(), b = try Device(), c = try Device()
        try c.addWorkout("另一个账号的", day: 5)
        try await c.sync(other)
        let (store, backup, _, _) = try await prepare(one, a, b, cloud)
        _ = try await BackupActions.restore(backup, mode: .replace, in: a.context, account: store)

        // 先问要不要合并。取消的话两边都不变
        var next = await launch(a)
        try await waitingForLimit { try await next.signIn(credential(two)) }
        XCTAssertNotNil(next.awaitingMerge)
        try await next.resolveMerge(false)
        XCTAssertEqual(try names(a), ["甲"])
        // 合并
        next = await launch(a)
        try await waitingForLimit { try await next.signIn(credential(two)) }
        try await next.resolveMerge(true)
        _ = await next.sync().value
        var kept = [try await cloudNames(cloud), try await cloudNames(other)]
        XCTAssertEqual(kept, [["乙", "甲"], ["另一个账号的", "甲"]])
        // 再换回原来的账号
        try await next.signOut(everywhere: false)
        try await waitingForLimit { try await next.signIn(credential(one)) }
        XCTAssertNotNil(next.awaitingMerge)
        try await next.resolveMerge(true)
        _ = await next.sync().value
        kept = [try await cloudNames(cloud), try await cloudNames(other)]
        XCTAssertEqual(kept, [["乙", "另一个账号的", "甲"], ["另一个账号的", "甲"]])
    }

    /// 自己删的，退出期间删的也算，照常同步
    func testDeletingByHandStillSyncs() async throws {
        let name = account("delete"), cloud = try await api(name), a = try Device(), b = try Device()
        let (_, _, first, second) = try await prepare(name, a, b, cloud)
        try delete(first, on: a)
        let store = try await signIn(name, on: a)
        try await b.sync(cloud)
        XCTAssertEqual(try names(b), ["乙"])
        try delete(second, on: a)
        _ = await store.sync().value
        try await b.sync(cloud)
        XCTAssertEqual(try names(b), [])
    }

    /// 退出后选「合并」：只补不删，退出期间自己删的照常同步
    func testMergingWhileSignedOut() async throws {
        let name = account("merge"), cloud = try await api(name), a = try Device(), b = try Device()
        let (store, backup, first, _) = try await prepare(name, a, b, cloud)
        try delete(first, on: a)
        _ = try await BackupActions.restore(backup, mode: .merge, in: a.context, account: store)
        let third = try a.addWorkout("丙", day: 2)
        let again = try await signIn(name, on: a)
        try await b.sync(cloud)
        XCTAssertEqual([try names(a), try names(b)], [["丙", "乙", "甲"], ["丙", "乙", "甲"]])
        try await again.signOut(everywhere: false)
        try delete(third, on: a)
        _ = try await BackupActions.restore(backup, mode: .merge, in: a.context, account: again)
        _ = try await signIn(name, on: a)
        try await b.sync(cloud)
        XCTAssertEqual([try names(a), try names(b)], [["乙", "甲"], ["乙", "甲"]])
    }

    /// 登录着替换，确认时已经说明会影响其他设备
    func testReplacingWhileSignedInReachesOtherPhones() async throws {
        let name = account("signed-in"), cloud = try await api(name), a = try Device(), b = try Device()
        let (store, backup, _, _) = try await prepare(name, a, b, cloud, signsOut: false)
        _ = try await BackupActions.restore(backup, mode: .replace, in: a.context, account: store)
        _ = await store.sync().value
        try await b.sync(cloud)
        let kept = try await cloudNames(cloud)
        XCTAssertEqual([try names(a), try names(b), kept], [["甲"], ["甲"], ["甲"]])
    }

    /// 在旧版本里退出、替换，升级后才登录
    func testReplacedBeforeUpgrading() async throws {
        let name = account("upgrade"), cloud = try await api(name), a = try Device(), b = try Device()
        let (_, backup, _, _) = try await prepare(name, a, b, cloud)
        try BackupService.restore(backup, mode: .replace, in: ModelContext(a.container))
        BackupActions.refetch(a.context)
        try makeOldFormat()
        _ = try await signIn(name, on: a)
        try await b.sync(cloud)
        let kept = try await cloudNames(cloud)
        XCTAssertEqual([try names(a), try names(b), kept], Array(repeating: ["乙", "甲"], count: 3))
    }

    /// 升级时登录着：没传完的改动和删除都接着传
    func testUpgradingWhileSignedIn() async throws {
        let name = account("signed-in-upgrade"), cloud = try await api(name), a = try Device(), b = try Device()
        let (_, _, first, second) = try await prepare(name, a, b, cloud, signsOut: false)
        try makeOldFormat()
        try delete(first, on: a)
        try rename(second, "乙，改过", on: a)
        let store = await launch(a)
        try await b.sync(cloud)
        XCTAssertEqual(try names(b), ["乙，改过"])
        // 升级后再退出、删除，也照常
        try await store.signOut(everywhere: false)
        try delete(second, on: a)
        _ = try await signIn(name, on: a)
        try await b.sync(cloud)
        XCTAssertEqual(try names(b), [])
    }

    /// 网很慢：登录还没成功就去替换了
    func testSigningInWhileReplacing() async throws {
        for delay in [0, 60, 150] {
            let name = account("race"), cloud = try await api(name), a = try Device(), b = try Device()
            let (store, backup, _, _) = try await prepare(name, a, b, cloud)
            let restoring = Task { try await BackupActions.restore(backup, mode: .replace, in: a.context, account: store) }
            try await Task.sleep(for: .milliseconds(delay))
            try await waitingForLimit { try await store.signIn(credential(name)) }
            _ = try await restoring.value
            for _ in 0..<2 { _ = await store.sync().value }
            try await b.sync(cloud)
            XCTAssertEqual([try names(a), try names(b)], [["乙", "甲"], ["乙", "甲"]], "\(delay) 毫秒")
            try await store.signOut(everywhere: false)
            AccountFiles.delete(AccountFiles.sync)
        }
    }

    /// 用换休息时长前自动留的备份替换：本机先回到旧值，登录后以云端为准，也不会再换一次
    func testBackupFromBeforeRestReset() async throws {
        let name = account("rest"), cloud = try await api(name), a = try Device(), b = try Device()
        let routine = Routine(name: "旧模板"), item = RoutineItem(order: 0, exercise: try XCTUnwrap(a.context.exercisesByKey()["bench_press"]), restSeconds: 100)
        a.context.insert(routine)
        a.context.insert(item)
        item.routine = routine
        try a.addWorkout("甲", day: 0)
        func rests(_ d: Device) throws -> [Int] { try d.all(RoutineItem.self).map(\.restSeconds) }

        let store = try await signIn(name, on: a)
        XCTAssertEqual(try rests(a), [180])
        let saved = try XCTUnwrap(BackupStore.list().first { !oldBackups.contains($0.url) && $0.url.lastPathComponent.hasPrefix(tr("改休息时长前的备份-\("")")) })
        try a.addWorkout("乙", day: 1)
        _ = await store.sync().value
        try await store.signOut(everywhere: false)
        _ = try await BackupActions.restore(BackupFile.decode(Data(contentsOf: saved.url)), mode: .replace, in: a.context, account: store)
        XCTAssertEqual(try names(a), ["甲"])
        XCTAssertEqual(try rests(a), [100])

        let again = try await signIn(name, on: a)
        _ = await again.sync().value
        try await b.sync(cloud)
        XCTAssertEqual([try names(a), try names(b)], [["乙", "甲"], ["乙", "甲"]])
        XCTAssertEqual([try rests(a), try rests(b)], [[180], [180]])
    }

    /// 0.2.0 里同步过、离线改过成绩，直接升级；或者退出登录，升级后换一个账号登录
    func testUpgradingFromTheFirstFormat() async throws {
        let name = account("oldest"), cloud = try await api(name), a = try Device(), b = try Device()
        let (_, _, first, second) = try await prepare(name, a, b, cloud, signsOut: false)
        try makeOldest(XCTUnwrap(AccountFiles.read(SyncState.self, AccountFiles.sync))).write(to: AccountFiles.folder.appending(path: AccountFiles.sync))
        try rename(first, "甲，离线改的", on: a)
        try delete(second, on: a)
        let store = await launch(a)
        try await b.sync(cloud)
        XCTAssertEqual([try names(a), try names(b)], [["甲，离线改的"], ["甲，离线改的"]])

        try await store.signOut(everywhere: false)
        try makeOldest(XCTUnwrap(AccountFiles.read(SyncState.self, AccountFiles.sync))).write(to: AccountFiles.folder.appending(path: AccountFiles.sync))
        let other = await launch(a), another = account("other")
        try await waitingForLimit { try await other.signIn(credential(another)) }
        XCTAssertNotNil(other.awaitingMerge, "换账号要先问")
        try await other.resolveMerge(false)
    }

    /// 进度坏了：先停下，不动数据，也不动那份文件；退出再登录，问过之后重新合并
    func testUnreadableProgressStopsUntilMerged() async throws {
        let name = account("broken"), cloud = try await api(name), a = try Device(), b = try Device()
        let (_, _, first, _) = try await prepare(name, a, b, cloud, signsOut: false)
        let url = AccountFiles.folder.appending(path: AccountFiles.sync), broken = Data(#"{"userID":3}"#.utf8)
        try broken.write(to: url)
        try rename(first, "甲，离线改的", on: a)
        let store = await launch(a)
        XCTAssertEqual(try names(a), ["乙", "甲，离线改的"])
        XCTAssertEqual(try Data(contentsOf: url), broken)
        if case .failed = store.phase {} else { XCTFail("要告诉用户停下了") }
        try await store.signOut(everywhere: false)
        try await waitingForLimit { try await store.signIn(credential(name)) }
        XCTAssertNotNil(store.awaitingMerge)
        try await store.resolveMerge(true)
        _ = await store.sync().value
        XCTAssertEqual(store.phase, .idle)
        XCTAssertEqual(try names(a).count, 2)
        XCTAssertNotNil(AccountFiles.read(SyncState.self, AccountFiles.sync))
    }

    /// 换成更早的版本写的进度
    private func makeOldFormat() throws {
        let url = AccountFiles.folder.appending(path: AccountFiles.sync)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "tracksReplace"))
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        XCTAssertNotNil(AccountFiles.read(SyncState.self, AccountFiles.sync), "旧进度要能读出来")
    }
}
