import SwiftData
import SwiftUI

@main
struct GymGangApp: App {
    private let container: ModelContainer
    @State private var session = Session()
    @State private var restTimer = RestTimer.shared

    @AppStorage(AppLanguage.key, store: AppLanguage.defaults) private var language = AppLanguage.zh

    init() {
        AppLanguage.applyToSystem()
        Database.activate()
        do {
            #if DEBUG
            if DemoData.isEnabled {
                container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                try Seed.run(container.mainContext)
                try DemoData.fill(container.mainContext)
                VoiceLogger.shared.activate(container)
                return
            }
            #endif
            // 首次启动时该目录可能还不存在
            try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            // 必须写明 .none：有 App Group 时默认会改存到共享容器，老用户升级后会看不到原来的数据
            container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(schema: AppSchema.schema, groupContainer: .none, cloudKitDatabase: .none))
            try Seed.run(container.mainContext)
            // 系统可能在后台唤醒 App 来接收手表的训练，此时界面不会出现
            WatchBridge.shared.listen(container: container)
            BackgroundSync.register(container)
            // 锁屏按钮和 Siri 也会在后台唤醒 App
            VoiceLogger.shared.activate(container)
        } catch {
            fatalError("无法打开数据库：\(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .followsAppearanceSetting()
                .environment(session)
                .environment(restTimer)
                .environment(\.locale, .app)
                .environment(\.calendar, .training)
        }
        .modelContainer(container)
    }
}

enum AppTab: Int { case plans, exercises, today, history, profile }

/// 全局导航状态
@MainActor @Observable
final class Session {
    var tab = AppTab.plans
    /// 当前打开的训练页；设为 nil 即最小化
    var presented: Workout?
    /// 等训练页关闭后再删除，避免界面读取已删除的数据
    var pendingDiscard: Workout?
}

struct RootView: View {
    /// 切换语言时重建各页面，文字马上换过来
    @AppStorage(AppLanguage.key, store: AppLanguage.defaults) private var language = AppLanguage.zh
    @Environment(Session.self) private var session
    @Environment(RestTimer.self) private var restTimer
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    /// App 还没到前台时弹不出训练页，先记着
    @State private var opensWorkout = false

    var body: some View {
        #if DEBUG
        if DemoData.isEnabled, let screen = UserDefaults.standard.string(forKey: "screen") {
            DebugScreen(name: screen)
        } else { main }
        #else
        main
        #endif
    }

    // 约定：各模块的根视图自己不带 NavigationStack，由这里提供；弹出的 sheet 自带。
    private var main: some View {
        @Bindable var session = session
        return TabView(selection: $session.tab) {
            Tab(tr("训练"), systemImage: "list.clipboard.fill", value: .plans) { NavigationStack { PlansHomeView() }.rebuildsAfterRestore() }
            Tab(tr("动作"), systemImage: "figure.strengthtraining.traditional", value: .exercises) { NavigationStack { ExerciseListView() }.rebuildsAfterRestore() }
            Tab(tr("今天"), systemImage: "bolt.fill", value: .today) { NavigationStack { TodayView() }.rebuildsAfterRestore() }
            Tab(tr("历史"), systemImage: "calendar", value: .history) { NavigationStack { HistoryHomeView() }.rebuildsAfterRestore() }
            Tab(tr("我的"), systemImage: "person.fill", value: .profile) { NavigationStack { ProfileView() } }
        }
        .id(language)
        .fullScreenCover(item: $session.presented, onDismiss: discardIfNeeded) { ActiveWorkoutView(workout: $0) }
        // 点进数字输入框时全选旧值，直接输入即可覆盖
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard let field = note.object as? UITextField, [.decimalPad, .numberPad].contains(field.keyboardType) else { return }
            DispatchQueue.main.async { field.selectAll(nil) }
        }
        .task { WatchBridge.shared.activate(container: context.container, session: session, restTimer: restTimer) }
        .task { startAccount() }
        .onChange(of: phase) {
            // 回到前台时顺延过期的计划，退到后台时更新小组件和手表
            if phase == .active {
                if opensWorkout { openWorkout() }
                ProgramService.sync(in: context)
                resetRest()
                AccountStore.shared.resume()
            }
            if phase == .background {
                AppEvents.refresh(in: context)
                AccountStore.shared.suspend()
            }
        }
        .onOpenURL(perform: open)
        #if DEBUG
        .task {
            guard DemoData.isEnabled else { return }
            session.tab = AppTab(rawValue: UserDefaults.standard.integer(forKey: "tab")) ?? .plans
            if UserDefaults.standard.bool(forKey: "openWorkout") { openWorkout() }
        }
        #endif
    }

    private func startAccount() {
        #if DEBUG
        // 演示数据不能传到真账号上
        if DemoData.isEnabled { return }
        #endif
        AccountStore.shared.start(context.container)
        resetRest()
    }

    /// 登录了的要等从账号拉取完，在 AccountStore 里做
    private func resetRest() {
        #if DEBUG
        if DemoData.isEnabled { return }
        #endif
        guard !AccountStore.shared.mayBeSignedIn else { return }
        Task { await RestReset.run(in: context) }
    }

    /// 小组件和实时活动点进来
    private func open(_ url: URL) {
        switch url.host {
        case "history", "stats": session.tab = .history
        case "today", "diet": session.tab = .today
        case "workout": openWorkout()
        default: break
        }
    }

    private func openWorkout() {
        opensWorkout = phase != .active
        if !opensWorkout { session.presented = context.activeWorkout }
    }

    private func discardIfNeeded() {
        guard let workout = session.pendingDiscard else { return }
        session.pendingDiscard = nil
        context.delete(workout)
        try? context.save()
        AppEvents.refresh(in: context)
    }
}

/// 中间入口：今天的训练 / 饮食
struct TodayView: View {
    @State private var page = 0
    var body: some View {
        Group { if page == 0 { TodayTrainingView() } else { DietHomeView() } }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker(tr("今天"), selection: $page) {
                        Text(tr("训练")).tag(0)
                        Text(tr("饮食")).tag(1)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct HistoryHomeView: View {
    @State private var page = 0
    var body: some View {
        Group { if page == 0 { HistoryView() } else { StatsView() } }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker(tr("历史"), selection: $page) {
                        Text(tr("历史")).tag(0)
                        Text(tr("统计")).tag(1)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
    }
}
