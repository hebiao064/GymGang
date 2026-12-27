import Charts
import SwiftData
import SwiftUI

/// 近 7 / 30 天趋势
struct DietTrendsView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.kcalGoal) private var kcalGoal = 0.0
    @AppStorage(Pref.proteinGoal) private var proteinGoal = 0.0
    @AppStorage(Pref.carbsGoal) private var carbsGoal = 0.0
    @AppStorage(Pref.fatGoal) private var fatGoal = 0.0
    @AppStorage(Pref.waterGoalMl) private var waterGoal = 2000.0
    @State private var range = 7
    @State private var metric = DietMetric.kcal
    @State private var days: [DietDay]?
    @State private var selected: String?

    private var goal: Double {
        switch metric {
        case .kcal: kcalGoal
        case .protein: proteinGoal
        case .carbs: carbsGoal
        case .fat: fatGoal
        case .water: waterGoal
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker(tr("范围"), selection: $range) {
                    Text(tr("近 7 天")).tag(7)
                    Text(tr("近 30 天")).tag(30)
                }
                .pickerStyle(.segmented)
                ChipPicker(options: DietMetric.allCases.map { ($0, $0.title) }, selection: $metric)
                if let days {
                    chartCard(days)
                    summaryCard(days)
                    macroCard(days)
                } else {
                    ProgressView().padding(60)
                }
            }
            .padding()
        }
        .pageBackground()
        .navigationTitle(tr("饮食趋势"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: range) { load() }
        .onChange(of: metric) { selected = nil }
    }

    private func load() {
        selected = nil
        let today = Calendar.training.startOfDay(for: Date())
        guard let start = Calendar.training.date(byAdding: .day, value: 1 - range, to: today) else { return }
        let foods = (try? context.fetch(FetchDescriptor<FoodLog>(predicate: #Predicate { $0.date >= start }))) ?? []
        let water = (try? context.fetch(FetchDescriptor<WaterLog>(predicate: #Predicate { $0.date >= start }))) ?? []
        days = DietTrend.days(count: range, foods: foods.map { ($0.date, $0.nutrition) }, water: water.map { ($0.date, $0.ml) })
    }

    private func chartCard(_ days: [DietDay]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("每日\(metric.title)（\(metric.unit)）")).font(.headline)
            if days.contains(where: { $0.isRecorded(metric) }) {
                chart(days)
                if goal > 0 { Text(tr("虚线是目标 \(DietText.int(goal)) \(metric.unit)")).font(.caption).foregroundStyle(.secondary) }
            } else {
                ContentUnavailableView(tr("这段时间没有记录"), systemImage: "chart.bar").frame(height: 200)
            }
        }
        .card()
    }

    private func chart(_ days: [DietDay]) -> some View {
        // 30 天只标每隔 7 天的日期，避免重叠
        let labels = days.enumerated().filter { days.count <= 7 || (days.count - 1 - $0.offset) % 7 == 0 }.map(\.element.label)
        let top = max(days.map { $0.value(metric) }.max() ?? 0, goal)
        return Chart {
            ForEach(days) { day in
                BarMark(x: .value(tr("日期"), day.label), y: .value(metric.title, day.value(metric)), width: .ratio(0.6))
                    .foregroundStyle(Color.accentColor.opacity(selected == nil || selected == day.label ? 1 : 0.35))
                    .clipShape(.rect(topLeadingRadius: 4, topTrailingRadius: 4))
                    .accessibilityLabel(day.label)
                    .accessibilityValue("\(DietText.int(day.value(metric))) \(metric.unit)")
            }
            if goal > 0 {
                RuleMark(y: .value(tr("目标"), goal))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(tr("目标"))
            }
            if let selected, let day = days.first(where: { $0.label == selected }) {
                RuleMark(x: .value(tr("日期"), selected))
                    .foregroundStyle(.clear)
                    .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTip(title: day.label, value: day.isRecorded(metric) ? "\(DietText.int(day.value(metric))) \(metric.unit)" : tr("没有记录"))
                    }
            }
        }
        .chartXScale(domain: days.map(\.label))
        // 顶部留白给浮层
        .chartYScale(domain: 0...max(1, top * 1.2))
        .chartXAxis {
            AxisMarks(values: labels) { _ in AxisValueLabel(collisionResolution: .greedy(minimumSpacing: 4)) }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel { if let v = value.as(Double.self) { Text(DietText.int(v)) } }
            }
        }
        .chartXSelection(value: $selected)
        .frame(height: 220)
    }

    private func summaryCard(_ days: [DietDay]) -> some View {
        let recorded = days.filter { $0.isRecorded(metric) }.count
        return VStack(alignment: .leading, spacing: 12) {
            Text(tr("达标情况")).font(.headline)
            HStack {
                StatTile(value: DietText.int(DietTrend.average(metric, days)), label: tr("日均\(metric.unit)"))
                StatTile(value: "\(recorded) / \(days.count)", label: tr("有记录天数"))
                if goal > 0 { StatTile(value: "\(DietTrend.reached(metric, goal: goal, days))", label: tr("达标天数")) }
            }
            Text(goal > 0 ? tr("\(metric.reachedRule)。平均值只算有记录的日子。") : tr("设置目标后可以看达标天数。平均值只算有记录的日子。"))
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    /// 三大营养素的供能占比
    @ViewBuilder private func macroCard(_ days: [DietDay]) -> some View {
        let average = Nutrition(protein: DietTrend.average(.protein, days), carbs: DietTrend.average(.carbs, days), fat: DietTrend.average(.fat, days))
        if average.macroKcal > 0 {
            VStack(alignment: .leading, spacing: 14) {
                Text(tr("日均营养素与供能占比")).font(.headline)
                share(tr("蛋白质"), average.protein, 4, average.macroKcal)
                share(tr("碳水"), average.carbs, 4, average.macroKcal)
                share(tr("脂肪"), average.fat, 9, average.macroKcal)
            }
            .card()
        }
    }

    private func share(_ title: String, _ grams: Double, _ perGram: Double, _ total: Double) -> some View {
        let ratio = grams * perGram / total
        return VStack(spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(tr("\(DietText.int(grams)) 克 · \(DietText.int(ratio * 100))%")).foregroundStyle(.secondary)
            }
            .font(.subheadline.monospacedDigit())
            ProgressBar(progress: ratio)
        }
        .accessibilityElement(children: .combine)
    }
}
