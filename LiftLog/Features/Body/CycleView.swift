import Charts
import SwiftData
import SwiftUI

/// 经期记录
struct CycleView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \CycleDay.date) private var records: [CycleDay]
    @State private var month = Date()
    @State private var editing: EditingDay?
    @State private var isAddingRange = false

    fileprivate struct EditingDay: Identifiable {
        let date: Date
        var id: Date { date }
    }

    var body: some View {
        let summary = CycleMath.summary(bleeding: records.filter { $0.flow > 0 }.map(\.date))
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                CycleStatusCard(summary: summary) { editing = EditingDay(date: Calendar.training.startOfDay(for: Date())) }
                calendarCard(summary)
                if let average = summary.averageCycle, let period = summary.averagePeriod {
                    HStack {
                        StatTile(value: tr("\(average) 天"), label: tr("平均周期"))
                        StatTile(value: tr("\(period) 天"), label: tr("平均经期"))
                        StatTile(value: tr("\(summary.periods.count) 次", "periods"), label: tr("已记录"))
                    }
                    .card()
                }
                if summary.cycles.contains(where: \.isCounted) {
                    SectionTitle(tr("周期长度"))
                    CycleTrendChart(cycles: summary.cycles.filter(\.isCounted).suffix(8)).card()
                }
                if !summary.periods.isEmpty {
                    SectionTitle(tr("历次记录"))
                    history(summary).card()
                }
                SectionTitle(tr("训练参考"))
                CycleTrainingCard(phase: CycleMath.phase(summary))
                Text(tr("以上均为按日期推算的参考，个体差异很大，不能用于避孕、备孕或诊断。如果连续三个月没来、周期突然明显变化，或疼痛影响生活，建议咨询医生。\n经期数据只保存在这台设备上，不会写入 Apple 健康。"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
        }
        .pageBackground()
        .navigationTitle(tr("经期"))
        .toolbar { Button(tr("补记一段经期"), systemImage: "calendar.badge.plus") { isAddingRange = true } }
        .sheet(item: $editing) { CycleDaySheet(date: $0.date) }
        .sheet(isPresented: $isAddingRange) { CycleRangeSheet() }
    }

    // MARK: 月历

    private func calendarCard(_ summary: CycleMath.Summary) -> some View {
        let cal = Calendar.training
        let byDay = Dictionary(records.map { (cal.startOfDay(for: $0.date), $0) }, uniquingKeysWith: { a, _ in a })
        let isThisMonth = cal.isDate(month, equalTo: Date(), toGranularity: .month)
        return VStack(spacing: 8) {
            HStack {
                Button(tr("上个月"), systemImage: "chevron.left") { move(-1) }.labelStyle(.iconOnly).frame(width: 44, height: 44)
                Spacer()
                Text(month.formatted(.dateTime.year().month().locale(.app))).font(.headline)
                if !isThisMonth { Button(tr("回到本月")) { month = Date() }.font(.subheadline).frame(minHeight: 44) }
                Spacer()
                Button(tr("下个月"), systemImage: "chevron.right") { move(1) }.labelStyle(.iconOnly).frame(width: 44, height: 44)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 4) {
                ForEach(Array(WeekdayText.letters(firstWeekday: 2).enumerated()), id: \.offset) {
                    Text($0.element).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                ForEach(Array(CycleMath.monthGrid(month).enumerated()), id: \.offset) { _, day in
                    if let day {
                        CycleDayCell(day: day, record: byDay[day], mark: mark(day, summary.forecast)) { editing = EditingDay(date: day) }
                    } else {
                        Color.clear.frame(height: 44)
                    }
                }
            }
            CycleLegend()
        }
        .card(padding: 12)
    }

    private func mark(_ day: Date, _ forecast: CycleMath.Forecast?) -> CycleDayCell.Mark? {
        guard let f = forecast else { return nil }
        if day >= f.next, day <= f.nextEnd { return .period }
        return f.ovulation.contains(day) ? .ovulation : nil
    }

    private func move(_ n: Int) { month = Calendar.training.date(byAdding: .month, value: n, to: month) ?? month }

    private func history(_ summary: CycleMath.Summary) -> some View {
        let lengths = Dictionary(summary.cycles.map { ($0.start, $0) }, uniquingKeysWith: { a, _ in a })
        return VStack(spacing: 0) {
            ForEach(Array(summary.periods.reversed().prefix(12).enumerated()), id: \.element.id) { i, p in
                if i > 0 { Divider() }
                Button { month = p.start } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("\(BodyDate.friendly(p.start)) 开始"))
                            if let c = lengths[p.start], !c.isCounted {
                                Text(tr("间隔较长，可能有漏记，未计入平均")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(tr("经期 \(p.days) 天"))
                            Text(lengths[p.start].map { tr("周期 \($0.length) 天") } ?? tr("当前周期")).font(.caption).foregroundStyle(.secondary)
                        }
                        .monospacedDigit()
                    }
                    .frame(minHeight: 52)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(tr("在月历中查看"))
            }
        }
    }
}

// MARK: - 状态

private struct CycleStatusCard: View {
    let summary: CycleMath.Summary
    let recordToday: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(headline).font(.title2.bold())
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Button(action: recordToday) { Label(tr("记录今天"), systemImage: "drop.fill").frame(maxWidth: .infinity, minHeight: 28) }
                .buttonStyle(.borderedProminent)
        }
        .card()
    }

    private var headline: String {
        guard let day = CycleMath.dayOfCycle(summary) else { return tr("还没有记录") }
        // 太久没记录时，天数没有意义
        return day > CycleMath.maxLength + 30 ? tr("很久没有记录了") : tr("周期第 \(day) 天")
    }

    private var detail: String {
        switch summary.prediction {
        case .insufficient(let have):
            return tr("已有 \(have) 个完整周期。至少需要 \(CycleMath.minCycles) 个（连续三次经期的开始日期）才能预测，可以用右上角补记以前的经期。")
        case .stale:
            return tr("距离上次记录较久，记录最近一次经期后会重新预测。")
        case .ready(let f):
            let left = BodyDate.days(from: Date(), to: f.next)
            let margin = tr("（前后约 \(f.margin) 天）")
            let when = left > 0 ? tr("预计 \(left) 天后来，约 \(BodyDate.short(f.next))\(margin)") : left == 0 ? tr("预计今天来\(margin)") : tr("比预计晚 \(-left) 天")
            let ovulation = tr("大致排卵窗口 \(BodyDate.short(f.ovulation.lowerBound))–\(BodyDate.short(f.ovulation.upperBound))")
            return left > 0 ? "\(when)\n\(ovulation)" : when
        }
    }
}

// MARK: - 月历零件

private enum CycleStyle {
    static func opacity(_ flow: Int) -> Double { [0, 0.3, 0.6, 1][min(max(flow, 0), 3)] }
    static var flowTitles: [String] { [tr("无"), tr("少"), tr("中"), tr("多")] }
    /// 存进记录里的是中文原名
    static let symptoms = [trKey("痛经"), trKey("腹胀"), trKey("腰酸"), trKey("头痛"), trKey("乳房胀痛"), trKey("疲劳"), trKey("失眠"), trKey("情绪波动"), trKey("食欲变化"), trKey("长痘")]
}

private struct CycleDayCell: View {
    enum Mark { case period, ovulation }
    let day: Date
    let record: CycleDay?
    let mark: Mark?
    let action: () -> Void

    var body: some View {
        let flow = record?.flow ?? 0
        let hasDetail = record.map { !$0.symptoms.isEmpty || !$0.note.isEmpty } ?? false
        let isToday = Calendar.training.isDateInToday(day)
        let isFuture = day > Date()
        // 不用 disabled：它会把未来日子上的预测标记一起变淡
        Button { if !isFuture { action() } } label: {
            VStack(spacing: 2) {
                Text("\(Calendar.training.component(.day, from: day))")
                    .font(.callout.weight(isToday ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(flow == 3 ? Color.white : isToday ? .accentColor : isFuture ? .secondary : .primary)
                    .frame(width: 34, height: 34)
                    .background(Color.pink.opacity(CycleStyle.opacity(flow)), in: .circle)
                    .overlay {
                        if flow == 0, let mark {
                            Circle().strokeBorder(mark == .period ? Color.pink : .teal, style: StrokeStyle(lineWidth: 1.5, dash: mark == .period ? [3, 3] : []))
                        }
                    }
                Circle().fill(.secondary).frame(width: 4, height: 4).opacity(hasDetail ? 1 : 0)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityRemoveTraits(isFuture ? .isButton : [])
        .accessibilityLabel(label(flow: flow, hasDetail: hasDetail, isToday: isToday))
    }

    private func label(flow: Int, hasDetail: Bool, isToday: Bool) -> String {
        var parts = [day.formatted(.dateTime.month().day().locale(.app))]
        if isToday { parts.append(tr("今天")) }
        if flow > 0 { parts.append(tr("经期，流量\(CycleStyle.flowTitles[min(flow, 3)])")) }
        else if let mark { parts.append(mark == .period ? tr("预计经期") : tr("大致排卵窗口")) }
        if hasDetail { parts.append(tr("有症状或备注")) }
        return parts.joined(separator: tr("，"))
    }
}

private struct CycleLegend: View {
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), alignment: .leading)], alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(1..<4) { Circle().fill(Color.pink.opacity(CycleStyle.opacity($0))).frame(width: 10, height: 10) }
                Text(tr("流量少到多"))
            }
            HStack(spacing: 6) {
                Circle().strokeBorder(Color.pink, style: StrokeStyle(lineWidth: 1.5, dash: [2, 2])).frame(width: 12, height: 12)
                Text(tr("预计经期"))
            }
            HStack(spacing: 6) {
                Circle().strokeBorder(Color.teal, lineWidth: 1.5).frame(width: 12, height: 12)
                Text(tr("排卵窗口"))
            }
            HStack(spacing: 6) {
                Circle().fill(.secondary).frame(width: 4, height: 4)
                Text(tr("症状或备注"))
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .padding(.top, 4)
        .accessibilityHidden(true)
    }
}

private struct CycleTrendChart: View {
    let cycles: [CycleMath.Cycle]
    @State private var selected: String?
    private static func key(_ c: CycleMath.Cycle) -> String { String(Int(c.start.timeIntervalSince1970)) }

    var body: some View {
        let picked = cycles.first { Self.key($0) == selected }
        Chart {
            ForEach(cycles) { c in
                BarMark(x: .value(tr("开始日期"), Self.key(c)), y: .value(tr("天数"), c.length), width: .fixed(20))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .foregroundStyle(Color.accentColor)
                    .opacity(picked == nil || picked?.id == c.id ? 1 : 0.4)
                    .accessibilityLabel(tr("\(BodyDate.full(c.start)) 开始"))
                    .accessibilityValue(tr("\(c.length) 天"))
            }
            if let picked {
                RuleMark(x: .value(tr("开始日期"), Self.key(picked)))
                    .foregroundStyle(.clear)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTip(title: tr("\(BodyDate.full(picked.start)) 开始"), value: tr("\(picked.length) 天"))
                    }
            }
        }
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks { v in
                // 类别用时间戳避免跨年重复，标签只显示月/日
                if let s = v.as(String.self), let c = cycles.first(where: { Self.key($0) == s }) {
                    AxisValueLabel { Text(BodyDate.short(c.start)).font(.caption2).lineLimit(1).fixedSize() }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel().font(.caption2)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(height: 180)
    }
}

// MARK: - 训练参考

private struct CycleTrainingCard: View {
    let phase: CycleMath.Phase?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let phase {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(phase)).font(.headline)
                    Text(text(phase)).font(.subheadline)
                }
                Divider()
            }
            Text(tr("周期对力量表现的影响因人而异，平均来看也不大。不必按阶段硬性改计划，以当天的感受、RPE 和睡眠为准；需要调整时，先减组数，再减重量。"))
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    private func title(_ p: CycleMath.Phase) -> String {
        switch p {
        case .period: tr("现在：经期")
        case .follicular: tr("现在：大致在卵泡期")
        case .ovulation: tr("现在：大致在排卵窗口")
        case .luteal: tr("现在：大致在黄体期")
        case .late: tr("现在：预计的日期已到")
        }
    }

    private func text(_ p: CycleMath.Phase) -> String {
        switch p {
        case .period: tr("有人会疲劳或腹部不适，也有人完全不受影响，可以照常训练。不舒服时，缩短训练或换成低强度活动都可以。")
        case .follicular: tr("有些人觉得这段时间精力更好，但研究结论并不一致。按原计划推进，不需要刻意加量。")
        case .ovulation: tr("没有可靠证据表明这几天必须避开大重量。照常做好热身，留意动作质量即可。")
        case .luteal: tr("体温会略高，有人更容易疲劳、睡不好或食欲增加。注意补水；同样的重量感觉更吃力时，可以下调一些。")
        case .late: tr("推迟几天很常见，压力、睡眠、能量摄入不足和训练量突然增加都可能有影响。")
        }
    }
}

// MARK: - 编辑

private extension ModelContext {
    /// 某一天的经期记录
    func cycleDays(from start: Date, to end: Date) -> [CycleDay] {
        (try? fetch(FetchDescriptor<CycleDay>(predicate: #Predicate { $0.date >= start && $0.date < end }, sortBy: [SortDescriptor(\.date)]))) ?? []
    }
}

private struct CycleDaySheet: View {
    let date: Date
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var flow = 0
    @State private var symptoms: Set<String> = []
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("流量")) {
                    Picker(tr("流量"), selection: $flow) {
                        ForEach(0..<4) { Text(CycleStyle.flowTitles[$0]).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section(tr("症状")) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                        ForEach(CycleStyle.symptoms + symptoms.subtracting(CycleStyle.symptoms).sorted(), id: \.self, content: chip)
                    }
                    .padding(.vertical, 4)
                }
                Section(tr("备注")) { TextField(tr("可选"), text: $note, axis: .vertical).lineLimit(2...5) }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(BodyDate.friendly(date))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存"), action: save) }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium, .large])
    }

    private func chip(_ name: String) -> some View {
        let on = symptoms.contains(name)
        return Button { if on { symptoms.remove(name) } else { symptoms.insert(name) } } label: {
            Text(name)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(on ? Color(.systemBackground) : .primary)
                .background(on ? Color.primary : Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var existing: [CycleDay] {
        context.cycleDays(from: date, to: Calendar.training.date(byAdding: .day, value: 1, to: date) ?? date)
    }

    private func load() {
        guard let record = existing.first else { return }
        flow = min(max(record.flow, 0), 3)
        symptoms = Set(record.symptoms.split(separator: ",").map(String.init))
        note = record.note
    }

    private func save() {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let records = existing
        if flow == 0, symptoms.isEmpty, note.isEmpty {
            records.forEach(context.delete)
        } else {
            let record = records.first ?? CycleDay(date: CycleMath.stamp(date), flow: flow)
            if records.isEmpty { context.insert(record) }
            record.flow = flow
            record.symptoms = symptoms.sorted().joined(separator: ",")
            record.note = note
        }
        try? context.save()
        dismiss()
    }
}

/// 一次补记几天，方便录入以前的经期
private struct CycleRangeSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var start = Calendar.training.startOfDay(for: Date())
    @State private var days = 5
    @State private var flow = 2

    /// 不能记录未来的日子
    private var maxDays: Int { max(1, min(14, BodyDate.days(from: start, to: Date()) + 1)) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(tr("开始日期"), selection: $start, in: ...Date(), displayedComponents: .date)
                    Stepper(tr("持续 \(min(days, maxDays)) 天"), value: Binding { min(days, maxDays) } set: { days = $0 }, in: 1...maxDays)
                    Picker(tr("流量"), selection: $flow) {
                        ForEach(1..<4) { Text(CycleStyle.flowTitles[$0]).tag($0) }
                    }
                } footer: {
                    Text(tr("已经记录过流量的日子会保持原样。保存后可以在月历里逐日修改。"))
                }
            }
            .navigationTitle(tr("补记经期"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存"), action: save) }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        let cal = Calendar.training
        let first = cal.startOfDay(for: start)
        for i in 0..<min(days, maxDays) {
            guard let day = cal.date(byAdding: .day, value: i, to: first), let next = cal.date(byAdding: .day, value: 1, to: day) else { continue }
            if let record = context.cycleDays(from: day, to: next).first {
                if record.flow == 0 { record.flow = flow }
            } else {
                context.insert(CycleDay(date: CycleMath.stamp(day), flow: flow))
            }
        }
        try? context.save()
        dismiss()
    }
}
