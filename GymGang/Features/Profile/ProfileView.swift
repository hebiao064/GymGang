import PhotosUI
import SwiftData
import SwiftUI

/// 「我的」
struct ProfileView: View {
    @Environment(\.modelContext) private var context
    @Environment(Session.self) private var session
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(Pref.nickname) private var nickname = ""
    @AppStorage(Pref.cycleEnabled) private var cycleEnabled = false
    @AppStorage(Pref.coachEnabled) private var coachEnabled = false
    @AppStorage(Pref.dietEnabled) private var dietEnabled = false
    @AppStorage(MomentPref.autoPost) private var isAutoPosting = true
    @AppStorage(MomentPref.autoScope) private var scope = MomentScope.everyone
    @State private var totals: ProfileTotals?
    @State private var weightKg: Double?
    /// 数据保存后加一，触发重新统计
    @State private var version = 0
    @State private var path = NavigationPath()
    private enum Page: Hashable { case diet }
    private var store: MomentStore { .shared }
    private var account: AccountStore { .shared }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    identity
                    if AccountConfig.isAvailable {
                        row(tr("朋友"), "person.2", friends) { if store.isSignedIn { MomentFriendsView { path.append($0) } } else { AccountView() } }
                        row(tr("朋友圈"), "circle.hexagongrid", isAutoPosting ? tr("练完自动发到\(scope.title)") : tr("练完不自动发")) { MomentSettingsView() }
                    }
                    row(tr("杠铃和片"), "dumbbell", tr("杆 \(unit.number(BarWeight.current(for: .barbell, unit: unit))) \(unit.label)")) { GymEquipmentView() }
                    row(tr("语音"), "mic", "") { VoiceSettingsView() }
                    gap
                    row(tr("身体数据"), "figure.arms.open", weightKg.map { "\(unit.number($0)) \(unit.label)" } ?? "") { BodyDataView() }
                    row(tr("月报与年报"), "doc.text", "") { ReportsView() }
                    row(tr("Apple 健康"), "heart", "") { HealthSettingsView() }
                    row(tr("间歇计时"), "timer", "") { IntervalTimerView() }
                    row(tr("动作视频分析"), "video", "") { LiftVideoHomeView() }
                    if cycleEnabled { row(tr("经期"), "drop", "") { CycleView() } }
                    if dietEnabled { row(tr("饮食"), "fork.knife", "") { DietHomeView() } }
                    if coachEnabled { row(tr("学员管理"), "person.crop.rectangle.stack", "") { CoachHomeView() } }
                    gap
                    row(tr("账号与备份"), "externaldrive", AccountConfig.isAvailable ? backup : "") { AccountHubView() }
                    row(tr("设置"), "slider.horizontal.3", "") { SettingsView() }
                }
                .padding(.bottom, 16)
            }
            .pageBackground()
            .navigationTitle(tr("我的"))
            .toolbar(.hidden, for: .navigationBar)
            .momentDestinations { path.append($0) }
            .navigationDestination(for: Page.self) { _ in DietHomeView() }
        }
        .onChange(of: session.opensDiet, initial: true) {
            guard session.opensDiet else { return }
            session.opensDiet = false
            path = NavigationPath([Page.diet])
        }
        .task(id: version) { await load() }
        .onDataSaved { version += 1 }
    }

    private var identity: some View {
        NavigationLink { NameCardView() } label: {
            HStack(spacing: 16) {
                Avatar(person: store.me?.person ?? .init(id: "", name: nickname), size: 68)
                VStack(alignment: .leading, spacing: 2) {
                    Text(nickname.isEmpty ? tr("起个名字") : nickname).font(.title.bold()).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.6)
                    Text(encouragement).font(.subheadline).foregroundStyle(Color.ink2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 18)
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
    private var friends: String {
        guard store.isSignedIn else { return tr("登录后加朋友") }
        guard let me = store.me else { return "" }
        return me.requests > 0 ? tr("\(me.requests) 个新请求") : tr("\(me.friends) 位")
    }
    private var backup: String {
        if case .failed = account.phase { return tr("没有同步成功") }
        return account.profile == nil ? tr("未登录") : ""
    }

    private var gap: some View { Color.clear.frame(height: 14) }

    private func row(_ title: String, _ symbol: String, _ detail: String, @ViewBuilder destination: @escaping () -> some View) -> some View {
        NavigationLink { destination() } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 21)).foregroundStyle(Color.ink).frame(width: 28).accessibilityHidden(true)
                Text(title).foregroundStyle(Color.ink)
                Text(detail).font(.subheadline.monospacedDigit()).foregroundStyle(Color.ink2).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 54)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        // 连续保存时只算最后一次
        if totals != nil { try? await Task.sleep(for: .milliseconds(300)) }
        DietService.showIfUsed(in: context)
        let kind = BodyMetricKind.weight.rawValue
        var latest = FetchDescriptor<BodyMetric>(predicate: #Predicate { $0.kindRaw == kind }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        latest.fetchLimit = 1
        weightKg = try? context.fetch(latest).first?.value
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
                TextField(tr("昵称"), text: $name).font(.title3).submitLabel(.done).onSubmit(save).padding(.horizontal, 18).frame(minHeight: 56).background(Color.fill2, in: .capsule).padding(.top, 10).accessibilityIdentifier("nickname")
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
        List {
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

    var body: some View {
        Form {
            Section {
                NavigationLink { VoiceProviderView() } label: { LabeledContent(tr("由谁听懂"), value: voiceProvider.title) }
                Picker(tr("说话的语言"), selection: $voiceLanguage) { ForEach(SpeechLanguage.allCases) { Text($0.title).tag($0) } }
            } footer: {
                Text(tr("每一页右下角都有话筒。没在训练时可以说「开始推日」「上次深蹲多少」。训练时说出重量和次数就会记下，例如「每边 20，做了 8 个」「四组都是 60 公斤 10 个」「跟刚才一样」。\n\n还可以说「加深蹲，4 组 8 个」「卧推再加一组」「上次深蹲做了多少」。支持 Apple 智能的手机也听得懂「把卧推换成俯卧撑」「休息改成两分钟」「练完了」。说完就直接改，3 秒内可以点「撤销」，之后说「撤销」也行。选了 Claude 或 GPT 后，训练时一句话可以说好几件事，也能改长期计划，例如「以后周一卧推改成 5 组」，改计划前会先让你确认。\n\n也可以对 Siri 说「用 GymGang 记一组」，或把「说一组」放到操作按钮、控制中心和锁屏底部。"))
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
