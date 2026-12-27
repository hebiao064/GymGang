#if DEBUG
import Foundation
import SwiftData

extension DemoData {
    /// 启用「推拉腿三练」，前两周对应最近 6 次训练，今天正好是推日
    static func fillPlans(_ context: ModelContext) throws {
        guard let template = ProgramLibrary.template("ppl_3") else { return }
        var recent = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        recent.fetchLimit = 6
        let workouts = try context.fetch(recent).reversed()
        let cal = Calendar.training
        let today = cal.startOfDay(for: Date())
        let start = workouts.first.map { cal.startOfDay(for: $0.startedAt) } ?? today
        let program = ProgramService.activate(template.draft, start: start, weekdays: Set(1...7), autoPostpone: true, in: context)
        let days = program.sortedDays
        for (day, workout) in zip(days, workouts) {
            day.status = .done
            day.workoutID = workout.id
            day.date = cal.startOfDay(for: workout.startedAt)
            workout.programDayID = day.id
        }
        // 剩下的从今天起隔天一次
        for (i, day) in days.dropFirst(workouts.count).enumerated() { day.date = PlanSchedule.shift(today, days: i * 2) }

        let home = Routine(name: "居家哑铃")
        home.folder = "在家练"
        home.order = RoutineService.nextOrder(in: context)
        context.insert(home)
        let byKey = context.exercisesByKey()
        for plan in [PlannedExercise("db_bench", 4, 10), .init("db_row", 4, 10), .init("goblet_squat", 3, 15), .init("plank", sets: Array(repeating: PlannedSet(reps: 0, durationSeconds: 45), count: 3), rest: 45)] {
            if let exercise = byKey[plan.exerciseKey] { RoutineService.add(exercise, plan, to: home, in: context) }
        }
        try context.save()
    }
}
#endif
