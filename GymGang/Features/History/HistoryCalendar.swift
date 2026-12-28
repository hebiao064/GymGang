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

/// 月历：练过的日子是浅蓝圆，今天有蓝圈，安排了训练的下面有个点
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
            LazyVGrid(columns: columns, spacing: 6) { ForEach(HistoryMath.grid(for: month), id: \.self) { cell($0) } }
        }
        // 七列小格子放不下特大字号
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, -6)
    }

    // 用点按手势而不是 Button：左右滑动切换月份时不会误触到某一天
    private func cell(_ day: Date) -> some View {
        let data = days[day] ?? HistoryDay()
        let isToday = cal.isDateInToday(day), isSelected = selected == day, isTrained = !data.sessions.isEmpty
        return ZStack {
            if isSelected { Circle().fill(Color.brand) } else if isTrained { Circle().fill(Color.pale) }
            if isToday, !isSelected { Circle().strokeBorder(Color.brand, lineWidth: 2) }
            Text("\(cal.component(.day, from: day))").font(.callout.monospacedDigit().weight(isTrained || isToday ? .semibold : .regular)).foregroundStyle(isSelected ? Color.white : isTrained ? .onPale : .ink)
            if !data.plans.isEmpty, !isTrained { Circle().fill(isSelected ? Color.white : .link).frame(width: 5, height: 5).offset(y: 14) }
        }
        .frame(width: 42, height: 42)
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
