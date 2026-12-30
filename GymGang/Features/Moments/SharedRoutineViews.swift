import SwiftData
import SwiftUI

// MARK: - 朋友的模板

/// 图块：人偶、名字、谁的
struct FriendRoutineTile: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let routine: SharedRoutine
    var showsOwner = true
    /// 训练页里是一行一个，朋友页还是图块
    var isRow = false
    let open: () -> Void

    var body: some View {
        let items = routine.content.items, first = items.first, subject = items.lazy.compactMap { MotionSubject(key: $0.key) }.first, owner = showsOwner ? routine.owner : nil
        let load = first.map { GearLoad(mode: TrackingMode(rawValue: $0.mode) ?? .weightReps, equipment: Equipment(rawValue: $0.equipment) ?? .other, kg: $0.weightsKg.max().flatMap { $0 > 0 ? $0 : nil }, unit: unit, isStandard: true) }
        Button(action: open) {
            if isRow { TemplateRow(title: routine.displayName, detail: tr("\(items.count) 个动作"), subject: subject, load: load, owner: owner) } else { FigureTile(title: routine.displayName, detail: tr("\(items.count) 个动作"), subject: subject, load: load, owner: owner) }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("friendRoutine")
    }
}

extension View {
    /// 设成某个模板就打开它：收藏、存成我的、直接开练
    func opensFriendRoutine(_ routine: Binding<SharedRoutine?>) -> some View { modifier(FriendRoutineSheet(opened: routine)) }
}
private struct FriendRoutineSheet: ViewModifier {
    @Environment(\.modelContext) private var context
    @Environment(Session.self) private var session
    @Binding var opened: SharedRoutine?
    /// 在弹窗里点了开始
    @State private var starting: StartRequest?
    /// 有一场没练完的，弹窗关掉以后再问
    @State private var blocked: StartRequest?
    @State private var request: StartRequest?

    func body(content: Content) -> some View {
        content
            .sheet(item: $opened, onDismiss: {
                session.sheetClosed(in: context)
                (request, blocked) = (blocked, nil)
            }) {
                FriendRoutinePreview(routine: $0) { starting = .shared($0) }
                    .presentationDetents([.medium, .large])
                    .presentationBackground(Color.page)
                    .startsTrainingOverSheet($starting) { (blocked, opened) = ($0, nil) }
            }
            .startsTraining($request)
    }
}

struct FriendRoutinePreview: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Routine.order) private var routines: [Routine]
    @State var routine: SharedRoutine
    let onStart: (SharedRoutine) -> Void
    @State private var lines: [SharedRoutineLibrary.Line] = []
    @State private var isLost = false
    @State private var isBusy = false
    @State private var justSaved = false
    @State private var asksAgain = false
    @State private var reporting: MomentReport?
    @State private var problem: String?
    private var store: SharedRoutineStore { .shared }

    init(routine: SharedRoutine, onStart: @escaping (SharedRoutine) -> Void) {
        _routine = State(initialValue: routine)
        self.onStart = onStart
    }

    var body: some View {
        let copy = store.copy(of: routine, in: routines), isFavorite = store.isFavorite(routine)
        RoutinePage(title: routine.displayName, source: routine.owner, items: lines.map { ($0.shown, $0.exercise) }) {
            if isLost { Text(tr("\(routine.owner.shownName)现在不给你看这个模板了。")).font(.subheadline).foregroundStyle(Color.ink2) } else {
                if justSaved { Text(tr("已经放进「训练 → 我的」，随便改，不影响朋友那份。")).font(.footnote).foregroundStyle(Color.ink2).multilineTextAlignment(.center) }
                HStack(spacing: 10) {
                    Button { favorite(!isFavorite) } label: { Label(isFavorite ? tr("已收藏") : tr("收藏"), systemImage: isFavorite ? "star.fill" : "star") }.accessibilityIdentifier("favorite")
                    Button { if copy == nil { save() } else { asksAgain = true } } label: { Label(copy == nil ? tr("存成我的") : tr("已存成我的"), systemImage: copy == nil ? "square.and.arrow.down" : "checkmark") }.accessibilityIdentifier("saveRoutine")
                }
                .buttonStyle(.quiet)
                .disabled(isBusy)
                Button(tr("直接开练")) { onStart(routine) }.accessibilityIdentifier("startFriendRoutine")
            }
        } leading: { Button(tr("关闭")) { dismiss() } } trailing: {
            Button(tr("举报")) { reporting = .init(target: .person(routine.owner.id), person: routine.owner, subject: tr("模板「\(routine.displayName)」")) }
        }
            .momentReport($reporting)
            .onChange(of: routine.content, initial: true) { lines = SharedRoutineLibrary.lines(routine, in: context) }
            .task { if let new = await store.reload(routine) { routine = new } else { isLost = true } }
            .alert(tr("「\(copy?.displayName ?? "")」已经存过了"), isPresented: $asksAgain) {
                Button(tr("取消"), role: .cancel) {}
                Button(tr("再存一份"), action: save)
            } message: { Text(tr("再存一份会多出一个新的模板，原来那份不变。")) }
            .problemAlert($problem)
    }

    private func save() {
        store.save(routine, in: context)
        withAnimation { justSaved = true }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    private func favorite(_ on: Bool) {
        isBusy = true
        Task {
            do { try await store.setFavorite(routine, on) } catch let error as AccountError { if error.code == "not_found" { isLost = true } else { problem = error.localizedDescription } } catch {}
            isBusy = false
        }
    }
}

extension View {
    func problemAlert(_ problem: Binding<String?>) -> some View {
        alert(tr("没有完成"), isPresented: Binding { problem.wrappedValue != nil } set: { if !$0 { problem.wrappedValue = nil } }) { Button(tr("好"), role: .cancel) {} } message: { Text(problem.wrappedValue ?? "") }
    }
}

/// 全部朋友的模板
struct FriendRoutinesView: View {
    @State private var opened: SharedRoutine?
    private var store: SharedRoutineStore { .shared }

    var body: some View {
        ScrollView {
            if store.friends.isEmpty { Text(tr("朋友还没有模板。")).font(.subheadline).foregroundStyle(Color.ink2).frame(maxWidth: .infinity).padding(.top, 60) } else {
                TileTray { ForEach(store.friends) { routine in FriendRoutineTile(routine: routine) { opened = routine }.onAppear { if routine.id == store.friends.last?.id { Task { await store.moreFriends() } } } } }.padding(14)
            }
        }
        .pageBackground()
        .navigationTitle(tr("朋友的模板"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.refreshFriends() }
        .task { await store.loadFriends() }
        .opensFriendRoutine($opened)
    }
}

/// 「朋友」页里的一节，没有就不出现
struct FriendRoutinesSection: View {
    let openAll: () -> Void
    @State private var opened: SharedRoutine?
    private var store: SharedRoutineStore { .shared }

    var body: some View {
        let shown = store.friends.prefix(4)
        VStack(alignment: .leading, spacing: 0) {
            if !shown.isEmpty {
                HStack(alignment: .bottom) {
                    SmallHeader(tr("朋友的模板"))
                    if store.friends.count > shown.count || store.hasMoreFriends { Button(tr("全部"), action: openAll).font(.subheadline).foregroundStyle(Color.link).frame(minWidth: 44, minHeight: 44, alignment: .bottomTrailing).padding(.trailing, 8).padding(.bottom, 8).buttonStyle(.plain).accessibilityLabel(tr("全部朋友的模板")) }
                }
                TileTray { ForEach(shown) { routine in FriendRoutineTile(routine: routine) { opened = routine } } }
            }
        }
        .opensFriendRoutine($opened)
    }
}

/// 朋友主页上 TA 的模板，没有就不出现
struct PersonRoutines: View {
    let person: MomentPerson
    @State private var routines: [SharedRoutine] = []
    @State private var showsAll = false
    @State private var opened: SharedRoutine?
    private var store: SharedRoutineStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !routines.isEmpty {
                SmallHeader(tr("TA 的模板"))
                TileTray { ForEach(showsAll ? routines : Array(routines.prefix(4))) { routine in FriendRoutineTile(routine: routine, showsOwner: false) { opened = routine } } }
                if routines.count > 4, !showsAll { Button { withAnimation { showsAll = true } } label: { Text(tr("全部 \(routines.count) 个")).font(.subheadline).foregroundStyle(Color.link).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }.buttonStyle(.plain) }
            }
        }
        .padding(.horizontal, 14)
        .task(id: person.relation) { routines = await store.routines(of: person) }
        // 打开看了一眼，发现 TA 刚关掉
        .onChange(of: opened) { if opened == nil { Task { routines = await store.routines(of: person) } } }
        .opensFriendRoutine($opened)
    }
}

/// 「训练 → 朋友」：朋友愿意给看的，新改的在前。能不能看由服务器决定
struct FriendShelf: View {
    @Environment(Session.self) private var session
    @Environment(\.scenePhase) private var phase
    @State private var opened: SharedRoutine?
    @State private var signingIn = false
    /// 一个模板都没有时才去问：是没有朋友，还是朋友没有模板
    @State private var hasFriends: Bool?
    private var store: SharedRoutineStore { .shared }
    private var isSignedIn: Bool { MomentStore.shared.isSignedIn }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !AccountConfig.isAvailable { note(tr("这个版本没有连接服务器")) } else if !isSignedIn {
                note(tr("登录后能看到朋友的模板。"), tr("登录")) { signingIn = true }
            } else if !store.friends.isEmpty { list } else if store.friendsLoad == .failed {
                note(tr("没连上，还看不到朋友的模板。"), tr("再试一次")) { Task { await load() } }
            } else if store.friendsLoad == .loaded, let hasFriends {
                if hasFriends { note(tr("朋友还没有模板。")) } else { note(tr("加了朋友，就能在这里看到他们的模板。"), tr("加朋友")) { session.tab = .friends } }
            } else {
                VStack(spacing: 0) { ForEach(0..<2, id: \.self) { _ in TemplateRowPlaceholder() } }.accessibilityElement(children: .ignore).accessibilityLabel(tr("正在加载"))
            }
        }
        .task(id: isSignedIn) { await load() }
        .onChange(of: phase) { if phase == .active { Task { await load() } } }
        .sheet(isPresented: $signingIn) { NavigationStack { AccountView() } }
        .opensFriendRoutine($opened)
    }

    @ViewBuilder private var list: some View {
        if store.friendsLoad == .failed { Text(tr("没连上，先显示上次看到的。")).font(.footnote).foregroundStyle(Color.ink2).padding(.horizontal, 8).padding(.bottom, 10).accessibilityIdentifier("friendsOffline") }
        LazyVStack(spacing: 0) {
            ForEach(store.friends) { routine in
                FriendRoutineTile(routine: routine, isRow: true) { opened = routine }.onAppear { if routine.id == store.friends.last?.id { Task { await store.moreFriends() } } }
            }
        }
    }
    private func note(_ text: String, _ button: String = "", action: @escaping () -> Void = {}) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text).font(.subheadline).foregroundStyle(Color.ink2).frame(maxWidth: .infinity, alignment: .leading)
            if !button.isEmpty { Button(button, action: action).buttonStyle(.quiet) }
        }
        .padding(.top, 8)
    }

    private func load() async {
        guard isSignedIn else { return }
        await store.loadFriends()
        guard store.friends.isEmpty, store.friendsLoad == .loaded else { return }
        if let list = try? await AccountStore.shared.signedIn?.friends() { FriendsCache.save(list.friends); hasFriends = !list.friends.isEmpty } else if hasFriends == nil, !Task.isCancelled { hasFriends = true }
    }
}

// MARK: - 收藏

/// 「训练 → 收藏」：朋友的模板跟着朋友变，自己不能改；官方计划也能收藏
struct FavoriteShelf: View {
    @AppStorage(FavoritePlans.key) private var saved = ""
    @State private var opened: SharedRoutine?
    @State private var problem: String?
    private var store: SharedRoutineStore { .shared }

    var body: some View {
        let plans = FavoritePlans.templates(saved)
        VStack(alignment: .leading, spacing: 0) {
            if !store.gone.isEmpty { gone.padding(.bottom, 12) }
            if store.favorites.isEmpty, plans.isEmpty {
                Text(store.mine == nil ? tr("看到喜欢的官方计划，点「收藏」就会放在这里。") : tr("朋友的模板和官方计划，点「收藏」就会放在这里。朋友改了，这边也跟着变。")).font(.subheadline).foregroundStyle(Color.ink2).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(store.favorites) { routine in
                        FriendRoutineTile(routine: routine, isRow: true) { opened = routine }.contextMenu { Button(tr("取消收藏"), systemImage: "star.slash") { remove(routine) } }
                    }
                    ForEach(plans) { plan in
                        NavigationLink(value: TrainingRoute.template(plan)) { PlanCover(template: plan) }.buttonStyle(.plain).contextMenu { Button(tr("取消收藏"), systemImage: "star.slash") { saved = FavoritePlans.toggled(plan.key, in: saved) } }
                    }
                }
            }
        }
        .task { await store.loadFavorites() }
        .opensFriendRoutine($opened)
        .problemAlert($problem)
    }

    private var gone: some View {
        let names = store.gone.prefix(3).map { tr("「\(trName($0))」") }.joined(separator: tr("、"))
        return HStack(alignment: .top, spacing: 8) {
            Text((store.gone.count > 3 ? tr("\(names)等 \(store.gone.count) 个模板看不到了，已从收藏里拿掉。") : tr("\(names)看不到了，已从收藏里拿掉。")) + tr("存成自己的不受影响。")).font(.footnote).foregroundStyle(Color.ink2).frame(maxWidth: .infinity, alignment: .leading)
            Button { withAnimation { store.dismissGone() } } label: { Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink3).frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(.plain).padding(-12).accessibilityLabel(tr("知道了"))
        }
        .card()
        .tray()
        .accessibilityIdentifier("goneFavorites")
    }
    private func remove(_ routine: SharedRoutine) { Task { do { try await store.setFavorite(routine, false) } catch let error as AccountError where error.code != "not_found" { problem = error.localizedDescription } catch {} } }
}

/// 官方计划右上角的星星
struct FavoritePlanButton: View {
    @AppStorage(FavoritePlans.key) private var saved = ""
    let key: String
    var body: some View {
        let isOn = FavoritePlans.contains(key, in: saved)
        Button(isOn ? tr("取消收藏") : tr("收藏"), systemImage: isOn ? "star.fill" : "star") { saved = FavoritePlans.toggled(key, in: saved) }
    }
}

// MARK: - 自己的给不给朋友看

/// 编辑模板时的开关。没登录、服务器太旧或全部关掉时不出现
struct ShareRoutineSection: View {
    let routine: Routine
    @State private var pending: Bool?
    @State private var problem: String?
    private var store: SharedRoutineStore { .shared }

    var body: some View {
        if let on = store.isShared(routine) {
            VStack(alignment: .leading, spacing: 0) {
                Toggle(tr("给朋友看"), isOn: Binding { pending ?? on } set: { new in
                    pending = new
                    Task {
                        do { try await store.set(routine, shared: new) } catch { problem = error.localizedDescription }
                        pending = nil
                    }
                })
                .tint(Color.brand)
                .disabled(pending != nil)
                .fontWeight(.medium)
                .frame(minHeight: 48)
                .accessibilityIdentifier("shareRoutine")
                .padding(.horizontal, 16).padding(.vertical, 2).surface().tray()
                Text(store.problem(routine).map { tr("朋友还看不到现在的样子：\($0.localizedDescription)") } ?? (on ? tr("只有朋友能看，看得到动作和每组的次数、重量，看不到备注。") : tr("朋友看不到这个模板。")))
                    .font(.footnote).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.top, 10)
            }
            .padding(.top, 20)
            .problemAlert($problem)
        }
    }
}

/// 长按菜单里的开关
struct ShareRoutineButton: View {
    let routine: Routine
    let onProblem: (String) -> Void
    var body: some View {
        if let on = SharedRoutineStore.shared.isShared(routine) {
            Button(on ? tr("不给朋友看") : tr("给朋友看"), systemImage: on ? "eye.slash" : "eye") {
                Task { do { try await SharedRoutineStore.shared.set(routine, shared: !on) } catch { onProblem(error.localizedDescription) } }
            }
        }
    }
}

/// 「我的 → 朋友圈」里的总开关
struct ShareRoutinesSetting: View {
    @State private var pending: Bool?
    @State private var problem: String?
    private var store: SharedRoutineStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let on = store.mine?.on {
                SmallHeader(tr("训练模板"))
                RowGroup {
                    Toggle(isOn: Binding { pending ?? on } set: { new in
                        pending = new
                        Task {
                            do { try await store.setSharing(new) } catch { problem = error.localizedDescription }
                            pending = nil
                        }
                    }) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tr("我的模板给朋友看")).fontWeight(.medium)
                            Text(pending ?? on ? tr("单个模板可以在编辑时关掉") : tr("朋友看不到你的任何模板")).font(.footnote).foregroundStyle(Color.ink2)
                        }
                    }
                    .tint(Color.brand)
                    .disabled(pending != nil)
                    .frame(minHeight: 66)
                    .padding(.horizontal, 16)
                    .accessibilityIdentifier("shareRoutines")
                }
                Text(tr("只有朋友能看，广场上没有。看得到动作、组数、次数、重量和休息，看不到备注。")).font(.footnote).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.top, 10)
            }
        }
        .task { await store.update(reload: true) }
        .problemAlert($problem)
    }
}
