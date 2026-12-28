import SwiftData
import SwiftUI

/// 全部训练，可按训练名或动作名搜索
struct HistorySearchView: View {
    @Environment(\.modelContext) private var context
    @State private var items: [(session: HistorySession, text: String)]?
    @State private var query = ""
    @State private var version = 0

    private var months: [(month: Date, sessions: [HistorySession])] {
        let found = (items ?? []).filter { HistoryMath.matches($0.text, query: query) }.map(\.session)
        return Dictionary(grouping: found) { Calendar.training.monthStart($0.start) }
            .map { ($0.key, $0.value.sorted { $0.start > $1.start }) }
            .sorted { $0.0 > $1.0 }
    }

    var body: some View {
        let months = months
        PageList {
            ForEach(months, id: \.month) { month, sessions in
                Section(tr("\(HistoryText.month(month)) · \(sessions.count) 次")) {
                    ForEach(sessions) { session in
                        NavigationLink { HistoryWorkoutPage(id: session.id) } label: { HistoryRow(session: session, showsDate: true) }
                    }
                }
            }
        }
        .overlay {
            if items == nil {
                ProgressView()
            } else if months.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView(tr("还没有训练记录"), systemImage: "calendar", description: Text(tr("完成第一次训练后会出现在这里")))
                } else {
                    ContentUnavailableView(tr("没有找到「\(query)」"), systemImage: "magnifyingglass", description: Text(tr("换个训练名或动作名试试")))
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: tr("训练名或动作名"))
        .autocorrectionDisabled()
        .navigationTitle(tr("全部训练"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: version) {
            if context.hasChanges { try? context.save() }
            let loaded = await HistoryLoader.sessions(context.container)
            if !Task.isCancelled { items = loaded.map { ($0, HistoryMath.searchText($0)) } }
        }
        .onDataSaved { version += 1 }
    }
}
