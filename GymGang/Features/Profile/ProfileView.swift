import SwiftData
import SwiftUI

/// 「我的」
struct ProfileView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(Pref.nickname) private var nickname = ""
    @AppStorage(Pref.cycleEnabled) private var cycleEnabled = false
    @AppStorage(Pref.coachEnabled) private var coachEnabled = false
    @State private var totals: ProfileTotals?
    /// 数据保存后加一，触发重新统计
    @State private var version = 0
    @State private var isNaming = false
    @State private var draftName = ""

    var body: some View {
        List {
            Section {
                identity
                stats
            }
            if AccountConfig.isAvailable {
                Section { NavigationLink { AccountView() } label: { AccountRow() } }
            }
            Section(tr("数据")) {
                link(tr("身体数据"), "figure.arms.open", .green) { BodyDataView() }
                link(tr("月报与年报"), "chart.bar.doc.horizontal", .blue) { ReportsView() }
                if cycleEnabled { link(tr("经期"), "drop.fill", .pink) { CycleView() } }
                link(tr("Apple 健康"), "heart.fill", .red) { HealthSettingsView() }
            }
            Section(tr("工具")) {
                link(tr("间歇计时"), "timer", .orange) { IntervalTimerView() }
                link(tr("动作视频分析"), "video.fill", .indigo) { LiftVideoHomeView() }
                if coachEnabled { link(tr("学员管理"), "person.2.fill", .teal) { CoachHomeView() } }
            }
            Section {
                link(tr("隐藏的动作"), "eye.slash.fill", .gray) { HiddenExercisesView() }
                link(tr("数据备份"), "externaldrive.fill", .brown) { BackupView() }
                link(tr("设置"), "gearshape.fill", .gray) { SettingsView() }
                link(tr("关于"), "info.circle.fill", .blue) { AboutView() }
            }
        }
        .navigationTitle(tr("我的"))
        .task(id: version) { await load() }
        .onDataSaved { version += 1 }
        .alert(tr("昵称"), isPresented: $isNaming) {
            TextField(tr("昵称"), text: $draftName)
            Button(tr("取消"), role: .cancel) {}
            Button(tr("保存")) { nickname = String(draftName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20)) }
        }
    }

    private var identity: some View {
        Button {
            draftName = nickname
            isNaming = true
        } label: {
            HStack(spacing: 14) {
                InitialAvatar(name: nickname, size: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(nickname.isEmpty ? tr("设置昵称") : nickname).font(.title3.bold()).foregroundStyle(.primary).lineLimit(1)
                    Text(encouragement).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "pencil").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(tr("修改昵称"))
    }

    private var encouragement: String {
        guard let totals else { return " " }
        if totals.days == 0 { return tr("完成第一次训练后，这里会显示累计数据") }
        return totals.streakWeeks > 1 ? tr("已连续 \(totals.streakWeeks) 周坚持训练") : tr("累计训练 \(totals.sessions) 次")
    }

    private var stats: some View {
        let t = totals ?? ProfileTotals()
        // 大字号时一行放不下四项
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: typeSize.isAccessibilitySize ? 2 : 4)
        return LazyVGrid(columns: columns, spacing: 12) {
            StatTile(value: "\(t.days)", label: tr("训练天数"))
            StatTile(value: HistoryText.compact(t.seconds / 3600, from: 100_000), label: tr("小时"))
            StatTile(value: HistoryText.compact(unit.fromKg(t.volumeKg)), label: tr("容量（\(unit.label)）"))
            StatTile(value: "\(t.streakWeeks)", label: tr("连续周数"))
        }
        .padding(.vertical, 6)
        .redacted(reason: totals == nil ? .placeholder : [])
    }

    private func link(_ title: String, _ icon: String, _ color: Color, @ViewBuilder destination: @escaping () -> some View) -> some View {
        NavigationLink { destination() } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon).font(.footnote).foregroundStyle(.white).frame(width: 28, height: 28).background(color, in: .rect(cornerRadius: 7))
            }
            .frame(minHeight: 32)
        }
    }

    private func load() async {
        // 连续保存时只算最后一次
        if totals != nil { try? await Task.sleep(for: .milliseconds(300)) }
        guard !Task.isCancelled, let data = await StatsData.load(context.container), !Task.isCancelled else { return }
        totals = ProfileTotals(data.workouts)
    }
}

/// 用名字首字做头像
struct InitialAvatar: View {
    let name: String
    var size: CGFloat = 44

    var body: some View {
        Circle().fill(Color.accentColor.gradient)
            .overlay {
                if let first = name.trimmingCharacters(in: .whitespaces).first {
                    Text(String(first).uppercased()).font(.system(size: size * 0.42, weight: .semibold))
                } else {
                    Image(systemName: "person.fill").font(.system(size: size * 0.42))
                }
            }
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
