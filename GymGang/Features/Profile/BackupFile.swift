import Foundation

/// 完整备份的文件结构，与数据库模型一一对应，重量 kg、长度 cm、距离 m、时长秒。
/// 以后新增字段一律用可选值，否则旧备份会读不出来；结构不兼容时才增加 currentVersion。
struct BackupFile: Codable, Equatable, Sendable {
    static let formatName = "gymgang.backup"
    private static let supportedFormats = [formatName, "liftlog.backup"]
    static let currentVersion = 1

    var format = BackupFile.formatName
    var version = BackupFile.currentVersion
    var createdAt = Date()
    var appVersion = ""
    var includesImages = true
    /// UserDefaults 里的设置，属性列表格式
    var preferences = Data()

    var exercises: [ExerciseRow] = []
    var routines: [RoutineRow] = []
    var programs: [ProgramRow] = []
    var workouts: [WorkoutRow] = []
    var foods: [FoodRow] = []
    var foodLogs: [FoodLogRow] = []
    var waterLogs: [WaterRow] = []
    var fastings: [FastingRow] = []
    var bodyMetrics: [MetricRow] = []
    var photos: [PhotoRow] = []
    var cycleDays: [CycleRow] = []
    var clients: [ClientRow] = []
    var videos: [VideoRow] = []

    /// 动作的引用统一用 key：内置动作是 seedKey，自定义动作是 id，换设备后仍能对上
    struct ExerciseRow: Codable, Equatable, Sendable {
        var id: UUID, seedKey: String, name: String, muscle: String, subMuscle: String, secondary: String, equipment: String, mode: String
        var note: String, defaultRest: Int, isFavorite: Bool, isHidden: Bool, isArchived: Bool, isKeyLift: Bool, keyLiftOrder: Int
        var image: Data?
        var key: String { seedKey.isEmpty ? id.uuidString : seedKey }
    }
    struct RoutineRow: Codable, Equatable, Sendable {
        var id: UUID, name: String, folder: String, note: String, order: Int, createdAt: Date, items: [RoutineItemRow]
    }
    struct RoutineItemRow: Codable, Equatable, Sendable {
        var order: Int, sets: Int, warmupSets: Int, reps: Int, weightKg: Double, durationSeconds: Int, distanceMeters: Double, restSeconds: Int
        var note: String, supersetID: String, exercise: String?
    }
    struct ProgramRow: Codable, Equatable, Sendable {
        var id: UUID, sourceKey: String, name: String, summary: String, startDate: Date, weeks: Int, cycle: Int, isActive: Bool, autoPostpone: Bool
        var createdAt: Date, days: [ProgramDayRow]
    }
    struct ProgramDayRow: Codable, Equatable, Sendable {
        var id: UUID, order: Int, week: Int, title: String, date: Date, status: String, workoutID: UUID?, items: Data
    }
    struct WorkoutRow: Codable, Equatable, Sendable {
        var id: UUID, name: String, startedAt: Date, endedAt: Date, note: String, feeling: Int, bodyWeightKg: Double, calories: Double, averageHeartRate: Double
        var dayOrder: Int, source: String, healthKitID: String, programDayID: UUID?, entries: [EntryRow]
        /// 旧备份里没有
        var isBodyWeightFromHealth: Bool? = nil
    }
    struct EntryRow: Codable, Equatable, Sendable {
        var order: Int, exerciseName: String, restSeconds: Int, note: String, supersetID: String, exercise: String?, sets: [SetRow]
    }
    struct SetRow: Codable, Equatable, Sendable {
        var order: Int, weightKg: Double, reps: Int, durationSeconds: Int, distanceMeters: Double, incline: Double, rpe: Double
        var kind: String, isCompleted: Bool, completedAt: Date?
    }
    struct FoodRow: Codable, Equatable, Sendable {
        var id: UUID, seedKey: String, name: String, brand: String, category: String, barcode: String
        var kcal: Double, protein: Double, carbs: Double, fat: Double, fiber: Double, sodiumMg: Double, servingName: String, servingGrams: Double
        var isFavorite: Bool, isArchived: Bool, lastUsedAt: Date?, useCount: Int, image: Data?
    }
    struct FoodLogRow: Codable, Equatable, Sendable {
        var id: UUID, date: Date, meal: String, foodID: UUID?, name: String, grams: Double, kcal: Double, protein: Double, carbs: Double, fat: Double, healthKitID: String
    }
    struct WaterRow: Codable, Equatable, Sendable { var id: UUID, date: Date, ml: Double, healthKitID: String }
    struct FastingRow: Codable, Equatable, Sendable { var id: UUID, startedAt: Date, targetHours: Double, endedAt: Date? }
    struct MetricRow: Codable, Equatable, Sendable { var id: UUID, date: Date, kind: String, value: Double, source: String, healthKitID: String }
    struct PhotoRow: Codable, Equatable, Sendable { var id: UUID, date: Date, pose: String, note: String, image: Data }
    struct CycleRow: Codable, Equatable, Sendable { var id: UUID, date: Date, flow: Int, symptoms: String, note: String }
    struct ClientRow: Codable, Equatable, Sendable {
        var id: UUID, name: String, phone: String, goal: String, note: String, createdAt: Date, isArchived: Bool, packages: [PackageRow], lessons: [LessonRow]
    }
    struct PackageRow: Codable, Equatable, Sendable { var id: UUID, date: Date, lessons: Int, price: Double, note: String }
    struct LessonRow: Codable, Equatable, Sendable { var id: UUID, date: Date, count: Int, content: String, volumeKg: Double, setCount: Int }
    struct VideoRow: Codable, Equatable, Sendable { var id: UUID, date: Date, exerciseName: String, weightKg: Double, fileName: String, result: Data }
}

extension BackupFile {
    enum ReadError: LocalizedError, Equatable {
        case notBackup, newerVersion, damaged
        var errorDescription: String? {
            switch self {
            case .notBackup: tr("这不是本 App 的备份文件。")
            case .newerVersion: tr("这份备份来自更新版本的 App，请先更新 App 再恢复。")
            case .damaged: tr("备份文件不完整或已损坏，现有数据没有任何变化。")
            }
        }
    }

    // 异常数据里可能有无穷大或 NaN，不能因此导不出备份
    private static let special = (inf: "inf", negative: "-inf", nan: "nan")

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: Self.special.inf, negativeInfinity: Self.special.negative, nan: Self.special.nan)
        return try encoder.encode(self)
    }

    /// 只解析和校验，不碰数据库
    static func decode(_ data: Data) throws -> BackupFile {
        struct Header: Decodable { var format: String, version: Int }
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: special.inf, negativeInfinity: special.negative, nan: special.nan)
        // 连 JSON 都不完整时，看开头是不是我们的文件，给出更准确的提示
        guard let header = try? decoder.decode(Header.self, from: data) else {
            let recognized = supportedFormats.contains { data.range(of: Data($0.utf8)) != nil }
            throw recognized ? ReadError.damaged : ReadError.notBackup
        }
        guard supportedFormats.contains(header.format) else { throw ReadError.notBackup }
        guard header.version <= currentVersion else { throw ReadError.newerVersion }
        guard var file = try? decoder.decode(BackupFile.self, from: data) else { throw ReadError.damaged }
        file.format = formatName
        return file
    }

    struct Count: Identifiable, Equatable {
        var title: String
        var count: Int
        var id: String { title }
    }

    /// 给用户看的内容摘要，没有的项目不列
    var summary: [Count] {
        [Count(title: tr("训练", "count"), count: workouts.count),
         Count(title: tr("自定义动作"), count: exercises.filter { $0.seedKey.isEmpty && !$0.isArchived }.count),
         Count(title: tr("模板", "count"), count: routines.count),
         Count(title: tr("训练计划"), count: programs.count),
         Count(title: tr("饮食记录"), count: foodLogs.count),
         Count(title: tr("自定义食物"), count: foods.filter { $0.seedKey.isEmpty && !$0.isArchived }.count),
         Count(title: tr("饮水记录"), count: waterLogs.count),
         Count(title: tr("断食记录"), count: fastings.count),
         Count(title: tr("身体数据"), count: bodyMetrics.count),
         Count(title: tr("进度照片"), count: photos.count),
         Count(title: tr("经期记录"), count: cycleDays.count),
         Count(title: tr("学员", "count"), count: clients.count),
         Count(title: tr("视频分析（不含视频文件）"), count: videos.count)].filter { $0.count > 0 }
    }

    /// 训练的起止日期
    var workoutSpan: (first: Date, last: Date)? {
        guard let first = workouts.map(\.startedAt).min(), let last = workouts.map(\.startedAt).max() else { return nil }
        return (first, last)
    }
}

/// 随备份保存的设置。健康同步需要在新设备上重新授权，不包含在内。
enum BackupPreferences {
    private static let keys: Set<String> = [
        Pref.unit, Pref.autoRest, Pref.defaultRest, Pref.gender, Pref.heightCm, Pref.birthYear, Pref.nickname, Pref.voiceCues, Pref.voiceLanguage, Pref.restCountUp, Pref.countUpAlert,
        Pref.cycleEnabled, Pref.coachEnabled, Pref.kcalGoal, Pref.proteinGoal, Pref.carbsGoal, Pref.fatGoal, Pref.waterGoalMl,
        AppAppearance.key, CoachPref.lowLessons, "intervalPlans", "fastingHours",
    ]
    /// 各模块自己的设置，如杠重、餐次、练完是否自动发
    private static let prefixes = ["training.", "diet", "moments.auto"]

    static func isIncluded(_ key: String) -> Bool { keys.contains(key) || prefixes.contains { key.hasPrefix($0) } }

    static func export(_ defaults: UserDefaults = .standard) -> Data {
        let values = defaults.dictionaryRepresentation().filter { isIncluded($0.key) }
        return (try? PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)) ?? Data()
    }

    /// overwrite 为 false 时只补上还没设置过的项
    static func restore(_ data: Data, overwrite: Bool, to defaults: UserDefaults = .standard) {
        guard let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return }
        for (key, value) in values where isIncluded(key) && (overwrite || defaults.object(forKey: key) == nil) { defaults.set(value, forKey: key) }
    }
}
