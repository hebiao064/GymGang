import CryptoKit
import Foundation

/// 云端记录的分类，名称和服务器一致。顺序就是写入本机的顺序，被引用的排在前面
enum SyncKind: String, CaseIterable, Codable, Sendable {
    case exercise, food, routine, program, workout, foodLog, water, fasting, metric, photo, cycle, client, draft, prefs

    /// 敏感内容，用户明确打开才上传
    static let optional: [SyncKind] = [.photo, .cycle, .client]
    /// 去掉的功能留下的旧数据。云端有的照样收下来，本机的不上传也不通知删除，云端的一直保留
    static let retired: Set<SyncKind> = [.food, .foodLog, .water, .fasting, .cycle, .client]
}

struct SyncKey: Hashable, Sendable {
    var kind: SyncKind, id: String
    var text: String { "\(kind.rawValue)/\(id)" }
}

/// 一条记录在本机的样子。body 是固定写法的 JSON，内容相同则逐字节相同，靠 hash 判断有没有改过
struct SyncRecord: Equatable, Sendable {
    var key: SyncKey, body: String, hash: String
    /// 图片内容的 SHA-256，图片单独上传
    var image: String?
}

struct SyncBody<Row: Codable>: Codable { var row: Row, image: String? }

enum SyncCoding {
    static func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// 内置动作和食物在每台设备上的 id 不同，用名字算出一个固定的。保留原始命名空间，确保跨版本同步时 ID 不变
    static func stableID(_ seedKey: String) -> UUID {
        let b = Array(SHA256.hash(data: Data("liftlog/\(seedKey)".utf8)).prefix(16))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    static func encode(_ value: some Encodable) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        // 这里的类型都能编码
        return (try? encoder.encode(value)) ?? Data()
    }
    static func decode<T: Decodable>(_ type: T.Type, _ body: String) -> T? {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try? decoder.decode(type, from: Data(body.utf8))
    }

    static func record(_ kind: SyncKind, _ id: String, _ row: some Codable, image: String? = nil) -> SyncRecord {
        let data = encode(SyncBody(row: row, image: image))
        return SyncRecord(key: SyncKey(kind: kind, id: id), body: String(decoding: data, as: UTF8.self), hash: sha(data), image: image)
    }
}

/// 备份里的行 → 云端记录。返回空表示这一条不需要上传
extension SyncRecord {
    /// 内置动作只存用户改过的部分，名称和分类以 App 自带清单为准，否则新旧版本会互相覆盖
    static func make(_ row: BackupFile.ExerciseRow, image: String?) -> SyncRecord? {
        var r = row
        r.image = nil
        if !r.seedKey.isEmpty {
            guard image != nil || !r.note.isEmpty || r.defaultRest != 0 || r.isFavorite || r.isHidden || r.isArchived || r.isKeyLift else { return nil }
            r.id = SyncCoding.stableID(r.seedKey)
            (r.name, r.muscle, r.subMuscle, r.secondary, r.equipment, r.mode) = ("", "", "", "", "", "")
        }
        return SyncCoding.record(.exercise, r.key, r, image: image)
    }

    static func make(_ row: BackupFile.FoodRow, image: String?) -> SyncRecord? {
        var r = row
        r.image = nil
        if !r.seedKey.isEmpty {
            guard image != nil || r.isFavorite || r.isArchived || r.lastUsedAt != nil || r.useCount != 0 else { return nil }
            r = .init(id: SyncCoding.stableID(r.seedKey), seedKey: r.seedKey, name: "", brand: "", category: "", barcode: "", kcal: 0, protein: 0, carbs: 0, fat: 0, fiber: 0, sodiumMg: 0,
                      servingName: "", servingGrams: 0, isFavorite: r.isFavorite, isArchived: r.isArchived, lastUsedAt: r.lastUsedAt, useCount: r.useCount, image: nil)
        }
        return SyncCoding.record(.food, r.seedKey.isEmpty ? r.id.uuidString : r.seedKey, r, image: image)
    }

    static func make(_ row: BackupFile.RoutineRow) -> SyncRecord {
        var r = row
        r.items = ordered(r.items, by: \.order)
        return SyncCoding.record(.routine, r.id.uuidString, r)
    }

    static func make(_ row: BackupFile.ProgramRow) -> SyncRecord {
        var r = row
        r.days = ordered(r.days, by: \.order)
        return SyncCoding.record(.program, r.id.uuidString, r)
    }

    /// 从「健康」读来的内容不离开设备：导入的训练不上传，心率、热量和体重也去掉
    static func make(_ row: BackupFile.WorkoutRow) -> SyncRecord? {
        guard row.source != "health" else { return nil }
        var r = row
        (r.averageHeartRate, r.calories) = (0, 0)
        if r.isBodyWeightFromHealth == true { r.bodyWeightKg = 0 }
        r.isBodyWeightFromHealth = nil
        r.entries = ordered(r.entries.map { var e = $0; e.sets = ordered(e.sets, by: \.order); return e }, by: \.order)
        return SyncCoding.record(.workout, r.id.uuidString, r)
    }

    /// 正在进行的训练，练到一半手机丢了还能在新手机上接着练。一组都没做的不用存
    static func draft(_ row: BackupFile.WorkoutRow) -> SyncRecord? {
        guard row.entries.contains(where: { $0.sets.contains(where: \.isCompleted) }) else { return nil }
        return make(row).map { SyncRecord(key: SyncKey(kind: .draft, id: $0.key.id), body: $0.body, hash: $0.hash) }
    }

    static func make(_ row: BackupFile.MetricRow) -> SyncRecord? { row.source == "health" ? nil : SyncCoding.record(.metric, row.id.uuidString, row) }

    /// foodID 已换成各设备通用的
    static func make(_ row: BackupFile.FoodLogRow) -> SyncRecord { SyncCoding.record(.foodLog, row.id.uuidString, row) }
    static func make(_ row: BackupFile.WaterRow) -> SyncRecord { SyncCoding.record(.water, row.id.uuidString, row) }
    static func make(_ row: BackupFile.FastingRow) -> SyncRecord { SyncCoding.record(.fasting, row.id.uuidString, row) }
    static func make(_ row: BackupFile.CycleRow) -> SyncRecord { SyncCoding.record(.cycle, row.id.uuidString, row) }
    static func make(_ row: BackupFile.PhotoRow, image: String) -> SyncRecord {
        var r = row
        r.image = Data()
        return SyncCoding.record(.photo, r.id.uuidString, r, image: image)
    }
    static func make(_ row: BackupFile.ClientRow) -> SyncRecord {
        var r = row
        r.packages.sort { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
        r.lessons.sort { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
        return SyncCoding.record(.client, r.id.uuidString, r)
    }
    static func make(preferences: [String: Data]) -> SyncRecord { SyncCoding.record(.prefs, "main", preferences) }

    /// 序号相同时数据库返回的先后不固定，再按内容排一次，免得每次都像是改过
    private static func ordered<R: Encodable>(_ rows: [R], by order: KeyPath<R, Int>) -> [R] {
        let sorted = rows.sorted { $0[keyPath: order] < $1[keyPath: order] }
        guard zip(sorted, sorted.dropFirst()).contains(where: { $0[keyPath: order] == $1[keyPath: order] }) else { return sorted }
        return sorted.map { ($0, SyncCoding.encode($0)) }
            .sorted { $0.0[keyPath: order] != $1.0[keyPath: order] ? $0.0[keyPath: order] < $1.0[keyPath: order] : $0.1.lexicographicallyPrecedes($1.1) }
            .map(\.0)
    }
}

/// 随账号同步的设置，范围和备份相同。值用属性列表存，类型不会丢
enum SyncPreferences {
    static func export(optional: Set<SyncKind>, from defaults: UserDefaults = .standard) -> [String: Data] {
        defaults.dictionaryRepresentation().filter { isIncluded($0.key) && isAllowed($0.key, optional) && !FirstRun.isGuessed($0.key, in: defaults) }
            .compactMapValues { try? PropertyListSerialization.data(fromPropertyList: [$0], format: .binary, options: 0) }
    }
    static func apply(_ values: [String: Data], to defaults: UserDefaults = .standard) {
        for (key, data) in values where isIncluded(key) {
            guard let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any], let value = list.first else { continue }
            defaults.set(value, forKey: key)
            if key == Pref.unit { FirstRun.unitIsKnown(in: defaults) }
        }
    }
    /// 以前算饮食目标时用的体重可能来自「健康」，不上传
    private static func isIncluded(_ key: String) -> Bool { BackupPreferences.isIncluded(key) && key != "dietGoalWeightKg" }
    /// 有没有开过经期不再上传；没同意上传学员时，连「是否开启」也不上传
    private static func isAllowed(_ key: String, _ optional: Set<SyncKind>) -> Bool {
        switch key {
        case "cycleEnabled": false
        case "coachEnabled", "coachLowLessons": optional.contains(.client)
        default: true
        }
    }
}
