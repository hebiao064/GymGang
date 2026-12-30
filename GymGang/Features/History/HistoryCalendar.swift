import SwiftUI

struct HistoryPlan: Identifiable {
    var id: UUID
    var date: Date
    var title: String
    var programName: String
    var exerciseCount: Int
}

struct HistoryDay {
    var sessions: [HistorySession] = []
    var plans: [HistoryPlan] = []
}

/// 月历：练过的日子是橙色方块，写着练了什么；今天有蓝圈，安排了训练的下面有个点
struct HistoryCalendar: View {
    let month: Date
    let days: [Date: HistoryDay]
    let selected: Date?
    let onSelect: (Date) -> Void
    private let cal = Calendar.training

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7)
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                ForEach(Array(WeekdayText.letters(firstWeekday: 2).enumerated()), id: \.offset) { Text($0.element).font(.footnote).foregroundStyle(Color.ink2).frame(maxWidth: .infinity) }
            }
            .accessibilityHidden(true)
            LazyVGrid(columns: columns, spacing: 4) { ForEach(HistoryMath.grid(for: month), id: \.self) { cell($0) } }
        }
        // 七列小格子放不下特大字号
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    // 用点按手势而不是 Button：左右滑动切换月份时不会误触到某一天
    private func cell(_ day: Date) -> some View {
        let data = days[day] ?? HistoryDay()
        let isToday = cal.isDateInToday(day), isSelected = selected == day, isTrained = !data.sessions.isEmpty
        let name = data.sessions.last?.name ?? ""
        return VStack(spacing: -1) {
            Text("\(cal.component(.day, from: day))").font(.din(16, relativeTo: .callout))
            if isTrained { Text(HistoryText.mark(name)).font(.fixed(10, .semibold)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 2) } else if !data.plans.isEmpty { Circle().fill(isSelected ? Color.onBrand : .link).frame(width: 5, height: 5).padding(.top, 3) }
        }
        .foregroundStyle(isSelected ? Color.onBrand : isTrained ? .onTrained : isToday ? .ink : .ink2)
        .frame(width: 40, height: 38)
        .background(isSelected ? Color.brand : isTrained ? .trained : .clear, in: .rect(cornerRadius: 11))
        .overlay { if isToday, !isSelected { RoundedRectangle(cornerRadius: isTrained ? 13 : 11).strokeBorder(Color.brand, lineWidth: 2).padding(isTrained ? -3 : 0) } }
        .frame(maxWidth: .infinity, minHeight: 44)
        .opacity(cal.isDate(day, equalTo: month, toGranularity: .month) ? 1 : 0.35)
        .contentShape(.rect)
        .onTapGesture { onSelect(day) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(day, data))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func label(_ day: Date, _ data: HistoryDay) -> String {
        var parts = [HistoryText.day(day)]
        if cal.isDateInToday(day) { parts.append(tr("今天")) }
        parts += data.sessions.map(\.name)
        parts += data.plans.map { tr("计划 \($0.title)") }
        return parts.joined(separator: tr("，"))
    }
}
