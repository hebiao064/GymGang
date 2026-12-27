import BackgroundTasks
import SwiftData

/// 什么时候自动上传
enum SyncSchedule {
    /// 停手多久后上传
    static let quiet: TimeInterval = 5
    /// 训练中隔多久传一次草稿
    static let draftInterval: TimeInterval = 60

    static func draftWait(since last: Date, now: Date = Date()) -> TimeInterval { min(max(0, draftInterval - now.timeIntervalSince(last)), draftInterval) }

    /// 连续失败后等多久再试：15 秒起，每次翻倍，最多 10 分钟。前后错开一点，免得服务器恢复时大家同时来
    static func retry(after failures: Int, spread: Double = .random(in: 0.8...1.2)) -> TimeInterval { min(600, 15 * pow(2, Double(min(max(failures, 1), 10) - 1))) * spread }

    /// 断网、服务器出错会自己好；空间满了、登录失效再试也没用
    static func canRetry(_ error: any Error) -> Bool {
        guard let error = error as? AccountError else { return true }
        return ["offline", "server", "internal", "rate_limited"].contains(error.code)
    }
}

/// 退到后台时没传完的，请系统等有网时再唤醒一次。都传完了就不登记，不会白白唤醒。
/// 具体什么时候唤醒由系统决定；用户划掉 App 后系统不会唤醒
@MainActor
enum BackgroundSync {
    /// 和 Config/App-Info.plist 里的一致。前一个来得快但不管有没有网，后一个等有网才来
    private static let refresh = "\(Bundle.main.bundleIdentifier ?? "app").refresh", upload = "\(Bundle.main.bundleIdentifier ?? "app").upload"

    /// 必须在 App 启动完成之前调用
    static func register(_ container: ModelContainer) {
        guard AccountConfig.isAvailable else { return }
        for id in [refresh, upload] {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in MainActor.assumeIsolated { run(task, container) } }
        }
    }

    static func schedule() {
        let soon = BGAppRefreshTaskRequest(identifier: refresh), later = BGProcessingTaskRequest(identifier: upload)
        soon.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        later.requiresNetworkConnectivity = true
        for request in [soon, later] { try? BGTaskScheduler.shared.submit(request) }
    }
    static func cancel() {
        for id in [refresh, upload] { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id) }
    }

    private static func run(_ task: BGTask, _ container: ModelContainer) {
        task.expirationHandler = {
            Task { @MainActor in
                schedule()
                AccountStore.shared.stopInBackground()
            }
        }
        Task {
            let outcome = await AccountStore.shared.syncInBackground(container)
            if outcome == .retry { schedule() }
            task.setTaskCompleted(success: outcome == .done)
        }
    }
}
