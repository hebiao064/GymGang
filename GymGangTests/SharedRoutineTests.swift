import SwiftData
import XCTest
@testable import GymGang

/// 用内存代替服务器，规则和 Server/src/routines.ts 相同
private actor FakeCloud: SharedRoutineCloud {
    let me: MomentPerson
    private(set) var rows: [SharedRoutine] = []
    private(set) var log: [String] = []
    private var isOn = true, hidden: Set<String> = [], starred: [String] = []
    private var failure: AccountError?, refusal: AccountError?
    init(_ id: String = "me") { me = MomentPerson(id: id, name: "我", relation: .me) }

    func fail(_ code: String?) { failure = code.map { AccountError(code: $0) } }
    /// 只拒绝传上来的内容
    func refuse(_ code: String?) { refusal = code.map { AccountError(code: $0) } }
    func put(_ routine: SharedRoutine) { rows.removeAll { $0.id == routine.id }; rows.append(routine) }
    func clearLog() { log = [] }
    func forget(_ id: String) { rows.removeAll { $0.routineID == id } }
    /// 另一台设备上关掉的
    func hideElsewhere(_ id: String) { hidden.insert(id); forget(id) }
    func turnOffElsewhere() { isOn = false; rows.removeAll { $0.owner.id == me.id } }
    private func check(_ what: String) throws { log.append(what); if let failure { throw failure } }
    private var state: MyRoutines { .init(on: isOn, hidden: hidden.sorted(), routines: rows.filter { $0.owner.id == me.id }) }

    func myRoutines() throws -> MyRoutines { try check("mine"); return state }
    func setSharing(_ on: Bool) throws -> MyRoutines {
        try check(on ? "all on" : "all off")
        isOn = on
        if !on { rows.removeAll { $0.owner.id == me.id } }
        return state
    }
    func setSharing(_ id: String, _ on: Bool) throws {
        try check(on ? "on" : "off")
        if on { hidden.remove(id) } else { hideElsewhere(id) }
    }
    func upload(_ content: SharedRoutine.Content, id: String) throws -> SharedRoutine {
        try check("upload")
        if let refusal { throw refusal }
        if !isOn || hidden.contains(id) { throw AccountError(code: "not_shared") }
        let new = SharedRoutine(routineID: id, owner: me, at: 1, content: content)
        put(new)
        return new
    }
    func remove(_ id: String) throws { try check("remove"); rows.removeAll { $0.routineID == id && $0.owner.id == me.id } }

    func friendRoutines(before: Int?) throws -> SharedRoutinePage {
        try check("friends")
        let list = rows.filter { $0.owner.id != me.id && $0.at < before ?? .max }.sorted { $0.at > $1.at }
        return .init(routines: Array(list.prefix(2)), next: list.count > 2 ? list[1].at : nil)
    }
    func routines(of user: String) throws -> [SharedRoutine] { try check("person"); return rows.filter { $0.owner.id == user } }
    func routine(_ id: String, of user: String) throws -> SharedRoutine {
        try check("one")
        guard let row = rows.first(where: { $0.routineID == id && $0.owner.id == user }) else { throw AccountError(code: "not_found") }
        return row
    }
    func favoriteRoutines() throws -> [SharedRoutine] {
        try check("favorites")
        starred.removeAll { id in !rows.contains { $0.id == id } }
        return starred.reversed().compactMap { id in rows.first { $0.id == id } }
    }
    func setFavorite(_ id: String, of user: String, _ on: Bool) throws {
        try check(on ? "star" : "unstar")
        starred.removeAll { $0 == "\(user)/\(id)" }
        guard on else { return }
        guard rows.contains(where: { $0.id == "\(user)/\(id)" }) else { throw AccountError(code: "not_found") }
        starred.append("\(user)/\(id)")
    }
}

@MainActor
final class SharedRoutineTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let friend = MomentPerson(id: "friend", name: "阿棠", relation: .friend)
    private var files: [String] = []

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true))
        try Seed.run(context)
    }
    override func tearDown() async throws {
        files.forEach(AccountFiles.delete)
        container = nil
    }

    private func item(_ key: String, _ name: String = "", mode: TrackingMode = .weightReps, muscle: Muscle = .chest, equipment: Equipment = .barbell, superset: Int = 0, weights: [Double] = [100, 100, 105, 0]) -> SharedRoutine.Item {
        .init(key: key, name: name.isEmpty ? key : name, muscle: muscle.rawValue, subMuscle: "", secondary: [], equipment: equipment.rawValue, mode: mode.rawValue,
              sets: 4, warmupSets: 1, reps: 8, weightsKg: weights, durationSeconds: 0, distanceMeters: 0, restSeconds: 150, superset: superset)
    }
    private func shared(_ name: String = "推日", _ items: [SharedRoutine.Item]? = nil, id: String = "11111111-2222-4333-8444-555555555555") -> SharedRoutine {
        SharedRoutine(routineID: id, owner: friend, at: 5, content: .init(name: name, items: items ?? [item("bench_press", "杠铃卧推"), item("", "独门推胸", equipment: .cable)]))
    }
    private func makeStore(_ cloud: FakeCloud?, as user: String = "me", name: String = UUID().uuidString) -> SharedRoutineStore {
        let store = SharedRoutineStore(files: name) { cloud.map { (user, $0) } }
        files += store.files
        store.start(container, observes: false)
        store.accountChanged(updates: false)
        return store
    }
    private func key(_ routine: Routine) -> String { routine.id.uuidString.lowercased() }
    private func makeRoutine(_ name: String = "我的推日") -> Routine {
        var row = PlannedExercise("bench_press", 4, 8, rest: 180, note: "右肩有伤")
        (row.weightKg, row.warmupSets, row.supersetID) = (102.5, 2, "内部编号")
        let routine = RoutineService.create(name: name, items: [row, PlannedExercise("plank", sets: [PlannedSet(reps: 0, durationSeconds: 45)], supersetID: "内部编号")], in: context)
        (routine.note, routine.folder) = ("私人说明", "减脂期")
        return routine
    }
    private func all<T: PersistentModel>(_ type: T.Type) throws -> [T] { try context.fetch(FetchDescriptor<T>()) }

    // MARK: 给朋友看什么

    /// 发出去的只有这些字段。新加字段时要先想清楚能不能给朋友看，再改这里、服务器和隐私说明
    func testSharesOnlyThePlan() throws {
        let routine = makeRoutine(), content = SharedRoutine.Content(routine), text = String(decoding: try JSONEncoder().encode(content), as: UTF8.self)
        for secret in ["右肩", "私人", "减脂期", "内部编号", "note", "folder", "image"] { XCTAssertFalse(text.contains(secret), secret) }
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]), first = try XCTUnwrap((json["items"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(json.keys), ["name", "items"])
        XCTAssertEqual(Set(first.keys), ["key", "name", "muscle", "subMuscle", "secondary", "equipment", "mode", "sets", "warmupSets", "reps", "weightsKg", "durationSeconds", "distanceMeters", "restSeconds", "superset"])
        XCTAssertEqual(content.items.map(\.superset), [1, 1])
        XCTAssertEqual(content.items.map(\.weightsKg), [[102.5, 102.5, 102.5, 102.5], []], "按公斤，每组一个；没填的不写")
        XCTAssertEqual([content.items[0].sets, content.items[0].warmupSets, content.items[0].reps, content.items[0].restSeconds, content.items[1].durationSeconds], [4, 2, 8, 180, 45])
    }

    /// 服务器按格式检查，内置动作都要能过；自己写的名字太长或数字离谱时先收进范围
    func testFitsServerRules() throws {
        let word = /[A-Za-z]{1,30}/, key = /[a-z0-9_]{1,40}/
        for e in try all(Exercise.self) {
            XCTAssertNotNil(e.seedKey.wholeMatch(of: key), e.seedKey)
            for text in [e.muscle.rawValue, e.equipment.rawValue, e.mode.rawValue] + e.secondary.map(\.rawValue) { XCTAssertNotNil(text.wholeMatch(of: word), text) }
            XCTAssertLessThanOrEqual(e.secondary.count, 13)
            XCTAssertLessThanOrEqual(e.name.unicodeScalars.count, 60)
        }
        let routine = makeRoutine(" 长\n名字 " + String(repeating: "👨‍👩‍👧", count: 40)), item = routine.sortedItems[0]
        (item.sets, item.warmupSets, item.reps, item.durationSeconds, item.distanceMeters, item.restSeconds, item.weightKg) = (99, 99, -5, 1_000_000, .infinity, 99_999, 99_999)
        let content = SharedRoutine.Content(routine), first = content.items[0]
        XCTAssertTrue(content.name.hasPrefix("长 名字 "))
        XCTAssertLessThanOrEqual(content.name.unicodeScalars.count, 60)
        XCTAssertEqual([first.sets, first.warmupSets, first.reps, first.durationSeconds, first.restSeconds], [20, 10, 0, 86_400, 3600])
        XCTAssertEqual(first.distanceMeters, 0)
        XCTAssertEqual(first.weightsKg, Array(repeating: 2000, count: 20))
        item.weightKg = .nan
        XCTAssertEqual(SharedRoutine.Content(routine).items[0].weightsKg, [])
        routine.name = " \n "
        XCTAssertEqual(SharedRoutine.Content(routine).name, "未命名模板")
    }

    func testDecodesServerReply() throws {
        let page = try JSONDecoder().decode(SharedRoutinePage.self, from: Data("""
        {"routines":[{"id":"r1","owner":{"id":"a","name":"阿棠","avatar":null,"relation":"friend"},"at":1766800000000,"name":"推日","items":[{"key":"bench_press","name":"杠铃卧推","muscle":"chest","subMuscle":"midLowerChest",
        "secondary":["triceps"],"equipment":"barbell","mode":"weightReps","sets":4,"warmupSets":1,"reps":8,"weightsKg":[60,60,62.5,0],"durationSeconds":0,"distanceMeters":0,"restSeconds":180,"superset":0}]}],"next":1766800000000}
        """.utf8))
        let routine = try XCTUnwrap(page.routines.first)
        XCTAssertEqual([routine.routineID, routine.id, routine.owner.name, routine.content.name], ["r1", "a/r1", "阿棠", "推日"])
        XCTAssertEqual(routine.content.items.first?.weightsKg, [60, 60, 62.5, 0])
        XCTAssertEqual(page.next, 1766800000000)
        XCTAssertEqual(try JSONDecoder().decode(SharedRoutine.self, from: JSONEncoder().encode(routine)), routine, "存在手机里也读得回来")
    }

    // MARK: 存进训练库

    /// 别的模板的顺序和内容一个字也不能动，不然另一台设备上的修改会被盖掉（issue #4）
    func testSavingLeavesOtherTemplatesAlone() throws {
        for name in ["推日", "拉日", "腿日"] { makeRoutine(name).order *= 3 }
        try context.save()
        func snapshot() throws -> [SyncKey: String] {
            var hashes: [String: String] = [:]
            return try SyncSnapshot(ModelContext(container), optional: [], preferences: [:], photoHashes: &hashes).records.mapValues(\.hash)
        }
        let before = try snapshot(), saved = SharedRoutineLibrary.save(shared(), in: context)
        XCTAssertFalse(context.hasChanges, "马上存好")
        let after = try snapshot(), added = after.keys.filter { before[$0] == nil }
        XCTAssertEqual(before, after.filter { before[$0.key] != nil })
        XCTAssertEqual(added.map(\.kind.rawValue).sorted(), ["exercise", "routine"], "只多出这个模板和朋友自己建的动作")
        XCTAssertTrue(added.contains(SyncKey(kind: .routine, id: saved.id.uuidString)))
        XCTAssertEqual([saved.name, saved.folder, saved.note], ["推日 2", "", ""], "和自己的重名时加序号")
        XCTAssertEqual(saved.order, 13, "排在最后")
        XCTAssertNotEqual(saved.id.uuidString.lowercased(), shared().routineID)
    }

    func testSavesPlanWithoutWeights() throws {
        let routine = SharedRoutineLibrary.save(shared("推日", [item("bench_press", superset: 1), item("db_fly", superset: 1), item("plank", mode: .duration, superset: 2)]), in: context), items = routine.sortedItems
        XCTAssertEqual(items.map { $0.exercise?.seedKey }, ["bench_press", "db_fly", "plank"])
        XCTAssertEqual(items.map(\.weightKg), [0, 0, 0])
        XCTAssertEqual([items[0].sets, items[0].warmupSets, items[0].reps, items[0].restSeconds], [4, 1, 8, 150])
        XCTAssertTrue(items.allSatisfy(\.note.isEmpty))
        XCTAssertFalse(items[0].supersetID.isEmpty)
        XCTAssertEqual(items[0].supersetID, items[1].supersetID)
        XCTAssertEqual(items[2].supersetID, "", "只剩一个动作的不算超级组")
    }

    /// 朋友自己建的动作一起带过来；自己有同名同类的就用自己的
    func testBringsCustomExercises() throws {
        var custom = item("", "独门推胸", equipment: .cable)
        (custom.subMuscle, custom.secondary) = ("upperChest", ["triceps", "shoulders"])
        func customs() throws -> [Exercise] { try all(Exercise.self).filter(\.isCustom) }
        let first = SharedRoutineLibrary.save(shared("一", [custom]), in: context), made = try XCTUnwrap(first.sortedItems.first?.exercise)
        XCTAssertEqual([made.name, made.muscleRaw, made.subMuscleRaw, made.secondaryRaw, made.equipmentRaw, made.modeRaw], ["独门推胸", "chest", "upperChest", "triceps,shoulders", "cable", "weightReps"])
        XCTAssertTrue(made.isCustom && made.imageData == nil && made.note.isEmpty)
        custom.name = " 独门推胸 "
        XCTAssertTrue(SharedRoutineLibrary.save(shared("二", [custom, custom]), in: context).sortedItems.allSatisfy { $0.exercise === made })
        XCTAssertEqual(try customs().count, 1)

        let sameNameOtherKind = SharedRoutineLibrary.save(shared("三", [item("", "独门推胸", equipment: .dumbbell)]), in: context)
        XCTAssertFalse(sameNameOtherKind.sortedItems[0].exercise === made)
        XCTAssertEqual(try customs().count, 2)
        made.isArchived = true
        XCTAssertFalse(SharedRoutineLibrary.save(shared("四", [custom]), in: context).sortedItems[0].exercise === made, "自己删掉的不再用")
        XCTAssertEqual(try customs().count, 3)
        XCTAssertEqual(SharedRoutineLibrary.save(shared("五", [item("", "杠铃卧推")]), in: context).sortedItems[0].exercise?.seedKey, "bench_press", "和内置动作同名同类")
        // 朋友的 App 更新，里面有我这里还没有的内置动作
        let newer = SharedRoutineLibrary.save(shared("六", [item("brand_new_move", "新动作", muscle: .back)]), in: context).sortedItems[0].exercise
        XCTAssertEqual([newer?.name, newer?.seedKey, newer?.muscleRaw], ["新动作", "", "back"])
    }

    /// 预览里显示朋友每组的重量，按看的人的单位；没填的不显示
    func testPreviewShowsFriendWeights() throws {
        let plan = shared("推日", [item("bench_press", weights: [100, 100, 100, 100]), item("db_fly", equipment: .dumbbell, weights: []), item("squat", weights: [80, 90, 100, 0]), item("pull_up", mode: .bodyweight, weights: [10, 10, 10, 10])])
        let lines = SharedRoutineLibrary.lines(plan, in: context)
        func text(_ unit: WeightUnit) -> [String] { lines.map { $0.shown.summary(mode: $0.exercise.mode, unit: unit) } }
        XCTAssertEqual(text(.kg), ["热身 1 组 + 4 组 × 8 次 · 100 kg", "热身 1 组 + 4 组 × 8 次", "热身 1 组 + 4 组 × 8 次 · 部分组 80–100 kg", "热身 1 组 + 4 组 × 8 次 · 负重 10 kg"])
        XCTAssertTrue(text(.lb)[0].hasSuffix("220.46 lb"), text(.lb)[0])
        XCTAssertTrue(lines.allSatisfy { $0.item.sets.allSatisfy { $0.weightKg == 0 } }, "练和存的时候不带朋友的重量")
    }

    /// 重量按自己上次的填，没练过就留空；存下来再练和直接练一样
    func testStartsWithOwnWeights() throws {
        let old = WorkoutService.start(name: "以前", planned: [PlannedExercise("bench_press", 3, 5)], in: context)
        for set in old.sortedEntries[0].sortedSets { (set.weightKg, set.isCompleted) = (60, true) }
        WorkoutService.finish(old, in: context)
        let plan = shared("推日", [item("bench_press"), item("db_fly", equipment: .dumbbell)])
        func weights(_ workout: Workout) -> [[Double]] { workout.sortedEntries.map { $0.sortedSets.filter { $0.kind != .warmup }.map(\.weightKg) } }
        let saved = WorkoutService.start(routine: SharedRoutineLibrary.save(plan, in: context), in: context)
        XCTAssertEqual(weights(saved), [[60, 60, 60, 60], [0, 0, 0, 0]])
        XCTAssertEqual(saved.sortedEntries[0].restSeconds, 150)
        context.delete(saved)
        let count = try all(Routine.self).count, direct = WorkoutService.start(name: plan.content.name, planned: SharedRoutineLibrary.plan(plan, in: context), in: context)
        XCTAssertEqual(weights(direct), [[60, 60, 60, 60], [0, 0, 0, 0]])
        XCTAssertEqual(direct.name, "推日")
        XCTAssertEqual(try all(Routine.self).count, count, "直接练不多存一个模板")
    }

    func testKnowsWhatIsAlreadySaved() async throws {
        let name = UUID().uuidString, store = makeStore(nil, name: name), plan = shared()
        XCTAssertNil(store.copy(of: plan, in: try all(Routine.self)))
        let first = store.save(plan, in: context)
        XCTAssertTrue(store.copy(of: plan, in: try all(Routine.self)) === first)
        // 自己改了名字、动作，朋友也改了，还是认得出来；重开 App 也一样
        first.name = "我改的"
        RoutineService.remove(first.sortedItems[0], from: first, in: context)
        var changed = plan
        changed.content.name = "朋友改的"
        XCTAssertTrue(makeStore(nil, name: name).copy(of: changed, in: try all(Routine.self)) === first)
        let second = store.save(plan, in: context)
        XCTAssertFalse(first === second)
        XCTAssertTrue(store.copy(of: plan, in: try all(Routine.self)) === second, "说的是最近存的那份")
        RoutineService.delete(second, in: context)
        RoutineService.delete(first, in: context)
        XCTAssertNil(store.copy(of: plan, in: try all(Routine.self)))
        // 自己本来就有一样的，或者从另一台设备同步过来的，也算；重量不一样没关系
        let own = makeRoutine(), same = try JSONDecoder().decode(SharedRoutine.self, from: JSONEncoder().encode(SharedRoutine(routineID: "x", owner: friend, at: 1, content: .init(own))))
        own.sortedItems[0].weightKg = 50
        XCTAssertTrue(store.copy(of: same, in: try all(Routine.self)) === own)
        let synced = SharedRoutineLibrary.save(plan, in: context)
        XCTAssertTrue(store.copy(of: plan, in: try all(Routine.self)) === synced)
    }

    // MARK: 默认给朋友看

    func testSharesEverythingByDefault() async throws {
        let cloud = FakeCloud(), store = makeStore(cloud), first = makeRoutine("推日"), empty = RoutineService.create(name: "新模板", in: context)
        XCTAssertNil(store.isShared(first), "还不知道服务器支不支持，开关先不出现")
        await store.update(reload: true)
        var rows = await cloud.rows
        XCTAssertEqual(rows.map(\.routineID), [key(first)], "没有动作的先不传")
        XCTAssertEqual(store.isShared(first), true)
        let second = makeRoutine("拉日")
        RoutineService.add(first.sortedItems[0].exercise!, PlannedExercise("bench_press", 3, 10), to: empty, in: context)
        await cloud.clearLog()
        await store.update()
        rows = await cloud.rows
        XCTAssertEqual(Set(rows.map(\.routineID)), Set([first, empty, second].map(key)), "以后新建的也一样")
        var log = await cloud.log
        XCTAssertEqual(log, ["upload", "upload"], "只传有变化的")

        first.name = "改名了"
        first.sortedItems[0].weightKg = 120
        await store.update()
        rows = await cloud.rows
        XCTAssertTrue(rows.contains { $0.content.name == "改名了" })
        await cloud.clearLog()
        first.note = "又写了几句"
        first.order = 99
        await store.update()
        log = await cloud.log
        XCTAssertEqual(log, [], "只改备注和顺序，不用联网")
        first.sortedItems[0].weightKg = 135
        await store.update()
        rows = await cloud.rows
        XCTAssertEqual(rows.first { $0.routineID == key(first) }?.content.items[0].weightsKg.first, 135)
    }

    func testNothingLeavesWhenSignedOut() async throws {
        let store = makeStore(nil), routine = makeRoutine()
        await store.update(reload: true)
        await store.refreshFriends()
        await store.refreshFavorites()
        XCTAssertNil(store.mine)
        XCTAssertNil(store.isShared(routine))
        let code = await failure { try await store.setSharing(false) }
        XCTAssertEqual(code, "signed_out")
    }
    private func failure(_ work: () async throws -> Void) async -> String? { do { try await work(); return nil } catch { return (error as? AccountError)?.code } }

    func testTurnOffOneOrAll() async throws {
        let cloud = FakeCloud(), store = makeStore(cloud), push = makeRoutine("推日"), pull = makeRoutine("拉日")
        await store.update(reload: true)
        try await store.set(push, shared: false)
        XCTAssertEqual([store.isShared(push), store.isShared(pull)], [false, true])
        push.name = "推日 改"
        await store.update(reload: true)
        var rows = await cloud.rows
        XCTAssertEqual(rows.map(\.content.name), ["拉日"], "关掉的改了也不传")
        try await store.set(push, shared: true)
        rows = await cloud.rows
        XCTAssertEqual(Set(rows.map(\.content.name)), ["推日 改", "拉日"])

        try await store.set(push, shared: false)
        try await store.setSharing(false)
        XCTAssertNil(store.isShared(pull), "全部关掉后，单个开关不用再出现")
        await store.update(reload: true)
        rows = await cloud.rows
        XCTAssertTrue(rows.isEmpty)
        try await store.setSharing(true)
        rows = await cloud.rows
        XCTAssertEqual(rows.map(\.content.name), ["拉日"], "单个关掉的还是关着")
        XCTAssertEqual([store.isShared(push), store.isShared(pull)], [false, true])
        // 新模板还没传过，也能先关掉
        let secret = makeRoutine("秘密")
        try await store.set(secret, shared: false)
        await store.update()
        rows = await cloud.rows
        XCTAssertFalse(rows.contains { $0.content.name == "秘密" })
    }

    /// 没成功就要如实显示：关不掉不能装作关好了
    func testFailuresKeepTheTruth() async throws {
        let cloud = FakeCloud(), store = makeStore(cloud), routine = makeRoutine()
        await store.update(reload: true)
        await cloud.fail("offline")
        var code = await failure { try await store.set(routine, shared: false) }
        XCTAssertEqual(code, "offline")
        XCTAssertEqual(store.isShared(routine), true)
        code = await failure { try await store.setSharing(false) }
        XCTAssertEqual(code, "offline")
        XCTAssertEqual(store.mine?.on, true)
        // 名字里有不能发的词：朋友看到的还是原来的，告诉用户，不反复传
        await cloud.fail(nil)
        await cloud.refuse("blocked_words")
        routine.name = "违规"
        await store.update()
        XCTAssertEqual(store.problem(routine)?.code, "blocked_words")
        await cloud.clearLog()
        await store.update()
        var log = await cloud.log
        XCTAssertEqual(log, [])
        await cloud.refuse(nil)
        routine.name = "改好了"
        await store.update()
        XCTAssertNil(store.problem(routine))
        // 断网时改的，联网后再传
        await cloud.fail("offline")
        routine.name = "断网时改的"
        await store.update()
        XCTAssertNil(store.problem(routine))
        await cloud.fail(nil)
        await cloud.clearLog()
        await store.update()
        let rows = await cloud.rows
        XCTAssertEqual(rows.map(\.content.name), ["断网时改的"])
        log = await cloud.log
        XCTAssertEqual(log, ["upload"])
    }

    /// 新 App 连旧服务器：安静地没有这个功能，也不会反复传
    func testOldServer() async throws {
        let cloud = FakeCloud(), store = makeStore(cloud), routine = makeRoutine()
        await cloud.fail("not_found")
        await store.update(reload: true)
        await store.refreshFriends()
        await store.refreshFavorites()
        XCTAssertNil(store.mine)
        XCTAssertNil(store.isShared(routine))
        XCTAssertTrue(store.friends.isEmpty && store.favorites.isEmpty && store.gone.isEmpty)
        let log = await cloud.log
        XCTAssertEqual(log, ["mine"], "知道不支持就不再问别的")
        // 服务器更新后，下次回到前台就有了
        await cloud.fail(nil)
        await store.update(reload: true)
        XCTAssertEqual(store.isShared(routine), true)
        // 服务器又退回旧版：朋友那边没有了，这边也收起来
        await cloud.fail("not_found")
        await store.update(reload: true)
        XCTAssertNil(store.isShared(routine))
    }

    /// 删掉模板就不再给朋友看；断网时先记着，连上再删。没删成之前重开 App 也记得
    func testDeletingStopsSharing() async throws {
        let cloud = FakeCloud(), name = UUID().uuidString, store = makeStore(cloud, name: name), routine = makeRoutine()
        await store.update(reload: true)
        await cloud.fail("offline")
        RoutineService.delete(routine, in: context)
        await store.update()
        await cloud.fail(nil)
        let reopened = makeStore(cloud, name: name)
        await reopened.update(reload: true)
        let rows = await cloud.rows
        XCTAssertTrue(rows.isEmpty)
    }

    /// 两台设备：没改过的一台不会用旧内容盖掉新的；还没同步过来的不会被当成删掉了；一台关掉，另一台不会又打开
    func testSecondDevice() async throws {
        let cloud = FakeCloud(), store = makeStore(cloud), routine = makeRoutine(), id = key(routine)
        await store.update(reload: true)
        var newer = SharedRoutine.Content(routine)
        newer.name = "另一台改的"
        await cloud.put(SharedRoutine(routineID: id, owner: cloud.me, at: 1, content: newer))
        await cloud.put(SharedRoutine(routineID: "99999999-2222-4333-8444-555555555555", owner: cloud.me, at: 2, content: newer))
        await cloud.clearLog()
        await store.update(reload: true)
        routine.name = "另一台改的"
        await store.update(reload: true)
        var log = await cloud.log
        XCTAssertEqual(log, ["mine", "mine"])
        routine.name = "这台改的"
        await store.update()
        var rows = await cloud.rows
        XCTAssertEqual(rows.first { $0.routineID == id }?.content.name, "这台改的")

        // 这台还不知道，另一台已经关掉了这个
        await cloud.hideElsewhere(id)
        routine.name = "晚到的"
        await store.update()
        XCTAssertEqual(store.isShared(routine), false)
        rows = await cloud.rows
        XCTAssertNil(rows.first { $0.routineID == id })
        // 另一台全部关掉了
        let other = makeRoutine("新的")
        await cloud.turnOffElsewhere()
        await store.update()
        XCTAssertEqual(store.mine?.on, false)
        XCTAssertNil(store.isShared(other))
        rows = await cloud.rows
        XCTAssertTrue(rows.isEmpty)
        log = await cloud.log
        XCTAssertLessThan(log.count, 12, "不能来回试个没完")
    }

    func testAnotherAccountStartsClean() async throws {
        let cloud = FakeCloud(), name = UUID().uuidString, store = makeStore(cloud, name: name), routine = makeRoutine()
        await store.update(reload: true)
        XCTAssertNil(makeStore(nil, name: name).mine, "退出登录后不显示")
        XCTAssertEqual(makeStore(cloud, name: name).isShared(routine), true, "断网打开 App 也知道上次的样子")
        let other = FakeCloud("other"), second = makeStore(other, as: "other", name: name)
        XCTAssertNil(second.mine)
        RoutineService.delete(routine, in: context)
        await second.update(reload: true)
        let log = await other.log, rows = await cloud.rows
        XCTAssertEqual(log, ["mine"])
        XCTAssertEqual(rows.count, 1, "不动前一个账号的")
    }

    // MARK: 朋友的模板

    private let ids = (1...5).map { "\($0)1111111-2222-4333-8444-555555555555" }

    func testFriendRoutines() async throws {
        let cloud = FakeCloud(), store = makeStore(cloud)
        await store.update(reload: true)
        for (i, id) in ids.prefix(3).enumerated() { var plan = shared("第 \(i)", id: id); plan.at = i; await cloud.put(plan) }
        await store.refreshFriends()
        XCTAssertEqual(store.friends.map(\.content.name), ["第 2", "第 1"])
        await store.moreFriends()
        XCTAssertEqual(store.friends.map(\.content.name), ["第 2", "第 1", "第 0"])
        XCTAssertFalse(store.hasMoreFriends)
        let plan = store.friends[0]
        await cloud.fail("offline")
        await store.refreshFriends()
        XCTAssertEqual(store.friends.count, 3, "断网时先留着刚才看到的")
        var seen = await store.reload(plan)
        XCTAssertEqual(seen, plan)
        await cloud.fail(nil)
        await cloud.forget(plan.routineID)
        seen = await store.reload(plan)
        XCTAssertNil(seen, "对方关掉了")
        XCTAssertFalse(store.friends.contains(plan))
        store.lost(friend.id)
        XCTAssertTrue(store.friends.isEmpty, "删朋友、拉黑后马上不显示，不等服务器")
    }

    /// 「训练 → 朋友」要分得清：还在加载、真的没有、没连上（先看上次的）
    func testFriendShelfKnowsWhy() async throws {
        let cloud = FakeCloud(), name = UUID().uuidString, store = makeStore(cloud, name: name)
        XCTAssertEqual(store.friendsLoad, .waiting)
        await cloud.fail("offline")
        await store.loadFriends()
        XCTAssertEqual(store.friendsLoad, .failed, "第一次就没连上，不能说成朋友没有模板")
        await cloud.fail(nil)
        await store.loadFriends()
        XCTAssertEqual(store.friendsLoad, .loaded)
        XCTAssertTrue(store.friends.isEmpty)
        var plan = shared("朋友的推日", id: ids[0])
        await cloud.put(plan)
        await store.loadFriends()
        XCTAssertEqual(store.friends, [plan])
        // 重开 App 又没网：上次的还在，也知道没连上
        await cloud.fail("offline")
        let again = makeStore(cloud, name: name)
        XCTAssertEqual(again.friends, [plan])
        XCTAssertEqual(again.friendsLoad, .waiting)
        await again.loadFriends()
        XCTAssertEqual(again.friends, [plan])
        XCTAssertEqual(again.friendsLoad, .failed)
        // 连上了：对方刚改过的排到最前，关掉的不见了
        await cloud.fail(nil)
        (plan.at, plan.content.name) = (9, "朋友的推日 新版")
        await cloud.put(plan)
        await cloud.put(shared("别的", id: ids[1]))
        await again.loadFriends()
        XCTAssertEqual(again.friends.map(\.content.name), ["朋友的推日 新版", "别的"])
        await cloud.forget(ids[0])
        await again.loadFriends()
        XCTAssertEqual(again.friends.map(\.content.name), ["别的"])
        XCTAssertEqual(again.friendsLoad, .loaded)
        // 离开这个标签时会取消，不能因此显示没连上
        await cloud.fail("offline")
        let leaving = Task { await again.loadFriends() }
        leaving.cancel()
        await leaving.value
        XCTAssertEqual(again.friendsLoad, .loaded)
        // 旧服务器没有这个功能，当成没有模板，不显示没连上
        let old = makeStore(FakeCloud())
        await cloud.fail("not_found")
        let quiet = makeStore(cloud)
        await quiet.loadFriends()
        XCTAssertEqual(quiet.friendsLoad, .loaded)
        XCTAssertEqual(old.friendsLoad, .waiting)
    }

    /// 收藏跟着朋友变，断网也看得到；看不到了就拿掉并说一声，自己取消的不用说
    func testFavorites() async throws {
        let cloud = FakeCloud(), name = UUID().uuidString, store = makeStore(cloud, name: name)
        await store.update(reload: true)
        var plan = shared("推日", id: ids[0])
        let legs = shared("腿日", id: ids[1]), pull = shared("拉日", id: ids[2])
        for item in [plan, legs, pull] { await cloud.put(item) }
        for item in [plan, legs, pull] { try await store.setFavorite(item, true) }
        XCTAssertEqual(store.favorites.map(\.content.name), ["拉日", "腿日", "推日"])
        XCTAssertTrue(store.isFavorite(plan))
        plan.content.name = "推日 新版"
        await cloud.put(plan)
        await store.refreshFavorites()
        XCTAssertTrue(store.favorites.contains(plan))
        await cloud.fail("offline")
        let offline = makeStore(cloud, name: name)
        await offline.refreshFavorites()
        XCTAssertEqual(offline.favorites.count, 3)
        XCTAssertTrue(offline.gone.isEmpty)
        var code = await failure { try await store.setFavorite(legs, false) }
        XCTAssertEqual(code, "offline")
        XCTAssertTrue(store.isFavorite(legs), "没取消成就还在")
        await cloud.fail(nil)

        let mine = store.save(plan, in: context)
        await cloud.forget(plan.routineID)
        await store.refreshFavorites()
        XCTAssertEqual(store.favorites, [pull, legs])
        XCTAssertEqual(store.gone, ["推日 新版"])
        XCTAssertEqual(try all(Routine.self).map(\.name), [mine.name], "已经存成自己的不受影响")
        XCTAssertEqual(makeStore(cloud, name: name).gone, ["推日 新版"], "没看过说明之前一直留着")
        store.dismissGone()
        XCTAssertTrue(store.gone.isEmpty)

        // 在另一台设备上自己取消的，不是看不到了
        try await cloud.setFavorite(pull.routineID, of: friend.id, false)
        await store.refreshFavorites()
        XCTAssertEqual(store.favorites, [legs])
        XCTAssertTrue(store.gone.isEmpty)
        // 自己删朋友或拉黑
        store.lost(friend.id)
        XCTAssertTrue(store.favorites.isEmpty)
        XCTAssertEqual(store.gone, ["腿日"])
        code = await failure { try await store.setFavorite(plan, true) }
        XCTAssertEqual(code, "not_found")
        // 退出登录后，朋友的东西不留在手机上
        XCTAssertTrue(makeStore(nil, name: name).favorites.isEmpty)
        XCTAssertTrue(makeStore(cloud, name: name).favorites.isEmpty)
    }

    /// 官方计划也能收藏，不用登录
    func testFavoritePlans() {
        let plans = ProgramLibrary.all.prefix(3).map(\.key)
        var saved = ""
        for key in plans { saved = FavoritePlans.toggled(key, in: saved) }
        XCTAssertEqual(FavoritePlans.templates(saved).map(\.key), plans.reversed(), "刚收藏的在前")
        XCTAssertTrue(FavoritePlans.contains(plans[1], in: saved))
        saved = FavoritePlans.toggled(plans[1], in: saved)
        XCTAssertEqual(FavoritePlans.templates(saved + ",no_such_plan").map(\.key), [plans[2], plans[0]], "以后没有了的计划不显示")
        XCTAssertTrue(BackupPreferences.isIncluded(FavoritePlans.key), "跟着设置备份和同步")
    }
}
