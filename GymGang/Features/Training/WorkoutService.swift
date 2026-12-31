import Foundation
import SwiftData

/// 训练流程的数据操作
@MainActor
enum WorkoutService {
    static func start(routine: Routine?, in context: ModelContext) -> Workout {
        let workout = begin(routine?.name ?? trKey("自由训练"), isFree: routine == nil, in: context)
        lazy var history = LastTime(in: context)
        for item in routine?.sortedItems ?? [] {
            guard let exercise = item.exercise else { continue }
            append(exercise, sets: item.planned.sets, rest: item.restSeconds, note: PlanNote.official(item.note), supersetID: item.supersetID, last: history.sets(exercise), to: workout, in: context)
        }
        if let routine {
            workout.routineID = routine.id
            TemplateStart(workout, routine).save()
        }
        try? context.save()
        AppEvents.workoutStarted(workout, in: context)
        return workout
    }

    /// 点名练一个动作：也是自由训练，练完再加别的
    static func start(with exercise: Exercise, in context: ModelContext) -> Workout {
        let workout = begin(trKey("自由训练"), isFree: true, in: context)
        add(exercise, to: workout, in: context)
        AppEvents.workoutStarted(workout, in: context)
        return workout
    }

    /// 从计划开始。exerciseKey 找不到的动作会跳过。
    static func start(name: String, planned: [PlannedExercise], programDay: ProgramDay? = nil, in context: ModelContext) -> Workout {
        let workout = begin(name, isFree: false, in: context)
        workout.programDayID = programDay?.id
        let byKey = context.exercisesByKey()
        lazy var history = LastTime(in: context)
        for p in planned {
            guard let exercise = byKey[p.exerciseKey] else { continue }
            append(exercise, sets: p.sets, rest: p.restSeconds, note: PlanNote.official(p.note), supersetID: p.supersetID, last: history.sets(exercise), to: workout, in: context)
        }
        try? context.save()
        AppEvents.workoutStarted(workout, in: context)
        return workout
    }

    /// 在手表上开始的，刚在手机上建好
    static func started(_ workout: Workout, in context: ModelContext) {
        TemplateAsk.shared.drop()
        FreeTraining.remember(workout, workout.programDayID == nil && workout.routineID == nil)
        if let id = workout.routineID, let routine = try? context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })).first { TemplateStart(workout, routine).save() }
        AppEvents.workoutStarted(workout, in: context)
    }

    private static func begin(_ name: String, isFree: Bool, in context: ModelContext) -> Workout {
        let workout = Workout(name: name)
        // 开始下一次了，上一次的模板就不再问
        TemplateAsk.shared.drop()
        FreeTraining.remember(workout, isFree)
        context.setBodyWeight(of: workout)
        context.insert(workout)
        return workout
    }

    /// 自己安排时一个力量动作默认几组：自由训练里加的，和往模板、计划日里加的
    static let strengthSets = 5
    /// 训练中加动作默认几组：计时、有氧和跟着模板、计划练的 3 组
    static func defaultSets(for exercise: Exercise, in workout: Workout) -> Int { workout.isFree && exercise.mode.usesReps ? strengthSets : 3 }

    /// 每组照上次同一组的重量和次数，上次没那么多组就照最后一组；没练过就是 10 次，重量空着
    static func setsLikeLast(_ exercise: Exercise, count: Int) -> [PlannedSet] { setsLikeLast(exercise, lastSets(exercise), count: count) }
    private static func setsLikeLast(_ exercise: Exercise, _ last: [SetEntry], count: Int) -> [PlannedSet] {
        (0..<max(1, count)).map { i in
            let p = i < last.count ? last[i] : last.last
            return PlannedSet(reps: p?.reps ?? (exercise.mode.usesReps ? 10 : 0), weightKg: p?.weightKg ?? 0, durationSeconds: p?.durationSeconds ?? 0, distanceMeters: p?.distanceMeters ?? 0)
        }
    }

    /// 训练中手动加动作
    @discardableResult
    static func add(_ exercise: Exercise, to workout: Workout, sets: Int? = nil, in context: ModelContext) -> WorkoutEntry {
        let last = lastSets(exercise)
        let entry = append(exercise, sets: setsLikeLast(exercise, last, count: sets ?? defaultSets(for: exercise, in: workout)), rest: exercise.effectiveRest(), last: last, to: workout, in: context)
        // 立即保存：新对象保存后标识才固定，否则列表里的行会被当成另一行重建
        try? context.save()
        return entry
    }

    /// 预填优先级：计划里写明的重量 > 上次训练同一组的重量；热身组没写重量时按第一个正式组推算
    @discardableResult
    private static func append(_ exercise: Exercise, sets: [PlannedSet], rest: Int, note: String = "", supersetID: String = "", last: [SetEntry], to workout: Workout, in context: ModelContext) -> WorkoutEntry {
        let entry = WorkoutEntry(order: ((workout.entries ?? []).map(\.order).max() ?? -1) + 1, exercise: exercise, restSeconds: rest)
        entry.note = note
        entry.supersetID = supersetID
        context.insert(entry)
        entry.workout = workout
        let planned = sets.first { $0.kind != .warmup }?.weightKg ?? 0
        let unit = UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg
        let work = exercise.mode == .weightReps ? TrainingFlow.prefill(planned > 0 ? planned : last.first?.weightKg ?? 0, unit: unit, isBarbell: exercise.equipment == .barbell) : 0
        let warmups = sets.filter { $0.kind == .warmup }.count
        let bar = exercise.equipment == .barbell ? BarWeight.current(for: .barbell, unit: unit) : 0
        var n = 0, w = 0
        for (i, p) in sets.enumerated() {
            let previous = p.kind == .warmup ? nil : (n < last.count ? last[n] : last.last)
            var weight = p.weightKg > 0 ? p.weightKg : previous?.weightKg ?? 0
            if exercise.mode.usesReps, p.kind != .warmup { weight = TrainingFlow.prefill(weight, unit: unit, isBarbell: exercise.equipment == .barbell) }
            if p.kind == .warmup {
                if weight == 0 { weight = WarmupPlan.weight(workKg: work, index: w, count: warmups, stepKg: WarmupPlan.stepKg(unit), minKg: bar) }
                w += 1
            } else {
                n += 1
            }
            let set = SetEntry(order: i, weightKg: weight, reps: p.reps, kind: p.kind)
            set.durationSeconds = p.durationSeconds > 0 ? p.durationSeconds : previous?.durationSeconds ?? 0
            set.distanceMeters = p.distanceMeters > 0 ? p.distanceMeters : previous?.distanceMeters ?? 0
            set.incline = previous?.incline ?? 0
            context.insert(set)
            set.entry = entry
        }
        return entry
    }

    /// 照抄最后一组
    static func addSet(to entry: WorkoutEntry, in context: ModelContext) {
        let last = entry.sortedSets.last
        let set = SetEntry(order: (last?.order ?? -1) + 1, weightKg: last?.weightKg ?? 0, reps: last?.reps ?? (entry.mode.usesReps ? 10 : 0))
        set.durationSeconds = last?.durationSeconds ?? 0
        set.distanceMeters = last?.distanceMeters ?? 0
        set.incline = last?.incline ?? 0
        context.insert(set)
        set.entry = entry
        try? context.save()
    }

    /// 加几组热身，插在接下来要做的正式组前面；已经有没做的热身，就排在它后面，先加的先做。做完的组和正式组都不动。
    /// 说了重量、次数就照说的，没说的（0）按上次、再按正式组推算。返回加的这几组
    @discardableResult
    static func addWarmups(_ count: Int = 1, to entry: WorkoutEntry, _ said: SetValues? = nil, in context: ModelContext) -> [SetEntry] {
        let last = LastTime(in: context).warmups(entry.exercise).map(\.values)
        let added = (0..<count).map { _ in
            var values = nextWarmup(for: entry, last: last)
            if let said {
                if said.weightKg > 0 { values.weightKg = said.weightKg }
                if said.reps > 0 { values.reps = said.reps }
            }
            let all = entry.sortedSets, at = warmupPlace(all)
            for (i, set) in all.enumerated() { set.order = i < at ? i : i + 1 }
            let set = SetEntry(order: at, weightKg: values.weightKg, reps: values.reps)
            set.values = values
            context.insert(set)
            set.entry = entry
            return set
        }
        try? context.save()
        return added
    }
    /// 正在计时的那组不打断，排在它后面
    private static func warmupPlace(_ all: [SetEntry]) -> Int { all.firstIndex { !$0.isCompleted && $0.kind != .warmup && $0 !== SetStopwatch.shared.set } ?? all.count }

    /// 再加一组热身会填多少。last 是上次的热身组：上次做过这一组就照上次，没有就按正式组推算，一组比一组重。
    /// 算不出来重量空着，不抄正式组的
    static func nextWarmup(for entry: WorkoutEntry, last: [SetValues]) -> SetValues {
        let all = entry.sortedSets, at = warmupPlace(all), before = all[..<at].filter { $0.kind == .warmup }.map(\.values)
        let workKg = (at < all.count ? all[at] : all.last { $0.kind != .warmup })?.weightKg ?? 0
        let unit = WeightUnit.saved, isBarbell = entry.exercise?.equipment == .barbell, isLoaded = entry.mode == .weightReps
        if before.count < last.count {
            var values = last[before.count]
            if entry.mode.usesReps { values.weightKg = TrainingFlow.prefill(values.weightKg, unit: unit, isBarbell: isBarbell) }
            values.rpe = 0
            // 这次练得比上次轻，上次的热身可能比正式组还重；也不能不比前一组重
            if !isLoaded || workKg == 0 || values.weightKg < workKg && values.weightKg > before.last?.weightKg ?? 0 { return values }
        }
        // 自重动作没有轻一点的重量可以推，次数也空着
        guard isLoaded else { return SetValues(kind: .warmup) }
        let fine = WarmupPlan.stepKg(unit), step = entry.exercise.map { unit.toKg($0.step(unit)) } ?? fine
        return WarmupPlan.next(after: before, workKg: workKg, stepKg: max(step, fine), fineKg: fine, minKg: isBarbell ? BarWeight.current(for: .barbell, unit: unit) : 0) ?? SetValues(reps: 8, kind: .warmup)
    }

    /// 减掉最后一组没做的。做完的不动，没有可减的就什么都不做
    static func removeLastSet(from entry: WorkoutEntry, in context: ModelContext) {
        guard let set = TrainingFlow.removable(entry) else { return }
        remove(set, from: entry, in: context)
        try? context.save()
    }

    /// 上次训练的正式组。一次要查好几个动作时用 LastTime，最近的训练只读一遍
    static func lastSets(_ exercise: Exercise?) -> [SetEntry] {
        guard let exercise, let context = exercise.modelContext else { return [] }
        return LastTime(in: context).sets(exercise)
    }

    @MainActor struct LastTime {
        /// 大多数动作最近都练过，先看最近 30 次训练，避免把这个动作的全部历史读出来。新的在前
        private let recent: [Workout]
        init(in context: ModelContext) {
            var descriptor = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
            descriptor.fetchLimit = 30
            recent = (try? context.fetch(descriptor)) ?? []
        }
        func sets(_ exercise: Exercise) -> [SetEntry] { done(exercise).filter { $0.kind != .warmup } }
        /// 上次的热身组
        func warmups(_ exercise: Exercise?) -> [SetEntry] { exercise.map(done)?.filter { $0.kind == .warmup } ?? [] }
        private func done(_ exercise: Exercise) -> [SetEntry] {
            let entry = recent.lazy.compactMap { $0.sortedEntries.first { $0.exercise === exercise } }.first ?? exercise.finishedEntries.first
            return entry?.sortedSets.filter(\.isCompleted) ?? []
        }
    }

    /// 结束训练，丢弃没打勾的组和空动作；若来自计划则标记完成
    static func finish(_ workout: Workout, in context: ModelContext, at date: Date = Date()) {
        guard !FinishFlow.shared.isDiscarding(workout) else { return }
        // 训练也可能在手表上结束，秒表不能再指着会被删除的组
        if let running = SetStopwatch.shared.set, running.entry?.workout === workout { SetStopwatch.shared.cancel() }
        // 没做的组丢掉以后，就分不清是没做完还是自己减的了
        let facts = TemplateFacts(workout, at: max(date, workout.startedAt), in: context)
        for entry in workout.sortedEntries {
            let all = entry.sets ?? []
            let done = all.filter(\.isCompleted)
            if done.isEmpty {
                workout.entries?.removeAll { $0 === entry }
                context.delete(entry)
            } else {
                entry.sets = done
                all.filter { !$0.isCompleted }.forEach(context.delete)
            }
        }
        dropLoneSupersets(in: workout)
        workout.endedAt = max(date, workout.startedAt)
        if workout.name.trimmingCharacters(in: .whitespaces).isEmpty { workout.name = trKey("自由训练") }
        if let dayID = workout.programDayID,
           let day = try? context.fetch(FetchDescriptor<ProgramDay>(predicate: #Predicate { $0.id == dayID })).first {
            day.status = .done
            day.workoutID = workout.id
        }
        try? context.save()
        if let facts { TemplateAsk.shared.finished(facts) }
        AppEvents.workoutFinished(workout, in: context)
    }

    // MARK: - 打勾与休息

    /// 打勾或取消打勾，并按设置开始休息。date 是这组实际做完的时间。
    static func setCompleted(_ set: SetEntry, _ done: Bool, at date: Date = Date(), timer: RestTimer, onWatch: Bool = false) {
        // 点错又取消时，由这组开始的休息也一起取消
        if !done, let finished = set.completedAt, let started = timer.startDate, abs(started.timeIntervalSince(finished)) < 1 { timer.stop() }
        set.isCompleted = done
        set.completedAt = done ? date : nil
        try? set.modelContext?.save()
        guard done else { return }
        let autoRest = UserDefaults.standard.object(forKey: Pref.autoRest) as? Bool ?? true
        // 组内倒计时可能在后台就结束了，回到前台才补记，这时不再开始休息
        if autoRest, Date().timeIntervalSince(date) < 5, let seconds = restAfter(set) {
            // 休息时要看的是接下来做什么
            let next = set.entry?.workout.flatMap(TrainingFlow.next)
            timer.start(seconds, title: (next?.entry ?? set.entry)?.title ?? "", next: next.map(TrainingFlow.position), at: date, onWatch: onWatch)
        } else {
            timer.stop()
        }
    }

    /// 做完这一组后该休息多久。超级组要等一轮做完；全部做完后不再休息。
    static func restAfter(_ set: SetEntry) -> Int? {
        guard let entry = set.entry, let workout = entry.workout else { return nil }
        let entries = workout.entries ?? []
        guard entries.contains(where: { ($0.sets ?? []).contains { !$0.isCompleted } }) else { return nil }
        let others = entry.supersetID.isEmpty ? [] : entries.filter { $0.supersetID == entry.supersetID && $0 !== entry }
        // 热身组只和热身组比轮次，正式组只和正式组比
        func progress(_ e: WorkoutEntry) -> SupersetRule.Progress {
            let same = (e.sets ?? []).filter { ($0.kind == .warmup) == (set.kind == .warmup) }
            return .init(done: same.filter(\.isCompleted).count, total: same.count)
        }
        guard SupersetRule.roundFinished(current: progress(entry), others: others.map(progress)) else { return nil }
        let rest = (others + [entry]).map(\.restSeconds).max() ?? 0
        return rest > 0 ? rest : nil
    }

    // MARK: - 调整动作

    static func reorder(_ entries: [WorkoutEntry]) {
        for (i, entry) in entries.enumerated() where entry.order != i { entry.order = i }
    }

    static func remove(_ set: SetEntry, from entry: WorkoutEntry, in context: ModelContext) {
        entry.sets?.removeAll { $0 === set }
        context.delete(set)
    }

    static func remove(_ entry: WorkoutEntry, from workout: Workout, in context: ModelContext) {
        workout.entries?.removeAll { $0 === entry }
        context.delete(entry)
        dropLoneSupersets(in: workout)
    }

    /// 换成别的动作。已经打勾的组仍算在原动作名下，剩下的组换过去。返回新的记录。
    @discardableResult
    static func replace(_ entry: WorkoutEntry, with exercise: Exercise, in workout: Workout, context: ModelContext) -> WorkoutEntry {
        let sets = entry.sortedSets
        let pending = sets.filter { !$0.isCompleted }
        TemplateStart.replaced(entry, by: exercise, in: workout)
        // 原动作的热身重量对新动作没有意义，留 0，按新动作的正式重量推算
        let planned = pending.map {
            PlannedSet(reps: exercise.mode.usesReps ? ($0.reps > 0 ? $0.reps : 10) : 0, kind: $0.kind,
                       durationSeconds: exercise.mode == entry.mode ? $0.durationSeconds : 0)
        }
        let fallback = PlannedSet(reps: exercise.mode.usesReps ? 10 : 0)
        let new = append(exercise, sets: planned.isEmpty ? [fallback] : planned,
                         rest: exercise.rest(replacing: entry.exercise, entry.restSeconds, inSuperset: !entry.supersetID.isEmpty),
                         supersetID: entry.supersetID, last: lastSets(exercise), to: workout, in: context)
        // 先保存新记录让标识固定下来，再删旧的；删除留给自动保存，免得正在移除的行读到失效的对象
        try? context.save()
        WatchBridge.shared.mirror.replaced(pending, by: new, in: workout)
        var order = workout.sortedEntries.filter { $0 !== new }
        order.insert(new, at: (order.firstIndex { $0 === entry } ?? order.count - 1) + 1)
        if pending.count == sets.count {
            order.removeAll { $0 === entry }
            workout.entries?.removeAll { $0 === entry }
            context.delete(entry)
        } else {
            pending.forEach { remove($0, from: entry, in: context) }
        }
        reorder(order)
        return new
    }

    /// 替换时的推荐：同肌群，细分相同的在前，其次是器材相同、收藏过的
    static func replacements(for exercise: Exercise, in all: [Exercise], excluding used: [Exercise] = []) -> [Exercise] {
        func score(_ e: Exercise) -> Int {
            (!exercise.subMuscleRaw.isEmpty && e.subMuscleRaw == exercise.subMuscleRaw ? 8 : 0)
                + (e.modeRaw == exercise.modeRaw ? 4 : 0) + (e.equipmentRaw == exercise.equipmentRaw ? 2 : 0) + (e.isFavorite ? 1 : 0)
        }
        return all
            .filter { e in e.muscleRaw == exercise.muscleRaw && e !== exercise && !e.isHidden && !e.isArchived && !used.contains { $0 === e } }
            .map { ($0, score($0)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }
            .map(\.0)
    }

    /// 在正式组前面放热身组，替换掉还没做的旧热身组。返回新增的组数。
    @discardableResult
    static func insertWarmups(_ warmups: [PlannedSet], into entry: WorkoutEntry, in context: ModelContext) -> Int {
        guard !warmups.isEmpty else { return 0 }
        let old = entry.sortedSets.filter { $0.kind == .warmup && !$0.isCompleted }
        let kept = entry.sortedSets.filter { set in !old.contains { $0 === set } }
        let head = kept.prefix { $0.kind == .warmup }
        for (i, set) in kept.enumerated() { set.order = i < head.count ? i : i + warmups.count }
        for (i, p) in warmups.enumerated() {
            let set = SetEntry(order: head.count + i, weightKg: p.weightKg, reps: p.reps, kind: .warmup)
            context.insert(set)
            set.entry = entry
        }
        // 和替换动作一样：先保存新的，再删旧的
        try? context.save()
        old.forEach { remove($0, from: entry, in: context) }
        return warmups.count
    }

    // MARK: - 超级组

    /// 让 members 组成一个超级组并排在一起；不足两个时等于拆开。在手表上组成的，编号照手表的
    static func group(_ members: [WorkoutEntry], in workout: Workout, as id: String = UUID().uuidString) {
        SupersetRests.remember(members, in: workout)
        members.forEach { $0.supersetID = id }
        // 一轮做完一起休息，组内统一休息时间
        let rest = members.map(\.restSeconds).max() ?? 0
        members.forEach { $0.restSeconds = rest }
        dropLoneSupersets(in: workout)
        let entries = workout.sortedEntries
        reorder(SupersetRule.gathered(entries.map(\.supersetID), group: id).map { entries[$0] })
    }

    /// 整组拆开。做过的组和填着的数字都不动，休息时间回到组成以前的
    static func ungroup(_ id: String, in workout: Workout) {
        for entry in workout.entries ?? [] where !id.isEmpty && entry.supersetID == id { release(entry, in: workout) }
    }

    /// 这个动作不轮着做了：两个动作的整组拆开；三个以上的只移出这一个，剩下的还挨在一起照旧轮
    static func leaveSuperset(_ entry: WorkoutEntry, in workout: Workout) {
        let id = entry.supersetID
        guard !id.isEmpty else { return }
        // 有的模板只在组里最后一个动作上写休息，拿出去的正好是它，剩下的也要照样休息
        let left = TrainingFlow.superset(entry).filter { $0 !== entry }, rest = max(entry.restSeconds, left.map(\.restSeconds).max() ?? 0)
        release(entry, in: workout)
        if left.count > 1 { left.forEach { $0.restSeconds = rest } }
        dropLoneSupersets(in: workout)
        let entries = workout.sortedEntries
        reorder(SupersetRule.gathered(entries.map(\.supersetID), group: id).map { entries[$0] })
    }

    /// 组成超级组以前自己休息多久，手表上拆开时也按它还原
    static func ownRest(_ entry: WorkoutEntry, in workout: Workout) -> Int? { entry.supersetID.isEmpty ? nil : SupersetRests.original(entry, in: workout) }

    private static func release(_ entry: WorkoutEntry, in workout: Workout) {
        entry.supersetID = ""
        // 模板里本来就是超级组的没记过，照现在的；有的模板只在最后一个动作上写休息，别的是 0
        if let rest = SupersetRests.original(entry, in: workout) { entry.restSeconds = rest } else if entry.restSeconds == 0, let exercise = entry.exercise { entry.restSeconds = exercise.effectiveRest() }
    }

    private static func dropLoneSupersets(in workout: Workout) {
        let entries = workout.entries ?? []
        let valid = SupersetRule.valid(entries.map(\.supersetID))
        for entry in entries where !entry.supersetID.isEmpty && !valid.contains(entry.supersetID) { release(entry, in: workout) }
    }

    /// 组成超级组以前各自休息多久。组里统一休息，拆开时要还原；记在手机上，关掉 App 再打开也在，换一场训练就清掉
    @MainActor private enum SupersetRests {
        private static let key = "training.supersetRests"
        /// 键的先后要固定，不然同一个动作每次写出来不一样，就找不回来了
        private static func ref(_ entry: WorkoutEntry) -> String? {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try? encoder.encode(entry.persistentModelID).base64EncodedString()
        }
        private static func read(_ workout: Workout) -> [String: Int] {
            let saved = UserDefaults.standard.dictionary(forKey: key)
            return saved?["workout"] as? String == workout.id.uuidString ? saved?["rests"] as? [String: Int] ?? [:] : [:]
        }
        /// 已经在组里的，记着的才是它自己的
        static func remember(_ members: [WorkoutEntry], in workout: Workout) {
            var rests = read(workout)
            for entry in members where entry.supersetID.isEmpty { if let ref = ref(entry) { rests[ref] = entry.restSeconds } }
            UserDefaults.standard.set(["workout": workout.id.uuidString, "rests": rests], forKey: key)
        }
        static func original(_ entry: WorkoutEntry, in workout: Workout) -> Int? { ref(entry).flatMap { read(workout)[$0] } }
    }

    // MARK: - 存为模板

    /// 每组的次数、时长和距离照练的存。重量不写进模板：0 表示沿用上次同一组的，这样以后每次开始都会带出最新重量
    @discardableResult
    static func saveAsRoutine(_ workout: Workout, name: String, in context: ModelContext) throws -> Routine {
        let routine = Routine(name: name)
        routine.order = (try context.fetch(FetchDescriptor<Routine>()).map(\.order).max() ?? -1) + 1
        context.insert(routine)
        let rests = workout.restsForReuse
        for (i, entry) in workout.sortedEntries.enumerated() {
            guard let exercise = entry.exercise else { continue }
            let item = RoutineItem(order: i, exercise: exercise)
            item.take(PlannedExercise(exercise.refKey, sets: entry.sortedSets.map(PlannedSet.init(repeating:)), rest: rests[i], note: PlanNote.official(entry.note), supersetID: entry.supersetID))
            context.insert(item)
            item.routine = routine
        }
        try context.save()
        return routine
    }
}

/// 这次是不是自由训练。训练记录里没有这一项，开始时记在手机上，改了名字也认得；
/// 没记过的（升级前开始的、换了手机、手表上开始的）看名字
enum FreeTraining {
    private static let key = "training.isFree"
    static func remember(_ workout: Workout, _ isFree: Bool) { UserDefaults.standard.set([workout.id.uuidString: isFree], forKey: key) }
    static func isFree(_ workout: Workout) -> Bool {
        guard workout.programDayID == nil else { return false }
        return UserDefaults.standard.dictionary(forKey: key)?[workout.id.uuidString] as? Bool ?? (workout.name == trKey("自由训练"))
    }
}
extension Workout {
    /// 不是从模板或计划开始的
    var isFree: Bool { FreeTraining.isFree(self) }
}
