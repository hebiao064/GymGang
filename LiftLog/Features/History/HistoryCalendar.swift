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

/// 月历大格子：日期、当日容量、训练名；计划用虚线
struct HistoryCalendar: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let month: Date
    let days: [Date: HistoryDay]
    let selected: Date?
    let onSelect: (Date) -> Void
    private let cal = Calendar.training

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 3, alignment: .top), count: 7)
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(HistoryMath.grid(for: month), id: \.self) { cell($0) }
        }
    }

    static var weekdays: some View {
        HStack(spacing: 3) {
            ForEach(Array(WeekdayText.letters(firstWeekday: 2).enumerated()), id: \.offset) {
                Text($0.element).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    // 用点按手势而不是 Button：左右滑动切换月份时不会误触到某一天
    private func cell(_ day: Date) -> some View {
        let data = days[day] ?? HistoryDay()
        let isToday = cal.isDateInToday(day)
        let isSelected = selected == day
        return VStack(spacing: 3) {
            Text("\(cal.component(.day, from: day))")
                .font(.subheadline.monospacedDigit().weight(isToday ? .bold : .regular))
                .foregroundStyle(isToday ? Color.accentColor : Color.primary)
                .frame(minHeight: 22)
            if !data.sessions.isEmpty {
                tag(amount(data.sessions), lines: 1).foregroundStyle(.white).background(Color.accentColor, in: .rect(cornerRadius: 4))
                tag(data.sessions.count == 1 ? data.sessions[0].name : tr("\(data.sessions.count) 次训练"), lines: 2)
                    .foregroundStyle(Color(.systemBackground)).background(Color.primary, in: .rect(cornerRadius: 4))
            }
            if let plan = data.plans.first {
                tag(data.plans.count == 1 ? plan.title : tr("\(data.plans.count) 个计划"), lines: 2)
                    .foregroundStyle(.secondary)
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2])).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 1)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .top)
        .background(isSelected ? Color.accentColor.opacity(0.16) : .clear, in: .rect(cornerRadius: 8))
        .opacity(cal.isDate(day, equalTo: month, toGranularity: .month) ? 1 : 0.35)
        .contentShape(.rect)
        .onTapGesture { onSelect(day) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(day, data))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func tag(_ text: String, lines: Int) -> some View {
        Text(text)
            .font(.caption2.weight(.medium).monospacedDigit())
            .lineLimit(lines)
            .minimumScaleFactor(0.75)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 2)
            .padding(.vertical, 1.5)
            .frame(maxWidth: .infinity)
    }

    /// 只有有氧或计时动作时没有容量，改显示时长
    private func amount(_ sessions: [HistorySession]) -> String {
        let volume = sessions.reduce(0) { $0 + $1.volumeKg }
        if volume > 0 { return HistoryText.compact(unit.fromKg(volume)) }
        return tr("\(Int(sessions.reduce(0) { $0 + $1.duration } / 60)) 分")
    }

    private func label(_ day: Date, _ data: HistoryDay) -> String {
        var parts = [HistoryText.day(day)]
        if cal.isDateInToday(day) { parts.append(tr("今天")) }
        parts += data.sessions.map(\.name)
        let volume = data.sessions.reduce(0) { $0 + $1.volumeKg }
        if volume > 0 { parts.append(tr("容量 \(unit.volume(volume))")) }
        parts += data.plans.map { tr("计划 \($0.title)") }
        return parts.joined(separator: tr("，"))
    }
}
