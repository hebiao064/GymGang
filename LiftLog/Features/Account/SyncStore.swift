import Foundation
import SwiftData

/// 读出本机全部内容，变成云端记录
struct SyncSnapshot: Sendable {
    var records: [SyncKey: SyncRecord] = [:]
    /// 正在进行的训练只存草稿，不能当成被删掉了
    var unfinished: Set<SyncKey> = []

    /// photoHashes：照片拍好后内容不会变，算过一次就不再读图
    init(_ context: ModelContext, optional: Set<SyncKind>, preferences: [String: Data], photoHashes: inout [String: String]) throws {
        func all<T: PersistentModel>(_ type: T.Type) throws -> [T] { try context.fetch(FetchDescriptor<T>()) }
        let file = try BackupService.makeFile(from: context, includesImages: false)
        var images: [UUID: String] = [:]
        for e in try all(Exercise.self) { if let data = e.imageData { images[e.id] = SyncCoding.sha(data) } }
        for f in try all(FoodItem.self) { if let data = f.imageData { images[f.id] = SyncCoding.sha(data) } }

        var list: [SyncRecord?] = []
        list += file.exercises.map { .make($0, image: images[$0.id]) }
        list += file.foods.map { .make($0, image: images[$0.id]) }
        list += file.routines.map { .make($0) }
        list += file.programs.map { .make($0) }
        list += file.workouts.map { .make($0) }
        let shared = Dictionary(file.foods.filter { !$0.seedKey.isEmpty }.map { ($0.id, SyncCoding.stableID($0.seedKey)) }, uniquingKeysWith: { a, _ in a })
        list += file.foodLogs.map { row in
            var r = row
            r.foodID = r.foodID.map { shared[$0] ?? $0 }
            return .make(r)
        }
        list += file.waterLogs.map { .make($0) }
        list += file.fastings.map { .make($0) }
        list += file.bodyMetrics.map { .make($0) }
        if optional.contains(.photo) { list += try all(ProgressPhoto.self).map { SyncRecord.photo($0, hashes: &photoHashes) } }
        if optional.contains(.cycle) { list += file.cycleDays.map { .make($0) } }
        if optional.contains(.client) { list += file.clients.map { .make($0) } }
        list.append(.make(preferences: preferences))
        let running = try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt == nil }))
        list += running.map { w in .draft(.init(w, entries: (w.entries ?? []).map { .init($0, sets: ($0.sets ?? []).map(BackupFile.SetRow.init)) })) }
        for case let record? in list { records[record.key] = record }
        unfinished = Set(running.map { SyncKey(kind: .workout, id: $0.id.uuidString) })
    }

    /// 上传前按记录取出图片
    static func image(for key: SyncKey, in context: ModelContext) throws -> Data? {
        let id = UUID(uuidString: key.id), text = key.id
        switch key.kind {
        case .exercise:
            if let id { return try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.id == id })).first?.imageData }
            return try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.seedKey == text })).first?.imageData
        case .food:
            if let id { return try context.fetch(FetchDescriptor<FoodItem>(predicate: #Predicate { $0.id == id })).first?.imageData }
            return try context.fetch(FetchDescriptor<FoodItem>(predicate: #Predicate { $0.seedKey == text })).first?.imageData
        case .photo:
            guard let id else { return nil }
            return try context.fetch(FetchDescriptor<ProgressPhoto>(predicate: #Predicate { $0.id == id })).first?.imageData
        default: return nil
        }
    }
}

private extension SyncRecord {
    static func photo(_ p: ProgressPhoto, hashes: inout [String: String]) -> SyncRecord? {
        let id = p.id.uuidString
        if hashes[id] == nil, let data = p.imageData { hashes[id] = SyncCoding.sha(data) }
        guard let sha = hashes[id] else { return nil }
        return .make(BackupFile.PhotoRow(id: p.id, date: p.date, pose: p.pose, note: p.note, image: Data()), image: sha)
    }
}

/// 把云端记录写进数据库。已有的对象原地修改，界面上正在显示的内容不会失效。
/// 只处理 keys 里的记录，用完保存一次。
final class SyncWriter {
    private let context: ModelContext
    private var photoHashes: [String: String]
    private(set) var newPhotoHashes: [String: String] = [:]
    private let ids: [UUID]

    init(_ context: ModelContext, keys: [SyncKey], photoHashes: [String: String]) {
        self.context = context
        self.photoHashes = photoHashes
        ids = keys.compactMap { UUID(uuidString: $0.id) }
    }

    // 用到哪类才读哪类。动作和食物会被别的记录引用，全部读出来
    private lazy var exercises = index(FetchDescriptor<Exercise>()) { $0.refKey }
    private lazy var foods = index(FetchDescriptor<FoodItem>()) { $0.isCustom ? $0.id.uuidString : $0.seedKey }
    /// 通用 id ↔ 本机 id，只有内置食物两者不同
    private lazy var sharedFoodID = Dictionary(foods.values.filter { !$0.isCustom }.map { ($0.id, SyncCoding.stableID($0.seedKey)) }, uniquingKeysWith: { a, _ in a })
    private lazy var localFoodID = Dictionary(sharedFoodID.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    private lazy var routines = { [ids] in index(FetchDescriptor<Routine>(predicate: #Predicate { ids.contains($0.id) })) { $0.id.uuidString } }()
    private lazy var programs = { [ids] in index(FetchDescriptor<Program>(predicate: #Predicate { ids.contains($0.id) })) { $0.id.uuidString } }()
    private lazy var workouts = { [ids] in index(FetchDescriptor<Workout>(predicate: #Predicate { ids.contains($0.id) })) { $0.id.uuidString } }()
    private lazy var foodLogs = { [ids] in index(FetchDescriptor<FoodLog>(predicate: #Predicate { ids.contains($0.id) })) { $0.id.uuidString } }()
    private lazy var waters = { [ids] in index(FetchDescriptor<WaterLog>(predicate: #Predicate { ids.contains($0.id) })) { $0.id.uuidString } }()
    private lazy var fastings = { [ids] in index(FetchDescriptor<FastingSession>(predicate: #Predicate { ids.contains($0.id) })) { $0.id.uuidString } }()
    private lazy var metrics = { [ids] in index(FetchDescriptor<BodyMetric>(predicate: #Predicate { ids.contains($0.id) })) { $0.id.uuidString } }()
    private lazy var photos = { [ids] in index(FetchDescriptor<ProgressPhoto>(predicate: #Predicate { ids.contains($0.id) })) { $0.id.uuidString } }()
    private lazy var cycleDays = { [ids] in index(FetchDescriptor<CycleDay>(predicate: #Predicate { ids.contains($0.id) })) { $0.id.uuidString } }()
    private lazy var clients = { [ids] in index(FetchDescriptor<Client>(predicate: #Predicate { ids.contains($0.id) })) { $0.id.uuidString } }()

    private func index<T: PersistentModel>(_ descriptor: FetchDescriptor<T>, _ key: (T) -> String) -> [String: T] {
        Dictionary(((try? context.fetch(descriptor)) ?? []).map { (key($0), $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// 本机有没有这一条
    func exists(_ key: SyncKey) -> Bool {
        let id = key.id
        return switch key.kind {
        case .exercise: exercises[id] != nil
        case .food: foods[id] != nil
        case .routine: routines[id] != nil
        case .program: programs[id] != nil
        case .workout: workouts[id] != nil
        case .foodLog: foodLogs[id] != nil
        case .water: waters[id] != nil
        case .fasting: fastings[id] != nil
        case .metric: metrics[id] != nil
        case .photo: photos[id] != nil
        case .cycle: cycleDays[id] != nil
        case .client: clients[id] != nil
        case .draft, .prefs: false
        }
    }

    /// 这条记录现在在本机的样子
    func current(_ key: SyncKey) -> SyncRecord? {
        let id = key.id
        switch key.kind {
        case .exercise: return exercises[id].flatMap { e in .make(.init(e, image: nil), image: e.imageData.map(SyncCoding.sha)) }
        case .food: return foods[id].flatMap { f in .make(.init(f, image: nil), image: f.imageData.map(SyncCoding.sha)) }
        case .routine: return routines[id].map { .make(.init($0)) }
        case .program: return programs[id].map { .make(.init($0)) }
        case .workout:
            return workouts[id].flatMap { w in
                w.endedAt == nil ? nil : .make(.init(w, entries: Self.alive(w.entries).map { .init($0, sets: Self.alive($0.sets).map(BackupFile.SetRow.init)) }))
            }
        case .foodLog:
            return foodLogs[id].map { log in
                var row = BackupFile.FoodLogRow(log)
                row.foodID = row.foodID.map { sharedFoodID[$0] ?? $0 }
                return .make(row)
            }
        case .water: return waters[id].map { .make(.init($0)) }
        case .fasting: return fastings[id].map { .make(.init($0)) }
        case .metric: return metrics[id].flatMap { .make(.init($0)) }
        case .photo: return photos[id].flatMap { .photo($0, hashes: &photoHashes) }
        case .cycle: return cycleDays[id].map { .make(.init($0)) }
        case .client: return clients[id].map { .make(.init($0)) }
        case .draft, .prefs: return nil
        }
    }
    func isUnfinished(_ key: SyncKey) -> Bool { key.kind == .workout && workouts[key.id].map { $0.endedAt == nil } ?? false }

    private static func alive<T: PersistentModel>(_ list: [T]?) -> [T] { (list ?? []).filter { !$0.isDeleted } }

    /// 已有就更新，没有就新建
    private func model<T: PersistentModel>(_ path: ReferenceWritableKeyPath<SyncWriter, [String: T]>, _ id: String, make: () -> T) -> T {
        if let old = self[keyPath: path][id] { return old }
        let new = make()
        context.insert(new)
        self[keyPath: path][id] = new
        return new
    }
    /// 逐个对上旧的子对象，多退少补
    private func match<T: PersistentModel, R>(_ old: [T], _ rows: [R], make: (R) -> T?, update: (T, R) -> Void) {
        var rest = old[...]
        for row in rows {
            if let item = rest.popFirst() { update(item, row) } else if let item = make(row) { context.insert(item); update(item, row) }
        }
        rest.forEach(context.delete)
    }

    /// 返回空表示看不懂（来自更新版本的 App），本机保持不变；返回 false 表示写好了，但云端的图片丢了。
    /// keepsLocal：两边第一次遇到，云端没填的地方保留本机的
    func apply(_ key: SyncKey, body: String, images: [String: Data], keepsLocal: Bool) -> Bool? {
        var isComplete = true
        /// 云端缺图片时保留原来的
        func picture(_ sha: String?, _ old: Data?) -> Data? {
            guard let sha else { return nil }
            if images[sha] == nil { isComplete = false }
            return images[sha] ?? old
        }
        func read<Row: Codable>(_ type: Row.Type) -> (row: Row, image: String?)? { SyncCoding.decode(SyncBody<Row>.self, body).map { ($0.row, $0.image) } }
        switch key.kind {
        case .exercise:
            guard let (row, image) = read(BackupFile.ExerciseRow.self) else { return nil }
            // 更新版本 App 里才有的内置动作，等升级后再说
            if !row.seedKey.isEmpty, exercises[key.id] == nil { return nil }
            let old = exercises[key.id].map { BackupFile.ExerciseRow($0, image: $0.imageData) }
            let e = model(\.exercises, key.id) { let e = Exercise(name: row.name, muscle: .fullBody, equipment: .other); e.id = row.id; return e }
            if row.seedKey.isEmpty { (e.name, e.muscleRaw, e.subMuscleRaw, e.secondaryRaw, e.equipmentRaw, e.modeRaw) = (row.name, row.muscle, row.subMuscle, row.secondary, row.equipment, row.mode) }
            (e.note, e.defaultRest, e.isFavorite, e.isHidden) = (row.note, row.defaultRest, row.isFavorite, row.isHidden)
            (e.isArchived, e.isKeyLift, e.keyLiftOrder) = (row.isArchived, row.isKeyLift, row.keyLiftOrder)
            e.imageData = picture(image, e.imageData)
            if keepsLocal { old?.fill(e) }

        case .food:
            guard let (row, image) = read(BackupFile.FoodRow.self) else { return nil }
            if !row.seedKey.isEmpty, foods[key.id] == nil { return nil }
            let old = foods[key.id].map { BackupFile.FoodRow($0, image: $0.imageData) }
            let f = model(\.foods, key.id) { let f = FoodItem(name: row.name); f.id = row.id; return f }
            if row.seedKey.isEmpty { row.apply(to: f, keepsImage: true) }
            (f.isFavorite, f.isArchived, f.lastUsedAt, f.useCount) = (row.isFavorite, row.isArchived, row.lastUsedAt, row.useCount)
            f.imageData = picture(image, f.imageData)
            if keepsLocal { old?.fill(f) }

        case .routine:
            guard let (row, _) = read(BackupFile.RoutineRow.self) else { return nil }
            let r = model(\.routines, key.id) { Routine(name: row.name) }
            (r.id, r.name, r.folder, r.note, r.order, r.createdAt) = (row.id, row.name, row.folder, row.note, row.order, row.createdAt)
            let items = row.items.compactMap { i in i.exercise.flatMap { exercises[$0] }.map { (row: i, exercise: $0) } }
            match(Self.alive(r.items).sorted { $0.order < $1.order }, items) { RoutineItem(order: $0.row.order, exercise: $0.exercise) } update: { item, new in
                let i = new.row
                (item.order, item.sets, item.warmupSets, item.reps, item.weightKg) = (i.order, i.sets, i.warmupSets, i.reps, i.weightKg)
                (item.durationSeconds, item.distanceMeters, item.restSeconds, item.note, item.supersetID) = (i.durationSeconds, i.distanceMeters, i.restSeconds, i.note, i.supersetID)
                item.exercise = new.exercise
                item.routine = r
            }

        case .program:
            guard let (row, _) = read(BackupFile.ProgramRow.self) else { return nil }
            let p = model(\.programs, key.id) { Program(name: row.name, startDate: row.startDate, weeks: row.weeks) }
            (p.id, p.sourceKey, p.name, p.summary, p.startDate, p.weeks) = (row.id, row.sourceKey, row.name, row.summary, row.startDate, row.weeks)
            (p.cycle, p.isActive, p.autoPostpone, p.createdAt) = (row.cycle, row.isActive, row.autoPostpone, row.createdAt)
            match(Self.alive(p.days).sorted { $0.order < $1.order }, row.days) { ProgramDay(order: $0.order, week: $0.week, title: $0.title, date: $0.date, items: []) } update: { day, d in
                (day.id, day.order, day.week, day.title, day.date) = (d.id, d.order, d.week, d.title, d.date)
                (day.statusRaw, day.workoutID, day.itemsData) = (d.status, d.workoutID, d.items)
                day.program = p
            }

        case .workout:
            guard let (row, _) = read(BackupFile.WorkoutRow.self) else { return nil }
            let w = model(\.workouts, key.id) { Workout(name: row.name, startedAt: row.startedAt) }
            // 从「健康」来的心率、热量和体重不同步，保留本机的
            (w.id, w.name, w.startedAt, w.endedAt, w.note, w.feeling) = (row.id, row.name, row.startedAt, row.endedAt, row.note, row.feeling)
            (w.dayOrder, w.source, w.healthKitID, w.programDayID) = (row.dayOrder, row.source, row.healthKitID, row.programDayID)
            if row.bodyWeightKg > 0 || !w.isBodyWeightFromHealth { (w.bodyWeightKg, w.isBodyWeightFromHealth) = (row.bodyWeightKg, false) }
            match(Self.alive(w.entries).sorted { $0.order < $1.order }, row.entries) { r in WorkoutEntry(order: r.order, name: r.exerciseName, exercise: r.exercise.flatMap { exercises[$0] }) } update: { e, r in
                (e.order, e.exerciseName, e.restSeconds, e.note, e.supersetID) = (r.order, r.exerciseName, r.restSeconds, r.note, r.supersetID)
                e.exercise = r.exercise.flatMap { exercises[$0] }
                e.workout = w
                match(Self.alive(e.sets).sorted { $0.order < $1.order }, r.sets) { SetEntry(order: $0.order, weightKg: $0.weightKg, reps: $0.reps) } update: { set, s in
                    (set.order, set.weightKg, set.reps, set.durationSeconds, set.distanceMeters) = (s.order, s.weightKg, s.reps, s.durationSeconds, s.distanceMeters)
                    (set.incline, set.rpe, set.kindRaw, set.isCompleted, set.completedAt) = (s.incline, s.rpe, s.kind, s.isCompleted, s.completedAt)
                    set.entry = e
                }
            }

        case .foodLog:
            guard let (row, _) = read(BackupFile.FoodLogRow.self) else { return nil }
            let log = model(\.foodLogs, key.id) { FoodLog(date: row.date, meal: row.meal, name: row.name) }
            _ = sharedFoodID
            (log.id, log.date, log.meal, log.foodID, log.name, log.grams) = (row.id, row.date, row.meal, row.foodID.map { localFoodID[$0] ?? $0 }, row.name, row.grams)
            (log.kcal, log.protein, log.carbs, log.fat, log.healthKitID) = (row.kcal, row.protein, row.carbs, row.fat, row.healthKitID)

        case .water:
            guard let (row, _) = read(BackupFile.WaterRow.self) else { return nil }
            let log = model(\.waters, key.id) { WaterLog(date: row.date, ml: row.ml) }
            (log.id, log.date, log.ml, log.healthKitID) = (row.id, row.date, row.ml, row.healthKitID)

        case .fasting:
            guard let (row, _) = read(BackupFile.FastingRow.self) else { return nil }
            let session = model(\.fastings, key.id) { FastingSession(startedAt: row.startedAt, targetHours: row.targetHours) }
            (session.id, session.startedAt, session.targetHours, session.endedAt) = (row.id, row.startedAt, row.targetHours, row.endedAt)

        case .metric:
            guard let (row, _) = read(BackupFile.MetricRow.self) else { return nil }
            let metric = model(\.metrics, key.id) { BodyMetric(date: row.date, kind: .weight, value: row.value) }
            (metric.id, metric.date, metric.kindRaw, metric.value, metric.source, metric.healthKitID) = (row.id, row.date, row.kind, row.value, row.source, row.healthKitID)

        case .photo:
            guard let (row, image) = read(BackupFile.PhotoRow.self), let image, photos[key.id] != nil || images[image] != nil else { return nil }
            let photo = model(\.photos, key.id) { ProgressPhoto(date: row.date, pose: row.pose, imageData: images[image] ?? Data()) }
            (photo.id, photo.date, photo.pose, photo.note) = (row.id, row.date, row.pose, row.note)
            (photoHashes[key.id], newPhotoHashes[key.id]) = (image, image)

        case .cycle:
            guard let (row, _) = read(BackupFile.CycleRow.self) else { return nil }
            let day = model(\.cycleDays, key.id) { CycleDay(date: row.date, flow: row.flow) }
            (day.id, day.date, day.flow, day.symptoms, day.note) = (row.id, row.date, row.flow, row.symptoms, row.note)

        case .client:
            guard let (row, _) = read(BackupFile.ClientRow.self) else { return nil }
            let c = model(\.clients, key.id) { Client(name: row.name) }
            (c.id, c.name, c.phone, c.goal, c.note, c.createdAt, c.isArchived) = (row.id, row.name, row.phone, row.goal, row.note, row.createdAt, row.isArchived)
            match(Self.alive(c.packages).sorted { $0.date < $1.date }, row.packages) { ClientPackage(date: $0.date, lessons: $0.lessons, price: $0.price) } update: { package, p in
                (package.id, package.date, package.lessons, package.price, package.note) = (p.id, p.date, p.lessons, p.price, p.note)
                package.client = c
            }
            match(Self.alive(c.lessons).sorted { $0.date < $1.date }, row.lessons) { ClientLesson(date: $0.date, count: $0.count, content: $0.content) } update: { lesson, l in
                (lesson.id, lesson.date, lesson.count, lesson.content, lesson.volumeKg, lesson.setCount) = (l.id, l.date, l.count, l.content, l.volumeKg, l.setCount)
                lesson.client = c
            }

        case .draft, .prefs: return nil
        }
        return isComplete
    }

    func remove(_ key: SyncKey) {
        func delete<T: PersistentModel>(_ path: ReferenceWritableKeyPath<SyncWriter, [String: T]>) {
            guard let old = self[keyPath: path].removeValue(forKey: key.id) else { return }
            context.delete(old)
        }
        switch key.kind {
        case .exercise:
            // 内置动作删不掉，云端没有记录表示恢复成没改过的样子
            guard let e = exercises[key.id], !e.isCustom else { return delete(\.exercises) }
            (e.note, e.defaultRest, e.isFavorite, e.isHidden, e.isArchived, e.isKeyLift, e.keyLiftOrder, e.imageData) = ("", 0, false, false, false, false, 0, nil)
        case .food:
            guard let f = foods[key.id], !f.isCustom else { return delete(\.foods) }
            (f.isFavorite, f.isArchived, f.lastUsedAt, f.useCount, f.imageData) = (false, false, nil, 0, nil)
        case .routine: delete(\.routines)
        case .program: delete(\.programs)
        case .workout: delete(\.workouts)
        case .foodLog: delete(\.foodLogs)
        case .water: delete(\.waters)
        case .fasting: delete(\.fastings)
        case .metric: delete(\.metrics)
        case .photo: delete(\.photos)
        case .cycle: delete(\.cycleDays)
        case .client: delete(\.clients)
        case .draft, .prefs: break
        }
    }

    /// 两台设备各自新建时可能凑出不该同时存在的内容。规则固定，每台设备算出来的结果一样
    func resolveDuplicates(in kinds: Set<SyncKind>) throws {
        func alive<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> [T] { try context.fetch(descriptor).filter { !$0.isDeleted } }
        if kinds.contains(.program) {
            let active = try alive(FetchDescriptor<Program>()).filter(\.isActive).sorted { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) }
            for p in active.dropFirst() { p.isActive = false }
        }
        if kinds.contains(.fasting) {
            let open = try alive(FetchDescriptor<FastingSession>(predicate: #Predicate { $0.endedAt == nil })).filter { $0.endedAt == nil }.sorted { ($0.startedAt, $0.id.uuidString) > ($1.startedAt, $1.id.uuidString) }
            for (newer, older) in zip(open, open.dropFirst()) { older.endedAt = newer.startedAt }
        }
        guard kinds.contains(.cycle) else { return }
        // 经期一天只能有一条，留 id 小的
        for same in Dictionary(grouping: try alive(FetchDescriptor<CycleDay>()), by: { Calendar.training.startOfDay(for: $0.date) }).values where same.count > 1 {
            same.sorted { $0.id.uuidString < $1.id.uuidString }.dropFirst().forEach(context.delete)
        }
    }

    func save() throws { if context.hasChanges { try context.save() } }
}
