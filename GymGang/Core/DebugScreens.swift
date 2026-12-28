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
                        "summary", "plates", "planDetail", "planBuilder", "planPreview", "planGuide", "program", "programDay", "onerm", "powerlifting", "water", "fasting", "dietTrends", "dietGoal", "foodPicker", "health", "photos", "bodyMetric", "settings", "voiceProvider", "backup", "coachStats", "account", "lostWorkout",
                        "voice", "friends", "notices", "person", "permissions", "compose", "momentSettings", "wechat"]

    var body: some View {
        Group { if name == "profile" { ProfileView() } else { stack } }.tint(Color.link)
    }
    private var stack: some View {
        NavigationStack {
            switch name {
            case "today": TrainingHomeView()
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
            case "musclemap": MuscleMapView(primary: [.chest], secondary: [.triceps, .shoulders]).frame(height: 360)
            default: more
            }
        }
    }

    @ViewBuilder private var more: some View {
        Group {
            switch name {
            case "summary": if let w = workouts.first { WorkoutSummaryView(workout: w) {} }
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
                    ScrollView { LostWorkoutCard(lost: LostWorkout(id: "", row: .init(w, entries: []), sets: w.completedSets.count)).padding() }.background(Color.page)
                }
            case "voice": VoiceSettingsView()
            case "friends", "notices", "person", "permissions", "compose", "momentSettings", "wechat": DebugMoments(name: name, workout: workouts.first)
            default: Text("未知页面：\(name)")
            }
        }
    }
}

/// 朋友圈的页面要先登录：`-devLogin 名字 -server 地址`。`person`、`permissions` 打开第一个朋友。
private struct DebugMoments: View {
    let name: String
    let workout: Workout?
    @Environment(\.modelContext) private var context
    @State private var friend: MomentPerson?

    var body: some View {
        if MomentStore.shared.isSignedIn {
            switch name {
            case "friends": FriendsView()
            case "notices": MomentNoticesView { _ in }
            case "momentSettings": MomentSettingsView()
            case "compose":
                if let workout { MomentComposeView(compose: compose(workout)) }
            case "wechat":
                if let workout { WeChatShareView(place: .timeline, card: MomentCard(workout, until: Date()), date: workout.startedAt, publicPostID: nil) }
            default:
                if let friend {
                    if name == "person" { MomentPersonView(person: friend) { _ in } } else { MomentPermissionsView(person: friend) }
                } else { ProgressView().task { friend = await FriendsCache.load().first?.person } }
            }
        } else { ProgressView().task { if UserDefaults.standard.string(forKey: "devLogin") != nil { AccountStore.shared.start(context.container) } } }
    }
    private func compose(_ workout: Workout) -> MomentCompose {
        var compose = MomentCompose()
        compose.card = MomentCard(workout, until: Date())
        return compose
    }
}
#endif
