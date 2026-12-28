import SwiftData
import SwiftUI

struct OneRepMaxView: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @State private var weightKg = 60.0
    @State private var reps = 5
    @State private var formula: OneRepMaxFormula?
    @State private var table = Table.percent

    private enum Table: String, CaseIterable {
        case percent, reps
        var title: String { self == .percent ? tr("按百分比") : tr("按次数") }
    }

    private var isValid: Bool { weightKg > 0 && OneRepMaxFormula.validReps.contains(reps) }

    var body: some View {
        let estimate = OneRepMaxEstimate(weightKg: weightKg, reps: reps, formula: formula)
        PageForm {
            Section {
                LabeledContent(tr("重量（\(unit.label)）")) { WeightField(kg: $weightKg).frame(width: 110) }
                LabeledContent(tr("次数")) { RepsField(reps: $reps).frame(width: 110) }
            } footer: {
                if !isValid {
                    Text(weightKg > 0 ? tr("次数请填 1–30。") : tr("先填入做组重量。"))
                } else if reps > 10 {
                    Text(tr("超过 10 次时估算误差较大，建议用 3–8 次的重组来算。"))
                } else {
                    Text(tr("填入一组接近力竭的成绩，估算最多能举起 1 次的重量。"))
                }
            }
            if isValid {
                Section(tr("估算 1RM")) {
                    ForEach(OneRepMaxFormula.allCases) { f in
                        LabeledContent {
                            Text(StatsFormat.weight(f.oneRepMax(weightKg: weightKg, reps: reps), unit)).monospacedDigit().foregroundStyle(.primary)
                        } label: {
                            Text(f.title)
                            Text(f.expression)
                        }
                    }
                    LabeledContent(tr("平均")) {
                        Text(StatsFormat.weight(OneRepMaxEstimate(weightKg: weightKg, reps: reps).oneRepMax, unit))
                            .font(.title3.bold().monospacedDigit())
                            .foregroundStyle(.primary)
                    }
                }
                Section {
                    Picker(tr("依据"), selection: $formula) {
                        Text(tr("三个公式的平均")).tag(OneRepMaxFormula?.none)
                        ForEach(OneRepMaxFormula.allCases) { Text($0.title).tag(OneRepMaxFormula?.some($0)) }
                    }
                    Picker(tr("表格", "chart"), selection: $table) {
                        ForEach(Table.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if table == .percent {
                        ForEach(Array(stride(from: 100, through: 50, by: -5)), id: \.self) { p in
                            let r = estimate.reps(atPercent: p)
                            row("\(p)%", detail: r >= 30 ? tr("30 次以上") : tr("约 \(r) 次"), kg: estimate.oneRepMax * Double(p) / 100)
                        }
                    } else {
                        ForEach([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 15], id: \.self) { r in
                            let kg = estimate.weight(forReps: r)
                            row(tr("\(r) 次", "reps"), detail: "\(Int((kg / estimate.oneRepMax * 100).rounded()))%", kg: kg)
                        }
                    }
                } header: {
                    Text(tr("训练重量对照"))
                } footer: {
                    Text(tr("都是估算值，实际训练请按状态调整，并用好保护。"))
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneButton()
        .navigationTitle(tr("1RM 计算"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, detail: String, kg: Double) -> some View {
        HStack {
            Text(title).monospacedDigit()
            Text(detail).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            Text(StatsFormat.weight(kg, unit)).monospacedDigit().fontWeight(.medium)
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// 数字键盘没有回车键，在键盘上方放一个收起按钮
    fileprivate func keyboardDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(tr("收起键盘"), systemImage: "keyboard.chevron.compact.down") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }
}

/// 三大项总成绩和 DOTS
struct PowerliftingView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(Pref.gender) private var gender: Gender?
    @State private var lifts: [BigThree: Double] = [:]
    @State private var bodyWeightKg = 0.0
    /// 正在填写、还没保存的体重
    @State private var newBodyWeightKg = 0.0
    @State private var editingBodyWeight = false
    @State private var loaded = false
    /// 只在打开时查一次，不要每次输入都遍历全部历史
    @State private var hasHistory = false
    let data: StatsData

    private var total: Double { BigThree.allCases.reduce(0) { $0 + (lifts[$1] ?? 0) } }
    private var isComplete: Bool { BigThree.allCases.allSatisfy { (lifts[$0] ?? 0) > 0 } }

    var body: some View {
        PageForm {
            result
            Section {
                ForEach(BigThree.allCases) { lift in
                    LabeledContent(tr("\(lift.title)（\(unit.label)）")) {
                        WeightField(kg: Binding(get: { lifts[lift] ?? 0 }, set: { lifts[lift] = $0 })).frame(width: 110)
                    }
                }
                Menu(tr("从训练记录填入")) {
                    Button(tr("估算 1RM")) { fill(\.bestOneRepMax) }
                    Button(tr("实际做过的最大重量")) { fill(\.topWeightKg) }
                }
                .disabled(!hasHistory)
            } header: {
                Text(tr("三项成绩"))
            } footer: {
                Text(hasHistory
                    ? tr("默认填入历史最高的估算 1RM，也可以直接改成比赛或测试成绩。深蹲、卧推、硬拉只取杠铃的标准做法，硬拉包含相扑。")
                    : tr("还没有杠铃深蹲、卧推、硬拉的训练记录，可以直接填写成绩。"))
            }
            profile
        }
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneButton()
        .navigationTitle(tr("三大项"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            bodyWeightKg = context.latestBodyWeightKg()
            guard !loaded else { return }
            loaded = true
            hasHistory = BigThree.allCases.contains { data.best(seedKeys: $0.seedKeys, \.topWeightKg) > 0 }
            fill(\.bestOneRepMax)
        }
    }

    @ViewBuilder private var result: some View {
        Section {
            HStack {
                StatTile(value: total > 0 ? StatsFormat.weight(total, unit) : "—", label: tr("总成绩"))
                StatTile(value: score.map { $0.formatted(.number.precision(.fractionLength(2)).grouping(.never).locale(.app)) } ?? "—", label: "DOTS")
                StatTile(value: isComplete && bodyWeightKg > 0 ? tr("\(StatsFormat.sets(total / bodyWeightKg)) 倍") : "—", label: tr("总成绩 ÷ 体重"))
            }
            .padding(.vertical, 6)
        } footer: {
            if !isComplete {
                Text(tr("填好三项成绩后计算 DOTS。"))
            } else if score == nil {
                Text(tr("还需要\(missing)才能计算 DOTS，在下方填写。"))
            } else {
                Text(tr("DOTS 按性别和体重折算总成绩，方便和不同体重的人比较。成绩来自估算 1RM 时，分数也是估算。"))
            }
        }
    }

    private var missing: String {
        [gender == nil ? tr("性别", "inline") : nil, bodyWeightKg > 0 ? nil : tr("体重", "inline")].compactMap(\.self).joined(separator: tr("和"))
    }

    private var score: Double? {
        guard isComplete, let gender, bodyWeightKg > 0 else { return nil }
        return Dots.score(totalKg: total, bodyWeightKg: bodyWeightKg, gender: gender)
    }

    private var profile: some View {
        Section {
            Picker(tr("性别"), selection: $gender) {
                if gender == nil { Text(tr("未填写")).tag(Gender?.none) }
                ForEach(Gender.allCases) { Text($0.title).tag(Gender?.some($0)) }
            }
            if bodyWeightKg > 0, !editingBodyWeight {
                LabeledContent(tr("体重")) {
                    Button(StatsFormat.weight(bodyWeightKg, unit)) {
                        newBodyWeightKg = bodyWeightKg
                        editingBodyWeight = true
                    }
                    .accessibilityHint(tr("记录新的体重"))
                }
            } else {
                LabeledContent(tr("体重（\(unit.label)）")) { WeightField(kg: $newBodyWeightKg).frame(width: 110) }
                Button(tr("保存体重"), action: saveBodyWeight).disabled(!(20...400).contains(newBodyWeightKg))
            }
        } header: {
            Text(tr("体重和性别"))
        } footer: {
            Text(tr("性别会同步到个人资料；体重会作为今天的一条记录保存到身体数据。"))
        }
    }

    private func fill(_ value: (StatsData.Entry) -> Double) {
        for lift in BigThree.allCases { lifts[lift] = data.best(seedKeys: lift.seedKeys, value) }
    }

    private func saveBodyWeight() {
        BodyStore.add(.weight, value: newBodyWeightKg, date: Date(), in: context)
        bodyWeightKg = newBodyWeightKg
        editingBodyWeight = false
    }
}
