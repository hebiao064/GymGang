import SwiftData
import SwiftUI

/// 学员列表
struct CoachHomeView: View {
    private enum Sheet: Identifiable {
        case add, lesson(Client)
        var id: String {
            switch self {
            case .add: "add"
            case .lesson(let client): client.id.uuidString
            }
        }
    }

    @Environment(\.modelContext) private var context
    @AppStorage(CoachPref.lowLessons) private var threshold = CoachPref.defaultLowLessons
    @Query(sort: \Client.createdAt, order: .reverse) private var clients: [Client]
    @State private var search = ""
    @State private var showsArchived = false
    @State private var onlyLow = false
    @State private var showsStats = false
    @State private var sheet: Sheet?

    var body: some View {
        let active = clients.filter { $0.isArchived == showsArchived }
        let low = active.filter { isLow($0) }
        let list = (onlyLow ? low : active).filter { CoachMath.matches(name: $0.name, phone: $0.phone, goal: $0.goal, query: search) }
        List {
            if !showsArchived, search.isEmpty, !active.isEmpty {
                Section { overview(active) }
                if !low.isEmpty { Section { lowNotice(low.count) } }
            }
            Section {
                ForEach(list) { client in
                    NavigationLink { ClientDetailView(client: client) } label: { ClientRow(client: client, isLow: isLow(client)) }
                        .swipeActions(edge: .leading) {
                            if !client.isArchived { Button(tr("上课"), systemImage: "checkmark.circle") { sheet = .lesson(client) }.tint(.accentColor) }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(client.isArchived ? tr("恢复", "unarchive") : tr("归档"), systemImage: client.isArchived ? "arrow.uturn.backward" : "archivebox") { archive(client) }.tint(.orange)
                        }
                }
            }
        }
        .overlay { if list.isEmpty { empty(hasClients: !active.isEmpty) } }
        .searchable(text: $search, prompt: tr("姓名、电话或目标"))
        .navigationTitle(showsArchived ? tr("已归档学员") : tr("学员管理"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 在归档列表里添加的话，新学员不会出现在当前页面
            if !showsArchived { ToolbarItem(placement: .topBarTrailing) { Button(tr("添加学员"), systemImage: "plus") { sheet = .add } } }
            ToolbarItem(placement: .topBarTrailing) {
                Menu(tr("更多"), systemImage: "ellipsis.circle") {
                    Button(tr("全部学员统计"), systemImage: "chart.bar") { showsStats = true }
                    Toggle(isOn: $showsArchived) { Label(tr("查看已归档"), systemImage: "archivebox") }
                }
            }
        }
        .navigationDestination(isPresented: $showsStats) { CoachStatsView(client: nil) }
        .onChange(of: low.isEmpty) { if low.isEmpty { onlyLow = false } }
        .onChange(of: showsArchived) { onlyLow = false }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add: ClientEditor(client: nil)
            case .lesson(let client): LessonEditor(client: client, lesson: nil)
            }
        }
    }

    private func isLow(_ client: Client) -> Bool {
        !client.isArchived && CoachMath.isLow(remaining: client.remainingLessons, purchased: client.purchasedLessons, threshold: threshold)
    }

    private func overview(_ active: [Client]) -> some View {
        let month = CoachRange.month.period(anchor: Date(), from: Date(), to: Date())
        let lessons = active.flatMap { $0.lessons ?? [] }.filter { month.contains($0.date) }
        return HStack(alignment: .top, spacing: 8) {
            StatTile(value: "\(active.count)", label: tr("学员"))
            StatTile(value: "\(lessons.count)", label: tr("本月上课"))
            StatTile(value: "\(active.reduce(0) { $0 + max(0, $1.remainingLessons) })", label: tr("待上课时"))
        }
        .padding(.vertical, 6)
    }

    private func lowNotice(_ count: Int) -> some View {
        Button { onlyLow.toggle() } label: {
            HStack {
                Label(tr("\(count) 位学员课时不足"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Spacer()
                Text(onlyLow ? tr("显示全部") : tr("查看")).font(.subheadline)
            }
            .frame(minHeight: 32)
        }
    }

    @ViewBuilder private func empty(hasClients: Bool) -> some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if showsArchived {
            ContentUnavailableView(tr("没有已归档的学员"), systemImage: "archivebox", description: Text(tr("暂时不上课的学员可以归档，记录会保留")))
        } else if !hasClients {
            ContentUnavailableView {
                Label(tr("还没有学员"), systemImage: "person.2")
            } description: {
                Text(tr("添加学员后，可以登记购课、上课扣课，并查看上课统计"))
            } actions: {
                Button(tr("添加学员")) { sheet = .add }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func archive(_ client: Client) {
        client.isArchived.toggle()
        try? context.save()
    }
}

private struct ClientRow: View {
    let client: Client
    let isLow: Bool

    var body: some View {
        HStack(spacing: 12) {
            Avatar(person: .init(id: client.id.uuidString, name: client.name))
            VStack(alignment: .leading, spacing: 3) {
                Text(client.name).font(.headline).lineLimit(1)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(client.remainingLessons)").font(.title3.bold().monospacedDigit()).foregroundStyle(isLow ? .orange : .primary)
                Label(isLow ? tr("课时不足") : tr("剩余课时"), systemImage: "exclamationmark.triangle.fill").labelStyle(LowLabelStyle(isLow: isLow))
                    .font(.caption).foregroundStyle(isLow ? .orange : .secondary)
            }
            .fixedSize()
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("\(client.name)，剩余 \(client.remainingLessons) 节课\(isLow ? tr("，课时不足") : "")，\(detail)"))
    }

    private var detail: String {
        let last = (client.lessons ?? []).map(\.date).max().map { tr("上次上课 \(StatsFormat.ago($0))") } ?? tr("还没上过课")
        return client.goal.isEmpty ? last : "\(client.goal) · \(last)"
    }
}

/// 只有不足时才显示图标
private struct LowLabelStyle: LabelStyle {
    let isLow: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            if isLow { configuration.icon.imageScale(.small) }
            configuration.title
        }
    }
}
