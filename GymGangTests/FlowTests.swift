import SwiftData
import XCTest
@testable import GymGang

/// 一次一组的训练流程：第几组、加减重量、换单位、结束和接着练
@MainActor
final class FlowTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var flow: FinishFlow { .shared }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true))
        try Seed.run(context)
        flow.draft = nil
        real = (flow.outbox, flow.isSignedIn, flow.hasName, flow.isInFront, flow.show)
        knewSharing = UserDefaults.standard.bool(forKey: MomentPref.knowsSharing)
    }
    override func tearDown() async throws {
        flow.draft = nil
        if flow.outbox !== real.0 { flow.outbox.clear() }
        (flow.outbox, flow.isSignedIn, flow.hasName, flow.isInFront, flow.show) = real
        UserDefaults.standard.set(knewSharing, forKey: MomentPref.knowsSharing)
    }
    private var real: (MomentOutbox, () -> Bool, () -> Bool, () -> Bool, ((Workout) -> Bool)?)!
    private var knewSharing = false
    private let photo = MomentPhoto(sha: "a", thumb: "b", w: 1, h: 1)

    /// 登录了、起过名字、见过总结页，手机没开着
    private func signIn() -> MomentOutbox {
        let outbox = MomentOutbox(file: "test-outbox-\(UUID().uuidString).json")
        outbox.userID = { "nobody" }
        (flow.outbox, flow.isSignedIn, flow.hasName, flow.isInFront) = (outbox, { true }, { true }, { false })
        UserDefaults.standard.set(true, forKey: MomentPref.knowsSharing)
        return outbox
    }

    private func workout(_ keys: String..., sets: Int = 3) throws -> Workout {
        let workout = Workout(name: "推日", startedAt: Date().addingTimeInterval(-3000))
        context.insert(workout)
        for key in keys {
            let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()[key], key), to: workout, sets: sets, in: context)
            for set in entry.sortedSets { (set.weightKg, set.reps) = (60, 10) }
        }
        return workout
    }

    // MARK: 片和加减

    func testPlatesAreThePairsGymsUse() {
        XCTAssertEqual(PlateRack.plates(isPounds: true, missing: "1.25,35"), [45, 25, 20, 15, 10, 5, 2.5])
        func side(_ total: Double, _ bar: Double, _ pounds: Bool) -> [Double]? { PlateCalculator.solve(target: total, bar: bar, plates: PlateRack.plates(isPounds: pounds, missing: PlateRack.usuallyMissing(isPounds: pounds)))?.perSide }
        XCTAssertEqual(side(135, 45, true), [45])
        XCTAssertEqual(side(225, 45, true), [45, 45])
        XCTAssertEqual(side(185, 45, true), [45, 25])
        XCTAssertEqual(side(60, 20, false), [20])
        XCTAssertEqual(side(100, 20, false), [20, 20])
        XCTAssertEqual(PlateRack.toggled(45, in: "35"), "35,45")
        XCTAssertEqual(PlateRack.toggled(35, in: "35"), "")
    }

    /// 20 kg 的片就是 45 lb 的片
    func testSwitchingUnitsSwapsWholePlates() {
        for (lb, kg) in [(45.0, 20.0), (135, 60), (225, 100), (315, 140)] {
            XCTAssertEqual(LoadStep.converted(lb, toPounds: false, isBarbell: true), kg)
            XCTAssertEqual(LoadStep.converted(kg, toPounds: true, isBarbell: true), lb)
        }
        XCTAssertEqual(LoadStep.converted(20, toPounds: true, isBarbell: false), 45)
        XCTAssertEqual(LoadStep.converted(50, toPounds: false, isBarbell: false), 22.5)
        XCTAssertEqual(LoadStep.converted(0, toPounds: true, isBarbell: true), 0)
    }

    func testStepsAreFivePoundsOrTwoAndAHalfKilos() {
        XCTAssertEqual(LoadStep.size(isPounds: true), 5)
        XCTAssertEqual(LoadStep.size(isPounds: false), 2.5)
        XCTAssertEqual(LoadStep.moved(135, up: true, step: 5), 140)
        XCTAssertEqual(LoadStep.moved(135, up: false, step: 5), 130)
        XCTAssertEqual(LoadStep.moved(132.28, up: true, step: 5), 135, "先到整档")
        XCTAssertEqual(LoadStep.moved(132.28, up: false, step: 5), 130)
        XCTAssertEqual(LoadStep.moved(45, up: false, step: 5, floor: 45), 45, "不会比空杆轻")
        XCTAssertEqual(LoadStep.moved(2.5, up: false, step: 5), 0)
    }

    func testBarCaptionStaysQuietUntilAWeightIsSet() {
        XCTAssertEqual(GearLoad(kind: .barbell, kg: 0, unit: .kg, isStandard: true).caption, "", "0 是还没填重量")
        XCTAssertEqual(GearLoad(kind: .barbell, kg: 10, unit: .kg, isStandard: true).caption, tr("比空杆轻"))
        XCTAssertEqual(GearLoad(kind: .barbell, kg: 20, unit: .kg, isStandard: true).caption, tr("空杆 \("20")"))
    }

    // MARK: 第几组

    func testSaysWhichSet() throws {
        let workout = try workout("bench_press", "squat"), bench = workout.sortedEntries[0], squat = workout.sortedEntries[1]
        WorkoutService.insertWarmups([PlannedSet(reps: 10, weightKg: 20), PlannedSet(reps: 5, weightKg: 40)], into: bench, in: context)
        func now() -> String { TrainingFlow.next(in: workout).map(TrainingFlow.position) ?? "做完了" }
        XCTAssertEqual(now(), "热身 1，共 2 组热身")
        bench.sortedSets.prefix(2).forEach { $0.isCompleted = true }
        XCTAssertEqual(now(), "第 1 组，共 3 组", "热身不算在里面")
        bench.sortedSets[2].isCompleted = true
        XCTAssertEqual(now(), "第 2 组，共 3 组")
        XCTAssertTrue(TrainingFlow.following(bench, in: workout) === squat)
        bench.sortedSets.forEach { $0.isCompleted = true }
        XCTAssertTrue(TrainingFlow.next(in: workout)?.entry === squat)
        XCTAssertNil(TrainingFlow.following(squat, in: workout))
        squat.sortedSets.forEach { $0.isCompleted = true }
        XCTAssertEqual(now(), "做完了")
    }

    func testChangingWeightCarriesForward() throws {
        let entry = try workout("bench_press", sets: 4).sortedEntries[0], sets = entry.sortedSets
        sets[0].isCompleted = true
        sets[3].weightKg = 70
        TrainingFlow.setWeight(62.5, of: sets[1])
        XCTAssertEqual(sets.map(\.weightKg), [60, 62.5, 62.5, 70], "只带动后面同样重量的")
        TrainingFlow.setWeight(55, of: sets[0])
        XCTAssertEqual(sets.map(\.weightKg), [55, 62.5, 62.5, 70], "改做完的组不影响别的")
    }

    func testPendingSetsFollowTheUnit() throws {
        let workout = try workout("bench_press"), sets = workout.sortedEntries[0].sortedSets
        sets[0].isCompleted = true
        TrainingFlow.convertPending(in: workout, from: .kg, to: .lb)
        XCTAssertEqual(sets[0].weightKg, 60)
        XCTAssertEqual(WeightUnit.lb.fromKg(sets[1].weightKg), 135, accuracy: 0.01)
        TrainingFlow.convertPending(in: workout, from: .lb, to: .kg)
        XCTAssertEqual(sets[1].weightKg, 60, accuracy: 0.001)
    }

    // MARK: 结束和接着练

    func testResumeKeepsTraining() throws {
        let workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        flow.begin(workout, at: Date())
        XCTAssertTrue(flow.isFinishing(workout))
        XCTAssertNil(workout.endedAt, "看总结时还没有真的结束")
        flow.draft?.text = "状态不错"
        flow.resume(workout)
        XCTAssertNil(flow.draft)
        XCTAssertNil(workout.endedAt)
        XCTAssertEqual(workout.note, "状态不错")
    }

    func testCompleteFinishes() throws {
        let workout = try workout("bench_press"), end = Date().addingTimeInterval(-60)
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        flow.begin(workout, at: end)
        flow.complete(workout, in: context, .save)
        XCTAssertEqual(try XCTUnwrap(workout.endedAt).timeIntervalSince(end), 0, accuracy: 1)
        XCTAssertNil(flow.draft)
    }

    /// 离开不到十分钟回到总结页，过了就算完成
    func testLeavingFinishesAfterTenMinutes() throws {
        let workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        try context.save()
        flow.begin(workout, at: Date())
        flow.draft?.postsOnLeaving = false
        flow.suspend()
        XCTAssertTrue(flow.restore(in: context, now: Date().addingTimeInterval(300)) === workout)
        XCTAssertNil(workout.endedAt)
        // 回来看着就不催；再离开重新算十分钟
        XCTAssertTrue(flow.restore(in: context, now: Date().addingTimeInterval(FinishFlow.grace + 5)) === workout)
        flow.suspend()
        XCTAssertNil(flow.restore(in: context, now: Date().addingTimeInterval(FinishFlow.grace + 5)))
        XCTAssertNotNil(workout.endedAt)
        XCTAssertNil(flow.draft)
    }

    // MARK: 两个按钮

    /// 「结束」保存训练，绝不发；离开时排好的也撤回来
    func testFinishNeverPosts() throws {
        for hasLeft in [false, true] {
            let outbox = signIn(), workout = try workout("bench_press")
            workout.sortedEntries[0].sortedSets[0].isCompleted = true
            flow.begin(workout, at: Date())
            XCTAssertEqual(flow.draft?.scope, .everyone)
            if hasLeft {
                flow.suspend()
                XCTAssertEqual(outbox.items.map(\.isDeletion), [false], "离开时先排上")
                XCTAssertTrue(flow.restore(in: context) === workout)
            }
            flow.draft?.text = "只写给自己"
            flow.draft?.photos = [photo]
            flow.complete(workout, in: context, .save)
            flow.complete(workout, in: context, .share)
            XCTAssertEqual(outbox.items.map(\.isDeletion), hasLeft ? [true] : [], "点过「结束」，再点到「结束并分享」也不发")
            XCTAssertNotNil(workout.endedAt)
            XCTAssertEqual(workout.note, "只写给自己")
            XCTAssertEqual(workout.completedSets.count, 1)
            XCTAssertNil(flow.draft)
            // 之后再离开、再回来也不会补发
            flow.suspend()
            XCTAssertNil(flow.restore(in: context, now: Date().addingTimeInterval(FinishFlow.grace + 5)))
            XCTAssertEqual(outbox.items.filter { !$0.isDeletion }, [])
        }
    }

    /// 「结束并分享」照选的范围发一次，连点也只有一条
    func testFinishAndSharePostsOnceToTheChosenScope() throws {
        for scope in [MomentScope.everyone, .friends] {
            for hasLeft in [false, true] {
                let outbox = signIn(), workout = try workout("bench_press")
                workout.sortedEntries[0].sortedSets[0].isCompleted = true
                flow.begin(workout, at: Date())
                if hasLeft {
                    flow.suspend()
                    XCTAssertTrue(flow.restore(in: context) === workout)
                }
                let id = flow.draft?.postID
                flow.draft?.scope = scope
                for _ in 0..<3 { flow.complete(workout, in: context, .share) }
                XCTAssertEqual(outbox.items.map(\.scope), [scope])
                XCTAssertEqual(outbox.items.first?.id, id, "离开时排过的用同一个编号，服务器上也只有一条")
                XCTAssertNil(outbox.items.first?.publishAt, "马上发，不再等十分钟")
                XCTAssertNotNil(outbox.items.first?.card)
                XCTAssertNotNil(workout.endedAt)
                XCTAssertNil(flow.draft)
            }
        }
    }

    /// 设置里关了自动发：离开不发，点「结束并分享」照样发到设置里的范围
    func testSharingStillWorksWithAutoPostOff() throws {
        let defaults = UserDefaults.standard, old = (defaults.object(forKey: MomentPref.autoPost), defaults.object(forKey: MomentPref.autoScope))
        defer { defaults.set(old.0, forKey: MomentPref.autoPost); defaults.set(old.1, forKey: MomentPref.autoScope) }
        defaults.set(false, forKey: MomentPref.autoPost)
        defaults.set(MomentScope.friends.rawValue, forKey: MomentPref.autoScope)
        let outbox = signIn()
        for ending in [FinishFlow.Ending.save, .next, .share] {
            let workout = try workout("bench_press")
            workout.sortedEntries[0].sortedSets[0].isCompleted = true
            flow.begin(workout, at: Date())
            flow.suspend()
            XCTAssertTrue(flow.restore(in: context) === workout)
            XCTAssertTrue(outbox.items.isEmpty, "离开时不排队")
            flow.complete(workout, in: context, ending)
            XCTAssertNotNil(workout.endedAt)
            XCTAssertEqual(outbox.items.map(\.scope), ending == .share ? [.friends] : [])
        }
    }

    /// 没登录：怎么点都只保存；登录好了才能发
    func testSignedOutOnlySaves() throws {
        let outbox = signIn()
        flow.isSignedIn = { false }
        for ending in [FinishFlow.Ending.save, .share, .next] {
            let workout = try workout("bench_press")
            workout.sortedEntries[0].sortedSets[0].isCompleted = true
            flow.begin(workout, at: Date())
            flow.suspend()
            XCTAssertTrue(flow.restore(in: context) === workout)
            flow.complete(workout, in: context, ending)
            XCTAssertNotNil(workout.endedAt)
            XCTAssertTrue(outbox.items.isEmpty)
        }
        let workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        flow.begin(workout, at: Date())
        XCTAssertEqual(flow.draft?.isAutomatic, false)
        flow.isSignedIn = { true }
        flow.signedIn()
        XCTAssertEqual(flow.draft?.isAutomatic, true)
        flow.complete(workout, in: context, .share)
        XCTAssertEqual(outbox.items.count, 1)
    }

    /// 没网：先存在手机里，重新打开 App 还在
    func testOfflineShareWaitsInTheOutbox() throws {
        let file = "test-outbox-\(UUID().uuidString).json", outbox = signIn(), offline = MomentOutbox(file: file)
        XCTAssertTrue(outbox.items.isEmpty)
        offline.userID = { "nobody" }
        flow.outbox = offline
        let workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        flow.begin(workout, at: Date())
        flow.draft?.text = "没网也要发"
        flow.complete(workout, in: context, .share)
        XCTAssertNotNil(workout.endedAt)
        XCTAssertEqual(MomentOutbox(file: file).items.map(\.text), ["没网也要发"])
        XCTAssertNil(MomentOutbox(file: file).items.first?.failure)
    }

    /// 更新 App 前存下的总结：范围是空的，那时表示不发
    func testOldDraftsKeepTheirChoice() throws {
        let id = UUID().uuidString
        func old(_ scope: String) throws -> FinishFlow.Draft {
            try JSONDecoder().decode(FinishFlow.Draft.self, from: Data(#"{"workoutID":"\#(id)","postID":"\#(id)","endedAt":0,"text":"","photos":[],"isScheduled":false,"isSettled":false\#(scope)}"#.utf8))
        }
        XCTAssertFalse(try old("").isAutomatic)
        XCTAssertTrue(try old(#","scope":"friends""#).isAutomatic)
    }

    // MARK: 自动发

    /// 手表、锁屏、语音结束的，只发训练卡片；心得只留在训练记录里
    func testPostingAloneLeavesNotesPrivate() throws {
        let outbox = signIn(), workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        workout.note = "膝盖有点疼"
        WorkoutService.finish(workout, in: context, at: Date())
        flow.finishedElsewhere(workout)
        let item = try XCTUnwrap(outbox.items.first)
        XCTAssertEqual([item.text, "\(item.photos.count)", item.scope.rawValue], ["", "0", "public"])
        XCTAssertNotNil(item.card)
        XCTAssertNotNil(item.publishAt)
        XCTAssertNil(flow.restore(in: context, now: Date().addingTimeInterval(FinishFlow.grace + 5)))
        XCTAssertEqual(workout.note, "膝盖有点疼")
    }

    /// 没点按钮就离开，写的字和照片不发；点了「结束并分享」才发
    func testOnlyConfirmedWordsArePosted() throws {
        let outbox = signIn(), workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        workout.note = "膝盖有点疼"
        flow.begin(workout, at: Date())
        XCTAssertEqual(flow.draft?.text, "", "心得不自动带进来")
        flow.draft?.text = "今天很顺"
        flow.draft?.photos = [photo]
        flow.suspend()
        XCTAssertEqual(outbox.items.map(\.text), [""])
        XCTAssertEqual(outbox.items.map(\.photos.count), [0])
        XCTAssertTrue(flow.restore(in: context) === workout)
        XCTAssertEqual(flow.draft?.text, "今天很顺", "回来还能接着写")
        XCTAssertEqual(outbox.items.map(\.text), [""])
        flow.complete(workout, in: context, .share)
        XCTAssertEqual(outbox.items.map(\.text), ["今天很顺"])
        XCTAssertEqual(outbox.items.map(\.photos), [[photo]])
        XCTAssertNil(outbox.items[0].publishAt)
        XCTAssertEqual(workout.note, "膝盖有点疼\n今天很顺")
    }

    /// 总结还开着就开始下一次训练，也不算点过「结束并分享」
    func testStartingAnotherWorkoutPostsOnlyTheCard() throws {
        let outbox = signIn()
        for hasName in [false, true] {
            let workout = try workout("bench_press")
            workout.sortedEntries[0].sortedSets[0].isCompleted = true
            flow.hasName = { hasName }
            flow.begin(workout, at: Date())
            flow.draft?.text = "写了一半"
            flow.draft?.photos = [photo]
            flow.complete(workout, in: context, .next)
            XCTAssertEqual(outbox.items.map(\.text), hasName ? [""] : [], "没确认过名字的不发")
            XCTAssertEqual(outbox.items.flatMap(\.photos), [])
            XCTAssertEqual(workout.note, "写了一半", "写的留在训练记录里")
            XCTAssertNotNil(workout.endedAt)
        }
    }

    /// 在总结页删掉文字，不会动训练里的心得
    func testClearingPostTextKeepsNotes() throws {
        for (text, note) in [("", "膝盖有点疼"), ("膝盖有点疼", "膝盖有点疼"), ("膝盖有点疼，下次轻一点", "膝盖有点疼，下次轻一点"), ("膝盖", "膝盖有点疼")] {
            let workout = try workout("bench_press")
            workout.sortedEntries[0].sortedSets[0].isCompleted = true
            workout.note = "膝盖有点疼"
            flow.begin(workout, at: Date())
            flow.draft?.text = "先写一点"
            flow.draft?.text = text
            flow.complete(workout, in: context, .save)
            XCTAssertEqual(workout.note, note, text)
        }
    }

    /// 在朋友圈删掉以后，离开 App 不会又发一次；还想发就是新的一条
    func testDeletedPostStaysDeleted() throws {
        let outbox = signIn(), workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        WorkoutService.finish(workout, in: context, at: Date())
        flow.finishedElsewhere(workout)
        let id = try XCTUnwrap(outbox.items.first?.id)
        XCTAssertTrue(flow.restore(in: context) === workout)
        outbox.remove(id)
        flow.postDeleted(id)
        flow.suspend()
        XCTAssertEqual(outbox.items.map(\.isDeletion), [true])
        XCTAssertEqual(flow.draft?.isAutomatic, false)
        flow.complete(workout, in: context, .share)
        XCTAssertEqual(outbox.items.map(\.isDeletion), [true, false])
        XCTAssertNotEqual(outbox.items[1].id, id, "服务器不再收删掉的编号")
    }

    /// 在朋友圈改过的，总结页不能再盖回去
    func testEditedPostIsLeftAlone() throws {
        let outbox = signIn(), workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        flow.begin(workout, at: Date())
        flow.suspend()
        var item = try XCTUnwrap(outbox.items.first)
        (item.scope, item.text) = (.friends, "只给朋友")
        outbox.add(item)
        flow.postEdited(item.id)
        flow.suspend()
        XCTAssertTrue(flow.restore(in: context) === workout)
        flow.complete(workout, in: context, .share)
        XCTAssertEqual(outbox.items.map(\.text), ["只给朋友"])
        XCTAssertEqual(outbox.items.map(\.scope), [.friends])
        XCTAssertNotNil(workout.endedAt)
    }

    /// 说了不发，再点「结束并分享」，用新的编号
    func testChangingMindTwice() throws {
        let outbox = signIn(), workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        flow.begin(workout, at: Date())
        flow.suspend()
        let first = try XCTUnwrap(outbox.items.first?.id)
        flow.draft?.postsOnLeaving = false
        flow.suspend()
        XCTAssertEqual(outbox.items.map(\.isDeletion), [true])
        flow.draft?.scope = .friends
        flow.complete(workout, in: context, .share)
        XCTAssertEqual(outbox.items.map(\.isDeletion), [true, false])
        XCTAssertNotEqual(outbox.items[1].id, first)
    }

    /// 手机正开着时，从手表或用语音结束的，打开总结页让人自己选
    func testFinishingInFrontOpensSummary() throws {
        let outbox = signIn(), workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        WorkoutService.finish(workout, in: context, at: Date())
        var shown: Workout?
        (flow.isInFront, flow.show) = ({ true }, { shown = $0; return true })
        flow.finishedElsewhere(workout)
        XCTAssertTrue(shown === workout)
        XCTAssertTrue(flow.isFinishing(workout))
        XCTAssertTrue(outbox.items.isEmpty, "还没选，先不排队")
    }

    /// 名字没确认过，就不替人发，回来时也不会补发
    func testNeverPostsAloneWithoutName() throws {
        let outbox = signIn(), workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        flow.hasName = { false }
        flow.begin(workout, at: Date())
        XCTAssertEqual(flow.draft?.scope, .everyone)
        flow.suspend()
        XCTAssertTrue(flow.restore(in: context) === workout)
        flow.suspend()
        XCTAssertNil(flow.restore(in: context, now: Date().addingTimeInterval(FinishFlow.grace + 5)))
        XCTAssertNotNil(workout.endedAt)
        XCTAssertTrue(outbox.items.isEmpty)
        let other = try self.workout("squat")
        other.sortedEntries[0].sortedSets[0].isCompleted = true
        WorkoutService.finish(other, in: context, at: Date())
        flow.finishedElsewhere(other)
        XCTAssertTrue(outbox.items.isEmpty)
    }

    // MARK: 没在训练时说话

    func testVoiceWithoutWorkout() throws {
        let past = try workout("bench_press")
        past.sortedEntries[0].sortedSets.forEach { ($0.isCompleted, $0.completedAt) = (true, past.startedAt) }
        WorkoutService.finish(past, in: context, at: Date().addingTimeInterval(-600))
        let routine = Routine(name: "拉日")
        context.insert(routine)
        let item = RoutineItem(order: 0, exercise: try XCTUnwrap(context.exercisesByKey()["pull_up"]))
        item.routine = routine
        context.insert(item)
        try context.save()
        func heard(_ text: String) -> String {
            switch VoiceHome.understand(text, VoiceInterpreter(workout: nil, current: nil, context: context)) {
            case .start(.free): "自由"
            case .start(.exercise(let exercise)): "动作 \(exercise.seedKey)"
            case .start(.routine(let routine)): "模板 \(routine.name)"
            case .start(.day(let day)): "计划 \(day.title)"
            case .start(.planned(_, let items)): "动作 \(items.map(\.exerciseKey).joined(separator: ","))"
            case .start(.shared(let routine)): "朋友的 \(routine.content.name)"
            case .open(let tab, let route): "打开 \(tab)" + (route.map { " \($0)" } ?? "")
            case .answer(let note): "回答 \(note.text.contains("60") ? "60" : note.text)"
            case nil: "没听懂"
            }
        }
        for (said, expected) in [
            ("自由训练", "自由"), ("开始训练", "自由"), ("start an empty workout", "自由"), ("开始拉日", "模板 拉日"), ("拉日", "模板 拉日"), ("练卧推", "动作 bench_press"),
            ("上次卧推多少", "回答 60"), ("what did I bench press last time", "回答 60"), ("打开朋友圈", "打开 moments"), ("看看记录", "打开 profile history"), ("open library", "打开 library"), ("看看朋友", "打开 friends"), ("打开我的模板", "打开 training"), ("打开我的", "打开 profile"), ("今天天气不错", "没听懂"),
        ] { XCTAssertEqual(heard(said), expected, said) }
        // 点名练一个动作时，休息用这个动作的推荐值
        guard case .start(.exercise(let bench))? = VoiceHome.understand("练卧推", VoiceInterpreter(workout: nil, current: nil, context: context)) else { return XCTFail("应该开始练卧推") }
        XCTAssertEqual(WorkoutService.start(with: bench, in: context).sortedEntries.map(\.restSeconds), [180])
        // 「以后」说的是长期计划，不能当成现在开始练
        for said in ["以后卧推都做6组", "每周一练深蹲", "do six sets of bench from now on"] { XCTAssertTrue(VoiceHome.isAboutLater(said), said) }
        XCTAssertFalse(VoiceHome.isAboutLater("练卧推"))
    }
}
