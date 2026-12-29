import Foundation
import SwiftData

// 约定：
// 1. 所有字段都有默认值、关系都可选、不用 unique 约束，这是 CloudKit 同步和轻量迁移的前提。
// 2. 重量一律存 kg，长度 cm，距离 m，时长秒，只在界面上换算。
// 3. 模型只在这个文件里改；新增字段必须带默认值，不改名、不删除。

@Model
final class Exercise {
    var id: UUID = UUID()
    /// 内置动作的稳定标识；自定义动作为空
    var seedKey: String = ""
    var name: String = ""
    var muscleRaw: String = Muscle.chest.rawValue
    var subMuscleRaw: String = ""
    /// 逗号分隔的 Muscle.rawValue
    var secondaryRaw: String = ""
    var equipmentRaw: String = Equipment.barbell.rawValue
    var modeRaw: String = TrackingMode.weightReps.rawValue
    /// 用户给动作写的备注，只在动作详情页显示
    var note: String = ""
    /// 用户给这个动作设的组间休息；0 表示没设过，用 effectiveRest
    var defaultRest: Int = 0
    var isFavorite: Bool = false
    /// 用户从动作库里隐藏的内置动作
    var isHidden: Bool = false
    /// 删除自定义动作时只归档，历史记录不受影响
    var isArchived: Bool = false
    /// 统计页关注的重点动作
    var isKeyLift: Bool = false
    var keyLiftOrder: Int = 0
    @Attribute(.externalStorage) var imageData: Data?
    @Relationship(deleteRule: .nullify, inverse: \WorkoutEntry.exercise) var entries: [WorkoutEntry]? = []
    @Relationship(deleteRule: .nullify, inverse: \RoutineItem.exercise) var routineItems: [RoutineItem]? = []

    init(name: String, muscle: Muscle, equipment: Equipment, seedKey: String = "") {
        self.name = name
        self.muscleRaw = muscle.rawValue
        self.equipmentRaw = equipment.rawValue
        self.seedKey = seedKey
    }

    var muscle: Muscle {
        get { Muscle(rawValue: muscleRaw) ?? .fullBody }
        set { muscleRaw = newValue.rawValue }
    }
    var subMuscle: SubMuscle? {
        get { SubMuscle(rawValue: subMuscleRaw) }
        set { subMuscleRaw = newValue?.rawValue ?? "" }
    }
    var secondary: [Muscle] {
        get { secondaryRaw.split(separator: ",").compactMap { Muscle(rawValue: String($0)) } }
        set { secondaryRaw = newValue.map(\.rawValue).joined(separator: ",") }
    }
    var equipment: Equipment {
        get { Equipment(rawValue: equipmentRaw) ?? .other }
        set { equipmentRaw = newValue.rawValue }
    }
    var mode: TrackingMode {
        get { TrackingMode(rawValue: modeRaw) ?? .weightReps }
        set { modeRaw = newValue.rawValue }
    }
    var isCustom: Bool { seedKey.isEmpty }
    /// 界面上显示的名称；name 存的是中文原名
    var displayName: String { isCustom ? name : trName(name) }
    /// 计划里引用动作用的键：内置用 seedKey，自定义用 UUID
    var refKey: String { isCustom ? id.uuidString : seedKey }

    /// 已完成训练中的记录，从新到旧
    var finishedEntries: [WorkoutEntry] {
        (entries ?? [])
            .filter { $0.workout?.endedAt != nil }
            .sorted { ($0.workout?.startedAt ?? .distantPast) > ($1.workout?.startedAt ?? .distantPast) }
    }
}

/// 个人模板
@Model
final class Routine {
    var id: UUID = UUID()
    var name: String = ""
    /// 0.9.0 以前的模板文件夹，界面上不再用；留着旧数据，备份和同步照样带上
    var folder: String = ""
    var note: String = ""
    var order: Int = 0
    var createdAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \RoutineItem.routine) var items: [RoutineItem]? = []

    init(name: String) { self.name = name }

    var displayName: String { trName(name) }
    var sortedItems: [RoutineItem] { (items ?? []).sorted { $0.order < $1.order } }
}

@Model
final class RoutineItem {
    var order: Int = 0
    /// 正式组和热身组各几组，以及第一个正式组的数。每组各自的数在 setsData 里，这几个照样写：0.9.0 以前的 App 只认它们
    var sets: Int = 3
    var warmupSets: Int = 0
    var reps: Int = 10
    var weightKg: Double = 0
    var durationSeconds: Int = 0
    var distanceMeters: Double = 0
    var restSeconds: Int = 90
    var note: String = ""
    /// 相同且非空的动作组成超级组
    var supersetID: String = ""
    /// 每一组的次数、重量、时长和距离，见 each。空的是旧模板：每组都一样
    var setsData: Data = Data()
    var exercise: Exercise?
    var routine: Routine?

    init(order: Int, exercise: Exercise, sets: Int = 3, reps: Int = 10, restSeconds: Int = 90) {
        self.order = order
        self.exercise = exercise
        self.sets = sets
        self.reps = reps
        self.restSeconds = restSeconds
    }
}

/// 多周训练计划。启用后每一天落到日历上。
@Model
final class Program {
    var id: UUID = UUID()
    /// 来自内置计划时的 key；自建或智能生成为空
    var sourceKey: String = ""
    var name: String = ""
    var summary: String = ""
    var startDate: Date = Date()
    var weeks: Int = 4
    /// 第几个周期
    var cycle: Int = 1
    var isActive: Bool = true
    /// 错过的训练自动顺延
    var autoPostpone: Bool = true
    var createdAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \ProgramDay.program) var days: [ProgramDay]? = []

    init(name: String, startDate: Date, weeks: Int) {
        self.name = name
        self.startDate = startDate
        self.weeks = weeks
    }

    var displayName: String { trName(name) }
    var sortedDays: [ProgramDay] { (days ?? []).sorted { $0.order < $1.order } }
}

@Model
final class ProgramDay {
    var id: UUID = UUID()
    var order: Int = 0
    var week: Int = 1
    var title: String = ""
    var date: Date = Date()
    var statusRaw: String = Status.pending.rawValue
    var workoutID: UUID?
    var itemsData: Data = Data()
    var program: Program?

    enum Status: String { case pending, done, skipped }

    var displayTitle: String { trName(title) }

    init(order: Int, week: Int, title: String, date: Date, items: [PlannedExercise]) {
        self.order = order
        self.week = week
        self.title = title
        self.date = date
        self.items = items
    }

    var status: Status {
        get { Status(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }
    var items: [PlannedExercise] {
        get { (try? JSONDecoder().decode([PlannedExercise].self, from: itemsData)) ?? [] }
        set { itemsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

/// 计划里的一个动作。exerciseKey 对应 Exercise.refKey。
struct PlannedExercise: Codable, Hashable, Identifiable {
    var id = UUID()
    var exerciseKey: String
    var sets: [PlannedSet]
    var restSeconds = 90
    var note = ""
    var supersetID = ""
    /// 内置计划没写明休息，restSeconds 只是推荐值。不存进数据库，启用前由 resolvingRest 换成用户自己设的
    var followsDefaultRest = false

    private enum CodingKeys: String, CodingKey { case id, exerciseKey, sets, restSeconds, note, supersetID }

    init(_ key: String, sets: [PlannedSet], rest: Int = 90, note: String = "", supersetID: String = "") {
        exerciseKey = key
        self.sets = sets
        restSeconds = rest
        self.note = note
        self.supersetID = supersetID
    }

    /// 简写：组数 × 次数
    init(_ key: String, _ sets: Int, _ reps: Int, rest: Int = 90, note: String = "") {
        self.init(key, sets: Array(repeating: PlannedSet(reps: reps), count: sets), rest: rest, note: note)
    }
}

struct PlannedSet: Codable, Hashable {
    var reps = 10
    /// 0 表示沿用上次
    var weightKg: Double = 0
    var kind = SetKind.normal
    var durationSeconds = 0
    var distanceMeters: Double = 0
}

@Model
final class Workout {
    var id: UUID = UUID()
    var name: String = ""
    var startedAt: Date = Date()
    /// 为空表示训练仍在进行
    var endedAt: Date?
    /// 训练心得
    var note: String = ""
    /// 1...5，0 表示没填
    var feeling: Int = 0
    /// 训练当天的体重快照，用于自重动作的容量；0 表示未知
    var bodyWeightKg: Double = 0
    /// 体重是从「健康」读来的，不能上传
    var isBodyWeightFromHealth: Bool = false
    /// 来自手表或「健康」，不上传
    var calories: Double = 0
    var averageHeartRate: Double = 0
    /// 同一天内的手动排序
    var dayOrder: Int = 0
    /// app / watch / health
    var source: String = "app"
    var healthKitID: String = ""
    var programDayID: UUID?
    /// 从哪个个人模板开始的。0.9.14 以前的训练、自由训练、计划和朋友的模板都是空的
    var routineID: UUID?
    @Relationship(deleteRule: .cascade, inverse: \WorkoutEntry.workout) var entries: [WorkoutEntry]? = []

    init(name: String, startedAt: Date = Date()) {
        self.name = name
        self.startedAt = startedAt
    }

    var displayName: String { trName(name) }
    var sortedEntries: [WorkoutEntry] { (entries ?? []).sorted { $0.order < $1.order } }
    var completedSets: [SetEntry] { (entries ?? []).flatMap { $0.sets ?? [] }.filter(\.isCompleted) }
    var volumeKg: Double { Stats.volume(completedSets.map(\.record)) }
    var duration: TimeInterval { (endedAt ?? Date()).timeIntervalSince(startedAt) }
}

@Model
final class WorkoutEntry {
    var order: Int = 0
    /// 名称快照
    var exerciseName: String = ""
    var restSeconds: Int = 90
    /// 官方计划的说明，或用户以前写的本次备注。训练中只显示前者，见 PlanNote
    var note: String = ""
    /// 相同且非空的动作组成超级组
    var supersetID: String = ""
    var exercise: Exercise?
    var workout: Workout?
    @Relationship(deleteRule: .cascade, inverse: \SetEntry.entry) var sets: [SetEntry]? = []

    init(order: Int, exercise: Exercise, restSeconds: Int = 90) {
        self.order = order
        self.exercise = exercise
        self.exerciseName = exercise.name
        self.restSeconds = restSeconds
    }

    var sortedSets: [SetEntry] { (sets ?? []).sorted { $0.order < $1.order } }
    /// 界面上显示的动作名
    var title: String { exercise?.displayName ?? trName(exerciseName) }
    var mode: TrackingMode { exercise?.mode ?? .weightReps }
}

@Model
final class SetEntry {
    var order: Int = 0
    /// 含义见 TrackingMode
    var weightKg: Double = 0
    var reps: Int = 0
    var durationSeconds: Int = 0
    var distanceMeters: Double = 0
    /// 坡度（%）或器械档位
    var incline: Double = 0
    /// 0 表示没填，范围 6...10
    var rpe: Double = 0
    var kindRaw: String = SetKind.normal.rawValue
    var isCompleted: Bool = false
    var completedAt: Date?
    var entry: WorkoutEntry?

    init(order: Int, weightKg: Double, reps: Int, kind: SetKind = .normal) {
        self.order = order
        self.weightKg = weightKg
        self.reps = reps
        self.kindRaw = kind.rawValue
    }

    var kind: SetKind {
        get { SetKind(rawValue: kindRaw) ?? .normal }
        set { kindRaw = newValue.rawValue }
    }

    /// 实际负荷：自重动作加上体重，辅助动作减去辅助重量
    var loadKg: Double {
        let body = entry?.workout?.bodyWeightKg ?? 0
        switch entry?.mode ?? .weightReps {
        case .weightReps: return weightKg
        case .bodyweight: return body + weightKg
        case .assisted: return max(0, body - weightKg)
        case .duration, .cardio: return 0
        }
    }
    var record: SetRecord { SetRecord(weightKg: loadKg, reps: reps, isWarmup: kind == .warmup) }
}

// MARK: - 饮食（0.9.0 去掉了这个功能，表留着，旧数据不删）

@Model
final class FoodItem {
    var id: UUID = UUID()
    var seedKey: String = ""
    var name: String = ""
    var brand: String = ""
    var category: String = ""
    var barcode: String = ""
    // 每 100 g（或 100 ml）
    var kcal: Double = 0
    var protein: Double = 0
    var carbs: Double = 0
    var fat: Double = 0
    var fiber: Double = 0
    var sodiumMg: Double = 0
    /// 常用份量，如「1 个」= 50 g；servingGrams 为 0 表示没有
    var servingName: String = ""
    var servingGrams: Double = 0
    var isFavorite: Bool = false
    var isArchived: Bool = false
    var lastUsedAt: Date?
    var useCount: Int = 0
    @Attribute(.externalStorage) var imageData: Data?

    init(name: String) { self.name = name }
    var isCustom: Bool { seedKey.isEmpty }
    var displayName: String { isCustom ? name : trName(name) }
}

/// 一条饮食记录。营养值是当时的快照，之后修改食物不影响历史。
@Model
final class FoodLog {
    var id: UUID = UUID()
    var date: Date = Date()
    /// breakfast / lunch / dinner / snack，或自定义餐次名
    var meal: String = "breakfast"
    var foodID: UUID?
    var name: String = ""
    var grams: Double = 0
    var kcal: Double = 0
    var protein: Double = 0
    var carbs: Double = 0
    var fat: Double = 0
    var healthKitID: String = ""

    init(date: Date, meal: String, name: String) {
        self.date = date
        self.meal = meal
        self.name = name
    }

    var displayName: String { trName(name) }
}

@Model
final class WaterLog {
    var id: UUID = UUID()
    var date: Date = Date()
    var ml: Double = 0
    var healthKitID: String = ""

    init(date: Date, ml: Double) {
        self.date = date
        self.ml = ml
    }
}

@Model
final class FastingSession {
    var id: UUID = UUID()
    var startedAt: Date = Date()
    var targetHours: Double = 16
    var endedAt: Date?

    init(startedAt: Date, targetHours: Double) {
        self.startedAt = startedAt
        self.targetHours = targetHours
    }
}

// MARK: - 身体

@Model
final class BodyMetric {
    var id: UUID = UUID()
    var date: Date = Date()
    var kindRaw: String = BodyMetricKind.weight.rawValue
    /// kg / % / cm，取决于 kind.unit
    var value: Double = 0
    /// app / health
    var source: String = "app"
    var healthKitID: String = ""

    init(date: Date, kind: BodyMetricKind, value: Double) {
        self.date = date
        self.kindRaw = kind.rawValue
        self.value = value
    }
    var kind: BodyMetricKind { BodyMetricKind(rawValue: kindRaw) ?? .weight }
}

@Model
final class ProgressPhoto {
    var id: UUID = UUID()
    var date: Date = Date()
    /// front / side / back
    var pose: String = "front"
    var note: String = ""
    @Attribute(.externalStorage) var imageData: Data?

    init(date: Date, pose: String, imageData: Data) {
        self.date = date
        self.pose = pose
        self.imageData = imageData
    }
}

/// 经期记录，一天一条。0.9.0 去掉了这个功能，表留着，旧数据不删
@Model
final class CycleDay {
    var id: UUID = UUID()
    var date: Date = Date()
    /// 0 无，1 少，2 中，3 多
    var flow: Int = 0
    /// 逗号分隔
    var symptoms: String = ""
    var note: String = ""

    init(date: Date, flow: Int) {
        self.date = date
        self.flow = flow
    }
}

// MARK: - 学员（0.9.0 去掉的功能，表和字段留着，旧数据不删）

@Model
final class Client {
    var id: UUID = UUID()
    var name: String = ""
    var phone: String = ""
    var goal: String = ""
    var note: String = ""
    var createdAt: Date = Date()
    var isArchived: Bool = false
    @Relationship(deleteRule: .cascade, inverse: \ClientPackage.client) var packages: [ClientPackage]? = []
    @Relationship(deleteRule: .cascade, inverse: \ClientLesson.client) var lessons: [ClientLesson]? = []

    init(name: String) { self.name = name }

    var purchasedLessons: Int { (packages ?? []).reduce(0) { $0 + $1.lessons } }
    var usedLessons: Int { (lessons ?? []).reduce(0) { $0 + $1.count } }
    var remainingLessons: Int { purchasedLessons - usedLessons }
}

/// 购课
@Model
final class ClientPackage {
    var id: UUID = UUID()
    var date: Date = Date()
    var lessons: Int = 0
    var price: Double = 0
    var note: String = ""
    var client: Client?

    init(date: Date, lessons: Int, price: Double) {
        self.date = date
        self.lessons = lessons
        self.price = price
    }
}

/// 上课扣课
@Model
final class ClientLesson {
    var id: UUID = UUID()
    var date: Date = Date()
    var count: Int = 1
    /// 当天训练内容
    var content: String = ""
    var volumeKg: Double = 0
    var setCount: Int = 0
    var client: Client?

    init(date: Date, count: Int = 1, content: String = "") {
        self.date = date
        self.count = count
        self.content = content
    }
}

// MARK: - 视频分析

@Model
final class LiftVideo {
    var id: UUID = UUID()
    var date: Date = Date()
    var exerciseName: String = ""
    var weightKg: Double = 0
    /// Documents/LiftVideos 下的文件名
    var fileName: String = ""
    /// 分析结果 JSON，结构由视频模块定义
    var resultData: Data = Data()

    init(date: Date, exerciseName: String, fileName: String) {
        self.date = date
        self.exerciseName = exerciseName
        self.fileName = fileName
    }

    var displayName: String { trName(exerciseName) }
}

enum AppSchema {
    static let schema = Schema([
        Exercise.self, Routine.self, RoutineItem.self, Program.self, ProgramDay.self,
        Workout.self, WorkoutEntry.self, SetEntry.self,
        FoodItem.self, FoodLog.self, WaterLog.self, FastingSession.self,
        BodyMetric.self, ProgressPhoto.self, CycleDay.self,
        Client.self, ClientPackage.self, ClientLesson.self, LiftVideo.self,
    ])
}
