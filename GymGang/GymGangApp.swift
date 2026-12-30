import SwiftData
import SwiftUI
import UserNotifications

@main
struct GymGangApp: App {
    private let container: ModelContainer
    @State private var session = Session()
    @State private var restTimer = RestTimer.shared

    @AppStorage(AppLanguage.key, store: AppLanguage.defaults) private var language = AppLanguage.zh

    init() {
        FirstRun.prepare()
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
            // 去掉断食以前排好的提醒，不能再响
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["fasting-target"])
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
                .followsTypeSettings()
                .environment(session)
                .environment(restTimer)
                .environment(\.locale, .app)
                .environment(\.calendar, .training)
        }
        .modelContainer(container)
    }
}

enum AppTab: Int { case training, library, moments, friends, profile }
/// 从小组件、链接或语音打开「我的」里的一页
enum ProfileRoute { case history }

/// 全局导航状态
@MainActor @Observable
final class Session {
    var tab = AppTab.training
    /// 当前打开的训练页；设为 nil 即最小化
    var presented: Workout?
    /// 从弹窗里点了「开始」：训练页直接盖在弹窗上面，由弹窗显示，不用等它先收起来
    var isOverSheet = false
    /// 等训练页关闭后再删除，避免界面读取已删除的数据
    private var pendingDiscard: Workout?
    /// 从链接或通知点进来，朋友圈页打开后去这里
    var momentRoute: MomentRoute?
    /// 「我的」打开后去这一页
    var profileRoute: ProfileRoute?
    /// 写评论时收起话筒，免得挡住输入框
    var isCommenting = false

    /// 开练时问能不能发休息提醒。测试时可以换掉
    @ObservationIgnored var askPermission = { RestTimer.requestPermission() }

    /// 确认了放弃。从这时起它就不算在练，只等训练页收起来
    func discard(_ workout: Workout) {
        FinishFlow.shared.discard(workout)
        pendingDiscard = workout
        presented = nil
    }
    /// 训练页收完了，现在可以删
    func discardIfNeeded(in context: ModelContext) {
        guard let workout = pendingDiscard, presented !== workout else { return }
        pendingDiscard = nil
        context.delete(workout)
        try? context.save()
        FinishFlow.shared.discarded()
        AppEvents.refresh(in: context)
    }
    /// 盖着训练页的弹窗收完了。用 startsTrainingOverSheet 的弹窗，都要在 onDismiss 里调用
    func sheetClosed(in context: ModelContext) {
        isOverSheet = false
        discardIfNeeded(in: context)
    }
}

extension View {
    /// 打开的训练盖在整个 App 上面
    func showsWorkout(_ session: Session) -> some View { modifier(WorkoutCover(session: session)) }
}

private struct WorkoutCover: ViewModifier {
    @Environment(\.modelContext) private var context
    let session: Session

    func body(content: Content) -> some View {
        content.fullScreenCover(item: Binding { session.isOverSheet ? nil : session.presented } set: { session.presented = $0 }, onDismiss: { session.discardIfNeeded(in: context) }) { ActiveWorkoutView(workout: $0) }
    }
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
            Tab(tr("训练", "tab"), image: "TabTraining", value: .training) { NavigationStack { TrainingHomeView() }.rebuildsAfterRestore().talks() }
            Tab(tr("动作库"), systemImage: "dumbbell.fill", value: .library) { NextFrame(color: .page) { NavigationStack { LibraryView() } }.rebuildsAfterRestore().talks() }
            Tab(tr("朋友圈"), systemImage: "camera.aperture", value: .moments) { MomentsView().talks(!session.isCommenting) }.badge(MomentStore.shared.unread)
            Tab(tr("朋友"), systemImage: "person.2.fill", value: .friends) { FriendsView().talks(!session.isCommenting) }.badge(MomentStore.shared.me?.requests ?? 0)
            Tab(tr("我的"), systemImage: "person.crop.square.fill", value: .profile) { NextFrame(color: .page) { ProfileView() }.talks() }
        }
        .tint(Color.link)
        .id(language)
        .asksTemplateUpdate()
        .showsWorkout(session)
        // 点进数字输入框时全选旧值，直接输入即可覆盖
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard let field = note.object as? UITextField, [.decimalPad, .numberPad].contains(field.keyboardType) else { return }
            DispatchQueue.main.async { field.selectAll(nil) }
        }
        .task { WatchBridge.shared.activate(container: context.container, session: session, restTimer: restTimer) }
        .task { await StoreRegion.follow() }
        .task {
            startAccount()
            VoiceLogger.shared.home = run
            FinishFlow.shared.show = showSummary
            finishOrResume()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in if opensWorkout { openWorkout() } }
        .onChange(of: phase) {
            // 回到前台时顺延过期的计划，退到后台时更新小组件和手表
            if phase == .active {
                finishOrResume()
                ProgramService.sync(in: context)
                resetRest()
                AccountStore.shared.resume()
                WatchBridge.shared.sendShares()
                MomentStore.shared.outbox.send()
                SharedRoutineStore.shared.refresh()
            }
            if phase == .background {
                FinishFlow.shared.suspend()
                AppEvents.refresh(in: context)
                AccountStore.shared.suspend()
            }
        }
        .onOpenURL(perform: open)
        #if DEBUG
        .task {
            guard DemoData.isEnabled else { return }
            session.tab = AppTab(rawValue: UserDefaults.standard.integer(forKey: "tab")) ?? .training
            if UserDefaults.standard.bool(forKey: "openWorkout") { openWorkout() }
        }
        #endif
    }

    private func startAccount() {
        #if DEBUG
        // 演示数据不能传到真账号上；带 -devLogin 时登录的是本机开发服务器
        if DemoData.isEnabled, UserDefaults.standard.string(forKey: "devLogin") == nil || !AccountConfig.allowsDevLogin { return }
        #endif
        SharedRoutineStore.shared.start(context.container)
        AccountStore.shared.start(context.container)
        WatchBridge.shared.sendShares()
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
        case "history", "stats": (session.tab, session.profileRoute) = (.profile, .history)
        case "today": session.tab = .training
        case "workout": openWorkout()
        case "friend", "post":
            guard let id = url.pathComponents.last, id != "/" else { return }
            session.presented = nil
            session.tab = .moments
            session.momentRoute = url.host == "friend" ? .invite(id) : .post(id)
        default: break
        }
    }

    private func openWorkout() {
        // 不看 phase：启动任务里拿到的可能是旧值，变化的先后也和这里判断的状态对不上，会一直等不到「变成前台」
        opensWorkout = UIApplication.shared.applicationState != .active
        if !opensWorkout { session.presented = context.activeWorkout }
    }

    /// 总结页上什么都没点就离开过：没过十分钟就回到总结页，过了就算结束，只保存
    private func finishOrResume() {
        guard let id = FinishFlow.shared.draft?.workoutID else { return }
        if let workout = FinishFlow.shared.restore(in: context) { if session.presented == nil { session.presented = workout } } else if session.presented?.id == id { session.presented = nil }
    }

    /// 手机开着别的页面时，从手表或用语音结束了训练
    private func showSummary(_ workout: Workout) -> Bool {
        guard workout.modelContext === context else { return false }
        session.presented = workout
        return true
    }

    /// 没在训练时说的话
    private func run(_ command: HomeCommand) {
        switch command {
        case .start(let request): session.start(request, in: context)
        case .open(let tab, let route): (session.tab, session.profileRoute) = (tab, route)
        case .answer: break
        }
    }
}
