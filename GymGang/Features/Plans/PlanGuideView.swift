import SwiftUI

/// 怎么选计划
struct PlanGuideView: View {
    private struct Choice: Identifiable {
        let id = UUID()
        let condition: String
        let keys: [String]
    }
    private let byDays: [Choice] = [
        Choice(condition: tr("2 天"), keys: ["basic_twice"]),
        Choice(condition: tr("3 天，刚开始练"), keys: ["basic_full_3", "women_full_3", "dumbbell_start_3"]),
        Choice(condition: tr("3 天，有基础"), keys: ["full_3", "ppl_3", "women_split_3"]),
        Choice(condition: tr("4 天"), keys: ["upper_lower_4", "split_4", "women_glute_4"]),
        Choice(condition: tr("5–6 天，恢复好"), keys: ["frequency_5", "split_5", "ppl_6"]),
    ]
    private let byNeed: [Choice] = [
        Choice(condition: tr("在家练，没有器材"), keys: ["home_bodyweight_3", "home_shape_4"]),
        Choice(condition: tr("只有哑铃"), keys: ["dumbbell_start_3", "dumbbell_4"]),
        Choice(condition: tr("想减脂"), keys: ["cut_circuit_3", "cut_strength_cardio_4"]),
        Choice(condition: tr("想提高三大项"), keys: ["strength_base_3", "strength_wave_4", StrengthCycle.key]),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                step(1, tr("先看能坚持几天"), tr("选忙的那几周也能做到的天数，而不是理想天数。每周稳定练 3 次，比计划 6 次实际练 2 次有效得多。"), byDays)
                step(2, tr("再看器材和目标"), tr("计划要和手边的器材对得上。目标一次只选一个，练完一个周期再换。"), byNeed)
                VStack(alignment: .leading, spacing: 10) {
                    title(3, tr("练起来以后"))
                    ForEach([
                        tr("第一周留有余力，每组结束时觉得还能做 2–3 次。"),
                        tr("所有组都做到目标次数后，下次小幅加重。"),
                        tr("至少坚持 6 周再判断效果，不要每周换计划。"),
                        tr("落后部位先用常规计划打基础，半年后再考虑专攻。"),
                        tr("关节刺痛不是正常酸痛，换动作或休息，持续不适请就医。"),
                    ], id: \.self) { text in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                            Text(text).foregroundStyle(.secondary)
                        }
                    }
                }
                .card()
                NavigationLink { PlanBuilderView() } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr("都不合适？")).font(.headline)
                            Text(tr("用智能定制，按天数、时长和器材生成一份")).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .card()
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
        .pageBackground()
        .navigationTitle(tr("怎么选计划"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func title(_ n: Int, _ text: String) -> some View {
        HStack(spacing: 10) {
            Text("\(n)").font(.headline.monospacedDigit()).foregroundStyle(Color.onBrand).frame(width: 28, height: 28).background(Color.brand, in: .circle)
            Text(text).font(.title3.bold())
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func step(_ n: Int, _ heading: String, _ text: String, _ choices: [Choice]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            title(n, heading)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(choices) { choice in
                Divider()
                Text(choice.condition).font(.subheadline.weight(.semibold))
                ForEach(choice.keys.compactMap(ProgramLibrary.template)) { template in
                    NavigationLink { PlanTemplateView(template: template) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(template.displayName).foregroundStyle(Color.accentColor)
                                Text(trName(template.tagline)).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .card()
    }
}
