import SwiftData
import SwiftUI

/// 修改一条饮食记录。营养值按当时的快照等比换算，不受食物后来改动影响。
struct FoodLogEditView: View {
    let log: FoodLog
    let onDelete: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DietPref.meals) private var mealsData = Data()
    @State private var name: String
    @State private var grams: Double
    @State private var nutrition: Nutrition
    @State private var meal: String
    @State private var date: Date
    @State private var units: [PortionUnit]?
    private let original: Nutrition
    private let originalGrams: Double

    init(log: FoodLog, onDelete: @escaping () -> Void) {
        self.log = log
        self.onDelete = onDelete
        original = log.nutrition
        originalGrams = log.grams
        _name = State(initialValue: log.displayName)
        _grams = State(initialValue: log.grams)
        _nutrition = State(initialValue: log.nutrition)
        _meal = State(initialValue: log.meal)
        _date = State(initialValue: log.date)
    }

    /// 快速记热量的记录没有克数，直接改数值
    private var isQuick: Bool { originalGrams <= 0 }
    private var current: Nutrition { isQuick ? nutrition : original * (grams / originalGrams) }
    private var meals: [Meal] {
        let list = Meal.decode(mealsData)
        return Meal.options(list, including: Meal(id: meal, name: Meal.title(meal, in: list)))
    }
    private var canSave: Bool { isQuick ? (nutrition.kcal > 0 || nutrition.macroKcal > 0) : (grams > 0 && grams <= 20000) }

    var body: some View {
        NavigationStack {
            PageForm {
                if isQuick {
                    QuickFields(name: $name, nutrition: $nutrition)
                } else {
                    Section {
                        Text(name).font(.headline)
                        NutritionTiles(nutrition: current)
                    }
                    Section(tr("份量")) { if let units { PortionInput(units: units, grams: $grams).padding(.vertical, 4) } }
                }
                Section {
                    Picker(tr("餐次"), selection: $meal) { ForEach(meals) { Text($0.displayName).tag($0.id) } }
                    DatePicker(tr("时间"), selection: $date, in: ...Date.now.addingTimeInterval(60))
                }
                Section { Button(tr("删除记录"), role: .destructive) { onDelete(); dismiss() } }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("修改记录"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存"), action: save).disabled(!canSave) }
            }
        }
        .onAppear { if units == nil { units = DietService.food(id: log.foodID, in: context)?.portionUnits ?? PortionUnit.options(base: tr("克"), servingName: "", servingGrams: 0) } }
    }

    private func save() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        DietService.update(log, name: title.isEmpty ? trKey("快速记录") : storedName(title, original: log.name), grams: isQuick ? 0 : grams, nutrition: isQuick ? nutrition.fillingKcal : current, meal: meal, date: date, in: context)
        dismiss()
    }
}

private struct QuickFields: View {
    @Binding var name: String
    @Binding var nutrition: Nutrition
    var body: some View {
        Section { TextField(tr("名称（可不填）"), text: $name) }
        Section {
            NumberRow(title: tr("热量"), unit: tr("千卡"), value: $nutrition.kcal, fraction: 0)
            NumberRow(title: tr("蛋白质"), unit: tr("克"), value: $nutrition.protein)
            NumberRow(title: tr("碳水"), unit: tr("克"), value: $nutrition.carbs)
            NumberRow(title: tr("脂肪"), unit: tr("克"), value: $nutrition.fat)
        } footer: {
            if nutrition.kcal == 0, nutrition.macroKcal > 0 {
                Text(tr("没填热量，将按营养素折算为 \(DietText.int(nutrition.macroKcal)) 千卡。"))
            } else {
                Text(tr("只填热量也可以。"))
            }
        }
    }
}

/// 不选食物，直接记热量
struct QuickKcalView: View {
    let day: Date
    @State var meal: Meal
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DietPref.meals) private var mealsData = Data()
    @State private var name = ""
    @State private var nutrition = Nutrition()

    var body: some View {
        NavigationStack {
            PageForm {
                QuickFields(name: $name, nutrition: $nutrition)
                Section { Picker(tr("餐次"), selection: $meal) { ForEach(Meal.options(Meal.decode(mealsData), including: meal)) { Text($0.displayName).tag($0) } } }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("快速记热量"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("保存")) {
                        DietService.quickAdd(name: name.trimmingCharacters(in: .whitespacesAndNewlines), nutrition: nutrition.fillingKcal, meal: meal, day: day, in: context)
                        dismiss()
                    }
                    .disabled(nutrition.kcal <= 0 && nutrition.macroKcal <= 0)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 把一餐复制到另一天
struct CopyMealView: View {
    let day: Date
    let meal: Meal
    /// 复制完成后回调目标日期
    let onCopied: (Date) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DietPref.meals) private var mealsData = Data()
    @State private var target: Date
    @State private var targetMeal: Meal
    @State private var logs: [FoodLog] = []
    @State private var existing = 0

    init(day: Date, meal: Meal, onCopied: @escaping (Date) -> Void) {
        self.day = day
        self.meal = meal
        self.onCopied = onCopied
        let today = Calendar.training.startOfDay(for: Date())
        // 复制旧的一餐，多半是要记到今天
        _target = State(initialValue: day < today ? today : Calendar.training.day(day, offset: -1))
        _targetMeal = State(initialValue: meal)
    }

    private var meals: [Meal] { Meal.options(Meal.decode(mealsData), including: meal) }
    private var isSamePlace: Bool { Calendar.training.isDate(target, inSameDayAs: day) && targetMeal.id == meal.id }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    LabeledContent(meal.displayName, value: tr("\(logs.count) 项 · \(DietText.int(logs.map(\.nutrition).sum().kcal)) 千卡"))
                } footer: {
                    Text(logs.map(\.displayName).joined(separator: tr("、"))).lineLimit(3)
                }
                Section {
                    Picker(tr("复制为"), selection: $targetMeal) { ForEach(meals) { Text($0.displayName).tag($0) } }
                    DatePicker(tr("日期"), selection: $target, in: ...Date.now, displayedComponents: .date).datePickerStyle(.graphical)
                } footer: {
                    if isSamePlace { Text(tr("和原来是同一天的同一餐，会多出一份。")) }
                    else if existing > 0 { Text(tr("那天的\(targetMeal.displayName)已有 \(existing) 项记录，会接在后面，不会覆盖。")) }
                }
            }
            .navigationTitle(tr("复制\(meal.displayName)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("复制")) {
                        DietService.copy(logs, to: target, meal: targetMeal, in: context)
                        onCopied(Calendar.training.startOfDay(for: target))
                        dismiss()
                    }
                    .disabled(logs.isEmpty)
                }
            }
        }
        .onAppear { logs = DietService.logs(on: day, meal: meal.id, in: context); countExisting() }
        .onChange(of: target) { countExisting() }
        .onChange(of: targetMeal) { countExisting() }
    }

    private func countExisting() { existing = DietService.logs(on: target, meal: targetMeal.id, in: context).count }
}
