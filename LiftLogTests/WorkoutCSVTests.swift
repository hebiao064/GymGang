import SwiftData
import XCTest
@testable import LiftLog

final class WorkoutCSVTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private func date(_ text: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utc
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: text)!
    }

    // MARK: 文本格式

    func testParseQuotesCommasAndNewlines() {
        let text = "a,b,c\r\n\"1,5\",\"他说\"\"好\"\"\",\"第一行\n第二行\"\r\n\r\n,,x\n最后,一行,没有换行"
        XCTAssertEqual(CSVText.parse(text), [["a", "b", "c"], ["1,5", "他说\"好\"", "第一行\n第二行"], ["", "", "x"], ["最后", "一行", "没有换行"]])
    }

    func testFieldEscapingRoundTrip() {
        let rows = [["普通", "有,逗号", "有\"引号\"", "换\n行", "回\r\n车", " 空格 ", "", "=1+1"], ["a", "", "", "", "", "", "", ""]]
        let data = CSVText.encode(rows)
        XCTAssertEqual(Array(data.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(CSVText.parse(CSVText.decode(data)!), rows)
        XCTAssertEqual(CSVText.field("普通"), "普通")
        XCTAssertEqual(CSVText.field("a\"b"), "\"a\"\"b\"")
    }

    func testUnclosedQuoteKeepsText() {
        XCTAssertEqual(CSVText.parse("a,b\n\"没有闭合,x"), [["a", "b"], ["没有闭合,x"]])
        XCTAssertEqual(CSVText.parse(""), [])
    }

    func testDelimiterDetection() {
        XCTAssertEqual(CSVText.delimiter(of: "Date;Workout Name;Notes\n1,2,3,4,5"), ";")
        XCTAssertEqual(CSVText.delimiter(of: "\"a;b;c;d\",b,c\n"), ",")
        XCTAssertEqual(CSVText.delimiter(of: "a\tb\tc"), "\t")
        XCTAssertEqual(CSVText.delimiter(of: "单列"), ",")
    }

    func testDecodeEncodings() throws {
        let gbk = Data([0xB6, 0xAF, 0xD7, 0xF7])   // GBK 的「动作」
        XCTAssertEqual(CSVText.decode(gbk), "动作")
        XCTAssertEqual(CSVText.decode(try XCTUnwrap("动作".data(using: .utf16))), "动作")
        XCTAssertEqual(CSVText.decode(Data("动作".utf8)), "动作")
    }

    // MARK: 数字、时长、日期

    func testNumbersAndDurations() {
        XCTAssertEqual(WorkoutCSV.parseNumber("1,234.5"), 1234.5)
        XCTAssertEqual(WorkoutCSV.parseNumber("62,5"), 62.5)
        XCTAssertEqual(WorkoutCSV.parseNumber(""), 0)
        XCTAssertNil(WorkoutCSV.parseNumber("-3"))
        XCTAssertNil(WorkoutCSV.parseNumber("abc"))
        XCTAssertNil(WorkoutCSV.parseNumber("nan"))
        XCTAssertEqual(WorkoutCSV.parseDuration("1h 15m"), 4500)
        XCTAssertEqual(WorkoutCSV.parseDuration("45min"), 2700)
        XCTAssertEqual(WorkoutCSV.parseDuration("1:02:03"), 3723)
        XCTAssertEqual(WorkoutCSV.parseDuration("1:30"), 90)
        XCTAssertEqual(WorkoutCSV.parseDuration("90"), 90)
        XCTAssertNil(WorkoutCSV.parseDuration("很久"))
        XCTAssertNil(WorkoutCSV.parseDuration("5x"))
    }

    func testDateFormats() {
        let expected = date("2024-03-28 17:29:00")
        for text in ["2024-03-28 17:29:00", "2024-03-28 17:29", "2024/3/28 17:29", "28 Mar 2024, 17:29", "Mar 28, 2024, 5:29 PM", "Mar 28, 2024, 5:29\u{202F}PM",
                     "2024-03-28T17:29:00Z", "2024-03-29T01:29:00+08:00", "2024年3月28日 17:29", "3/28/2024 17:29", "28/3/2024 17:29", "3/28/24 5:29 PM"] {
            XCTAssertEqual(WorkoutCSV.parseDates([text], timeZone: utc)[text], expected, text)
        }
        XCTAssertEqual(WorkoutCSV.parseDates(["2024-03-28"], timeZone: utc)["2024-03-28"], date("2024-03-28 00:00:00"))
        XCTAssertTrue(WorkoutCSV.parseDates(["昨天", ""], timeZone: utc).isEmpty)
    }

    func testAmbiguousDatesAreResolvedByWholeFile() {
        // 第二个日期只可能是日在前，第一个也要按同样的写法理解
        let r = WorkoutCSV.parseDates(["03/04/2024 10:00", "28/04/2024 10:00"], timeZone: utc)
        XCTAssertEqual(r["03/04/2024 10:00"], date("2024-04-03 10:00:00"))
        XCTAssertEqual(WorkoutCSV.parseDates(["03/04/2024 10:00"], timeZone: utc)["03/04/2024 10:00"], date("2024-03-04 10:00:00"))
        // 混进一个坏日期时，其他的照样能读
        XCTAssertEqual(WorkoutCSV.parseDates(["2024-03-28 17:29:00", "??"], timeZone: utc), ["2024-03-28 17:29:00": date("2024-03-28 17:29:00")])
    }

    // MARK: 自己的格式

    func testOwnFormatRoundTrip() throws {
        let workout = CSVWorkout(name: "推日, \"重\"", start: date("2026-12-01 18:30:05"), end: date("2026-12-01 19:40:00"), note: "状态不错\n下次加重", exercises: [
            CSVExercise(name: "杠铃卧推", note: "握距,宽一点", superset: "A", muscle: .chest, equipment: .barbell, mode: .weightReps, sets: [
                CSVSet(kind: .warmup, weightKg: 40, reps: 10), CSVSet(weightKg: 82.5, reps: 8, rpe: 8.5), CSVSet(kind: .drop, weightKg: 60, reps: 12)]),
            CSVExercise(name: "平板支撑", superset: "A", muscle: .core, equipment: .bodyweight, mode: .duration, sets: [CSVSet(seconds: 90)]),
            // 同一个动作练了两遍，不能并到一起
            CSVExercise(name: "平板支撑", muscle: .core, equipment: .bodyweight, mode: .duration, sets: [CSVSet(seconds: 60)]),
            CSVExercise(name: "跑步机跑步", muscle: .cardio, equipment: .cardioMachine, mode: .cardio, sets: [CSVSet(seconds: 1200, meters: 3210.5, incline: 1.5)]),
        ])
        for unit in WeightUnit.allCases {
            let file = try WorkoutCSV.parse(WorkoutCSV.encode([workout], unit: unit, timeZone: utc), timeZone: utc)
            XCTAssertEqual(file.source, .own)
            XCTAssertEqual(file.skippedRows, 0)
            XCTAssertFalse(file.isUnitAssumed)
            var parsed = try XCTUnwrap(file.workouts.first)
            XCTAssertEqual(file.workouts.count, 1)
            for (e, exercise) in parsed.exercises.enumerated() {
                for (s, set) in exercise.sets.enumerated() {
                    // 磅换算会有不到 1 克的误差
                    XCTAssertEqual(set.weightKg, workout.exercises[e].sets[s].weightKg, accuracy: 0.001)
                    parsed.exercises[e].sets[s].weightKg = workout.exercises[e].sets[s].weightKg
                }
            }
            XCTAssertEqual(parsed, workout)
        }
    }

    func testOwnFormatAfterExcelResave() throws {
        // Excel 会改日期写法、去掉秒，还可能调整列的顺序
        let text = "动作,开始时间,训练名称,重量(kg),次数,组类型\n杠铃卧推,2026/12/1 18:30,推日,80,8,正式组\n杠铃卧推,2026/12/1 18:30,推日,80,7,力竭组\n"
        let file = try WorkoutCSV.parse(text: text, timeZone: utc)
        XCTAssertEqual(file.workouts.first?.start, date("2026-12-01 18:30:00"))
        XCTAssertEqual(file.workouts.first?.end, file.workouts.first?.start)
        XCTAssertEqual(file.workouts.first?.exercises.first?.sets.map(\.kind), [.normal, .failure])
    }

    // MARK: Strong

    func testStrongFormat() throws {
        let text = """
        Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
        2023-03-01 18:05:33,"Push, Heavy",1h 5m,"Bench Press (Barbell)",W,45.0,10,0,0.0,"paused",Good,
        2023-03-01 18:05:33,"Push, Heavy",1h 5m,"Bench Press (Barbell)",1,135.0,8,0,0.0,"",Good,8.5
        2023-03-01 18:05:33,"Push, Heavy",1h 5m,"Bench Press (Barbell)",Rest Timer,,,,90.0,"",Good,
        2023-03-01 18:05:33,"Push, Heavy",1h 5m,"Running (Treadmill)",1,0,0,2,600.0,"",Good,
        2023-03-03 08:00:00,Pull,45m,"Pull Up",1,0,12,0,0,"","",
        2023-03-03 08:00:00,Pull,45m,"Pull Up",2,0,0,0,0,"","",
        """
        let lb = try WorkoutCSV.parse(text: text, assuming: .lb, timeZone: utc)
        XCTAssertEqual(lb.source, .strong)
        XCTAssertTrue(lb.isUnitAssumed)
        XCTAssertEqual(lb.workouts.count, 2)
        XCTAssertEqual(lb.skippedRows, 1)   // 全是 0 的一组；休息计时不算
        let push = lb.workouts[0]
        XCTAssertEqual(push.name, "Push, Heavy")
        XCTAssertEqual(push.note, "Good")
        XCTAssertEqual(push.end.timeIntervalSince(push.start), 3900)
        XCTAssertEqual(push.exercises.map(\.name), ["Bench Press (Barbell)", "Running (Treadmill)"])
        XCTAssertEqual(push.exercises[0].note, "paused")
        XCTAssertEqual(push.exercises[0].sets.map(\.kind), [.warmup, .normal])
        XCTAssertEqual(push.exercises[0].sets[1].weightKg, 61.235, accuracy: 0.001)
        XCTAssertEqual(push.exercises[0].sets[1].rpe, 8.5)
        XCTAssertEqual(push.exercises[1].sets[0].meters, 3218.688, accuracy: 0.001)

        let kg = try WorkoutCSV.parse(text: text, assuming: .kg, timeZone: utc)
        XCTAssertEqual(kg.workouts[0].exercises[0].sets[1].weightKg, 135)
        XCTAssertEqual(kg.workouts[0].exercises[1].sets[0].meters, 2000)
    }

    func testStrongAndroidFormatWithUnitsInHeader() throws {
        let text = """
        Workout #;Date;Workout Name;Duration (sec);Exercise Name;Set Order;Weight (lbs);Reps;RPE;Distance (meters);Seconds;Notes;Workout Notes
        1;2024-01-05 07:00:00;Morning;3600;Squat (Barbell);1;225,5;5;;0;0;;
        1;2024-01-05 07:00:00;Morning;3600;Squat (Barbell);D;185;8;;0;0;;
        """
        let file = try WorkoutCSV.parse(text: text, assuming: .kg, timeZone: utc)
        XCTAssertFalse(file.isUnitAssumed)
        let sets = try XCTUnwrap(file.workouts.first?.exercises.first?.sets)
        XCTAssertEqual(sets[0].weightKg, 225.5 / 2.2046226218, accuracy: 0.0001)
        XCTAssertEqual(sets[1].kind, .drop)
        XCTAssertEqual(file.workouts[0].end.timeIntervalSince(file.workouts[0].start), 3600)
    }

    // MARK: Hevy

    func testHevyFormat() throws {
        let text = """
        "title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_kg","reps","distance_km","duration_seconds","rpe"
        "Leg Day","28 Mar 2024, 17:29","28 Mar 2024, 18:40","","Squat (Barbell)","","深度
        要够","0","warmup","60","10","","",""
        "Leg Day","28 Mar 2024, 17:29","28 Mar 2024, 18:40","","Squat (Barbell)","","深度
        要够","1","normal","100","5","","","9"
        "Leg Day","28 Mar 2024, 17:29","28 Mar 2024, 18:40","","Leg Extension (Machine)","0","","0","dropset","40","12","","",""
        "Leg Day","28 Mar 2024, 17:29","28 Mar 2024, 18:40","","Running","","","0","normal","","","1.5","540",""
        """
        let file = try WorkoutCSV.parse(text: text, timeZone: utc)
        XCTAssertEqual(file.source, .hevy)
        XCTAssertFalse(file.isUnitAssumed)
        let w = try XCTUnwrap(file.workouts.first)
        XCTAssertEqual(w.start, date("2024-03-28 17:29:00"))
        XCTAssertEqual(w.end, date("2024-03-28 18:40:00"))
        XCTAssertEqual(w.exercises.count, 3)
        XCTAssertEqual(w.exercises[0].note, "深度\n要够")
        XCTAssertEqual(w.exercises[0].sets, [CSVSet(kind: .warmup, weightKg: 60, reps: 10), CSVSet(weightKg: 100, reps: 5, rpe: 9)])
        XCTAssertEqual(w.exercises[1].superset, "0")
        XCTAssertEqual(w.exercises[2].sets, [CSVSet(seconds: 540, meters: 1500)])
    }

    func testBadFiles() {
        XCTAssertThrowsError(try WorkoutCSV.parse(text: "姓名,年龄\n张三,3")) { XCTAssertEqual($0 as? WorkoutCSV.ImportError, .unknownFormat) }
        XCTAssertThrowsError(try WorkoutCSV.parse(text: "")) { XCTAssertEqual($0 as? WorkoutCSV.ImportError, .unknownFormat) }
        XCTAssertThrowsError(try WorkoutCSV.parse(text: "开始时间,动作,次数\n昨天,卧推,8")) { XCTAssertEqual($0 as? WorkoutCSV.ImportError, .noWorkouts) }
    }

    /// 离谱的距离整行跳过，否则换算后可能变成无穷大
    func testAbsurdDistanceIsSkipped() throws {
        let text = "Date,Exercise Name,Set Order,Weight,Reps,Distance,Seconds\n2024-01-02 08:00:00,Running,1,0,0,1e308,600\n2024-01-02 08:00:00,Running,2,0,0,5000,1500\n"
        let file = try WorkoutCSV.parse(text: text, timeZone: utc)
        XCTAssertEqual(file.skippedRows, 1)
        XCTAssertEqual(file.workouts.first?.exercises.first?.sets, [CSVSet(seconds: 1500, meters: 5000)])
    }

    // MARK: 动作名

    func testExerciseNameMatching() {
        for (name, key) in ["Bench Press (Barbell)": "bench_press", "barbell bench press": "bench_press", "Pull-Ups": "pull_up", "Pullup": "pull_up", "Pull Up (Assisted)": "assisted_pull_up",
                            "Lat Pulldown (Cable)": "lat_pulldown", "Bicep Curl (Dumbbell)": "db_curl", "Biceps Curl (Dumbbell)": "db_curl", "Crunches": "crunch",
                            "Triceps Extension (Cable)": "overhead_cable_extension"] {
            XCTAssertEqual(ImportedExerciseNames.seedKey(for: name), key, name)
        }
        XCTAssertNil(ImportedExerciseNames.seedKey(for: "My Special Move"))
        let known = Set(ExerciseCatalog.items.map(\.key))
        XCTAssertEqual(ImportedExerciseNames.allSeedKeys.subtracting(known), [])
    }

    func testGuessForUnknownExercise() {
        let curl = ImportedExerciseNames.guess("Zottman Curl (Dumbbell)")
        XCTAssertEqual(curl.muscle, .biceps)
        XCTAssertEqual(curl.equipment, .dumbbell)
        XCTAssertEqual(ImportedExerciseNames.guess("Leg Curl Standing (Machine)").muscle, .legs)
        XCTAssertEqual(ImportedExerciseNames.guess("自创动作").muscle, .fullBody)
        XCTAssertEqual(ImportedExerciseNames.guessMode([CSVSet(seconds: 30)], muscle: .core, equipment: .other), .duration)
        XCTAssertEqual(ImportedExerciseNames.guessMode([CSVSet(seconds: 30, meters: 100)], muscle: .fullBody, equipment: .other), .cardio)
        XCTAssertEqual(ImportedExerciseNames.guessMode([CSVSet(reps: 10)], muscle: .core, equipment: .bodyweight), .bodyweight)
        XCTAssertEqual(ImportedExerciseNames.guessMode([CSVSet(weightKg: 10, reps: 10)], muscle: .core, equipment: .other), .weightReps)
    }
}

@MainActor
final class WorkoutCSVStoreTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
    }

    private func sample(_ start: Date) -> CSVWorkout {
        CSVWorkout(name: "导入", start: start, end: start.addingTimeInterval(3600), exercises: [
            CSVExercise(name: "Bench Press (Barbell)", superset: "0", sets: [CSVSet(weightKg: 80, reps: 8), CSVSet(weightKg: 80, reps: 7)]),
            CSVExercise(name: "Zottman Curl (Dumbbell)", superset: "0", sets: [CSVSet(weightKg: 12, reps: 10)]),
        ])
    }

    func testImportMatchesCreatesAndSkipsDuplicates() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_005)
        let file = WorkoutCSV.File(source: .hevy, workouts: [sample(start), sample(start.addingTimeInterval(86400))])
        let before = try context.fetchCount(FetchDescriptor<Exercise>())
        let preview = try WorkoutCSVStore.preview(file, in: context)
        XCTAssertEqual(preview.new.count, 2)
        XCTAssertEqual(preview.matches.map(\.name), ["Zottman Curl (Dumbbell)", "Bench Press (Barbell)"])
        XCTAssertNil(preview.matches[0].exerciseID)
        XCTAssertEqual(preview.matches[1].exerciseName, "杠铃卧推")

        let work = ModelContext(container)
        XCTAssertEqual(try WorkoutCSVStore.insert(preview.new, matches: preview.matches, in: work), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Exercise>()), before + 1)
        let saved = try ModelContext(container).fetch(FetchDescriptor<Workout>(sortBy: [SortDescriptor(\.startedAt)]))
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved[0].sortedEntries.count, 2)
        XCTAssertEqual(saved[0].volumeKg, 80 * 15 + 120)
        XCTAssertEqual(saved[0].sortedEntries[0].exercise?.seedKey, "bench_press")
        XCTAssertFalse(saved[0].sortedEntries[0].supersetID.isEmpty)
        XCTAssertEqual(saved[0].sortedEntries[0].supersetID, saved[0].sortedEntries[1].supersetID)
        XCTAssertNotEqual(saved[0].sortedEntries[0].supersetID, saved[1].sortedEntries[0].supersetID)

        // 再导入一次：全部重复；Hevy 不带秒，同一分钟也算重复
        var again = file
        again.workouts[0].start = Date(timeIntervalSince1970: 1_699_999_980)
        let second = try WorkoutCSVStore.preview(again, in: ModelContext(container))
        XCTAssertEqual(second.duplicates, 2)
        XCTAssertTrue(second.new.isEmpty)
        XCTAssertTrue(second.matches.isEmpty)
    }

    func testExportThenImportIntoEmptyDatabase() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let preview = try WorkoutCSVStore.preview(.init(source: .hevy, workouts: [sample(start)]), in: context)
        try WorkoutCSVStore.insert(preview.new, matches: preview.matches, in: ModelContext(container))
        let exported = try WorkoutCSVStore.workouts(in: ModelContext(container))
        XCTAssertEqual(exported.first?.exercises.map(\.superset), ["A", "A"])
        let parsed = try WorkoutCSV.parse(WorkoutCSV.encode(exported, unit: .kg))
        XCTAssertEqual(parsed.workouts, exported)
        XCTAssertEqual(parsed.workouts.first?.exercises.last?.equipment, .dumbbell)
    }
}
