import SwiftData
import SwiftUI

/// 每日目标：按身体信息算建议值，也可以直接手动改
struct DietGoalView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var gender = Gender.male
    @State private var age: Double = 0
    @State private var height: Double = 0
    @State private var weight: Double = 0
    @State private var activity = ActivityLevel.light
    @State private var goal = DietGoal.maintain
    @State private var target = Nutrition()
    @State private var loaded = false
    @State private var confirmLow = false

    private var plan: GoalPlan? {
        GoalCalculator.plan(GoalInput(gender: gender, age: Int(min(age, 999)), heightCm: height, weightKg: weight, activity: activity, goal: goal))
    }
    private var floor: Double { GoalCalculator.floor(for: gender) }
    private var isLow: Bool { target.kcal > 0 && target.kcal < floor }

    var body: some View {
        NavigationStack {
            PageForm {
                bodySection
                planSection
                targetSection
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("每日目标"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("保存")) { if isLow { confirmLow = true } else { save() } }
                        .disabled(target.kcal > 10000)
                        .confirmationDialog(tr("热量目标低于建议下限"), isPresented: $confirmLow, titleVisibility: .visible) {
                            Button(tr("改为 \(DietText.int(floor)) 千卡")) { target.kcal = floor; save() }
                            Button(tr("仍按 \(DietText.int(target.kcal)) 千卡保存")) { save() }
                        } message: {
                            Text(lowText)
                        }
                }
            }
        }
        .onAppear(perform: load)
    }

    private var lowText: String {
        tr("\(gender == .male ? tr("男性") : tr("女性"))每天低于 \(DietText.int(floor)) 千卡很难吃够营养，也容易掉肌肉、反弹，并不推荐。确有需要请在医生或营养师指导下进行。")
    }

    private var bodySection: some View {
        Section {
            Picker(tr("性别"), selection: $gender) { ForEach(Gender.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            NumberRow(title: tr("年龄"), unit: tr("岁"), value: $age, fraction: 0)
            NumberRow(title: tr("身高"), unit: tr("厘米"), value: $height)
            HStack {
                Text(tr("体重"))
                Spacer()
                WeightField(kg: $weight).frame(width: 100)
                WeightUnitLabel()
            }
            Picker(tr("活动量"), selection: $activity) {
                ForEach(ActivityLevel.allCases) { Text(tr("\($0.title)（\($0.detail)）")).tag($0) }
            }
            .pickerStyle(.navigationLink)
            Picker(tr("目标"), selection: $goal) { ForEach(DietGoal.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
        } header: {
            Text(tr("身体信息"))
        } footer: {
            Text(tr("性别按生理性别选择，只用于计算代谢。体重默认取最近一次记录。"))
        }
    }

    @ViewBuilder private var planSection: some View {
        Section {
            if let plan {
                LabeledContent(tr("基础代谢"), value: tr("\(DietText.int(plan.bmr)) 千卡"))
                LabeledContent(tr("每日总消耗"), value: tr("\(DietText.int(plan.tdee)) 千卡"))
                LabeledContent(tr("建议热量"), value: tr("\(DietText.int(plan.target.kcal)) 千卡")).bold()
                MacroLine(nutrition: plan.target)
                ForEach(plan.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.orange) }
                Button(tr("采用建议值")) { dietEndEditing(); target = plan.target }.disabled(target == plan.target)
            } else {
                Text(tr("填好年龄、身高和体重后，这里会给出建议。")).foregroundStyle(.secondary)
            }
        } header: {
            Text(tr("建议"))
        } footer: {
            Text(tr("用 Mifflin-St Jeor 公式估算，个体差异可能有一两成。先吃两周，再看体重变化微调。结果不能代替医疗建议。"))
        }
    }

    private var targetSection: some View {
        Section {
            NumberRow(title: tr("热量"), unit: tr("千卡"), value: $target.kcal, fraction: 0)
            NumberRow(title: tr("蛋白质"), unit: tr("克"), value: $target.protein, fraction: 0)
            NumberRow(title: tr("碳水"), unit: tr("克"), value: $target.carbs, fraction: 0)
            NumberRow(title: tr("脂肪"), unit: tr("克"), value: $target.fat, fraction: 0)
        } header: {
            Text(tr("每日目标"))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if isLow { Text(lowText).foregroundStyle(.orange) }
                if target.kcal > 10000 { Text(tr("热量目标太大，请核对。")).foregroundStyle(.orange) }
                if target.kcal > 0, target.macroKcal > 0, abs(target.macroKcal - target.kcal) > target.kcal * 0.1 {
                    Text(tr("三大营养素合计约 \(DietText.int(target.macroKcal)) 千卡，和热量目标对不上。"))
                }
                Text(tr("填 0 表示不设这项目标。"))
            }
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let d = UserDefaults.standard
        gender = d.string(forKey: Pref.gender).flatMap(Gender.init) ?? .male
        let year = d.integer(forKey: Pref.birthYear)
        if year > 0 { age = Double(max(0, Calendar.training.component(.year, from: Date()) - year)) }
        height = d.double(forKey: Pref.heightCm)
        let latest = context.latestBodyWeightKg()
        weight = latest > 0 ? latest : d.double(forKey: DietPref.goalWeight)
        activity = d.string(forKey: DietPref.activity).flatMap(ActivityLevel.init) ?? .light
        goal = d.string(forKey: DietPref.goalKind).flatMap(DietGoal.init) ?? .maintain
        target = Nutrition(kcal: d.double(forKey: Pref.kcalGoal), protein: d.double(forKey: Pref.proteinGoal), carbs: d.double(forKey: Pref.carbsGoal), fat: d.double(forKey: Pref.fatGoal))
        // 第一次打开且信息齐全时直接填上建议值
        if target == Nutrition(), let plan { target = plan.target }
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(gender.rawValue, forKey: Pref.gender)
        let year = Calendar.training.component(.year, from: Date())
        if (1...120).contains(age), Int(age) != year - d.integer(forKey: Pref.birthYear) { d.set(year - Int(age), forKey: Pref.birthYear) }
        if height > 0 { d.set(height, forKey: Pref.heightCm) }
        if weight > 0 { d.set(weight, forKey: DietPref.goalWeight) }
        d.set(activity.rawValue, forKey: DietPref.activity)
        d.set(goal.rawValue, forKey: DietPref.goalKind)
        d.set(target.kcal, forKey: Pref.kcalGoal)
        d.set(target.protein, forKey: Pref.proteinGoal)
        d.set(target.carbs, forKey: Pref.carbsGoal)
        d.set(target.fat, forKey: Pref.fatGoal)
        AppEvents.dietChanged(in: context)
        dismiss()
    }
}

private struct WeightUnitLabel: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    var body: some View { Text(unit.label).foregroundStyle(.secondary) }
}
