import Foundation

// 训练记录与 CSV 的互相转换，纯函数，不碰数据库。

struct CSVSet: Equatable, Sendable {
    var kind = SetKind.normal
    var weightKg: Double = 0
    var reps = 0
    var seconds = 0
    var meters: Double = 0
    var incline: Double = 0
    var rpe: Double = 0
}

struct CSVExercise: Equatable, Sendable {
    var name: String
    var note = ""
    /// 同一次训练里相同且非空的动作是一个超级组
    var superset = ""
    /// 只有自己导出的文件才带分类
    var muscle: Muscle?
    var equipment: Equipment?
    var mode: TrackingMode?
    var sets: [CSVSet] = []
}

struct CSVWorkout: Equatable, Sendable {
    var name: String
    var start: Date
    var end: Date
    var note = ""
    var exercises: [CSVExercise] = []

    var setCount: Int { exercises.reduce(0) { $0 + $1.sets.count } }
}

enum WorkoutCSV {
    enum Source: String {
        case own, strong, hevy
        var title: String {
            switch self {
            case .own: tr("本 App")
            case .strong: "Strong"
            case .hevy: "Hevy"
            }
        }
    }

    struct File: Equatable, Sendable {
        var source: Source
        var workouts: [CSVWorkout]
        /// 日期、数字读不出来或没有内容的行
        var skippedRows = 0
        /// 文件没写重量单位，按调用方给的单位换算
        var isUnitAssumed = false
    }

    enum ImportError: LocalizedError, Equatable {
        case unreadable, unknownFormat, noWorkouts
        var errorDescription: String? {
            switch self {
            case .unreadable: tr("文件不是文本，或编码无法识别。")
            case .unknownFormat: tr("没有找到需要的列。支持本 App、Strong 和 Hevy 导出的 CSV。")
            case .noWorkouts: tr("文件里没有可以导入的训练。")
            }
        }
    }

    // MARK: - 导出

    static func encode(_ workouts: [CSVWorkout], unit: WeightUnit, timeZone: TimeZone = .current) -> Data {
        // 两种语言的列名都要能再导入，对应 columns；时长一列英文必须叫 Seconds，叫 Duration 会被当成整次训练的时长
        let header = AppLanguage.current == .zh
            ? ["开始时间", "结束时间", "训练名称", "动作序号", "动作", "肌群", "器材", "记录方式", "超级组", "组序", "组类型", "重量(\(unit.label))", "次数", "时长(秒)", "距离(米)", "坡度", "RPE", "动作备注", "训练心得"]   // l10n: 列名
            : ["Start time", "End time", "Workout name", "Exercise order", "Exercise", "Muscle", "Equipment", "Tracking", "Superset", "Set order", "Set type", "Weight (\(unit.label))", "Reps", "Seconds", "Distance (m)", "Incline", "RPE", "Exercise notes", "Workout notes"]
        let time = formatter("yyyy-MM-dd HH:mm:ss", timeZone)
        var rows = [header]
        for w in workouts {
            let start = time.string(from: w.start), end = time.string(from: w.end)
            for (n, e) in w.exercises.enumerated() {
                for (i, s) in e.sets.enumerated() {
                    rows.append([start, end, w.name, "\(n + 1)", e.name, e.muscle?.title ?? "", e.equipment?.title ?? "", e.mode?.title ?? "", e.superset,
                                 "\(i + 1)", s.kind.title, number(unit.fromKg(s.weightKg)), "\(s.reps)", "\(s.seconds)", number(s.meters),
                                 number(s.incline), s.rpe > 0 ? number(s.rpe) : "", i == 0 ? e.note : "", n == 0 && i == 0 ? w.note : ""])
                }
            }
        }
        return CSVText.encode(rows)
    }

    private static func number(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...3)).grouping(.never).locale(Locale(identifier: "en_US")))
    }

    // MARK: - 导入

    private enum Column {
        case start, end, duration, title, note
        case exerciseIndex, exercise, exerciseNote, superset, muscle, equipment, mode
        case order, kind, weight, weightUnit, reps, seconds, distance, distanceUnit, incline, rpe
    }

    /// 去掉括号和单位后的列名
    private static let columns: [String: Column] = [
        "开始时间": .start, "结束时间": .end, "训练名称": .title, "动作序号": .exerciseIndex, "动作": .exercise, "肌群": .muscle, "器材": .equipment,   // l10n: 列名
        "记录方式": .mode, "超级组": .superset, "组序": .order, "组类型": .kind, "重量": .weight, "次数": .reps, "时长": .seconds, "距离": .distance,   // l10n: 列名
        "坡度": .incline, "rpe": .rpe, "动作备注": .exerciseNote, "训练心得": .note,   // l10n: 列名
        // 英文界面导出的
        "start time": .start, "end time": .end, "exercise order": .exerciseIndex, "exercise": .exercise, "muscle": .muscle, "equipment": .equipment, "tracking": .mode,
        "superset": .superset, "set type": .kind, "incline": .incline, "exercise notes": .exerciseNote,
        // Strong
        "date": .start, "workout name": .title, "duration": .duration, "workout duration": .duration, "exercise name": .exercise, "set order": .order,
        "weight": .weight, "weight unit": .weightUnit, "reps": .reps, "distance": .distance, "distance unit": .distanceUnit, "seconds": .seconds,
        "notes": .exerciseNote, "workout notes": .note,
        // Hevy
        "title": .title, "start_time": .start, "end_time": .end, "description": .note, "exercise_title": .exercise, "superset_id": .superset,
        "exercise_notes": .exerciseNote, "set_index": .order, "set_type": .kind, "duration_seconds": .seconds,
    ]

    /// "Weight (lbs)" → (weight, lbs)；"distance_km" → (distance, km)
    private static func column(_ header: String) -> (column: Column, unit: String)? {
        let name = header.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "\u{FF08}", with: "(").replacingOccurrences(of: "\u{FF09}", with: ")")
        if let c = columns[name] { return (c, "") }
        if let open = name.firstIndex(of: "(") {
            let base = name[..<open].trimmingCharacters(in: .whitespaces)
            return columns[base].map { ($0, name[open...].trimmingCharacters(in: CharacterSet(charactersIn: "() "))) }
        }
        for (prefix, column) in [("weight_", Column.weight), ("distance_", .distance)] where name.hasPrefix(prefix) {
            return (column, String(name.dropFirst(prefix.count)))
        }
        return nil
    }

    private static func weightUnit(_ text: String) -> WeightUnit? {
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "kg", "kgs", "公斤", "千克": .kg   // l10n: 单位写法
        case "lb", "lbs", "磅": .lb   // l10n: 单位写法
        case "斤", "jin": .jin   // l10n: 单位写法
        default: nil
        }
    }

    /// 一个单位等于多少米
    private static func metersPer(_ text: String) -> Double? {
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "m", "meter", "meters", "米": 1   // l10n: 单位写法
        case "km", "kilometers", "公里": 1000   // l10n: 单位写法
        case "mi", "mile", "miles", "英里": 1609.344   // l10n: 单位写法
        case "yd", "yards": 0.9144
        case "ft", "feet": 0.3048
        default: nil
        }
    }

    static func parse(_ data: Data, assuming unit: WeightUnit = .kg, timeZone: TimeZone = .current) throws -> File {
        guard let text = CSVText.decode(data) else { throw ImportError.unreadable }
        return try parse(text: text, assuming: unit, timeZone: timeZone)
    }

    static func parse(text: String, assuming unit: WeightUnit = .kg, timeZone: TimeZone = .current) throws -> File {
        let rows = CSVText.parse(text)
        var index: [Column: Int] = [:]
        var headerUnits: [Column: String] = [:]
        for (i, name) in (rows.first ?? []).enumerated() {
            guard let (column, unit) = column(name), index[column] == nil else { continue }
            index[column] = i
            headerUnits[column] = unit
        }
        guard index[.start] != nil, index[.exercise] != nil, index[.reps] != nil || index[.seconds] != nil else { throw ImportError.unknownFormat }

        let names = rows[0].joined(separator: ",").lowercased()
        // 英文界面导出时内置名称写的是英文，导入时换回中文原名
        let isEnglishExport = names.contains("exercise order")
        let source: Source = names.contains("exercise_title") ? .hevy : names.contains("动作") || isEnglishExport ? .own : .strong   // l10n: 列名
        let body = rows.dropFirst()
        func cell(_ row: [String], _ column: Column) -> String {
            guard let i = index[column], i < row.count else { return "" }
            return row[i].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let dates = parseDates(Set(body.flatMap { [cell($0, .start), cell($0, .end)] }), timeZone: timeZone)
        let fileUnit = weightUnit(headerUnits[.weight] ?? "")
        var file = File(source: source, workouts: [])
        var position: [String: Int] = [:]
        /// 每次训练最后一个动作的标识，用来判断是否换了动作
        var lastExercise: [Int: String] = [:]

        for row in body {
            let order = cell(row, .order).lowercased()
            // Strong 会把休息计时和备注也写成一行
            if order.contains("rest") || order.contains("note") { continue }
            let name = cell(row, .exercise)
            let rowUnit = weightUnit(cell(row, .weightUnit)) ?? fileUnit
            guard let start = dates[cell(row, .start)], !name.isEmpty,
                  let weight = parseNumber(cell(row, .weight)), let reps = parseNumber(cell(row, .reps)), let distance = parseNumber(cell(row, .distance)),
                  let seconds = parseDuration(cell(row, .seconds)), weight < 10_000, reps < 100_000, seconds < 864_000, distance < 1_000_000,
                  reps >= 0.5 || seconds >= 1 || distance > 0 else {
                file.skippedRows += 1
                continue
            }
            if weight > 0, rowUnit == nil { file.isUnitAssumed = true }
            let effectiveUnit = rowUnit ?? unit
            // 没写距离单位时，按公制或英制的常用单位；数字很大则一定是米
            let perUnit = metersPer(cell(row, .distanceUnit)) ?? metersPer(headerUnits[.distance] ?? "") ?? (distance >= 200 ? 1 : effectiveUnit == .lb ? 1609.344 : 1000)
            let rpe = parseNumber(cell(row, .rpe)) ?? 0
            let set = CSVSet(kind: kind(cell(row, .kind).isEmpty ? order : cell(row, .kind)), weightKg: effectiveUnit.toKg(weight), reps: Int(reps.rounded()),
                             seconds: Int(seconds.rounded()), meters: distance * perUnit, incline: parseNumber(cell(row, .incline)) ?? 0,
                             rpe: (6...10).contains(rpe) ? rpe : 0)

            let title = cell(row, .title)
            let key = "\(start.timeIntervalSince1970)|\(title)"
            let w: Int
            if let found = position[key] { w = found } else {
                let duration = parseDuration(cell(row, .duration)) ?? 0
                let end = dates[cell(row, .end)] ?? start.addingTimeInterval(duration)
                w = file.workouts.count
                position[key] = w
                file.workouts.append(CSVWorkout(name: title.isEmpty ? trKey("导入的训练") : isEnglishExport ? originalName(title) : title, start: start, end: max(start, end)))
            }
            if file.workouts[w].note.isEmpty { file.workouts[w].note = cell(row, .note) }

            let superset = cell(row, .superset)
            let exerciseID = "\(cell(row, .exerciseIndex))|\(name)|\(superset)"
            if lastExercise[w] != exerciseID {
                lastExercise[w] = exerciseID
                file.workouts[w].exercises.append(CSVExercise(
                    name: name, superset: superset, muscle: muscles[cell(row, .muscle).lowercased()],
                    equipment: equipments[cell(row, .equipment).lowercased()], mode: modes[cell(row, .mode).lowercased()]))
            }
            let e = file.workouts[w].exercises.count - 1
            let note = cell(row, .exerciseNote)
            if !note.isEmpty, !file.workouts[w].exercises[e].note.contains(note) {
                file.workouts[w].exercises[e].note += (file.workouts[w].exercises[e].note.isEmpty ? "" : "\n") + note
            }
            file.workouts[w].exercises[e].sets.append(set)
        }
        guard !file.workouts.isEmpty else { throw ImportError.noWorkouts }
        file.workouts.sort { $0.start < $1.start }
        return file
    }

    private static func kind(_ text: String) -> SetKind {
        switch text.lowercased() {
        case "w", "warmup", "warm up": .warmup
        case "d", "dropset", "drop set": .drop
        case "f", "failure": .failure
        default: kinds[text.lowercased()] ?? .normal
        }
    }

    // 文件可能是在另一种语言下导出的，两种写法都认
    private static let muscles = names(Muscle.allCases) { $0.title }
    private static let equipments = names(Equipment.allCases) { $0.title }
    private static let modes = names(TrackingMode.allCases) { $0.title }
    private static let kinds = names(SetKind.allCases) { $0.title }
    private static func names<T>(_ all: [T], _ title: (T) -> String) -> [String: T] {
        let pairs = AppLanguage.allCases.flatMap { language in AppLanguage.$scoped.withValue(language) { all.map { (title($0).lowercased(), $0) } } }
        return Dictionary(pairs, uniquingKeysWith: { a, _ in a })
    }

    /// 空白为 0；负数和非数字返回 nil。"1,234.5" 里的逗号是千分位，"62,5" 里的是小数点。
    static func parseNumber(_ text: String) -> Double? {
        if text.isEmpty { return 0 }
        let s = text.contains(".") ? text.replacingOccurrences(of: ",", with: "") : text.replacingOccurrences(of: ",", with: ".")
        guard let v = Double(s), v.isFinite, v >= 0 else { return nil }
        return v
    }

    /// 秒数。支持 "1h 15m"、"45min"、"1:15:00"、"90"
    static func parseDuration(_ text: String) -> Double? {
        if let v = parseNumber(text) { return v }
        if text.contains(":") {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Double($0) }
            guard (2...3).contains(parts.count), !parts.contains(where: { $0 == nil || $0! < 0 }) else { return nil }
            return parts.reduce(0) { $0 * 60 + $1! }
        }
        var total = 0.0, digits = "", unit = ""
        func flush() -> Bool {
            guard !digits.isEmpty else { return unit.isEmpty }
            guard let v = Double(digits), let scale = ["h": 3600.0, "m": 60, "s": 1][unit.prefix(1)] else { return false }
            total += v * scale
            (digits, unit) = ("", "")
            return true
        }
        for c in text.lowercased() where !c.isWhitespace {
            if c.isNumber || c == "." {
                if !unit.isEmpty, !flush() { return nil }
                digits.append(c)
            } else { unit.append(c) }
        }
        return flush() ? total : nil
    }

    // MARK: 日期

    /// 常见写法。3/4/2024 这类有歧义，先当成月在前，整个文件里有对不上的再当成日在前。
    private static let dateFormats: [String] = {
        let times = [" HH:mm:ss", " HH:mm", " h:mm:ss a", " h:mm a", ""]
        let days = ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy\u{5E74}M\u{6708}d\u{65E5}", "d MMM yyyy,", "MMM d, yyyy,", "d MMM yyyy", "MMM d, yyyy", "yyyy.MM.dd", "M/d/yyyy", "d/M/yyyy", "d.M.yyyy", "M/d/yy", "d/M/yy"]
        return ["yyyy-MM-dd'T'HH:mm:ssZZZZZ", "yyyy-MM-dd'T'HH:mm:ss.SSSZZZZZ", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss Z"] + days.flatMap { d in times.map { d + $0 } }
    }()

    private static func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = timeZone
        f.dateFormat = format
        return f
    }

    /// 优先用能读懂全部日期的同一种格式，读不全时逐个尝试
    static func parseDates(_ texts: Set<String>, timeZone: TimeZone = .current) -> [String: Date] {
        let inputs = texts.filter { !$0.isEmpty }.map { text in
            // 系统新版时间格式里用的是窄空格
            (text, text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " "))
        }
        let formatters = dateFormats.map { formatter($0, timeZone) }
        func read(_ f: DateFormatter, _ text: String) -> Date? {
            guard let d = f.date(from: text), d > Date(timeIntervalSince1970: 0), d < Date(timeIntervalSince1970: 4_102_444_800) else { return nil }
            return d
        }
        var result: [String: Date] = [:]
        for f in formatters {
            var current: [String: Date] = [:]
            for (raw, text) in inputs {
                guard let d = read(f, text) else { break }
                current[raw] = d
            }
            if current.count == inputs.count { return current }
        }
        for (raw, text) in inputs { result[raw] = formatters.lazy.compactMap { read($0, text) }.first }
        return result
    }
}
