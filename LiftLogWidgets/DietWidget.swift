import SwiftUI
import WidgetKit

struct DietWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "diet", provider: SnapshotProvider()) { DietWidgetView(entry: $0).widgetShell("diet") }
            .configurationDisplayName("今日饮食")
            .description("今天吃了多少热量和蛋白质。")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct DietWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let diet = entry.snapshot.diet(on: entry.date, calendar: .widget)
        if family == .systemMedium {
            HStack(spacing: 20) {
                kcal(diet).frame(width: 118)
                VStack(spacing: 8) {
                    WidgetBar(title: tr("蛋白质"), value: diet.protein, goal: diet.proteinGoal, unit: "g")
                    WidgetBar(title: tr("碳水"), value: diet.carbs, goal: diet.carbsGoal, unit: "g")
                    WidgetBar(title: tr("脂肪"), value: diet.fat, goal: diet.fatGoal, unit: "g")
                    WidgetBar(title: tr("饮水"), value: diet.waterMl, goal: diet.waterGoalMl, unit: "ml")
                }
            }
        } else {
            VStack(spacing: 8) {
                kcal(diet)
                WidgetBar(title: tr("蛋白质"), value: diet.protein, goal: diet.proteinGoal, unit: "g")
            }
        }
    }

    /// 设了热量目标显示圆环，没设只显示数字
    private func kcal(_ diet: WidgetSnapshot) -> some View {
        let left = diet.kcalGoal - diet.kcalEaten
        return ZStack {
            if diet.kcalGoal > 0 {
                Circle().stroke(Color.brand.opacity(0.2), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: min(1, max(0, diet.kcalEaten / diet.kcalGoal)))
                    .stroke(Color.brand, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .widgetAccentable()
            }
            VStack(spacing: 0) {
                if diet.kcalGoal <= 0 { WidgetHeader(title: tr("今日饮食"), symbol: "fork.knife").padding(.bottom, 6) }
                Text(WidgetSnapshot.compact(diet.kcalEaten))
                    .font(.system(size: diet.kcalGoal <= 0 ? 34 : family == .systemMedium ? 22 : 17, weight: .bold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(tr("千卡")).font(.system(size: 10)).foregroundStyle(.secondary)
                if diet.kcalGoal > 0 {
                    Text(left >= 0 ? tr("还剩 \(WidgetSnapshot.compact(left))") : tr("超出 \(WidgetSnapshot.compact(-left))"))
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(diet.kcalGoal > 0 ? 13 : 0)
        }
        .padding(diet.kcalGoal > 0 ? 4 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
