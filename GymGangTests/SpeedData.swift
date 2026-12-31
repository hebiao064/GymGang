import SwiftData
import XCTest
@testable import GymGang

/// 不是测试：给 Tools/Speed/speed.py 造一份像练了三年的资料。平时跳过，脚本给了 SPEED_DATA（放哪里）才做
@MainActor
final class SpeedData: XCTestCase {
    /// 每次造出来的数字都一样
    private struct Dice: RandomNumberGenerator {
        var state: UInt64 = 88172645463325252
        mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state }
        mutating func roll(_ sides: Int) -> Int { Int(next() % UInt64(sides)) }
    }

    func testMake() throws {
        guard let folder = ProcessInfo.processInfo.environment["SPEED_DATA"] else { throw XCTSkip("只给 Tools/Speed/speed.py 用") }
        let container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(schema: AppSchema.schema, url: URL(filePath: folder).appending(path: "default.store"), cloudKitDatabase: .none))
        try Self.fill(container.mainContext)
        try container.mainContext.save()
    }

    /// 520 场训练、30 个模板、练到一半的 12 周计划（今天是「腿日」）、200 次身体数据
    static func fill(_ context: ModelContext) throws {
        try Seed.run(context)
        var dice = Dice()
        for i in 0..<8 { context.insert(Exercise(name: "自建动作 \(i + 1)", muscle: [.chest, .back, .legs, .shoulders][i % 4], equipment: .machine)) }
        let byKey = context.exercisesByKey(), all = byKey.values.filter { $0.mode == .weightReps }.sorted { $0.name < $1.name }
        let names = ["推日", "拉日", "腿日"], days = [
            ["bench_press", "incline_db_bench", "db_shoulder_press", "lateral_raise", "triceps_pushdown", "face_pull"],
            ["pull_up", "barbell_row", "seated_row", "face_pull", "barbell_curl", "lateral_raise"],
            ["squat", "romanian_deadlift", "leg_press", "leg_curl", "calf_raise", "barbell_row"],
        ].map { $0.compactMap { byKey[$0] } }
        XCTAssert(days.allSatisfy { $0.count == 6 }, "动作的编号改了")

        for n in 0..<30 {
            let routine = Routine(name: n < 3 ? names[n] : "模板 \(n + 1)")
            routine.order = n
            context.insert(routine)
            for i in 0..<6 {
                let exercise = n < 3 ? days[n][i] : all[dice.roll(all.count)]
                let sets = (0..<4).map { PlannedSet(reps: 8 + $0 % 3, weightKg: exercise.mode == .bodyweight ? 0 : 40 + Double($0) * 2.5) }
                RoutineService.add(exercise, PlannedExercise(exercise.refKey, sets: sets, rest: 90), to: routine, in: context)
            }
        }

        let today = Calendar.training.startOfDay(for: Date()), program = Program(name: "力量计划", startDate: today.addingTimeInterval(-40 * 86400), weeks: 12)
        context.insert(program)
        for i in 0..<48 {
            let date = Calendar.training.startOfDay(for: today.addingTimeInterval(Double(i - 23) * 1.75 * 86400))
            let day = ProgramDay(order: i, week: i / 4 + 1, title: names[i % 3], date: date, items: days[i % 3].map { PlannedExercise($0.refKey, 4, 8) })
            if i < 23 { day.status = .done }
            context.insert(day)
            day.program = program
        }
        for i in 0..<200 { context.insert(BodyMetric(date: today.addingTimeInterval(-Double(i) * 6 * 86400), kind: i % 4 == 3 ? .waist : .weight, value: 78 + Double(dice.roll(30)) / 10)) }

        for n in 0..<520 {
            let start = today.addingTimeInterval(-Double(520 - n) * 2.25 * 86400 + 19 * 3600), workout = Workout(name: names[n % 3], startedAt: start)
            context.insert(workout)
            for (i, exercise) in days[n % 3].enumerated() {
                let entry = WorkoutEntry(order: i, exercise: exercise, restSeconds: 90)
                context.insert(entry)
                entry.workout = workout
                for k in 0..<4 {
                    let set = SetEntry(order: k, weightKg: exercise.mode == .bodyweight ? 0 : 40 + Double(n / 12) * 1.25 + Double(k) * 2.5, reps: 6 + dice.roll(6))
                    (set.isCompleted, set.completedAt) = (true, start.addingTimeInterval(Double(i * 5 + k) * 150))
                    context.insert(set)
                    set.entry = entry
                }
            }
            workout.endedAt = start.addingTimeInterval(4200)
            if n % 100 == 99 { try context.save() }
        }
    }
}
