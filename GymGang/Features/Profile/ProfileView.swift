import PhotosUI
import SwiftData
import SwiftUI

/// 「我的」
struct ProfileView: View {
    @Environment(\.modelContext) private var context
    @Environment(Session.self) private var session
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(Pref.nickname) private var nickname = ""
    @AppStorage(MomentPref.defaultScope) private var scope = MomentScope.everyone
    @State private var totals: ProfileTotals?
    @State private var weightKg: Double?
    /// 数据保存后加一，触发重新统计
    @State private var version = 0
    @State private var path = NavigationPath()
    /// 这一个月的训练，画日历
    @State private var month: [HistorySession] = []
    /// 最近 30 天每个肌群练了几组
    @State private var muscles: [Muscle: Double] = [:]
    /// 这几页自己还会再往下开，要用值跳转，否则会不停重画
    private enum Page: Hashable { case history(Date?), workout(UUID), video }
    private var store: MomentStore { .shared }
    private var account: AccountStore { .shared }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    identity
                    calendar
                    NextFrame { rest }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
                .answersTouchesAtOnce()
            }
            .pageBackground()
            .navigationTitle(tr("我的"))
            .toolbar(.hidden, for: .navigationBar)
            .momentDestinations { path.append($0) }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .history(let day): HistoryView(day: day).rebuildsAfterRestore().pushed(tr("记录"))
                case .workout(let id): HistoryWorkoutPage(id: id)
                case .video: LiftVideoHomeView().pushed(tr("动作视频分析"))
                }
            }
        }
        .onChange(of: session.profileRoute, initial: true) {
            guard session.profileRoute != nil else { return }
            session.profileRoute = nil
            path = NavigationPath([Page.history(nil)])
        }
        .task(id: version) { await load() }
        .onDataSaved { version += 1 }
    }

    /// 屏幕下面的部分
    @ViewBuilder private var rest: some View {
        if !muscles.isEmpty {
            SmallHeader(tr("练到哪了"), tr("最近 30 天"))
            MuscleCallouts(sets: muscles, height: 168).card().tray()
        }
        group {
            if AccountConfig.isAvailable {
                if let me = store.me?.person {
                    NavigationLink(value: MomentRoute.person(me)) { label(tr("我发过的"), "square.stack", "") }.buttonStyle(.plain)
                    Divider()
                }
                row(tr("朋友圈"), "camera.aperture", tr("默认分享到\(scope.title)")) { MomentSettingsView().pushed(tr("朋友圈")) }
                Divider()
            }
            row(tr("杠铃和片"), "dumbbell", tr("杆 \(unit.number(BarWeight.current(for: .barbell, unit: unit))) \(unit.label)")) { GymEquipmentView().pushed(tr("杠铃和片")) }
            Divider()
            row(tr("语音"), "mic", "") { VoiceSettingsView().pushed(tr("语音")) }
        }
        group {
            row(tr("身体数据"), "figure.arms.open", weightKg.map { "\(unit.number($0)) \(unit.label)" } ?? "") { BodyDataView().pushed(tr("身体数据"), .automatic) }
            Divider()
            row(tr("月报与年报"), "doc.text", "") { ReportsView().pushed(tr("训练报告")) }
            Divider()
            row(tr("Apple 健康"), "heart", "") { HealthSettingsView().pushed(tr("Apple 健康")) }
            Divider()
            row(tr("间歇计时"), "timer", "") { IntervalTimerView().pushed(tr("间歇计时"), .automatic) }
            Divider()
            row(tr("动作视频分析"), "video", to: .video)
        }
        group {
            row(tr("账号与备份"), "externaldrive", AccountConfig.isAvailable ? backup : "") { AccountHubView().pushed(tr("账号与备份")) }
            Divider()
            row(tr("设置"), "slider.horizontal.3", "") { SettingsView().pushed(tr("设置")) }
        }
    }

    private var identity: some View {
        NavigationLink { NameCardView() } label: {
            HStack(spacing: 12) {
                Avatar(person: store.me?.person ?? .init(id: "", name: nickname), size: 48)
                VStack(alignment: .leading, spacing: 1) {
                    Text(nickname.isEmpty ? tr("起个名字") : nickname).font(.title2.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.6)
                    Text(encouragement).font(.footnote).foregroundStyle(Color.ink2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(tr("修改名字和头像"))
        .accessibilityIdentifier("identity")
    }

    private var encouragement: String {
        guard let totals else { return " " }
        if totals.days == 0 { return tr("练完第一次，这里会显示累计数据") }
        return totals.streakWeeks > 1 ? tr("连续 \(totals.streakWeeks) 周坚持训练") : tr("练过 \(totals.sessions) 次")
    }
    private var calendar: some View {
        let cal = Calendar.training, now = Date(), start = cal.monthStart(now)
        let days = HistoryMath.byDay(month).mapValues { HistoryDay(sessions: $0) }
        let count = days.keys.count { cal.isDate($0, equalTo: now, toGranularity: .month) }
        return VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: Page.history(nil)) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(count)").font(.din(38, relativeTo: .largeTitle)).foregroundStyle(Color.ink)
                    Text(tr("天，\(MonthText.short(cal.component(.month, from: now)))")).font(.footnote).foregroundStyle(Color.ink2)
                    Spacer(minLength: 8)
                    Text(tr("全部记录")).font(.subheadline.weight(.medium)).foregroundStyle(Color.link)
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("allHistory")
            HistoryCalendar(month: start, days: days, selected: nil) { day in
                let sessions = days[cal.startOfDay(for: day)]?.sessions ?? []
                path.append(sessions.count == 1 ? Page.workout(sessions[0].id) : .history(day))
            }
            .card(padding: 10)
        }
        .tray()
    }
    private var backup: String {
        if case .failed = account.phase { return tr("没有同步成功") }
        return account.profile == nil ? tr("未登录") : ""
    }

    private func group(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(spacing: 0) { rows() }.padding(.vertical, -6).card(padding: 12).tray().padding(.top, 16)
    }
    private func row(_ title: String, _ symbol: String, _ detail: String, @ViewBuilder destination: @escaping () -> some View) -> some View {
        NavigationLink { destination() } label: { label(title, symbol, detail) }.buttonStyle(.plain)
    }
    private func row(_ title: String, _ symbol: String, to page: Page) -> some View {
        NavigationLink(value: page) { label(title, symbol, "") }.buttonStyle(.plain)
    }
    private func label(_ title: String, _ symbol: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(Color.ink2).frame(width: 26).accessibilityHidden(true)
            Text(title).foregroundStyle(Color.ink)
            Spacer(minLength: 8)
            Text(detail).font(.subheadline.monospacedDigit()).foregroundStyle(Color.ink2).lineLimit(1).minimumScaleFactor(0.8)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.ink3).accessibilityHidden(true)
        }
        .frame(minHeight: 48)
        .contentShape(.rect)
    }

    private func load() async {
        // 连续保存时只算最后一次
        if totals != nil { try? await Task.sleep(for: .milliseconds(300)) }
        let kind = BodyMetricKind.weight.rawValue
        var latest = FetchDescriptor<BodyMetric>(predicate: #Predicate { $0.kindRaw == kind }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        latest.fetchLimit = 1
        weightKg = try? context.fetch(latest).first?.value
        if context.hasChanges { try? context.save() }
        let cal = Calendar.training, now = Date(), monthStart = cal.monthStart(now), recentStart = now.addingTimeInterval(-30 * 86400)
        let loaded = await HistoryLoader.sessions(context.container, in: DateInterval(start: min(cal.date(byAdding: .day, value: -7, to: monthStart) ?? monthStart, recentStart), end: cal.date(byAdding: .day, value: 1, to: now) ?? now))
        guard !Task.isCancelled else { return }
        month = loaded
        muscles = PlanMath.muscleSets(loaded.filter { $0.start >= recentStart }.flatMap(\.lifts).compactMap { lift in lift.muscle.map { MuscleShare(muscle: $0, secondary: lift.secondary, sets: lift.workingSets.count) } })
        guard !Task.isCancelled, let data = await StatsData.load(context.container), !Task.isCancelled else { return }
        totals = ProfileTotals(data.workouts)
    }
}

/// 改名字和头像
private struct NameCardView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.nickname) private var nickname = ""
    @State private var name = ""
    @State private var picked: PhotosPickerItem?
    @State private var isBusy = false
    @State private var failure: String?
    private var store: MomentStore { .shared }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Avatar(person: store.me?.person ?? .init(id: "", name: name), size: 96).overlay { if isBusy { ProgressView() } }
                if store.isSignedIn {
                    HStack(spacing: 8) {
                        PhotosPicker(selection: $picked, matching: .images) { Text(tr("换头像")) }
                        if store.me?.profile.avatar != nil { Button(tr("去掉照片")) { run { try await store.setAvatar(nil) } } }
                    }
                    .buttonStyle(.pill)
                }
                TextField(tr("昵称"), text: $name).font(.title3).submitLabel(.done).onSubmit(save).padding(.horizontal, 18).frame(minHeight: 56).background(Color.row, in: .rect(cornerRadius: 16)).padding(.top, 10).accessibilityIdentifier("nickname")
                if store.isSignedIn { Text(tr("名字和头像会显示在朋友圈里。")).font(.footnote).foregroundStyle(Color.ink2) }
            }
            .padding(20)
        }
        .pageBackground()
        .bottomBar { Button(tr("保存"), action: save).disabled(isBusy || isUnchanged || trimmed.isEmpty && store.isSignedIn) }
        .navigationTitle(tr("名字和头像"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = nickname }
        .onChange(of: picked) {
            guard let item = picked else { return }
            picked = nil
            run { if let data = try await item.loadTransferable(type: Data.self) { try await store.setAvatar(data) } }
        }
        .alert(tr("没有完成"), isPresented: Binding { failure != nil } set: { if !$0 { failure = nil } }) { Button(tr("好"), role: .cancel) {} } message: { Text(failure ?? "") }
    }

    private var trimmed: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20)) }
    /// 还没确认过公开名字时，原样保存也算确认
    private var isUnchanged: Bool { trimmed == nickname && (!store.isSignedIn || store.hasName) }
    private func save() {
        let name = trimmed
        guard !isUnchanged else { return }
        if store.isSignedIn, !name.isEmpty { run { try await store.setName(name); dismiss() } } else {
            nickname = name
            dismiss()
        }
    }
    private func run(_ work: @escaping () async throws -> Void) {
        isBusy = true
        Task {
            do { try await work() } catch { failure = error.localizedDescription }
            isBusy = false
        }
    }
}

/// 「账号与备份」
private struct AccountHubView: View {
    var body: some View {
        PageList {
            if AccountConfig.isAvailable { Section { NavigationLink { AccountView() } label: { AccountRow() } } }
            Section { NavigationLink { BackupView() } label: { Text(tr("数据备份")).frame(minHeight: 32) } } footer: { Text(tr("把全部记录存成一个文件，或从文件恢复。也可以导入和导出表格。")) }
        }
        .navigationTitle(tr("账号与备份"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 「语音」
struct VoiceSettingsView: View {
    @AppStorage(Pref.voiceCues) private var voiceCues = false
    @AppStorage(Pref.voiceLanguage) private var voiceLanguage = SpeechLanguage.auto
    @AppStorage(Pref.voiceProvider) private var voiceProvider = VoiceProvider.onDevice
    /// 商店地区变了，这一页跟着变。没用到的不会触发刷新，所以在 body 里读一下
    @AppStorage(StoreRegion.key) private var region = ""

    var body: some View {
        let _ = region
        PageForm {
            Section {
                // 只有一种可选时不用选
                if VoiceProvider.allowed.count > 1 { NavigationLink { VoiceProviderView() } label: { LabeledContent(tr("由谁听懂"), value: voiceProvider.title) } }
                Picker(tr("说话的语言"), selection: $voiceLanguage) { ForEach(SpeechLanguage.allCases) { Text($0.title).tag($0) } }
            } footer: {
                Text(tr("每一页右下角都有话筒。没在训练时可以说「开始推日」「上次深蹲多少」。也可以说「新建推日模板，卧推 5 组 60 公斤 8 次，再加侧平举」「推日模板加上侧平举」，看过再存。训练时说「每边 20，8 个」，会先填好正要做的那一组；说「做完了」「做了 8 个」才打勾、开始休息。\n\n还可以说「加深蹲，4 组 8 个」「卧推再加一组」「这组是热身」「上次深蹲做了多少」。支持 Apple 智能的手机也听得懂「把卧推换成俯卧撑」「休息改成两分钟」「练完了」。说完就直接改，3 秒内可以点「撤销」，之后说「撤销」也行。") + (StoreRegion.allowsCloudVoice ? tr("选了 Claude 或 GPT 后，训练时一句话可以说好几件事，也能改长期计划，例如「以后周一卧推改成 5 组」，改计划前会先让你确认。") : "") + "\n\n" + tr("也可以对 Siri 说「用 GymGang 记一组」，这样说的会直接记上。还可以把「说一组」放到操作按钮、控制中心和锁屏底部。"))
            }
            Section {
                Toggle(tr("语音播报"), isOn: $voiceCues)
            } footer: {
                Text(tr("休息开始和结束时念出来，念的时候会压低正在播放的音乐。"))
            }
        }
        .navigationTitle(tr("语音"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
