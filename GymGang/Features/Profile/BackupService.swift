import Foundation
import SwiftData

/// 备份与数据库之间的转换。都可以在后台上下文里调用。
enum BackupService {
    enum Mode { case merge, replace }

    struct Result: Equatable {
        /// 与 BackupFile.summary 同名的分类
        var added: [BackupFile.Count] = []
        var skipped = 0
    }

    enum RestoreError: LocalizedError {
        case workoutInProgress
        var errorDescription: String? { tr("正在训练时不能替换数据，请先完成或放弃这次训练。") }
    }

    // MARK: - 导出

    /// 正在进行的训练不包含在内
    static func makeFile(from context: ModelContext, includesImages: Bool, preferences: Data = Data()) throws -> BackupFile {
        func all<T: PersistentModel>(_ type: T.Type) throws -> [T] { try context.fetch(FetchDescriptor<T>()) }
        var file = BackupFile()
        file.appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        file.includesImages = includesImages
        file.preferences = preferences

        file.exercises = try all(Exercise.self).map { .init($0, image: includesImages ? $0.imageData : nil) }
        file.routines = try all(Routine.self).map(BackupFile.RoutineRow.init)
        file.programs = try all(Program.self).map(BackupFile.ProgramRow.init)

        // 三张表各查一次再归并，比顺着关系逐条查库快得多
        let sets = Dictionary(grouping: try all(SetEntry.self)) { $0.entry?.persistentModelID }
        let entries = Dictionary(grouping: try all(WorkoutEntry.self)) { $0.workout?.persistentModelID }
        file.workouts = try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.startedAt)])).map { w in
            let rows = (entries[w.persistentModelID] ?? []).sorted { $0.order < $1.order }.map { e in
                BackupFile.EntryRow(e, sets: (sets[e.persistentModelID] ?? []).sorted { $0.order < $1.order }.map(BackupFile.SetRow.init))
            }
            return BackupFile.WorkoutRow(w, entries: rows)
        }

        file.foods = try all(FoodItem.self).map { .init($0, image: includesImages ? $0.imageData : nil) }
        file.foodLogs = try all(FoodLog.self).map(BackupFile.FoodLogRow.init)
        file.waterLogs = try all(WaterLog.self).map(BackupFile.WaterRow.init)
        file.fastings = try all(FastingSession.self).map(BackupFile.FastingRow.init)
        file.bodyMetrics = try all(BodyMetric.self).map(BackupFile.MetricRow.init)
        if includesImages {
            file.photos = try all(ProgressPhoto.self).compactMap { p in p.imageData.map { .init(id: p.id, date: p.date, pose: p.pose, note: p.note, image: $0) } }
        }
        file.cycleDays = try all(CycleDay.self).map(BackupFile.CycleRow.init)
        file.clients = try all(Client.self).map(BackupFile.ClientRow.init)
        file.videos = try all(LiftVideo.self).map(BackupFile.VideoRow.init)
        return file
    }

    // MARK: - 恢复

    /// 全部改动只在最后保存一次，中途出错数据库不会有任何变化。
    /// context 必须是专用的新上下文（关闭自动保存），出错后直接丢弃。
    @discardableResult
    static func restore(_ file: BackupFile, mode: Mode, in context: ModelContext) throws -> Result {
        context.autosaveEnabled = false
        if mode == .replace {
            guard try context.fetchCount(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt == nil })) == 0 else { throw RestoreError.workoutInProgress }
            try clear(file, in: context)
        }
        var tally = Tally()
        let exercises = try restoreExercises(file, mode: mode, tally: &tally, in: context)
        try restoreRoutines(file, exercises: exercises, tally: &tally, in: context)
        try restorePrograms(file, tally: &tally, in: context)
        try restoreWorkouts(file, exercises: exercises, tally: &tally, in: context)
        try restoreDiet(file, mode: mode, tally: &tally, in: context)
        try restoreBody(file, tally: &tally, in: context)
        try restoreClients(file, tally: &tally, in: context)
        try restoreVideos(file, tally: &tally, in: context)
        try context.save()
        return tally.result(order: file.summary.map(\.title) + [Tally.lessons, Tally.packages])
    }

    private struct Tally {
        /// 只在给已有学员补记录时出现
        static var lessons: String { tr("上课记录") }
        static var packages: String { tr("购课记录") }
        var added: [String: Int] = [:]
        var skipped = 0
        mutating func add(_ title: String) { added[title, default: 0] += 1 }
        func result(order: [String]) -> Result {
            Result(added: order.compactMap { t in added[t].map { .init(title: t, count: $0) } }, skipped: skipped)
        }
    }

    /// 清空用户数据。内置动作和食物、以及备份里也有的自定义动作保留，之后原地覆盖。
    private static func clear(_ file: BackupFile, in context: ModelContext) throws {
        func deleteAll<T: PersistentModel>(_ type: T.Type) throws { for m in try context.fetch(FetchDescriptor<T>()) { context.delete(m) } }
        // 先断开动作这一侧的关系，否则后面每插入一条都要核对一遍已删除的记录，几千次训练时会慢很多
        for e in try context.fetch(FetchDescriptor<Exercise>()) { (e.entries, e.routineItems) = ([], []) }
        // 子对象也显式删除，顺便清掉没有归属的残留
        try deleteAll(SetEntry.self)
        try deleteAll(WorkoutEntry.self)
        try deleteAll(Workout.self)
        try deleteAll(RoutineItem.self)
        try deleteAll(Routine.self)
        try deleteAll(ProgramDay.self)
        try deleteAll(Program.self)
        try deleteAll(FoodLog.self)
        try deleteAll(WaterLog.self)
        try deleteAll(FastingSession.self)
        try deleteAll(BodyMetric.self)
        try deleteAll(CycleDay.self)
        try deleteAll(ClientLesson.self)
        try deleteAll(ClientPackage.self)
        try deleteAll(Client.self)
        try deleteAll(LiftVideo.self)
        // 备份不含图片时保留现有照片，否则就再也找不回来了
        if file.includesImages { try deleteAll(ProgressPhoto.self) }

        let exerciseKeys = Set(file.exercises.map(\.key))
        for e in try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.seedKey == "" })) where !exerciseKeys.contains(e.refKey) { context.delete(e) }
        let foodIDs = Set(file.foods.map(\.id))
        for f in try context.fetch(FetchDescriptor<FoodItem>(predicate: #Predicate { $0.seedKey == "" })) where !foodIDs.contains(f.id) { context.delete(f) }
    }

    private static func restoreExercises(_ file: BackupFile, mode: Mode, tally: inout Tally, in context: ModelContext) throws -> [String: Exercise] {
        var byKey = Dictionary(try context.fetch(FetchDescriptor<Exercise>()).filter { !$0.isDeleted }.map { ($0.refKey, $0) }, uniquingKeysWith: { a, _ in a })
        for row in file.exercises {
            if let old = byKey[row.key] {
                if mode == .replace { row.apply(to: old, keepsImage: !file.includesImages) } else { row.fill(old) }
                continue
            }
            let e = Exercise(name: row.name, muscle: .fullBody, equipment: .other, seedKey: row.seedKey)
            e.id = row.id
            row.apply(to: e, keepsImage: false)
            context.insert(e)
            byKey[row.key] = e
            if row.seedKey.isEmpty, !row.isArchived { tally.add(tr("自定义动作")) }
        }
        return byKey
    }

    private static func restoreRoutines(_ file: BackupFile, exercises: [String: Exercise], tally: inout Tally, in context: ModelContext) throws {
        let old = try context.fetch(FetchDescriptor<Routine>()).filter { !$0.isDeleted }
        var ids = Set(old.map(\.id))
        // 合并时排在现有模板后面
        let offset = (old.map(\.order).max() ?? -1) + 1
        for row in file.routines {
            guard ids.insert(row.id).inserted else { tally.skipped += 1; continue }
            let routine = Routine(name: row.name)
            (routine.id, routine.folder, routine.note, routine.createdAt) = (row.id, row.folder, row.note, row.createdAt)
            routine.order = row.order + offset
            context.insert(routine)
            for i in row.items {
                guard let exercise = i.exercise.flatMap({ exercises[$0] }) else { continue }
                let item = RoutineItem(order: i.order, exercise: exercise, sets: i.sets, reps: i.reps, restSeconds: i.restSeconds)
                (item.warmupSets, item.weightKg, item.durationSeconds, item.distanceMeters) = (i.warmupSets, i.weightKg, i.durationSeconds, i.distanceMeters)
                (item.note, item.supersetID) = (i.note, i.supersetID)
                context.insert(item)
                item.routine = routine
            }
            tally.add(tr("模板", "count"))
        }
    }

    private static func restorePrograms(_ file: BackupFile, tally: inout Tally, in context: ModelContext) throws {
        let old = try context.fetch(FetchDescriptor<Program>()).filter { !$0.isDeleted }
        var ids = Set(old.map(\.id))
        // 同一时间只能启用一个计划，以本机的为准
        var hasActive = old.contains(where: \.isActive)
        for row in file.programs.sorted(by: { $0.createdAt > $1.createdAt }) {
            guard ids.insert(row.id).inserted else { tally.skipped += 1; continue }
            let program = Program(name: row.name, startDate: row.startDate, weeks: row.weeks)
            (program.id, program.sourceKey, program.summary, program.cycle) = (row.id, row.sourceKey, row.summary, row.cycle)
            (program.isActive, program.autoPostpone, program.createdAt) = (row.isActive && !hasActive, row.autoPostpone, row.createdAt)
            hasActive = hasActive || row.isActive
            context.insert(program)
            for d in row.days {
                let day = ProgramDay(order: d.order, week: d.week, title: d.title, date: d.date, items: [])
                (day.id, day.statusRaw, day.workoutID, day.itemsData) = (d.id, d.status, d.workoutID, d.items)
                context.insert(day)
                day.program = program
            }
            tally.add(tr("训练计划"))
        }
    }

    private static func restoreWorkouts(_ file: BackupFile, exercises: [String: Exercise], tally: inout Tally, in context: ModelContext) throws {
        let old = try context.fetch(FetchDescriptor<Workout>()).filter { !$0.isDeleted }
        var ids = Set(old.map(\.id))
        var healthIDs = Set(old.map(\.healthKitID).filter { !$0.isEmpty })
        for row in file.workouts {
            // 同一条健康记录可能在两台设备上各导入过一次
            guard !healthIDs.contains(row.healthKitID), ids.insert(row.id).inserted else { tally.skipped += 1; continue }
            if !row.healthKitID.isEmpty { healthIDs.insert(row.healthKitID) }
            let w = Workout(name: row.name, startedAt: row.startedAt)
            (w.id, w.endedAt, w.note, w.feeling, w.bodyWeightKg) = (row.id, row.endedAt, row.note, row.feeling, row.bodyWeightKg)
            (w.calories, w.averageHeartRate, w.dayOrder, w.source) = (row.calories, row.averageHeartRate, row.dayOrder, row.source)
            (w.healthKitID, w.programDayID, w.isBodyWeightFromHealth) = (row.healthKitID, row.programDayID, row.isBodyWeightFromHealth ?? false)
            context.insert(w)
            for r in row.entries {
                let e = WorkoutEntry(order: r.order, name: r.exerciseName, exercise: r.exercise.flatMap { exercises[$0] })
                (e.restSeconds, e.note, e.supersetID) = (r.restSeconds, r.note, r.supersetID)
                context.insert(e)
                e.workout = w
                for s in r.sets {
                    let set = SetEntry(order: s.order, weightKg: s.weightKg, reps: s.reps)
                    (set.durationSeconds, set.distanceMeters, set.incline, set.rpe) = (s.durationSeconds, s.distanceMeters, s.incline, s.rpe)
                    (set.kindRaw, set.isCompleted, set.completedAt) = (s.kind, s.isCompleted, s.completedAt)
                    context.insert(set)
                    set.entry = e
                }
            }
            tally.add(tr("训练", "count"))
        }
    }

    private static func restoreDiet(_ file: BackupFile, mode: Mode, tally: inout Tally, in context: ModelContext) throws {
        let foods = try context.fetch(FetchDescriptor<FoodItem>()).filter { !$0.isDeleted }
        var bySeed = Dictionary(foods.filter { !$0.seedKey.isEmpty }.map { ($0.seedKey, $0) }, uniquingKeysWith: { a, _ in a })
        var byID = Dictionary(foods.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        /// 内置食物在每台设备上的 id 不同，记录里的引用要换成本机的
        var localID: [UUID: UUID] = [:]
        for row in file.foods {
            if let old = row.seedKey.isEmpty ? byID[row.id] : bySeed[row.seedKey] {
                localID[row.id] = old.id
                if mode == .replace { row.apply(to: old, keepsImage: !file.includesImages) } else { row.fill(old) }
                continue
            }
            let food = FoodItem(name: row.name)
            (food.id, food.seedKey) = (row.id, row.seedKey)
            row.apply(to: food, keepsImage: false)
            context.insert(food)
            byID[row.id] = food
            if row.seedKey.isEmpty { if !row.isArchived { tally.add(tr("自定义食物")) } } else { bySeed[row.seedKey] = food }
        }

        var logs = try IDSet(context, FoodLog.self, \.id, \.healthKitID)
        for row in file.foodLogs {
            guard logs.insert(row.id, row.healthKitID) else { tally.skipped += 1; continue }
            let log = FoodLog(date: row.date, meal: row.meal, name: row.name)
            (log.id, log.foodID, log.grams, log.healthKitID) = (row.id, row.foodID.map { localID[$0] ?? $0 }, row.grams, row.healthKitID)
            (log.kcal, log.protein, log.carbs, log.fat) = (row.kcal, row.protein, row.carbs, row.fat)
            context.insert(log)
            tally.add(tr("饮食记录"))
        }
        var waters = try IDSet(context, WaterLog.self, \.id, \.healthKitID)
        for row in file.waterLogs {
            guard waters.insert(row.id, row.healthKitID) else { tally.skipped += 1; continue }
            let log = WaterLog(date: row.date, ml: row.ml)
            (log.id, log.healthKitID) = (row.id, row.healthKitID)
            context.insert(log)
            tally.add(tr("饮水记录"))
        }
        let fastings = try context.fetch(FetchDescriptor<FastingSession>()).filter { !$0.isDeleted }
        var fastingIDs = Set(fastings.map(\.id))
        var isFasting = fastings.contains { $0.endedAt == nil }
        for row in file.fastings {
            // 正在进行的断食只能有一个
            guard !(isFasting && row.endedAt == nil), fastingIDs.insert(row.id).inserted else { tally.skipped += 1; continue }
            isFasting = isFasting || row.endedAt == nil
            let session = FastingSession(startedAt: row.startedAt, targetHours: row.targetHours)
            (session.id, session.endedAt) = (row.id, row.endedAt)
            context.insert(session)
            tally.add(tr("断食记录"))
        }
    }

    private static func restoreBody(_ file: BackupFile, tally: inout Tally, in context: ModelContext) throws {
        var metrics = try IDSet(context, BodyMetric.self, \.id, \.healthKitID)
        for row in file.bodyMetrics {
            guard metrics.insert(row.id, row.healthKitID) else { tally.skipped += 1; continue }
            let metric = BodyMetric(date: row.date, kind: .weight, value: row.value)
            (metric.id, metric.kindRaw, metric.source, metric.healthKitID) = (row.id, row.kind, row.source, row.healthKitID)
            context.insert(metric)
            tally.add(tr("身体数据"))
        }
        var photos = Set(try context.fetch(FetchDescriptor<ProgressPhoto>()).filter { !$0.isDeleted }.map(\.id))
        for row in file.photos {
            guard photos.insert(row.id).inserted else { tally.skipped += 1; continue }
            let photo = ProgressPhoto(date: row.date, pose: row.pose, imageData: row.image)
            (photo.id, photo.note) = (row.id, row.note)
            context.insert(photo)
            tally.add(tr("进度照片"))
        }
        // 经期一天只能有一条，已有记录的日子以本机为准
        let calendar = Calendar.training
        var days = Set(try context.fetch(FetchDescriptor<CycleDay>()).filter { !$0.isDeleted }.map { calendar.startOfDay(for: $0.date) })
        for row in file.cycleDays {
            guard days.insert(calendar.startOfDay(for: row.date)).inserted else { tally.skipped += 1; continue }
            let day = CycleDay(date: row.date, flow: row.flow)
            (day.id, day.symptoms, day.note) = (row.id, row.symptoms, row.note)
            context.insert(day)
            tally.add(tr("经期记录"))
        }
    }

    /// 已有的学员会补上缺少的购课和上课记录
    private static func restoreClients(_ file: BackupFile, tally: inout Tally, in context: ModelContext) throws {
        var clients = Dictionary(try context.fetch(FetchDescriptor<Client>()).filter { !$0.isDeleted }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for row in file.clients {
            let client: Client
            let old = clients[row.id]
            if let old {
                client = old
                tally.skipped += 1
            } else {
                client = Client(name: row.name)
                (client.id, client.phone, client.goal, client.note) = (row.id, row.phone, row.goal, row.note)
                (client.createdAt, client.isArchived) = (row.createdAt, row.isArchived)
                context.insert(client)
                clients[row.id] = client
                tally.add(tr("学员", "count"))
            }
            var packages = Set((client.packages ?? []).map(\.id)), lessons = Set((client.lessons ?? []).map(\.id))
            for p in row.packages where packages.insert(p.id).inserted {
                let package = ClientPackage(date: p.date, lessons: p.lessons, price: p.price)
                (package.id, package.note) = (p.id, p.note)
                context.insert(package)
                package.client = client
                if old != nil { tally.add(Tally.packages) }
            }
            for l in row.lessons where lessons.insert(l.id).inserted {
                let lesson = ClientLesson(date: l.date, count: l.count, content: l.content)
                (lesson.id, lesson.volumeKg, lesson.setCount) = (l.id, l.volumeKg, l.setCount)
                context.insert(lesson)
                lesson.client = client
                if old != nil { tally.add(Tally.lessons) }
            }
        }
    }

    private static func restoreVideos(_ file: BackupFile, tally: inout Tally, in context: ModelContext) throws {
        var ids = Set(try context.fetch(FetchDescriptor<LiftVideo>()).filter { !$0.isDeleted }.map(\.id))
        for row in file.videos {
            // 只取文件名，防止被改过的备份指向视频目录以外的文件
            let name = (row.fileName as NSString).lastPathComponent
            guard !["", ".", "..", "/"].contains(name), ids.insert(row.id).inserted else { tally.skipped += 1; continue }
            let video = LiftVideo(date: row.date, exerciseName: row.exerciseName, fileName: name)
            (video.id, video.weightKg, video.resultData) = (row.id, row.weightKg, row.result)
            context.insert(video)
            tally.add(tr("视频分析（不含视频文件）"))
        }
    }

    /// 按 id 和健康记录标识去重
    private struct IDSet {
        private var ids: Set<UUID>, healthIDs: Set<String>
        init<T: PersistentModel>(_ context: ModelContext, _ type: T.Type, _ id: KeyPath<T, UUID>, _ healthID: KeyPath<T, String>) throws {
            let all = try context.fetch(FetchDescriptor<T>()).filter { !$0.isDeleted }
            ids = Set(all.map { $0[keyPath: id] })
            healthIDs = Set(all.map { $0[keyPath: healthID] }.filter { !$0.isEmpty })
        }
        mutating func insert(_ id: UUID, _ healthID: String) -> Bool {
            guard !healthIDs.contains(healthID), ids.insert(id).inserted else { return false }
            if !healthID.isEmpty { healthIDs.insert(healthID) }
            return true
        }
    }
}

// MARK: - 模型 → 备份

extension WorkoutEntry {
    /// 动作可能已经不在库里，只剩名称
    convenience init(order: Int, name: String, exercise: Exercise?) {
        self.init(order: order, exercise: exercise ?? Exercise(name: name, muscle: .fullBody, equipment: .other))
        if exercise == nil { self.exercise = nil }
        exerciseName = name
    }
}

extension BackupFile.ExerciseRow {
    init(_ e: Exercise, image: Data?) {
        self.init(id: e.id, seedKey: e.seedKey, name: e.name, muscle: e.muscleRaw, subMuscle: e.subMuscleRaw, secondary: e.secondaryRaw, equipment: e.equipmentRaw, mode: e.modeRaw,
                  note: e.note, defaultRest: e.defaultRest, isFavorite: e.isFavorite, isHidden: e.isHidden, isArchived: e.isArchived, isKeyLift: e.isKeyLift,
                  keyLiftOrder: e.keyLiftOrder, image: image)
    }

    /// 覆盖。内置动作的名称和分类以 App 自带清单为准，下次启动时会自动校正。
    func apply(to e: Exercise, keepsImage: Bool) {
        (e.name, e.muscleRaw, e.subMuscleRaw, e.secondaryRaw, e.equipmentRaw, e.modeRaw) = (name, muscle, subMuscle, secondary, equipment, mode)
        (e.note, e.defaultRest, e.isFavorite, e.isHidden) = (note, defaultRest, isFavorite, isHidden)
        (e.isArchived, e.isKeyLift, e.keyLiftOrder) = (isArchived, isKeyLift, keyLiftOrder)
        if !keepsImage { e.imageData = image }
    }

    /// 合并：只补上本机没填的内容
    func fill(_ e: Exercise) {
        if e.note.isEmpty { e.note = note }
        if e.defaultRest == 0 { e.defaultRest = defaultRest }
        if isFavorite { e.isFavorite = true }
        if isHidden { e.isHidden = true }
        if isKeyLift, !e.isKeyLift { (e.isKeyLift, e.keyLiftOrder) = (true, 1000 + keyLiftOrder) }
        if e.imageData == nil, let image { e.imageData = image }
    }
}

extension BackupFile.RoutineRow {
    init(_ r: Routine) {
        self.init(id: r.id, name: r.name, folder: r.folder, note: r.note, order: r.order, createdAt: r.createdAt, items: r.sortedItems.map {
            .init(order: $0.order, sets: $0.sets, warmupSets: $0.warmupSets, reps: $0.reps, weightKg: $0.weightKg, durationSeconds: $0.durationSeconds,
                  distanceMeters: $0.distanceMeters, restSeconds: $0.restSeconds, note: $0.note, supersetID: $0.supersetID, exercise: $0.exercise?.refKey)
        })
    }
}

extension BackupFile.ProgramRow {
    init(_ p: Program) {
        self.init(id: p.id, sourceKey: p.sourceKey, name: p.name, summary: p.summary, startDate: p.startDate, weeks: p.weeks, cycle: p.cycle, isActive: p.isActive,
                  autoPostpone: p.autoPostpone, createdAt: p.createdAt, days: p.sortedDays.map {
            .init(id: $0.id, order: $0.order, week: $0.week, title: $0.title, date: $0.date, status: $0.statusRaw, workoutID: $0.workoutID, items: $0.itemsData)
        })
    }
}

extension BackupFile.WorkoutRow {
    init(_ w: Workout, entries: [BackupFile.EntryRow]) {
        self.init(id: w.id, name: w.name, startedAt: w.startedAt, endedAt: w.endedAt ?? w.startedAt, note: w.note, feeling: w.feeling, bodyWeightKg: w.bodyWeightKg,
                  calories: w.calories, averageHeartRate: w.averageHeartRate, dayOrder: w.dayOrder, source: w.source, healthKitID: w.healthKitID,
                  programDayID: w.programDayID, entries: entries, isBodyWeightFromHealth: w.isBodyWeightFromHealth ? true : nil)
    }
}

extension BackupFile.EntryRow {
    init(_ e: WorkoutEntry, sets: [BackupFile.SetRow]) {
        self.init(order: e.order, exerciseName: e.exerciseName, restSeconds: e.restSeconds, note: e.note, supersetID: e.supersetID, exercise: e.exercise?.refKey, sets: sets)
    }
}

extension BackupFile.SetRow {
    init(_ s: SetEntry) {
        self.init(order: s.order, weightKg: s.weightKg, reps: s.reps, durationSeconds: s.durationSeconds, distanceMeters: s.distanceMeters, incline: s.incline, rpe: s.rpe,
                  kind: s.kindRaw, isCompleted: s.isCompleted, completedAt: s.completedAt)
    }
}

extension BackupFile.FoodRow {
    init(_ f: FoodItem, image: Data?) {
        self.init(id: f.id, seedKey: f.seedKey, name: f.name, brand: f.brand, category: f.category, barcode: f.barcode, kcal: f.kcal, protein: f.protein, carbs: f.carbs,
                  fat: f.fat, fiber: f.fiber, sodiumMg: f.sodiumMg, servingName: f.servingName, servingGrams: f.servingGrams, isFavorite: f.isFavorite,
                  isArchived: f.isArchived, lastUsedAt: f.lastUsedAt, useCount: f.useCount, image: image)
    }

    func apply(to f: FoodItem, keepsImage: Bool) {
        // 内置食物的数值以 App 自带清单为准
        if f.seedKey.isEmpty || f.kcal == 0 {
            (f.name, f.brand, f.category, f.barcode) = (name, brand, category, barcode)
            (f.kcal, f.protein, f.carbs, f.fat, f.fiber, f.sodiumMg) = (kcal, protein, carbs, fat, fiber, sodiumMg)
            (f.servingName, f.servingGrams) = (servingName, servingGrams)
        }
        (f.isFavorite, f.isArchived, f.lastUsedAt, f.useCount) = (isFavorite, isArchived, lastUsedAt, useCount)
        if !keepsImage { f.imageData = image }
    }

    func fill(_ f: FoodItem) {
        if isFavorite { f.isFavorite = true }
        if let lastUsedAt { f.lastUsedAt = max(lastUsedAt, f.lastUsedAt ?? .distantPast) }
        f.useCount = max(f.useCount, useCount)
        if f.imageData == nil, let image { f.imageData = image }
    }
}

extension BackupFile.FoodLogRow {
    init(_ l: FoodLog) {
        self.init(id: l.id, date: l.date, meal: l.meal, foodID: l.foodID, name: l.name, grams: l.grams, kcal: l.kcal, protein: l.protein, carbs: l.carbs, fat: l.fat, healthKitID: l.healthKitID)
    }
}

extension BackupFile.WaterRow {
    init(_ l: WaterLog) { self.init(id: l.id, date: l.date, ml: l.ml, healthKitID: l.healthKitID) }
}

extension BackupFile.FastingRow {
    init(_ s: FastingSession) { self.init(id: s.id, startedAt: s.startedAt, targetHours: s.targetHours, endedAt: s.endedAt) }
}

extension BackupFile.MetricRow {
    init(_ m: BodyMetric) { self.init(id: m.id, date: m.date, kind: m.kindRaw, value: m.value, source: m.source, healthKitID: m.healthKitID) }
}

extension BackupFile.CycleRow {
    init(_ d: CycleDay) { self.init(id: d.id, date: d.date, flow: d.flow, symptoms: d.symptoms, note: d.note) }
}

extension BackupFile.ClientRow {
    init(_ c: Client) {
        self.init(id: c.id, name: c.name, phone: c.phone, goal: c.goal, note: c.note, createdAt: c.createdAt, isArchived: c.isArchived,
                  packages: (c.packages ?? []).sorted { $0.date < $1.date }.map { .init(id: $0.id, date: $0.date, lessons: $0.lessons, price: $0.price, note: $0.note) },
                  lessons: (c.lessons ?? []).sorted { $0.date < $1.date }.map {
                      .init(id: $0.id, date: $0.date, count: $0.count, content: $0.content, volumeKg: $0.volumeKg, setCount: $0.setCount)
                  })
    }
}

extension BackupFile.VideoRow {
    init(_ v: LiftVideo) { self.init(id: v.id, date: v.date, exerciseName: v.exerciseName, weightKg: v.weightKg, fileName: v.fileName, result: v.resultData) }
}
