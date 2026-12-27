import SwiftData
import SwiftUI

/// 管理一个月的训练：多选删除、同一天内拖动排序
struct HistoryManageView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let month: Date
    @State private var sessions: [HistorySession]?
    @State private var version = 0
    @State private var selection: Set<UUID> = []
    @State private var confirming = false
    @State private var confirmTitle = ""
    @State private var confirmMessage = ""

    private var days: [(day: Date, sessions: [HistorySession])] {
        HistoryMath.byDay(sessions ?? []).map { ($0.key, $0.value) }.sorted { $0.0 > $1.0 }
    }

    var body: some View {
        let days = days
        NavigationStack {
            List(selection: $selection) {
                ForEach(days, id: \.day) { day, sessions in
                    Section(HistoryText.day(day)) {
                        ForEach(sessions) { HistoryRow(session: $0).moveDisabled(sessions.count < 2) }
                            .onMove { move(sessions, from: $0, to: $1) }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .overlay {
                if sessions == nil {
                    ProgressView()
                } else if days.isEmpty {
                    ContentUnavailableView(tr("这个月没有训练"), systemImage: "calendar")
                }
            }
            .safeAreaInset(edge: .top) {
                if days.contains(where: { $0.sessions.count > 1 }) {
                    Text(tr("拖动右侧把手可以调整同一天内的顺序")).font(.footnote).foregroundStyle(.secondary).padding(.vertical, 6)
                }
            }
            .navigationTitle(tr("管理 \(HistoryText.month(month))"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    let all = Set((sessions ?? []).map(\.id))
                    Button(selection == all && !all.isEmpty ? tr("取消全选") : tr("全选")) { selection = selection == all ? [] : all }.disabled(all.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) { Button(tr("完成")) { dismiss() } }
                ToolbarItem(placement: .bottomBar) {
                    Button(selection.isEmpty ? tr("选择要删除的训练") : tr("删除 \(selection.count) 次训练"), role: .destructive, action: confirm)
                        .tint(.red)
                        .disabled(selection.isEmpty)
                }
            }
            .alert(confirmTitle, isPresented: $confirming) {
                Button(tr("取消"), role: .cancel) {}
                Button(tr("删除"), role: .destructive, action: deleteSelected)
            } message: {
                Text(confirmMessage)
            }
            .task(id: version) {
                guard let interval = Calendar.training.dateInterval(of: .month, for: month) else { return }
                if context.hasChanges { try? context.save() }
                let result = await HistoryLoader.sessions(context.container, in: interval)
                if !Task.isCancelled { sessions = result }
            }
            .onDataSaved { version += 1 }
        }
    }

    private func confirm() {
        confirmTitle = tr("删除 \(selection.count) 次训练？")
        confirmMessage = HistoryActions.deleteMessage(HistoryActions.workouts(selection, in: context))
        confirming = true
    }

    private func deleteSelected() {
        let targets = HistoryActions.workouts(selection, in: context)
        withAnimation { sessions?.removeAll { selection.contains($0.id) } }
        selection = []
        HistoryActions.delete(targets, in: context)
    }

    private func move(_ list: [HistorySession], from: IndexSet, to: Int) {
        var ids = list.map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        let orders = Dictionary(zip(ids, HistoryMath.dayOrders(count: ids.count)), uniquingKeysWith: { a, _ in a })
        // 先改界面上的数据，避免重新读取前列表弹回原位
        if var all = sessions {
            for i in all.indices { if let order = orders[all[i].id] { all[i].dayOrder = order } }
            sessions = all
        }
        HistoryActions.reorder(orders, in: context)
    }
}
