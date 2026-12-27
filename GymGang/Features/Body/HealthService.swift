import Foundation
import HealthKit
import SwiftData

/// Apple 健康读写。未开启同步或没有授权时所有方法都安静返回。
@MainActor
final class HealthService {
    static let shared = HealthService()
    private let store = HKHealthStore()
    /// 写操作排队依次执行，避免同一条记录的保存、修改、删除互相交错
    private var tail: Task<Void, Never>?

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    private var isEnabled: Bool {
        #if DEBUG
        if DemoData.isEnabled { return false }
        #endif
        return Self.isAvailable && UserDefaults.standard.bool(forKey: Pref.healthSync)
    }

    // MARK: 授权

    enum Area: CaseIterable, Identifiable {
        case workout, diet, water, body
        var id: Self { self }
        var title: String {
            switch self {
            case .workout: tr("训练（时间、热量）")
            case .diet: tr("饮食（热量、蛋白质、碳水、脂肪）")
            case .water: tr("饮水")
            case .body: tr("体重、体脂率、腰围")
            }
        }
        var types: [HKSampleType] {
            switch self {
            case .workout: [HKObjectType.workoutType(), HealthMapping.energy]
            case .diet: HealthMapping.diet
            case .water: [HealthMapping.water]
            case .body: HealthMapping.bodyTypes
            }
        }
    }
    enum Access { case notAsked, allowed, partial, denied }

    /// 写入权限。读取权限系统不会告诉 App，查不到。
    func access(_ area: Area) -> Access {
        let all = area.types.map { store.authorizationStatus(for: $0) }
        if all.contains(.notDetermined) { return .notAsked }
        if all.allSatisfy({ $0 == .sharingAuthorized }) { return .allowed }
        return all.contains(.sharingAuthorized) ? .partial : .denied
    }

    /// 只申请同步需要的类型；导入历史用到的读取权限等用户点导入时再申请
    func requestSyncAccess() async throws {
        guard Self.isAvailable else { return }
        try await store.requestAuthorization(toShare: Set(Area.allCases.flatMap(\.types)), read: [HealthMapping.heartRate])
    }

    private func isAllowed(_ type: HKObjectType) -> Bool { store.authorizationStatus(for: type) == .sharingAuthorized }

    // MARK: 写入

    func save(_ workout: Workout, in context: ModelContext) {
        guard isEnabled else { return }
        enqueue {
            _ = await self.write(workout)
            // 手表的心率可能晚些才同步过来，顺便补上最近几次训练的
            _ = await self.fillHeartRates(days: 7, in: context)
        }
    }
    func save(_ log: FoodLog) { saveRecord(log) }
    func save(_ log: WaterLog) { saveRecord(log) }
    func save(_ metric: BodyMetric) { saveRecord(metric) }

    /// 删除之前写入健康的对应样本
    func remove(healthKitID: String) {
        guard isEnabled, !healthKitID.isEmpty else { return }
        enqueue { await self.deleteSamples([healthKitID], types: Area.allCases.flatMap(\.types)) }
    }

    @discardableResult
    private func enqueue<T>(_ work: @escaping @MainActor () async -> T) -> Task<T, Never> {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            return await work()
        }
        tail = Task { _ = await task.value }
        return task
    }

    private func saveRecord<T: HealthRecord>(_ record: T) {
        guard isEnabled, T.healthTypes.contains(where: isAllowed) else { return }
        enqueue { _ = await self.write([record]) }
    }

    /// 等待期间记录可能已被用户删掉，读写属性前都要先检查
    private func isAlive(_ model: any PersistentModel) -> Bool { model.modelContext != nil && !model.isDeleted }

    /// 写入一批记录，已写过的会先删旧样本再写。返回成功条数，写入出错返回 nil。
    private func write<T: HealthRecord>(_ records: [T]) async -> Int? {
        let allowed = Set(T.healthTypes.filter(isAllowed))
        let items = records.filter { isAlive($0) && !$0.isImported }.map { r in
            (record: r, key: r.healthKey, samples: r.healthSamples().filter { allowed.contains($0.quantityType) })
        }
        guard !allowed.isEmpty, !items.isEmpty else { return 0 }
        await deleteSamples(items.map(\.key), types: Array(allowed))

        let samples = items.flatMap(\.samples)
        do { if !samples.isEmpty { try await store.save(samples) } } catch {
            for item in items where isAlive(item.record) { item.record.healthKitID = "" }
            return nil
        }
        var orphans: [String] = []
        for item in items {
            if isAlive(item.record) {
                item.record.healthKitID = item.samples.isEmpty ? "" : item.key
            } else {
                orphans.append(item.key)
            }
        }
        try? items.first { isAlive($0.record) }?.record.modelContext?.save()
        if !orphans.isEmpty { await deleteSamples(orphans, types: Array(allowed)) }
        return items.filter { !$0.samples.isEmpty }.count - orphans.count
    }

    /// 只会删掉本 App 写入的样本，这是 HealthKit 的限制
    private func deleteSamples(_ ids: [String], types: [HKSampleType]) async {
        var predicates = [HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: ids)]
        let uuids = Set(ids.compactMap(UUID.init(uuidString:)))
        if !uuids.isEmpty { predicates.append(HKQuery.predicateForObjects(with: uuids)) }
        for type in types where isAllowed(type) {
            _ = try? await store.deleteObjects(of: type, predicate: NSCompoundPredicate(orPredicateWithSubpredicates: predicates))
        }
    }

    /// 能写进健康的起止时间；不该写或写不了时返回 nil
    private func writableRange(_ workout: Workout) -> (start: Date, end: Date)? {
        // 手表上的训练由手表端的训练会话写入，这里再写就重复了
        guard isAlive(workout), workout.source == "app", let ended = workout.endedAt else { return nil }
        let end = min(ended, Date())
        return HealthMapping.accepts(end.timeIntervalSince(workout.startedAt), HKObjectType.workoutType()) ? (workout.startedAt, end) : nil
    }

    private func write(_ workout: Workout) async -> Bool {
        guard isAllowed(HKObjectType.workoutType()), let (start, end) = writableRange(workout) else { return false }
        let calories = workout.calories
        let key = workout.id.uuidString
        if !workout.healthKitID.isEmpty {
            // 时间和热量没变就不重写
            if await isUnchanged(key, start: start, end: end, calories: calories) { return true }
        }
        await deleteSamples([key], types: Area.workout.types)

        let config = HKWorkoutConfiguration()
        config.activityType = .traditionalStrengthTraining
        config.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
        do {
            try await builder.beginCollection(at: start)
            if calories > 0, isAllowed(HealthMapping.energy) {
                let sample = HKCumulativeQuantitySample(type: HealthMapping.energy, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: calories),
                                                        start: start, end: end, metadata: [HKMetadataKeyExternalUUID: key])
                try await builder.addSamples([sample])
            }
            try await builder.addMetadata([HKMetadataKeyExternalUUID: key])
            try await builder.endCollection(at: end)
            _ = try await builder.finishWorkout()
        } catch {
            builder.discardWorkout()
            return false
        }
        // 写入期间训练被删除，或手表已接手写入，都要撤回刚写的这份
        guard isAlive(workout), workout.source == "app" else {
            await deleteSamples([key], types: Area.workout.types)
            return false
        }
        workout.healthKitID = key
        try? workout.modelContext?.save()
        return true
    }

    private func isUnchanged(_ key: String, start: Date, end: Date, calories: Double) async -> Bool {
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [key])
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [], limit: 1)
        guard let old = try? await query.result(for: store).first else { return false }
        let energy = old.statistics(for: HealthMapping.energy)?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
        return abs(old.startDate.timeIntervalSince(start)) < 1 && abs(old.endDate.timeIntervalSince(end)) < 1 && abs(energy - calories) < 1
    }

    // MARK: 心率

    /// 某次训练时段的平均心率；没有数据或没有权限时不改动
    func updateHeartRate(_ workout: Workout) {
        guard isEnabled else { return }
        enqueue { _ = await self.fillHeartRate(workout) }
    }

    private func fillHeartRate(_ workout: Workout) async -> Bool {
        guard isAlive(workout), workout.averageHeartRate == 0, let end = workout.endedAt, end > workout.startedAt else { return false }
        let range = HKQuery.predicateForSamples(withStart: workout.startedAt, end: end, options: .strictStartDate)
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HealthMapping.heartRate, predicate: range), options: .discreteAverage)
        guard let rate = try? await query.result(for: store)?.averageQuantity()?.doubleValue(for: HealthMapping.bpm), rate > 0, isAlive(workout) else { return false }
        workout.averageHeartRate = rate.rounded()
        try? workout.modelContext?.save()
        return true
    }

    /// 补上最近若干天训练的平均心率，返回补了几次
    private func fillHeartRates(days: Int, in context: ModelContext) async -> Int {
        let since = Date().addingTimeInterval(-Double(days) * 86400)
        let list = (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.startedAt >= since && $0.averageHeartRate == 0 && $0.endedAt != nil }))) ?? []
        var n = 0
        for workout in list where !Task.isCancelled { if await fillHeartRate(workout) { n += 1 } }
        return n
    }

    func importHeartRates(days: Int, in context: ModelContext) async throws -> Int {
        guard Self.isAvailable else { return 0 }
        try await store.requestAuthorization(toShare: [], read: [HealthMapping.heartRate])
        return await fillHeartRates(days: days, in: context)
    }

    // MARK: 导入

    /// 导入体重和体脂历史，按 UUID 去重，返回新增条数
    func importBodyMetrics(in context: ModelContext) async throws -> Int {
        guard Self.isAvailable else { return 0 }
        let kinds: [BodyMetricKind] = [.weight, .bodyFat]
        try await store.requestAuthorization(toShare: [], read: Set(kinds.compactMap { HealthMapping.body($0)?.type }))
        var added = 0
        for kind in kinds {
            guard let (type, unit) = HealthMapping.body(kind) else { continue }
            let samples = try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: type)], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)
            // 查询期间可能有新记录，去重集合要在查询之后取
            var known = Set<String>()
            for m in try context.fetch(FetchDescriptor<BodyMetric>()) {
                known.insert(m.healthKey)
                known.insert(m.healthKitID)
            }
            for s in samples {
                let external = s.metadata?[HKMetadataKeyExternalUUID] as? String ?? ""
                let value = HealthMapping.fromHealth(s.quantity.doubleValue(for: unit), kind: kind)
                guard !known.contains(s.uuid.uuidString), external.isEmpty || !known.contains(external), kind.validRange.contains(value) else { continue }
                let metric = BodyMetric(date: s.startDate, kind: kind, value: value)
                metric.source = "health"
                metric.healthKitID = s.uuid.uuidString
                context.insert(metric)
                added += 1
            }
            try context.save()
        }
        return added
    }

    /// 健康里还没导入过的、其他 App 记录的训练
    func findWorkouts(days: Int?, in context: ModelContext) async throws -> [HKWorkout] {
        guard Self.isAvailable else { return [] }
        try await store.requestAuthorization(toShare: [], read: [HKObjectType.workoutType(), HealthMapping.energy, HealthMapping.heartRate])
        let predicate = days.map { HKQuery.predicateForSamples(withStart: Date().addingTimeInterval(-Double($0) * 86400), end: nil) }
        let all = try await HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)
        return try newWorkouts(all, in: context)
    }

    private func newWorkouts(_ all: [HKWorkout], in context: ModelContext) throws -> [HKWorkout] {
        let existing = try context.fetch(FetchDescriptor<Workout>())
        let known = Set(existing.map(\.healthKitID))
        let intervals = existing.compactMap { w in w.endedAt.flatMap { $0 > w.startedAt ? DateInterval(start: w.startedAt, end: $0) : nil } }
        let ownBundle = Bundle.main.bundleIdentifier ?? "-"
        // 手机端和手表端自己写的都排除（手表端的 Bundle ID 以手机端为前缀）
        let others = all.filter { !known.contains($0.uuid.uuidString) && !$0.sourceRevision.source.bundleIdentifier.hasPrefix(ownBundle) }
        return HealthMapping.newIntervals(others.map { DateInterval(start: $0.startDate, end: max($0.startDate, $0.endDate)) }, existing: intervals).map { others[$0] }
    }

    func importWorkouts(_ found: [HKWorkout], in context: ModelContext) throws -> Int {
        let list = try newWorkouts(found, in: context)
        for w in list {
            let workout = Workout(name: HealthMapping.title(w.workoutActivityType), startedAt: w.startDate)
            workout.endedAt = w.endDate
            workout.source = "health"
            workout.healthKitID = w.uuid.uuidString
            workout.calories = (w.statistics(for: HealthMapping.energy)?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0).rounded()
            workout.averageHeartRate = (w.statistics(for: HealthMapping.heartRate)?.averageQuantity()?.doubleValue(for: HealthMapping.bpm) ?? 0).rounded()
            context.insert(workout)
        }
        try context.save()
        if !list.isEmpty { AppEvents.refresh(in: context) }
        return list.count
    }

    // MARK: 补写历史

    struct BackfillResult { var written = 0, skipped = 0, failed = 0 }
    enum Backfill: CaseIterable, Identifiable {
        case workout, diet, body
        var id: Self { self }
        var title: String {
            switch self {
            case .workout: tr("历史训练")
            case .diet: tr("历史饮食和饮水")
            case .body: tr("历史体重、体脂率、腰围")
            }
        }
    }

    /// 把还没写过的历史记录补写到健康
    func backfill(_ kind: Backfill, in context: ModelContext, progress: (Int, Int) -> Void) async throws -> BackfillResult {
        guard isEnabled else { return BackfillResult() }
        switch kind {
        case .workout:
            let list = try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.healthKitID == "" && $0.endedAt != nil && $0.source == "app" }))
            var result = BackfillResult()
            for (i, workout) in list.enumerated() where !Task.isCancelled && isEnabled {
                // 没有时长的训练写不进去，重试也没用，算跳过
                if writableRange(workout) == nil || !isAllowed(HKObjectType.workoutType()) {
                    result.skipped += 1
                } else if await enqueue({ await self.write(workout) }).value {
                    result.written += 1
                } else {
                    result.failed += 1
                }
                progress(i + 1, list.count)
            }
            return result
        case .diet:
            let food = try context.fetch(FetchDescriptor<FoodLog>(predicate: #Predicate { $0.healthKitID == "" }))
            let water = try context.fetch(FetchDescriptor<WaterLog>(predicate: #Predicate { $0.healthKitID == "" }))
            let total = food.count + water.count
            var result = await backfill(food) { progress($0, total) }
            let second = await backfill(water) { progress(food.count + $0, total) }
            result.written += second.written
            result.skipped += second.skipped
            result.failed += second.failed
            return result
        case .body:
            let kinds = HealthMapping.bodyKinds.map(\.rawValue)
            let list = try context.fetch(FetchDescriptor<BodyMetric>(predicate: #Predicate { $0.healthKitID == "" && kinds.contains($0.kindRaw) }))
            return await backfill(list) { progress($0, list.count) }
        }
    }

    private func backfill<T: HealthRecord>(_ records: [T], progress: (Int) -> Void) async -> BackfillResult {
        var result = BackfillResult()
        for start in stride(from: 0, to: records.count, by: 50) where !Task.isCancelled && isEnabled {
            let batch = Array(records[start..<min(start + 50, records.count)])
            if let n = await enqueue({ await self.write(batch) }).value {
                result.written += n
                result.skipped += batch.count - n
            } else {
                result.failed += batch.count
            }
            progress(start + batch.count)
        }
        return result
    }
}
