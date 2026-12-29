import Network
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
        real = (flow.outbox, flow.isSignedIn, flow.isInFront, flow.show)
    }
    override func tearDown() async throws {
        flow.draft = nil
        if flow.outbox !== real.0 { flow.outbox.clear() }
        (flow.outbox, flow.isSignedIn, flow.isInFront, flow.show) = real
    }
    private var real: (MomentOutbox, () -> Bool, () -> Bool, ((Workout) -> Bool)?)!
    private let photo = MomentPhoto(sha: "a", thumb: "b", w: 1, h: 1)

    /// 登录了，手机没开着
    private func signIn() -> MomentOutbox {
        let outbox = MomentOutbox(file: "test-outbox-\(UUID().uuidString).json")
        outbox.userID = { "nobody" }
        (flow.outbox, flow.isSignedIn, flow.isInFront) = (outbox, { true }, { false })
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

    /// 每个动作的刻度见 WeightStepTests
    func testStepsAddStraightOn() {
        XCTAssertEqual(LoadStep.standard(isPounds: true), 5)
        XCTAssertEqual(LoadStep.standard(isPounds: false), 2.5)
        XCTAssertEqual(LoadStep.moved(135, up: true, step: 5), 140)
        XCTAssertEqual(LoadStep.moved(135, up: false, step: 5), 130)
        XCTAssertEqual(LoadStep.moved(72.5, up: true, step: 10), 82.5, "不凑整")
        XCTAssertEqual(LoadStep.moved(72.5, up: false, step: 10), 62.5)
        XCTAssertEqual(LoadStep.moved(WeightUnit.lb.fromKg(WeightUnit.lb.toKg(72.5)), up: true, step: 10), 82.5, "换算误差不留下")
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
        XCTAssertEqual(now(), "第 1 组，共 5 组 · 热身组")
        bench.sortedSets.prefix(2).forEach { $0.isCompleted = true }
        XCTAssertEqual(now(), "第 3 组，共 5 组", "热身也算在里面")
        bench.sortedSets[2].isCompleted = true
        XCTAssertEqual(now(), "第 4 组，共 5 组")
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

    /// 休息页和点回做完的动作，打开的是最后做完的那一组，不是排在最后的；读屏念的也是它
    func testLastDoneSetAndWhatIsReadAloud() throws {
        let sets = try workout("bench_press", sets: 3).sortedEntries[0].sortedSets, now = Date()
        XCTAssertNil(TrainingFlow.lastDone(sets))
        (sets[0].isCompleted, sets[0].completedAt) = (true, now)
        (sets[1].isCompleted, sets[1].completedAt) = (true, now.addingTimeInterval(-60))
        XCTAssertTrue(TrainingFlow.lastDone(sets) === sets[0])
        let text = TrainingFlow.logged(sets[0], unit: .kg)
        XCTAssertTrue(text.hasPrefix("第 1 组记上了，60"), text)
        XCTAssertTrue(TrainingFlow.logged(sets[1], unit: .lb).contains("132"), "按正在用的单位念")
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

    /// 「结束」保存训练，绝不发，离开过也一样
    func testFinishNeverPosts() throws {
        for hasLeft in [false, true] {
            let outbox = signIn(), workout = try workout("bench_press")
            workout.sortedEntries[0].sortedSets[0].isCompleted = true
            flow.begin(workout, at: Date())
            if hasLeft {
                flow.suspend()
                XCTAssertTrue(flow.restore(in: context) === workout)
            }
            flow.draft?.text = "只写给自己"
            flow.draft?.photos = [photo]
            flow.complete(workout, in: context, .save)
            flow.complete(workout, in: context, .share)
            XCTAssertNotNil(workout.endedAt)
            XCTAssertEqual(workout.note, "只写给自己")
            XCTAssertEqual(workout.completedSets.count, 1)
            XCTAssertNil(flow.draft)
            // 之后再离开、再回来也不会补发
            flow.suspend()
            XCTAssertNil(flow.restore(in: context, now: Date().addingTimeInterval(FinishFlow.grace + 5)))
            XCTAssertEqual(outbox.items, [], "点过「结束」，再点到「结束并分享」也不发")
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
                    XCTAssertTrue(flow.restore(in: context, now: Date().addingTimeInterval(300)) === workout)
                    XCTAssertEqual(outbox.items, [], "回来还没点，什么都没排")
                }
                let id = flow.draft?.postID
                flow.draft?.scope = scope
                for _ in 0..<3 { flow.complete(workout, in: context, .share) }
                XCTAssertEqual(outbox.items.map(\.scope), [scope])
                XCTAssertEqual(outbox.items.first?.id, id)
                XCTAssertNil(outbox.items.first?.publishAt, "马上发")
                XCTAssertNotNil(outbox.items.first?.card)
                XCTAssertNotNil(workout.endedAt)
                XCTAssertNil(flow.draft)
            }
        }
    }

    /// 旧版的「练完自动发」开着、关着、没动过，都不发；「结束并分享」照发到默认的范围
    func testOldAutoPostSettingNoLongerMatters() throws {
        let defaults = UserDefaults.standard, key = "moments.autoPost", old = (defaults.object(forKey: key), defaults.object(forKey: MomentPref.defaultScope))
        defer { defaults.set(old.0, forKey: key); defaults.set(old.1, forKey: MomentPref.defaultScope) }
        defaults.set(MomentScope.friends.rawValue, forKey: MomentPref.defaultScope)
        for isOn in [nil, true, false] {
            defaults.set(isOn, forKey: key)
            for ending in [FinishFlow.Ending.save, .share] {
                let outbox = signIn(), workout = try workout("bench_press")
                workout.sortedEntries[0].sortedSets[0].isCompleted = true
                flow.begin(workout, at: Date())
                XCTAssertEqual(flow.draft?.scope, .friends, "先选好默认的")
                flow.suspend()
                XCTAssertTrue(flow.restore(in: context) === workout)
                XCTAssertEqual(outbox.items, [])
                flow.complete(workout, in: context, ending)
                XCTAssertNotNil(workout.endedAt)
                XCTAssertEqual(outbox.items.map(\.scope), ending == .share ? [.friends] : [])
            }
            XCTAssertEqual(defaults.object(forKey: key) as? Bool, isOn, "值留着，别的手机上的旧版还认它")
        }
        XCTAssertTrue(BackupPreferences.isIncluded(key) && BackupPreferences.isIncluded(MomentPref.defaultScope))
    }

    /// 没登录：怎么点都只保存；登录好了才能发
    func testSignedOutOnlySaves() throws {
        let outbox = signIn()
        flow.isSignedIn = { false }
        for ending in [FinishFlow.Ending.save, .share] {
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
        flow.isSignedIn = { true }
        XCTAssertEqual(outbox.items, [], "登录好了也要再点一次")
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

    // MARK: 没点就不发

    /// 离开、关掉 App、断网后恢复、在手表或锁屏上结束：没点「结束并分享」，就没有任何动态的请求
    func testNothingIsSentWithoutTappingShare() async throws {
        let log = try await RequestLog(), file = "test-outbox-\(UUID().uuidString).json"
        /// 重新打开 App：总结和待发的都从文件里读
        func open(_ server: URL) -> MomentOutbox {
            let outbox = MomentOutbox(file: file), api = AccountAPI(server: server, token: "t")
            (outbox.userID, outbox.api) = ({ "me" }, { api })
            flow.outbox = outbox
            flow.draft = AccountFiles.read(FinishFlow.Draft.self, "finishing.json")
            flow.cancelAutomaticPost()
            outbox.send()
            return outbox
        }
        let offline = try XCTUnwrap(URL(string: "http://localhost:1"))
        (flow.isSignedIn, flow.isInFront) = ({ true }, { false })
        for elsewhere in [false, true] {
            for away in [1.0, 300, FinishFlow.grace + 5, 7200] {
                _ = open(offline)
                let workout = try workout("bench_press")
                workout.sortedEntries[0].sortedSets[0].isCompleted = true
                if elsewhere {
                    WorkoutService.finish(workout, in: context, at: Date())
                    flow.finishedElsewhere(workout)
                } else { flow.begin(workout, at: Date()) }
                XCTAssertTrue(flow.isFinishing(workout))
                flow.draft?.text = "写了一半"
                flow.suspend()
                let outbox = open(log.url), page = flow.restore(in: context, now: Date().addingTimeInterval(away))
                XCTAssertEqual(page != nil, away < FinishFlow.grace, "十分钟内回来还能点")
                if page != nil { flow.complete(workout, in: context, .save) }
                outbox.send()
                XCTAssertNotNil(workout.endedAt)
                XCTAssertEqual(workout.note, "写了一半")
                XCTAssertEqual(outbox.items, [])
            }
        }
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(log.requests, [])
        XCTAssertFalse(AccountFiles.exists(file), "没有排过队")

        // 对照：离开再回来，点了才发，只发一次
        _ = open(log.url)
        let workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        flow.begin(workout, at: Date())
        flow.suspend()
        XCTAssertTrue(flow.restore(in: context) === workout)
        let id = try XCTUnwrap(flow.draft?.postID.uuidString.lowercased())
        for _ in 0..<2 { flow.complete(workout, in: context, .share) }
        for _ in 0..<50 where log.requests.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(log.requests, ["PUT /v1/moments/posts/\(id)"])
    }

    /// 手表、锁屏结束的：不发，十分钟内打开手机还能看到总结，点了再发；心得只留在训练记录里
    func testFinishingElsewhereCanStillBeShared() throws {
        for returns in [true, false] {
            let outbox = signIn(), workout = try workout("bench_press")
            workout.sortedEntries[0].sortedSets[0].isCompleted = true
            workout.note = "膝盖有点疼"
            WorkoutService.finish(workout, in: context, at: Date())
            flow.finishedElsewhere(workout)
            let page = flow.restore(in: context, now: Date().addingTimeInterval(returns ? 300 : FinishFlow.grace + 5))
            XCTAssertEqual(page === workout, returns)
            XCTAssertEqual(outbox.items, [])
            flow.complete(workout, in: context, .share)
            XCTAssertEqual(outbox.items.map(\.text), returns ? [""] : [])
            XCTAssertEqual(workout.note, "膝盖有点疼")
        }
        // 没登录的没什么可选，不打开
        let outbox = signIn(), workout = try workout("bench_press")
        flow.isSignedIn = { false }
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        WorkoutService.finish(workout, in: context, at: Date())
        flow.finishedElsewhere(workout)
        XCTAssertNil(flow.draft)
        XCTAssertEqual(outbox.items, [])
    }

    /// 写的字和照片，点了「结束并分享」才发，离开再回来还在
    func testWordsAndPhotosWaitForShare() throws {
        let outbox = signIn(), workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        workout.note = "膝盖有点疼"
        flow.begin(workout, at: Date())
        XCTAssertEqual(flow.draft?.text, "", "心得不自动带进来")
        flow.draft?.text = "今天很顺"
        flow.draft?.photos = [photo]
        flow.suspend()
        XCTAssertTrue(flow.restore(in: context) === workout)
        XCTAssertEqual(flow.draft?.text, "今天很顺", "回来还能接着写")
        XCTAssertEqual(outbox.items, [])
        flow.complete(workout, in: context, .share)
        XCTAssertEqual(outbox.items.map(\.text), ["今天很顺"])
        XCTAssertEqual(outbox.items.map(\.photos), [[photo]])
        XCTAssertEqual(workout.note, "膝盖有点疼\n今天很顺")
    }

    // MARK: 从会自动发的旧版升级

    /// 旧版离开时排好的：还没公开的撤回来，已经公开的、自己改过的不动；页面还开着的可以再点「结束并分享」
    func testUpgradeWithdrawsTheScheduledPost() throws {
        for (minutes, isScheduled, isSettled, withdraws) in [(5.0, true, false, true), (-5, true, false, false), (5, true, true, false), (5, false, false, false)] {
            let outbox = signIn(), workout = try workout("bench_press"), id = UUID()
            workout.sortedEntries[0].sortedSets[0].isCompleted = true
            try context.save()
            let json = #"{"workoutID":"\#(workout.id)","postID":"\#(id)","endedAt":0,"text":"","scope":"public","postsOnLeaving":true,"photos":[],"deadline":\#(Date().timeIntervalSinceReferenceDate + minutes * 60),"isScheduled":\#(isScheduled),"isSettled":\#(isSettled)}"#
            flow.draft = try JSONDecoder().decode(FinishFlow.Draft.self, from: Data(json.utf8))
            for _ in 0..<2 { flow.cancelAutomaticPost() }
            XCTAssertEqual(outbox.items.map(\.id), withdraws ? [id] : [])
            XCTAssertTrue(outbox.items.allSatisfy(\.isDeletion))
            guard minutes > 0 else {
                XCTAssertNil(flow.restore(in: context), "时间过了，页面收起来")
                XCTAssertNotNil(workout.endedAt)
                continue
            }
            XCTAssertTrue(flow.restore(in: context) === workout)
            flow.complete(workout, in: context, .share)
            let sent = outbox.items.filter { !$0.isDeletion }
            XCTAssertEqual(sent.map(\.scope), [.everyone])
            XCTAssertEqual(sent.first?.id == id, !isScheduled, "排过的编号不能再用，会盖掉或被服务器拒收")
        }
    }

    /// 旧版没传上去、还在手机里排着的自动发，不再发；自己点过「发表」「结束并分享」的照发
    func testUpgradeDropsQueuedAutomaticPosts() {
        let file = "test-outbox-\(UUID().uuidString).json", card = MomentCard()
        defer { AccountFiles.delete(file) }
        let soon = MomentOutbox.Item(userID: "me", card: card, publishAt: Date().addingTimeInterval(300)), late = MomentOutbox.Item(userID: "me", card: card, publishAt: Date().addingTimeInterval(-300))
        let edited = MomentOutbox.Item(userID: "me", text: "改过", card: card, publishAt: Date().addingTimeInterval(300)), shared = MomentOutbox.Item(userID: "me", card: card), deletion = MomentOutbox.Item(userID: "me", isDeletion: true)
        AccountFiles.write([soon, late, edited, shared, deletion], file)
        for _ in 0..<2 {
            let items = MomentOutbox(file: file).items
            XCTAssertEqual(items.map(\.id), [soon, edited, shared, deletion].map(\.id))
            XCTAssertEqual(items.map(\.isDeletion), [true, false, false, true])
            XCTAssertTrue(items.allSatisfy { $0.publishAt == nil && $0.userID == "me" })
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

/// 本机的假服务器：只记下收到了哪些请求
private final class RequestLog: @unchecked Sendable {
    private let listener: NWListener, lock = NSLock()
    private var lines: [String] = []
    var requests: [String] { lock.withLock { lines } }
    var url: URL { URL(string: "http://localhost:\(listener.port?.rawValue ?? 0)")! }

    init() async throws {
        listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            self?.read(connection, Data())
        }
        let listener = listener
        await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { state in
                guard case .ready = state else { return }
                listener.stateUpdateHandler = nil
                ready.resume()
            }
            listener.start(queue: .global())
        }
    }
    deinit { listener.cancel() }

    private func read(_ connection: NWConnection, _ old: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isDone, error in
            let all = old + (data ?? Data())
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                if isDone || error != nil { connection.cancel() } else { self?.read(connection, all) }
                return
            }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let length = head.first { $0.lowercased().hasPrefix("content-length:") }.flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
            guard all.count - end.upperBound >= length || isDone else { self?.read(connection, all); return }
            self.map { log in log.lock.withLock { log.lines.append(head[0].components(separatedBy: " ").prefix(2).joined(separator: " ")) } }
            connection.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}".utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
