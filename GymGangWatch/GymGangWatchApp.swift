import HealthKit
import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct GymGangWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase
    private let model = WatchModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model.store)
                .environment(model.health)
                .environment(model.training)
                .environment(model.interval)
                .environment(\.locale, .app)
                .id(model.store.library.language)
                .tint(.brand)
        }
        .onChange(of: phase) {
            model.store.keepAsking(phase == .active)
            if phase == .active { model.becameActive() }
        }
        // 表盘组件的数据靠它在后台更新
        .backgroundTask(.watchConnectivity) {
            for _ in 0..<20 where WCSession.default.activationState != .activated || WCSession.default.hasContentPending {
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }
}

@MainActor
final class WatchModel {
    static let shared = WatchModel()
    let store = PhoneStore()
    let health = HealthSession()
    let training: TrainingEngine
    let interval: IntervalRunner

    private init() {
        training = TrainingEngine(store: store, health: health)
        interval = IntervalRunner(store: store, health: health)
        #if DEBUG
        if WatchDemo.isEnabled { WatchDemo.fill(self) }
        #endif
    }

    func launch() {
        store.activate()
        discardLeftoverSession()
    }

    func becameActive() {
        store.refresh()
        store.resend()
        training.becameActive()
        interval.becameActive()
    }

    func discardLeftoverSession() {
        // 间歇计时已走完、只等保存时不会再用到会话
        if training.workout == nil, interval.run == nil || interval.endedAt != nil { health.discardLeftover() }
    }
}

final class AppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        #if DEBUG
        if WatchDemo.isEnabled { return }
        #endif
        WatchModel.shared.launch()
    }

    /// 训练中异常退出后系统会重新打开 App。训练已从本地文件恢复，这里只处理没有训练可恢复的情况。
    func handleActiveWorkoutRecovery() { WatchModel.shared.discardLeftoverSession() }

    /// 在手机上点了「在手表上继续」
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        if WatchModel.shared.interval.run == nil { WatchModel.shared.training.followPhone(invited: true) }
    }
}

struct RootView: View {
    @Environment(TrainingEngine.self) private var training
    @Environment(IntervalRunner.self) private var interval

    var body: some View {
        if training.workout != nil {
            NavigationStack { TrainingView() }
        } else if interval.run != nil {
            NavigationStack { IntervalRunView() }
        } else {
            NavigationStack { HomeView() }
        }
    }
}
