import CoreTransferable
import Foundation
import SwiftData
import UniformTypeIdentifiers

/// 模板的导出和导入。文件是 JSON，重量 kg、距离 m、时长秒。
enum RoutineTransfer {
    private static let formatName = "gymgang.routines"

    struct File: Codable, Equatable {
        var format = RoutineTransfer.formatName
        var version = 1
        var routines: [Template]
    }
    struct Template: Codable, Equatable {
        var name: String
        /// 0.9.0 以前按文件夹分组，旧版 App 读文件时一定要有这一项。现在不看它，写出去总是空的
        var folder = ""
        var note = ""
        var items: [Item]
    }
    struct Item: Codable, Equatable {
        /// 内置动作的标识；自定义动作为空，靠名称匹配
        var key: String
        var name: String
        var muscle: String
        var equipment: String
        var mode: String
        var sets: Int
        var warmupSets: Int
        var reps: Int
        var weightKg: Double
        var durationSeconds: Int
        var distanceMeters: Double
        var restSeconds: Int
        var note: String
        var superset: String
        /// 每一组各自的数，热身组在前。0.9.0 以前的文件里没有，每组都按上面几个数
        var each: [PlannedSet]? = nil

        var allSets: [PlannedSet] {
            if let each, each.contains(where: { $0.kind != .warmup }) { return each }
            var plan = PlannedExercise(key, sets: Array(repeating: PlannedSet(reps: reps, weightKg: weightKg, durationSeconds: durationSeconds, distanceMeters: distanceMeters), count: sets))
            plan.warmupSets = warmupSets
            return plan.sets
        }
    }
    enum ImportError: LocalizedError, Equatable {
        case tooLarge, notRoutineFile, newerVersion, empty
        var errorDescription: String? {
            switch self {
            case .tooLarge: tr("文件太大，不像是模板文件。")
            case .notRoutineFile: tr("这个文件不是训练模板，或内容已损坏。")
            case .newerVersion: tr("这个文件来自更新版本的 App，请先更新。")
            case .empty: tr("文件里没有模板。")
            }
        }
    }

    static func encode(_ templates: [Template]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(File(routines: templates))) ?? Data()
    }

    /// 只解析，不碰数据库；数值限制在合理范围内
    static func decode(_ data: Data) throws -> [Template] {
        guard data.count < 5_000_000 else { throw ImportError.tooLarge }
        struct Header: Decodable { var format: String; var version: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data),
              header.format == formatName || header.format == "liftlog.routines" else { throw ImportError.notRoutineFile }
        guard header.version <= 1 else { throw ImportError.newerVersion }
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { throw ImportError.notRoutineFile }
        let templates = file.routines.map { t in
            var t = t
            t.name = String(t.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            if t.name.isEmpty { t.name = trKey("导入的模板") }
            t.items = t.items.filter { !$0.name.isEmpty || !$0.key.isEmpty }.map(clamped)
            return t
        }
        guard !templates.isEmpty else { throw ImportError.empty }
        return templates
    }

    private static func clamped(_ item: Item) -> Item {
        var i = item
        i.name = String(i.name.prefix(60))
        i.sets = min(max(i.sets, 1), 20)
        i.warmupSets = min(max(i.warmupSets, 0), 10)
        i.reps = min(max(i.reps, 0), 999)
        i.weightKg = min(max(i.weightKg, 0), 2000)
        i.durationSeconds = min(max(i.durationSeconds, 0), 86400)
        i.distanceMeters = min(max(i.distanceMeters, 0), 1_000_000)
        i.restSeconds = min(max(i.restSeconds, 0), 3600)
        i.each = i.each.map { all in
            (all.filter { $0.kind == .warmup }.prefix(10) + all.filter { $0.kind != .warmup }.prefix(20)).map { set in
                PlannedSet(reps: min(max(set.reps, 0), 999), weightKg: min(max(set.weightKg, 0), 2000), kind: set.kind, durationSeconds: min(max(set.durationSeconds, 0), 86400), distanceMeters: min(max(set.distanceMeters, 0), 1_000_000))
            }
        }
        return i
    }

    /// 与已有名字重复时加序号
    static func uniqueName(_ name: String, existing: Set<String>) -> String {
        guard existing.contains(name) else { return name }
        var n = 2
        while existing.contains("\(name) \(n)") { n += 1 }
        return "\(name) \(n)"
    }

    @MainActor
    static func template(_ routine: Routine) -> Template {
        Template(name: routine.name, note: routine.note, items: routine.sortedItems.compactMap { item in
            guard let e = item.exercise else { return nil }
            return Item(key: e.seedKey, name: e.name, muscle: e.muscleRaw, equipment: e.equipmentRaw, mode: e.modeRaw,
                        sets: item.sets, warmupSets: item.warmupSets, reps: item.reps, weightKg: item.weightKg, durationSeconds: item.durationSeconds,
                        distanceMeters: item.distanceMeters, restSeconds: item.restSeconds, note: item.note, superset: item.supersetID, each: item.each)
        })
    }

    @MainActor
    static func text(_ routine: Routine, unit: WeightUnit) -> String {
        var lines = [tr("【\(routine.displayName)】")]
        if !routine.note.isEmpty { lines.append(routine.note) }
        for (i, item) in routine.sortedItems.enumerated() {
            guard let e = item.exercise else { continue }
            let plan = item.planned, note = PlanNote.official(item.note)
            lines.append("\(i + 1). \(e.displayName)  \(plan.summary(mode: e.mode, unit: unit))" + (note.isEmpty ? "" : tr("（\(note)）")))
            if let sets = plan.setsText(mode: e.mode, unit: unit) { lines.append("   \(sets)") }
        }
        return lines.joined(separator: "\n")
    }

    /// 导入只会新增模板，不改动已有内容。找不到的动作会新建成自定义动作，返回新建的动作名。
    @MainActor
    @discardableResult
    static func insert(_ templates: [Template], in context: ModelContext) -> [String] {
        let exercises = (try? context.fetch(FetchDescriptor<Exercise>())) ?? []
        var byKey = Dictionary(exercises.filter { !$0.isCustom }.map { ($0.seedKey, $0) }, uniquingKeysWith: { a, _ in a })
        var byName = Dictionary(exercises.filter { !$0.isArchived }.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var names = Set(((try? context.fetch(FetchDescriptor<Routine>())) ?? []).map(\.name))
        var created: [String] = []
        for t in templates {
            let routine = Routine(name: uniqueName(t.name, existing: names))
            names.insert(routine.name)
            routine.note = t.note
            routine.order = RoutineService.nextOrder(in: context)
            context.insert(routine)
            for i in t.items {
                let exercise: Exercise
                if let found = byKey[i.key] ?? byName[i.name] { exercise = found } else {
                    let name = i.name.isEmpty ? tr("未命名动作") : i.name
                    exercise = Exercise(name: name, muscle: Muscle(rawValue: i.muscle) ?? .fullBody, equipment: Equipment(rawValue: i.equipment) ?? .other)
                    exercise.mode = TrackingMode(rawValue: i.mode) ?? .weightReps
                    context.insert(exercise)
                    byName[name] = exercise
                    if !i.key.isEmpty { byKey[i.key] = exercise }
                    created.append(name)
                }
                RoutineService.add(exercise, PlannedExercise(exercise.refKey, sets: i.allSets, rest: i.restSeconds, note: i.note, supersetID: i.superset), to: routine, in: context)
            }
            RoutineService.normalizeSupersets(routine)
            try? context.save()
        }
        AppEvents.refresh(in: context)
        return created
    }
}

/// ShareLink 用的 JSON 文件
struct RoutineExport: Transferable {
    let name: String
    let templates: [RoutineTransfer.Template]

    @MainActor
    init(_ routines: [Routine]) {
        let raw = routines.count == 1 ? routines[0].displayName : tr("全部模板")
        let safe = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n")).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        name = safe.isEmpty ? tr("模板") : String(safe.prefix(40))
        templates = routines.map(RoutineTransfer.template)
    }
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { RoutineTransfer.encode($0.templates) }
            .suggestedFileName { "\($0.name).json" }
    }
}
