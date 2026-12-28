import SwiftUI

/// 自定义营养环、快捷入口、餐次和杯量。拖动右侧手柄排序。
struct DietCustomizeView: View {
    @AppStorage(DietPref.rings) private var ringsRaw = ""
    @AppStorage(DietPref.ringStyle) private var usesRings = false
    @AppStorage(DietPref.shortcuts) private var shortcutsRaw = ""
    @AppStorage(DietPref.meals) private var mealsData = Data()
    @AppStorage(DietPref.cups) private var cupsRaw = DietPref.defaultCups

    @State private var newMeal = ""
    @State private var newCup: Double = 0
    @State private var renaming: Meal?
    @State private var mealName = ""
    @State private var confirmReset = false

    private var rings: [OrderedChoice<DietMetric>] { OrderedChoice.decode(ringsRaw, hiddenByDefault: DietPref.ringsHiddenByDefault) }
    private var shortcuts: [OrderedChoice<DietShortcut>] { OrderedChoice.decode(shortcutsRaw) }
    private var meals: [Meal] { Meal.decode(mealsData) }
    private var cups: [Double] { DietPref.cups(cupsRaw) }

    var body: some View {
        PageList {
            Section {
                ForEach(rings) { choice in
                    // 至少留一项，否则首页会空掉
                    Toggle(choice.item.title, isOn: ringBinding(choice)).disabled(choice.isOn && rings.filter(\.isOn).count == 1)
                }
                .onMove { from, to in
                    var list = rings
                    list.move(fromOffsets: from, toOffset: to)
                    ringsRaw = OrderedChoice.encode(list)
                }
                Toggle(tr("其余项目也用圆环"), isOn: $usesRings)
            } header: {
                Text(tr("营养环"))
            } footer: {
                Text(tr("排在第一的显示成大圆环，其余显示成进度条或小圆环。"))
            }
            Section(tr("快捷入口")) {
                ForEach(shortcuts) { choice in
                    Toggle(isOn: shortcutBinding(choice)) { Label(choice.item.title, systemImage: choice.item.icon) }
                }
                .onMove { from, to in
                    var list = shortcuts
                    list.move(fromOffsets: from, toOffset: to)
                    shortcutsRaw = OrderedChoice.encode(list)
                }
            }
            mealSection
            cupSection
            Section {
                Button(tr("恢复默认设置"), role: .destructive) { confirmReset = true }
                    .confirmationDialog(tr("恢复默认的营养环、快捷入口、餐次和杯量？"), isPresented: $confirmReset, titleVisibility: .visible) {
                        Button(tr("恢复默认"), role: .destructive) {
                            ringsRaw = ""
                            usesRings = false
                            shortcutsRaw = ""
                            mealsData = Data()
                            cupsRaw = DietPref.defaultCups
                        }
                    } message: {
                        Text(tr("饮食记录不会受影响。"))
                    }
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(tr("自定义页面"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(tr("重命名餐次"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(tr("名称"), text: $mealName)
            Button(tr("取消"), role: .cancel) {}
            Button(tr("保存"), action: rename)
        }
    }

    private func ringBinding(_ choice: OrderedChoice<DietMetric>) -> Binding<Bool> {
        Binding(get: { choice.isOn }, set: { on in
            var list = rings
            guard let i = list.firstIndex(where: { $0.item == choice.item }) else { return }
            list[i].isOn = on
            ringsRaw = OrderedChoice.encode(list)
        })
    }

    private func shortcutBinding(_ choice: OrderedChoice<DietShortcut>) -> Binding<Bool> {
        Binding(get: { choice.isOn }, set: { on in
            var list = shortcuts
            guard let i = list.firstIndex(where: { $0.item == choice.item }) else { return }
            list[i].isOn = on
            shortcutsRaw = OrderedChoice.encode(list)
        })
    }

    // MARK: 餐次

    private var mealSection: some View {
        Section {
            ForEach(meals) { meal in
                Button { mealName = meal.displayName; renaming = meal } label: {
                    HStack {
                        Text(meal.displayName).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "pencil").foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(tr("重命名\(meal.displayName)"))
                .deleteDisabled(meals.count == 1)
            }
            .onMove { from, to in
                var list = meals
                list.move(fromOffsets: from, toOffset: to)
                mealsData = Meal.encode(list)
            }
            .onDelete { offsets in
                var list = meals
                list.remove(atOffsets: offsets)
                if !list.isEmpty { mealsData = Meal.encode(list) }
            }
            HStack {
                TextField(tr("新餐次，如 练后餐"), text: $newMeal).onSubmit(addMeal)
                Button(tr("添加"), action: addMeal).buttonStyle(.borderless).disabled(trimmed(newMeal).isEmpty)
            }
        } header: {
            Text(tr("餐次", "list"))
        } footer: {
            Text(tr("改名或删除餐次不会影响已有记录，有记录的日子仍会显示。"))
        }
    }

    private func trimmed(_ s: String) -> String { String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12)) }

    private func addMeal() {
        let name = trimmed(newMeal)
        guard !name.isEmpty else { return }
        // 加回删掉的内置餐次时沿用原来的 id，旧记录能重新归位
        let meal = Meal.defaults.first { d in (d.name == name || d.displayName == name) && !meals.contains { $0.id == d.id } } ?? Meal.new(named: name, existing: meals)
        mealsData = Meal.encode(meals + [meal])
        newMeal = ""
    }

    private func rename() {
        let name = trimmed(mealName)
        guard let renaming, !name.isEmpty else { return }
        mealsData = Meal.encode(meals.map { $0.id == renaming.id ? Meal(id: $0.id, name: storedName(name, original: $0.name)) : $0 })
        self.renaming = nil
    }

    // MARK: 杯量

    private var cupSection: some View {
        Section {
            ForEach(cups, id: \.self) { Text(tr("\(DietText.int($0)) 毫升")).monospacedDigit().deleteDisabled(cups.count == 1) }
                .onDelete { offsets in
                    var list = cups
                    list.remove(atOffsets: offsets)
                    if !list.isEmpty { saveCups(list) }
                }
            HStack {
                NumberRow(title: tr("新杯量"), unit: tr("毫升"), value: $newCup, fraction: 0)
                Button(tr("添加")) { dietEndEditing(); saveCups(cups + [newCup]); newCup = 0 }
                    .buttonStyle(.borderless)
                    .disabled(!(10...3000).contains(newCup) || cups.contains(newCup) || cups.count >= 8)
            }
        } header: {
            Text(tr("常用杯量"))
        } footer: {
            Text(tr("10–3000 毫升，最多 8 个。"))
        }
    }

    private func saveCups(_ list: [Double]) { cupsRaw = list.map { String(Int($0)) }.joined(separator: ",") }
}
