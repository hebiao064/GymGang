#if DEBUG
import SwiftData
import SwiftUI

/// `-screen 名称` 直接打开某个页面，截图和界面测试用。
struct DebugScreen: View {
    let name: String
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil }, sort: \Workout.startedAt, order: .reverse) private var workouts: [Workout]
    @Query(sort: \Routine.order) private var routines: [Routine]
    @Query private var exercises: [Exercise]
    @Query(filter: #Predicate<Program> { $0.isActive }) private var programs: [Program]

    static let names = ["today", "stats", "reports", "exercise", "workoutDetail", "workoutEditor", "poster", "routine", "diet", "body", "cycle", "interval", "coach", "video", "profile", "musclemap",
                        "summary", "plates", "planDetail", "planBuilder", "planPreview", "planGuide", "program", "programDay", "onerm", "powerlifting", "water", "fasting", "dietTrends", "dietGoal", "foodPicker", "health", "photos", "bodyMetric", "settings", "voiceProvider", "backup", "coachStats", "account", "lostWorkout"]

    var body: some View {
        NavigationStack {
            switch name {
            case "today": TodayTrainingView()
            case "stats": StatsView()
            case "reports": ReportsView()
            case "exercise": if let e = exercises.first(where: { $0.seedKey == UserDefaults.standard.string(forKey: "key") ?? "bench_press" }) { ExerciseDetailView(exercise: e) }
            case "workoutDetail": if let w = workouts.first { WorkoutDetailView(workout: w) }
            case "workoutEditor": if let w = workouts.first { WorkoutEditorView(workout: w) }
            case "poster": if let w = workouts.first { SharePosterView(workout: w) }
            case "routine": if let r = routines.first { RoutineEditorView(routine: r) }
            case "diet": DietHomeView()
            case "body": BodyDataView()
            case "cycle": CycleView()
            case "interval": IntervalTimerView()
            case "coach": CoachHomeView()
            case "video": LiftVideoHomeView()
            case "profile": ProfileView()
            case "musclemap": MuscleMapView(primary: [.chest], secondary: [.triceps, .shoulders]).frame(height: 360)
            default: more
            }
        }
    }

    @ViewBuilder private var more: some View {
        Group {
            switch name {
            case "summary": if let w = workouts.first { WorkoutSummaryView(workout: w, finishDate: w.endedAt ?? .now) {} }
            case "plates": PlateCalculatorView(equipment: .barbell, weights: [60, 80, 100], initial: 100)
            case "planDetail": if let t = ProgramLibrary.template("strength_9") { PlanTemplateView(template: t) }
            case "planBuilder": PlanBuilderView()
            case "planPreview": PlanPreviewView(request: PlanRequest())
            case "planGuide": PlanGuideView()
            case "program": if let p = programs.first { ActiveProgramView(program: p) }
            case "programDay": if let d = programs.first?.sortedDays.first(where: { $0.status == .pending }) { ProgramDayView(day: d) }
            case "onerm": OneRepMaxView()
            case "powerlifting": PowerliftingView(data: StatsData())
            case "water": WaterView(day: Calendar.training.startOfDay(for: Date()))
            case "fasting": FastingView()
            case "dietTrends": DietTrendsView()
            case "dietGoal": DietGoalView()
            case "foodPicker": FoodPickerView(meal: Meal.defaults[1], day: Date())
            case "health": HealthSettingsView()
            case "photos": ProgressPhotosView()
            case "bodyMetric": BodyMetricDetailView(kind: .weight)
            case "settings": SettingsView()
            case "voiceProvider": VoiceProviderView()
            case "backup": BackupView()
            case "coachStats": CoachStatsView(client: nil)
            case "account": AccountView()
            case "lostWorkout":
                if let w = workouts.first {
                    ScrollView { LostWorkoutCard(lost: LostWorkout(id: "", row: .init(w, entries: []), sets: w.completedSets.count)).padding() }.background(Color(.systemGroupedBackground))
                }
            default: Text("未知页面：\(name)")
            }
        }
    }
}
#endif
