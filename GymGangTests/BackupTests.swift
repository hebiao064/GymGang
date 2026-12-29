import SwiftData
import XCTest
@testable import GymGang

@MainActor
final class BackupTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        let c = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true))
        try Seed.run(c.mainContext)
        return c
    }

    private func exercise(_ key: String, in context: ModelContext) throws -> Exercise {
        try XCTUnwrap(context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.seedKey == key })).first)
    }

    /// 每种模型至少一条
    private func fill(_ context: ModelContext, workouts: Int = 3) throws {
        let bench = try exercise("bench_press", in: context)
        bench.note = "肩胛收紧"
        bench.isFavorite = true
        let custom = Exercise(name: "自创动作", muscle: .back, equipment: .cable)
        custom.imageData = Data([1, 2, 3])
        context.insert(custom)

        let routine = Routine(name: "推日")
        context.insert(routine)
        for (i, e) in [bench, custom].enumerated() {
            let item = RoutineItem(order: i, exercise: e, sets: 4, reps: 8)
            item.supersetID = "s"
            context.insert(item)
            item.routine = routine
        }
        let program = Program(name: "四周计划", startDate: Date(timeIntervalSince1970: 1_700_000_000), weeks: 4)
        context.insert(program)
        let day = ProgramDay(order: 0, week: 1, title: "第一天", date: program.startDate, items: [PlannedExercise(custom.refKey, 3, 10), PlannedExercise("bench_press", 5, 5)])
        context.insert(day)
        day.program = program

        for n in 0..<workouts {
            let w = Workout(name: "训练 \(n)", startedAt: Date(timeIntervalSince1970: 1_700_000_000.123 + Double(n) * 86400))
            w.endedAt = w.startedAt.addingTimeInterval(3600)
            w.bodyWeightKg = 70
            context.insert(w)
            if n == 1 { w.routineID = routine.id }
            if n == 0 {
                w.programDayID = day.id
                day.workoutID = w.id
                day.status = .done
            }
            for (i, e) in [bench, custom].enumerated() {
                let entry = WorkoutEntry(order: i, exercise: e)
                context.insert(entry)
                entry.workout = w
                for s in 0..<3 {
                    let set = SetEntry(order: s, weightKg: 60 + Double(s) * 2.5, reps: 8, kind: s == 0 ? .warmup : .normal)
                    set.isCompleted = true
                    set.completedAt = w.startedAt
                    set.rpe = 8.5
                    context.insert(set)
                    set.entry = entry
                }
            }
        }
        // 动作已被删掉的老记录
        if workouts > 0 {
            let w = Workout(name: "很久以前", startedAt: Date(timeIntervalSince1970: 1_600_000_000))
            w.endedAt = w.startedAt.addingTimeInterval(60)
            context.insert(w)
            let entry = WorkoutEntry(order: 0, name: "已删除的动作", exercise: nil)
            context.insert(entry)
            entry.workout = w
        }

        // 去掉的饮食、经期和教练功能留下的记录也要能备份和恢复
        let food = FoodItem(name: "米饭")
        food.seedKey = "rice"
        context.insert(food)
        food.isFavorite = true
        food.useCount = 5
        let log = FoodLog(date: Date(), meal: "lunch", name: food.name)
        log.foodID = food.id
        log.kcal = 120.5
        context.insert(log)
        let mine = FoodItem(name: "自家便当")
        mine.kcal = 180
        context.insert(mine)
        context.insert(WaterLog(date: Date(), ml: 250))
        context.insert(FastingSession(startedAt: Date(), targetHours: 16))
        context.insert(BodyMetric(date: Date(), kind: .waist, value: 80.5))
        let photo = ProgressPhoto(date: Date(), pose: "side", imageData: Data([9, 8, 7]))
        photo.note = "照片"
        context.insert(photo)
        let cycle = CycleDay(date: Date(timeIntervalSince1970: 1_700_000_000), flow: 2)
        cycle.symptoms = "疲劳"
        context.insert(cycle)
        let client = Client(name: "小王")
        context.insert(client)
        let package = ClientPackage(date: Date(), lessons: 10, price: 3000)
        context.insert(package)
        package.client = client
        let lesson = ClientLesson(date: Date(), content: "深蹲")
        lesson.volumeKg = 3200
        context.insert(lesson)
        lesson.client = client
        let video = LiftVideo(date: Date(), exerciseName: "深蹲", fileName: "a.mov")
        video.resultData = Data([5])
        context.insert(video)
        try context.save()
    }

    /// 数组顺序和内置动作的 id 与数据库有关，比较前先统一
    private func normalized(_ file: BackupFile) -> BackupFile {
        var f = file
        f.createdAt = .distantPast
        f.exercises = f.exercises.map { var e = $0; if !e.seedKey.isEmpty { e.id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")! }; return e }.sorted { $0.key < $1.key }
        let seeds = Dictionary(uniqueKeysWithValues: f.foods.map { ($0.id, $0.seedKey) })
        f.foodLogs = f.foodLogs.map { var l = $0; if let id = l.foodID, let seed = seeds[id], !seed.isEmpty { l.foodID = nil; l.name += "|" + seed }; return l }.sorted { $0.id.uuidString < $1.id.uuidString }
        f.foods = f.foods.map { var e = $0; if !e.seedKey.isEmpty { e.id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")! }; return e }
            .sorted { ($0.seedKey, $0.id.uuidString) < ($1.seedKey, $1.id.uuidString) }
        f.routines.sort { $0.id.uuidString < $1.id.uuidString }
        f.programs.sort { $0.id.uuidString < $1.id.uuidString }
        return f
    }

    private func roundTrip(_ file: BackupFile) throws -> BackupFile { try BackupFile.decode(file.encoded()) }

    func testReplaceIntoAnotherDeviceRestoresEverything() throws {
        let source = try makeContainer(), target = try makeContainer()
        try fill(source.mainContext)
        // 目标设备上已有的数据会被替换掉
        let extra = Exercise(name: "目标设备的动作", muscle: .legs, equipment: .other)
        target.mainContext.insert(extra)
        let old = Workout(name: "目标设备的训练")
        old.endedAt = old.startedAt
        target.mainContext.insert(old)
        let entry = WorkoutEntry(order: 0, exercise: try exercise("bench_press", in: target.mainContext))
        target.mainContext.insert(entry)
        entry.workout = old
        try target.mainContext.save()

        let file = try BackupService.makeFile(from: ModelContext(source), includesImages: true)
        XCTAssertEqual(file.workouts.count, 4)
        let decoded = try roundTrip(file)
        XCTAssertEqual(decoded, file)

        let result = try BackupService.restore(decoded, mode: .replace, in: ModelContext(target))
        XCTAssertEqual(result.added.first, .init(title: "训练", count: 4))
        let after = try BackupService.makeFile(from: ModelContext(target), includesImages: true)
        XCTAssertEqual(normalized(after), normalized(file))

        // 关系也要接上
        let check = ModelContext(target)
        let bench = try exercise("bench_press", in: check)
        XCTAssertEqual(bench.finishedEntries.count, 3)
        XCTAssertEqual(try check.fetchCount(FetchDescriptor<SetEntry>()), 18)
        XCTAssertEqual(try check.fetch(FetchDescriptor<Client>()).first?.remainingLessons, 9)
        let day = try XCTUnwrap(check.fetch(FetchDescriptor<ProgramDay>()).first)
        XCTAssertTrue(day.items.allSatisfy { p in (try? check.fetch(FetchDescriptor<Exercise>()))?.contains { $0.refKey == p.exerciseKey } == true })
        XCTAssertEqual(day.program?.name, "四周计划")
    }

    func testReplaceOnSameDeviceIsStable() throws {
        let c = try makeContainer()
        try fill(c.mainContext)
        let file = try BackupService.makeFile(from: ModelContext(c), includesImages: true)
        for _ in 0..<2 {
            try BackupService.restore(roundTrip(file), mode: .replace, in: ModelContext(c))
            XCTAssertEqual(normalized(try BackupService.makeFile(from: ModelContext(c), includesImages: true)), normalized(file))
        }
    }

    func testMergeSkipsExistingAndKeepsLocalData() throws {
        let c = try makeContainer()
        try fill(c.mainContext)
        let file = try BackupService.makeFile(from: ModelContext(c), includesImages: true)
        // 备份之后本机又改了备注、加了一次训练、删了一次训练
        let bench = try exercise("bench_press", in: c.mainContext)
        bench.note = "新备注"
        let new = Workout(name: "备份之后的训练")
        new.endedAt = new.startedAt
        c.mainContext.insert(new)
        let gone = try XCTUnwrap(c.mainContext.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.name == "训练 1" })).first)
        c.mainContext.delete(gone)
        try c.mainContext.save()

        let result = try BackupService.restore(roundTrip(file), mode: .merge, in: ModelContext(c))
        XCTAssertEqual(result.added, [.init(title: "训练", count: 1)])
        XCTAssertEqual(result.skipped, 8, "去掉的功能照样恢复，但不算进条数")
        let check = ModelContext(c)
        XCTAssertEqual(try check.fetchCount(FetchDescriptor<Workout>()), 5)
        XCTAssertEqual(try exercise("bench_press", in: check).note, "新备注")
        XCTAssertEqual(try check.fetchCount(FetchDescriptor<Client>()), 1)
        XCTAssertEqual(try check.fetch(FetchDescriptor<Client>()).first?.usedLessons, 1)

        let again = try BackupService.restore(roundTrip(file), mode: .merge, in: ModelContext(c))
        XCTAssertEqual(again.added, [])
    }

    /// 去掉的功能留下的学员记录照样恢复，本机已有时只补缺的
    func testMergeAddsMissingLessonsToExistingClient() throws {
        let c = try makeContainer()
        try fill(c.mainContext, workouts: 0)
        let file = try BackupService.makeFile(from: ModelContext(c), includesImages: true)
        let client = try XCTUnwrap(c.mainContext.fetch(FetchDescriptor<Client>()).first)
        let lesson = try XCTUnwrap(client.lessons?.first)
        client.lessons?.removeAll { $0 === lesson }
        c.mainContext.delete(lesson)
        try c.mainContext.save()

        let result = try BackupService.restore(roundTrip(file), mode: .merge, in: ModelContext(c))
        XCTAssertEqual(result.added, [], "这个功能去掉了，结果里不提")
        let restored = try XCTUnwrap(ModelContext(c).fetch(FetchDescriptor<Client>()).first)
        XCTAssertEqual(restored.usedLessons, 1)
        XCTAssertEqual(restored.remainingLessons, 9)
    }

    func testMergeIntoEmptyDeviceKeepsOneActivePlanAndFast() throws {
        let source = try makeContainer(), target = try makeContainer()
        try fill(source.mainContext)
        let local = Program(name: "本机计划", startDate: Date(), weeks: 2)
        target.mainContext.insert(local)
        target.mainContext.insert(FastingSession(startedAt: Date(), targetHours: 14))
        let rice = FoodItem(name: "米饭")
        rice.seedKey = "rice"
        target.mainContext.insert(rice)
        try target.mainContext.save()
        let result = try BackupService.restore(roundTrip(BackupService.makeFile(from: ModelContext(source), includesImages: true)), mode: .merge, in: ModelContext(target))
        XCTAssertEqual(result.skipped, 0, "去掉的功能不出现在结果里")
        let check = ModelContext(target)
        XCTAssertEqual(try check.fetch(FetchDescriptor<Program>()).filter(\.isActive).map(\.name), ["本机计划"])
        XCTAssertEqual(try check.fetchCount(FetchDescriptor<FastingSession>()), 1)
        // 内置食物的引用换成本机的
        let log = try XCTUnwrap(check.fetch(FetchDescriptor<FoodLog>()).first)
        XCTAssertEqual(log.foodID, rice.id)
        XCTAssertEqual(try check.fetchCount(FetchDescriptor<CycleDay>()), 1)
        XCTAssertEqual(try check.fetchCount(FetchDescriptor<WaterLog>()), 1)
    }

    func testBackupWithoutImagesKeepsLocalPhotos() throws {
        let c = try makeContainer()
        try fill(c.mainContext)
        let file = try BackupService.makeFile(from: ModelContext(c), includesImages: false)
        XCTAssertTrue(file.photos.isEmpty)
        XCTAssertTrue(file.exercises.allSatisfy { $0.image == nil })
        try BackupService.restore(roundTrip(file), mode: .replace, in: ModelContext(c))
        let check = ModelContext(c)
        XCTAssertEqual(try check.fetchCount(FetchDescriptor<ProgressPhoto>()), 1)
        XCTAssertEqual(try check.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.seedKey == "" })).first?.imageData, Data([1, 2, 3]))
    }

    func testReplaceIsRefusedDuringWorkout() throws {
        let c = try makeContainer()
        try fill(c.mainContext)
        let file = try BackupService.makeFile(from: ModelContext(c), includesImages: true)
        c.mainContext.insert(Workout(name: "进行中"))
        try c.mainContext.save()
        XCTAssertThrowsError(try BackupService.restore(file, mode: .replace, in: ModelContext(c)))
        XCTAssertEqual(try ModelContext(c).fetchCount(FetchDescriptor<Workout>()), 5)
        // 进行中的训练不进备份
        XCTAssertEqual(try BackupService.makeFile(from: ModelContext(c), includesImages: true).workouts.count, 4)
    }

    func testLegacyBackupUsesCurrentFormatAfterImport() throws {
        var old = BackupFile()
        old.format = "liftlog.backup"
        old.waterLogs = [.init(id: UUID(), date: Date(), ml: 250, healthKitID: "")]
        let imported = try BackupFile.decode(old.encoded())
        XCTAssertEqual(imported.format, "gymgang.backup")
        XCTAssertEqual(imported.waterLogs, old.waterLogs)
        XCTAssertEqual(try BackupFile.decode(imported.encoded()), imported)
    }

    func testDecodeRejectsBadFiles() throws {
        XCTAssertThrowsError(try BackupFile.decode(Data("你好".utf8))) { XCTAssertEqual($0 as? BackupFile.ReadError, .notBackup) }
        XCTAssertThrowsError(try BackupFile.decode(Data(#"{"format":"gymgang.routines","version":1,"routines":[]}"#.utf8))) { XCTAssertEqual($0 as? BackupFile.ReadError, .notBackup) }
        XCTAssertThrowsError(try BackupFile.decode(Data(#"{"format":"gymgang.backup","version":99}"#.utf8))) { XCTAssertEqual($0 as? BackupFile.ReadError, .newerVersion) }
        XCTAssertThrowsError(try BackupFile.decode(Data(#"{"format":"gymgang.backup","version":1}"#.utf8))) { XCTAssertEqual($0 as? BackupFile.ReadError, .damaged) }
        let whole = try BackupFile().encoded()
        XCTAssertThrowsError(try BackupFile.decode(whole.dropLast(40))) { XCTAssertEqual($0 as? BackupFile.ReadError, .damaged) }
        XCTAssertNoThrow(try BackupFile.decode(whole))
    }

    func testOddNumbersDoNotBlockBackup() throws {
        var file = BackupFile()
        file.waterLogs = [.init(id: UUID(), date: Date(), ml: .infinity, healthKitID: "")]
        XCTAssertEqual(try BackupFile.decode(file.encoded()).waterLogs.first?.ml, .infinity)
    }

    func testVideoPathCannotEscapeFolder() throws {
        let c = try makeContainer()
        var file = BackupFile()
        file.videos = [.init(id: UUID(), date: Date(), exerciseName: "", weightKg: 0, fileName: "../../Library/x.store", result: Data())]
        try BackupService.restore(file, mode: .merge, in: ModelContext(c))
        XCTAssertEqual(try ModelContext(c).fetch(FetchDescriptor<LiftVideo>()).first?.fileName, "x.store")
    }

    func testPreferences() throws {
        let a = try XCTUnwrap(UserDefaults(suiteName: "backup-test-a")), b = try XCTUnwrap(UserDefaults(suiteName: "backup-test-b"))
        defer { a.removePersistentDomain(forName: "backup-test-a"); b.removePersistentDomain(forName: "backup-test-b") }
        a.set("lb", forKey: Pref.unit)
        a.set(120, forKey: Pref.defaultRest)
        a.set(true, forKey: Pref.healthSync)
        a.set(25.0, forKey: "training.bar.kg.barbell")
        b.set("kg", forKey: Pref.unit)
        let data = BackupPreferences.export(a)
        BackupPreferences.restore(data, overwrite: false, to: b)
        XCTAssertEqual(b.string(forKey: Pref.unit), "kg")
        XCTAssertEqual(b.integer(forKey: Pref.defaultRest), 120)
        XCTAssertEqual(b.double(forKey: "training.bar.kg.barbell"), 25)
        XCTAssertFalse(b.bool(forKey: Pref.healthSync))
        BackupPreferences.restore(data, overwrite: true, to: b)
        XCTAssertEqual(b.string(forKey: Pref.unit), "lb")
        BackupPreferences.restore(Data("坏数据".utf8), overwrite: true, to: b)
        XCTAssertEqual(b.string(forKey: Pref.unit), "lb")
    }
}
