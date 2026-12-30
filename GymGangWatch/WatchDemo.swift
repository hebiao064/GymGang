#if DEBUG
import Foundation

/// 仅供开发预览：启动参数 `-demo YES [-screen workout|warmup|rest|pair|fix|finish|phone|interval] [-pounds YES] [-guide YES|skipped] [-share public|friends] [-offline YES|other]`，不读写本地文件，也不连接手机。
@MainActor
enum WatchDemo {
    nonisolated static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "demo") }

    static var guide: CrownGuide {
        switch UserDefaults.standard.string(forKey: "guide") {
        case "YES": return CrownGuide()
        case "skipped":
            var guide = CrownGuide()
            for i in 0...CrownGuide.setLimit { guide.appear(on: "\(i)") }
            return guide
        default: return .finished
        }
    }

    static func fill(_ model: WatchModel) {
        let work = { (kg: Double, reps: Int) in WatchValues(weightKg: kg, reps: reps) }
        let pounds = UserDefaults.standard.bool(forKey: "pounds")
        var library = WatchLibrary()
        library.unit = pounds ? "lb" : "kg"
        library.bodyWeightKg = 72
        library.exercises = [
            WatchExercise(key: "bench_press", name: "杠铃卧推", mode: "weightReps", muscle: "胸", rest: 150, last: pounds ? [135, 145, 145].map { work($0 / 2.2046226218, 8) } : [work(60, 8), work(62.5, 8), work(62.5, 7)], bar: 20),
            WatchExercise(key: "lateral_raise", name: "哑铃侧平举", mode: "weightReps", muscle: "肩", rest: 60, last: [work(8, 15)]),
            WatchExercise(key: "face_pull", name: "绳索面拉", mode: "weightReps", muscle: "肩", rest: 60, last: [work(20, 15)]),
            WatchExercise(key: "plank", name: "平板支撑", mode: "duration", muscle: "核心", rest: 60, last: [WatchValues(seconds: 60)]),
            WatchExercise(key: "treadmill", name: "跑步机", mode: "cardio", muscle: "有氧", rest: 0, last: [WatchValues(seconds: 1200, meters: 3200)]),
        ]
        library.share = UserDefaults.standard.string(forKey: "share").map { WatchShare(scope: $0, account: "") }
        library.recentKeys = ["bench_press", "plank"]
        let today = WatchWire.calendar.startOfDay(for: Date())
        let items = [
            WatchPlan.Item(key: "bench_press", sets: [WatchValues(kind: "warmup", weightKg: 30, reps: 10)] + Array(repeating: work(0, 8), count: 3), rest: 150),
            WatchPlan.Item(key: "lateral_raise", sets: Array(repeating: work(0, 15), count: 3), rest: 60, superset: "a"),
            WatchPlan.Item(key: "face_pull", sets: Array(repeating: work(0, 15), count: 3), rest: 60, superset: "a"),
            WatchPlan.Item(key: "plank", sets: Array(repeating: WatchValues(seconds: 60), count: 2), rest: 60),
            WatchPlan.Item(key: "treadmill", sets: [WatchValues(seconds: 1200)], rest: 0),
        ]
        library.planDays = [WatchPlan(id: UUID(), name: "推日", subtitle: "三分化 · 第 2 周", date: today, items: items)]
        library.routines = [WatchPlan(id: UUID(), name: "推日", items: items), WatchPlan(id: UUID(), name: "周末在家练的全身自重循环", items: Array(items.suffix(2)))]
        library.trained = [-2, -1].map { WatchDay(date: today.addingTimeInterval(Double($0) * 86400), minutes: 62, volumeKg: 8240) }

        var workout = WatchWorkout(plan: library.planDays[0], library: library, at: Date().addingTimeInterval(-1524))
        let fresh = workout
        for set in workout.allSets.prefix(2) { _ = workout.setDone(true, forSet: set.id, at: Date()) }
        var phone = workout
        phone.isFromPhone = true
        let screen = UserDefaults.standard.string(forKey: "screen") ?? ""
        // `-offline YES`：没连上手机；`other`：手机上有另一场没练完
        let offline = UserDefaults.standard.string(forKey: "offline")
        var other = WatchWorkout(plan: library.routines[1], library: library)
        other.isFromPhone = true
        model.store.loadDemo(library, live: screen == "phone" ? WatchLive(sentAt: Date(), workout: phone) : offline == "other" ? WatchLive(sentAt: Date(), workout: other, canStart: true) : nil, isOffline: offline == "YES")
        model.health.loadDemo()
        switch screen {
        case "workout", "rest": model.training.loadDemo(workout, resting: screen == "rest")
        case "warmup": model.training.loadDemo(fresh, resting: false)
        case "pair":
            // 卧推做了一组，换到侧平举也做了一组；第三个动作留着，看怎么再加进来
            for i in workout.entries.indices { workout.entries[i].superset = "" }
            _ = workout.setDone(true, forSet: workout.entries[1].sets[0].id, at: Date())
            model.training.loadDemo(workout, resting: true)
        case "fix":
            model.training.loadDemo(workout, resting: true)
            model.training.loadDemo(fixing: workout.lastDone?.id)
        case "finish":
            model.training.loadDemo(workout, resting: false)
            model.training.isFinishing = true
        case "interval": model.interval.start(WatchInterval.presets[0])
        default: break
        }
    }
}
#endif
