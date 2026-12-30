import SwiftData
import XCTest
@testable import GymGang

/// 动态里的训练明细：带什么、不带什么、怎么显示
@MainActor
final class MomentDetailTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true))
        try Seed.run(context)
    }

    private func workout() -> Workout {
        let workout = Workout(name: "推日", startedAt: Date().addingTimeInterval(-3120))
        context.insert(workout)
        return workout
    }
    @discardableResult
    private func add(_ exercise: Exercise, _ values: [SetValues], done: Int? = nil, to workout: Workout) -> WorkoutEntry {
        let entry = WorkoutService.add(exercise, to: workout, sets: values.count, in: context)
        for (i, (set, value)) in zip(entry.sortedSets, values).enumerated() { (set.values, set.isCompleted) = (value, i < done ?? values.count) }
        return entry
    }
    private func builtIn(_ key: String) throws -> Exercise { try XCTUnwrap(context.exercisesByKey()[key], key) }
    private func first(_ mode: TrackingMode) throws -> Exercise { try XCTUnwrap(context.fetch(FetchDescriptor<Exercise>(sortBy: [SortDescriptor(\.seedKey)])).first { $0.mode == mode }, mode.rawValue) }

    /// 没做的组、备注、心得、体重、心率、感受都不出手机
    func testOnlyCompletedSetsLeaveThePhone() throws {
        let workout = workout()
        (workout.bodyWeightKg, workout.averageHeartRate, workout.calories, workout.feeling, workout.note) = (72.25, 151, 433, 4, "膝盖不太舒服")
        let bench = add(try builtIn("bench_press"), [.init(weightKg: 20, reps: 12, kind: .warmup), .init(weightKg: 60, reps: 10, rpe: 8.5), .init(weightKg: 70, reps: 8, kind: .drop), .init(weightKg: 99, reps: 3)], done: 3, to: workout)
        bench.note = "左肩有点疼"
        let pull = try builtIn("pull_up")
        pull.note = "握宽一点"
        add(pull, [.init(weightKg: 0, reps: 9), .init(weightKg: 5, reps: 6)], to: workout)
        add(try builtIn("db_row"), [.init(weightKg: 30, reps: 10)], done: 0, to: workout)

        let card = MomentCard(workout, until: Date())
        XCTAssertEqual(card.exercises, [
            .init(key: "bench_press", name: "杠铃卧推", equipment: "barbell", mode: "weightReps", sets: [.init(weightKg: 20, reps: 12, isWarmup: true), .init(weightKg: 60, reps: 10), .init(weightKg: 70, reps: 8)]),
            .init(key: "pull_up", name: pull.name, equipment: pull.equipmentRaw, mode: "bodyweight", sets: [.init(weightKg: 0, reps: 9), .init(weightKg: 5, reps: 6)]),
        ], "没做的组和一组都没做的动作不带")
        XCTAssertEqual(card.sets, card.exercises?.reduce(0) { $0 + $1.sets.count })

        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(card)) as? [String: Any] ?? [:]
        XCTAssertEqual(Set(sent.keys), ["name", "sets", "seconds", "volumeKg", "lift", "liftKey", "equipment", "mode", "weightKg", "reps", "isPounds", "exercises"])
        for exercise in sent["exercises"] as? [[String: Any]] ?? [] {
            XCTAssertEqual(Set(exercise.keys), ["key", "name", "equipment", "mode", "sets"])
            for set in exercise["sets"] as? [[String: Any]] ?? [] { XCTAssertEqual(Set(set.keys), ["weightKg", "reps", "durationSeconds", "distanceMeters", "isWarmup"]) }
        }
        let text = String(decoding: try JSONEncoder().encode(card), as: UTF8.self)
        for secret in ["72.25", "151", "433", "8.5", "膝盖", "左肩", "握宽", "99"] { XCTAssertFalse(text.contains(secret), secret) }
    }

    /// 轮着做的带同一个小数字，中间隔着别的动作也放到一起；只有一个动作做了的不算。内部编号不出手机
    func testSupersets() throws {
        let workout = workout(), keys = ["bench_press", "barbell_curl", "squat", "triceps_pushdown", "lateral_raise", "face_pull", "plank"]
        for (key, group) in zip(keys, ["", "内部甲", "", "内部甲", "内部乙", "内部丙", "内部丙"]) {
            let isSkipped = key == "face_pull"
            add(try builtIn(key), [.init(weightKg: 20, reps: 10, durationSeconds: 30)], done: isSkipped ? 0 : 1, to: workout).supersetID = group
        }
        var card = MomentCard(workout, until: Date())
        XCTAssertEqual(card.exercises?.map(\.key), ["bench_press", "barbell_curl", "triceps_pushdown", "squat", "lateral_raise", "plank"])
        XCTAssertEqual(card.exercises?.map(\.superset), [nil, 1, 1, nil, nil, nil])
        XCTAssertEqual(workout.doneGroups.map(\.count), [1, 2, 1, 1, 1], "总结页和发出去的一样")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(card), as: UTF8.self).contains("内部"))
        // 卡片用的清单也带着
        XCTAssertEqual(card.listed?.moves.map(\.superset), [nil, 1, 1, nil, nil, nil])

        // 没做的补上了，就又是一组
        workout.sortedEntries[5].sortedSets[0].isCompleted = true
        card = MomentCard(workout, until: Date())
        XCTAssertEqual(card.exercises?.map(\.superset), [nil, 1, 1, nil, nil, 2, 2])
        XCTAssertEqual([SupersetRule.spoken(["卧推", "弯举"]), SupersetRule.spoken(["卧推", "弯举", "深蹲"])], ["超级组，卧推和弯举", "超级组，卧推、弯举和深蹲"])
    }

    /// 每种动作只带用得到的数；自己建的带名称，删掉的动作用当时的名称
    func testEachModeKeepsItsOwnNumbers() throws {
        let workout = workout(), messy = SetValues(weightKg: 10, reps: 8, durationSeconds: 90, distanceMeters: 1500, incline: 3)
        for mode in [TrackingMode.weightReps, .bodyweight, .assisted, .duration, .cardio] { add(try first(mode), [messy], to: workout) }
        let mine = Exercise(name: "  我的\n绳索划船 ", muscle: .back, equipment: .cable), gone = Exercise(name: "旧动作", muscle: .chest, equipment: .dumbbell)
        [mine, gone].forEach(context.insert)
        add(mine, [messy], to: workout)
        add(gone, [messy], to: workout).exercise = nil
        let all = try XCTUnwrap(MomentExercise.list(workout))
        XCTAssertEqual(all.map(\.mode), ["weightReps", "bodyweight", "assisted", "duration", "cardio", "weightReps", "weightReps"])
        XCTAssertEqual(all.map { $0.sets[0].weightKg }, [10, 10, 10, 10, 0, 10, 10])
        XCTAssertEqual(all.map { $0.sets[0].reps }, [8, 8, 8, 0, 0, 8, 8])
        XCTAssertEqual(all.map { $0.sets[0].durationSeconds }, [0, 0, 0, 90, 90, 0, 0])
        XCTAssertEqual(all.map { $0.sets[0].distanceMeters }, [0, 0, 0, 0, 1500, 0, 0])
        XCTAssertEqual(all.suffix(2).map { [$0.key, $0.name, $0.equipment] }, [["", "我的 绳索划船", "cable"], ["", "旧动作", "other"]])
        XCTAssertNil(MomentExercise.list(self.workout()), "一组都没做就没有明细")
    }

    /// 离谱的数和特别长的训练也要在服务器收得下的范围里，不然整条都发不出去
    func testStaysWithinServerLimits() throws {
        let workout = workout(), bench = try builtIn("bench_press")
        bench.name = String(repeating: "长", count: 200)
        add(bench, [.init(weightKg: 1e9, reps: 1_000_000), .init(weightKg: -5, reps: -1), .init(weightKg: .infinity, reps: 1)], to: workout)
        for _ in 0..<60 { add(bench, Array(repeating: .init(weightKg: 63.50293180000001, reps: 100_000), count: 8), to: workout) }
        let all = try XCTUnwrap(MomentExercise.list(workout)), sets = all.flatMap(\.sets)
        XCTAssertEqual(all[0].sets, [.init(weightKg: 5000, reps: 100_000), .init(), .init(weightKg: 0, reps: 1)])
        XCTAssertLessThanOrEqual(all.count, 50)
        XCTAssertLessThanOrEqual(sets.count, 500)
        XCTAssertTrue(all.allSatisfy { !$0.sets.isEmpty && $0.sets.count <= 100 && !$0.name.isEmpty && $0.name.unicodeScalars.count <= 80 })
        XCTAssertLessThan(try JSONEncoder().encode(all).count, 64 * 1024)
    }

    private func rows(_ sets: [MomentSet], _ mode: TrackingMode = .weightReps, _ equipment: Equipment = .barbell, isPounds: Bool = false, _ unit: WeightUnit = .kg) -> [String] {
        var card = MomentCard()
        card.isPounds = isPounds
        return card.rows(.init(name: "a", equipment: equipment.rawValue, mode: mode.rawValue, sets: sets), unit).map { ($0.isWarmup ? "热身 " : "") + $0.text + ($0.count > 1 ? "，\($0.count) 组" : "") }
    }

    /// 连着几组一样的合成一行，不一样的逐组列；顺序不变，热身分开
    func testRows() {
        XCTAssertEqual(rows([.init(weightKg: 60, reps: 10), .init(weightKg: 70, reps: 8), .init(weightKg: 80, reps: 5)]), ["60 kg × 10", "70 kg × 8", "80 kg × 5"])
        XCTAssertEqual(rows([.init(weightKg: 80, reps: 5, isWarmup: true)] + Array(repeating: .init(weightKg: 80, reps: 5), count: 3) + [.init(weightKg: 60, reps: 12), .init(weightKg: 80, reps: 5)]),
                       ["热身 80 kg × 5", "80 kg × 5，3 组", "60 kg × 12", "80 kg × 5"])
        XCTAssertEqual(rows([.init(reps: 12)]), ["12 次"], "没填重量的不写 0 公斤")
        XCTAssertEqual(rows([.init(reps: 9), .init(weightKg: 5, reps: 6)], .bodyweight, .bodyweight), ["自重 × 9", "自重 + 5 kg × 6"])
        XCTAssertEqual(rows([.init(weightKg: 20, reps: 8)], .assisted, .machine), ["辅助 20 kg × 8"])
        XCTAssertEqual(rows([.init(durationSeconds: 45), .init(durationSeconds: 45), .init(weightKg: 10, durationSeconds: 90)], .duration, .bodyweight), ["0:45，2 组", "1:30 · 10 kg"])
        XCTAssertEqual(rows([.init(durationSeconds: 1200, distanceMeters: 3200)], .cardio, .cardioMachine), ["20:00 · \(HistoryText.distance(3200))"])
        XCTAssertEqual(rows([.init(weightKg: 60, reps: 10)], TrackingMode.weightReps, .barbell, .jin), ["120 斤 × 10"])
    }

    /// 看的人用自己的单位，杠铃和卡片上的大数字一致；很轻的不能变成 0
    func testRowsUseTheReadersUnit() {
        let plates = [60.0, 100, 62.5].map { MomentSet(weightKg: $0, reps: 5) }
        XCTAssertEqual(rows(plates, .weightReps, .barbell, .lb), ["135 lb × 5", "225 lb × 5", "140 lb × 5"])
        XCTAssertEqual(rows([1, 2.5, 10, 24].map { .init(weightKg: $0, reps: 5) }, .weightReps, .dumbbell, .lb), ["2 lb × 5", "5.5 lb × 5", "22 lb × 5", "55 lb × 5"])
        let pounds = [135.0, 5, 50].map { MomentSet(weightKg: WeightUnit.lb.toKg($0), reps: 5) }
        XCTAssertEqual(rows(pounds, .weightReps, .barbell, isPounds: true, .kg), ["60 kg × 5", "2.5 kg × 5", "22.5 kg × 5"])
        XCTAssertEqual(rows(pounds, .weightReps, .barbell, isPounds: true, .lb), ["135 lb × 5", "5 lb × 5", "50 lb × 5"], "单位一样就原样显示")
    }

    // MARK: 旧动态、旧服务器

    private static let summary = #""name":"推日","sets":18,"seconds":3000,"volumeKg":8000,"lift":"杠铃卧推","liftKey":"bench_press","equipment":"barbell","mode":"weightReps","weightKg":60,"reps":5,"isPounds":false"#
    private func card(_ more: String = "") throws -> MomentCard { try JSONDecoder().decode(MomentCard.self, from: Data("{\(Self.summary)\(more)}".utf8)) }

    /// 旧动态、旧版 App 存下的草稿没有这个字段，都要读得出来，也不会自己补上
    func testOldCards() throws {
        let old = try card()
        XCTAssertNil(old.exercises)
        XCTAssertFalse(old.hasDetail)
        XCTAssertEqual(old.line(.kg), "18 组 · 50 分钟 · 杠铃卧推 60 kg")
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any]
        XCTAssertNil(sent?["exercises"])
        XCTAssertNil(sent?["hasExercises"])
        let saved = #"[{"id":"\#(UUID().uuidString)","userID":"a","text":"","card":{\#(Self.summary)},"scope":"public","people":[],"mentions":[],"photos":[],"at":1,"isDeletion":false}]"#
        XCTAssertEqual(try JSONDecoder().decode([MomentOutbox.Item].self, from: Data(saved.utf8)).first?.card, old, "升级前排着队的也发得出去")
        let draft = #"{"workoutID":"\#(UUID().uuidString)","postID":"\#(UUID().uuidString)","endedAt":1,"text":"","photos":[],"card":{\#(Self.summary)},"isScheduled":false,"isSettled":false}"#
        XCTAssertEqual(try JSONDecoder().decode(FinishFlow.Draft.self, from: Data(draft.utf8)).card, old)
    }

    /// 列表里只说有明细；刷新列表时，已经读到的不会丢
    func testListsKeepLoadedDetail() throws {
        let brief = try card(#","hasExercises":true"#), full = try card(#","exercises":[{"key":"","name":"对方自己建的","equipment":"other","mode":"weightReps","sets":[{"weightKg":60,"reps":10,"durationSeconds":0,"distanceMeters":0,"isWarmup":false}]}]"#)
        XCTAssertTrue(brief.hasDetail && full.hasDetail)
        XCTAssertNil(brief.exercises)
        func post(_ card: MomentCard?) -> MomentPost { .init(id: "p", author: .init(id: "a", name: "a"), at: 1, text: "", card: card, photos: [], scope: .everyone, people: [], mentions: [], publishesAt: nil, likes: .init(), comments: [], commentCount: 0) }
        XCTAssertEqual(post(brief).keepingDetail(of: post(full)).card?.exercises, full.exercises)
        XCTAssertNil(post(brief).keepingDetail(of: nil).card?.exercises)
        XCTAssertNil(try post(card()).keepingDetail(of: post(full)).card?.exercises, "服务器说没有，就是没有")
        XCTAssertNil(post(nil).keepingDetail(of: post(full)).card)
        XCTAssertEqual(MomentCompose(post(brief)).card, brief, "从列表里直接编辑，服务器会留着原来的明细")
    }

    /// 只有认得的内置动作能点进去
    func testOnlyKnownExercisesOpen() throws {
        XCTAssertNotNil(PlanMath.catalog["bench_press"])
        for key in ["", "not_yet_invented", "bench_press; drop"] { XCTAssertNil(PlanMath.catalog[key], key) }
        let found = try context.fetch(FetchDescriptor<Exercise>()).filter { !$0.isCustom }.map(\.seedKey)
        XCTAssertTrue(Set(PlanMath.catalog.keys).isSubset(of: found), "能点的都打得开")
    }
}
