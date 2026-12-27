import SwiftData
import SwiftUI

/// 打开选食物页时先做什么
enum FoodPickerStart: Hashable { case browse, search, scan }

/// 选食物，可一次加多个
struct FoodPickerView: View {
    let day: Date
    let start: FoodPickerStart
    @State private var meal: Meal

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DietPref.meals) private var mealsData = Data()
    @Query(filter: #Predicate<FoodItem> { !$0.isArchived }) private var foods: [FoodItem]

    @State private var query = ""
    @State private var searching: Bool
    @State private var tab: Tab?
    @State private var category = FoodCategory.staple
    @State private var cart: [CartItem] = []
    @State private var route: Route?
    @State private var confirmDiscard = false

    struct CartItem: Identifiable {
        let food: FoodItem
        var grams: Double
        var id: UUID { food.id }
        var nutrition: Nutrition { food.nutrition(grams: grams) }

        static let maxGrams = 20000.0
        /// 至少有一项份量，且没有填错的大数
        static func canCommit(_ cart: [CartItem]) -> Bool { cart.contains { $0.grams > 0 } && cart.allSatisfy { $0.grams <= maxGrams } }
    }

    enum Tab: String, CaseIterable, Identifiable {
        case recent, frequent, favorite, mine, all
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recent: tr("最近")
            case .frequent: tr("常用")
            case .favorite: tr("收藏", "list")
            case .mine: tr("自定义")
            case .all: tr("分类")
            }
        }
    }

    enum Route: Identifiable {
        case scan
        case portion(FoodItem, grams: Double)
        case newFood(name: String, barcode: String)
        case edit(FoodItem)
        case duplicate(FoodItem)
        case cart
        var id: String {
            switch self {
            case .scan: "scan"
            case .portion(let food, _): "portion\(food.id)"
            case .newFood(_, let barcode): "new\(barcode)"
            case .edit(let food): "edit\(food.id)"
            case .duplicate(let food): "duplicate\(food.id)"
            case .cart: "cart"
            }
        }
    }

    init(meal: Meal, day: Date, start: FoodPickerStart = .browse) {
        self.day = day
        self.start = start
        _meal = State(initialValue: meal)
        _searching = State(initialValue: start == .search)
        _route = State(initialValue: start == .scan ? .scan : nil)
    }

    private var meals: [Meal] { Meal.options(Meal.decode(mealsData), including: meal) }
    /// 没有使用记录时直接进分类
    private var currentTab: Tab { tab ?? (foods.contains { $0.lastUsedAt != nil } ? .recent : .all) }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if trimmedQuery.isEmpty { filters }
                list
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(tr("添加食物"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always), prompt: tr("食物名称或拼音首字母"))
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { if !cart.isEmpty { cartBar } }
        }
        .interactiveDismissDisabled(!cart.isEmpty)
        .sheet(item: $route) { sheet($0) }
        // 提前算好拼音索引，第一次输入时不卡
        .task { Task.detached(priority: .utility) { _ = FoodCatalog.searchKeys } }
    }

    // MARK: 列表

    private var filters: some View {
        VStack(spacing: 10) {
            Picker(tr("范围", "list"), selection: Binding(get: { currentTab }, set: { tab = $0 })) {
                ForEach(Tab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            if currentTab == .all {
                ChipPicker(options: FoodCategory.allCases.map { ($0, $0.title) }, selection: $category)
                    .contentMargins(.horizontal, 16, for: .scrollContent)
            }
        }
        .padding(.vertical, 10)
    }

    private var list: some View {
        let items = trimmedQuery.isEmpty ? browse(currentTab) : search(trimmedQuery)
        return List {
            if !items.isEmpty {
                Section {
                    ForEach(items) { row($0) }
                } footer: {
                    Text(foodReferenceNote)
                }
            }
            if !trimmedQuery.isEmpty, !items.isEmpty {
                Section { Button(tr("没有合适的？新建「\(trimmedQuery)」")) { route = .newFood(name: trimmedQuery, barcode: "") } }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 8, for: .scrollContent)
        .overlay { if items.isEmpty { empty } }
    }

    private func browse(_ tab: Tab) -> [FoodItem] {
        switch tab {
        case .recent:
            Array(foods.filter { $0.lastUsedAt != nil }.sorted { ($0.lastUsedAt ?? .distantPast) > ($1.lastUsedAt ?? .distantPast) }.prefix(50))
        case .frequent:
            Array(foods.filter { $0.useCount > 0 }.sorted { $0.useCount == $1.useCount ? order($0) < order($1) : $0.useCount > $1.useCount }.prefix(50))
        case .favorite: sorted(foods.filter(\.isFavorite))
        case .mine: sorted(foods.filter(\.isCustom))
        case .all: sorted(foods.filter { $0.foodCategory == category })
        }
    }

    /// 自定义在前，内置按清单顺序
    private func sorted(_ list: [FoodItem]) -> [FoodItem] {
        list.sorted { a, b in
            let x = order(a), y = order(b)
            return x == y ? a.name.localizedStandardCompare(b.name) == .orderedAscending : x < y
        }
    }

    private func order(_ food: FoodItem) -> Int { FoodCatalog.order[food.seedKey] ?? -1 }

    private func search(_ text: String) -> [FoodItem] {
        var hits: [(food: FoodItem, score: Int)] = []
        for food in foods {
            let score = FoodSearch.score(text, food.searchKey)
            // 吃过的优先
            if score > 0 { hits.append((food, score + (food.useCount > 0 ? 25 : 0))) }
        }
        hits.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.food.useCount != b.food.useCount { return a.food.useCount > b.food.useCount }
            return order(a.food) < order(b.food)
        }
        return hits.prefix(80).map(\.food)
    }

    private func row(_ food: FoodItem) -> some View {
        let picked = cart.first { $0.id == food.id }
        return HStack(spacing: 12) {
            Button { route = .portion(food, grams: picked?.grams ?? startGrams(food)) } label: { FoodRow(food: food, pickedGrams: picked?.grams) }
                .buttonStyle(.plain)
            Button { toggle(food) } label: {
                Image(systemName: picked == nil ? "plus.circle.fill" : "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(picked == nil ? Color.accentColor : .green)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(picked == nil ? tr("选择\(food.displayName)") : tr("取消选择\(food.displayName)"))
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 8))
        .swipeActions(edge: .trailing) {
            Button(food.isFavorite ? tr("取消收藏") : tr("收藏"), systemImage: food.isFavorite ? "star.slash" : "star") { toggleFavorite(food) }.tint(.orange)
            if food.isCustom {
                Button(tr("编辑"), systemImage: "pencil") { route = .edit(food) }.tint(.accentColor)
            }
        }
        .contextMenu {
            Button(food.isFavorite ? tr("取消收藏") : tr("收藏"), systemImage: food.isFavorite ? "star.slash" : "star") { toggleFavorite(food) }
            if food.isCustom {
                Button(tr("编辑"), systemImage: "pencil") { route = .edit(food) }
            } else {
                Button(tr("复制为自定义食物"), systemImage: "plus.square.on.square") { route = .duplicate(food) }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if !trimmedQuery.isEmpty {
            ContentUnavailableView {
                Label(tr("没有找到「\(trimmedQuery)」"), systemImage: "magnifyingglass")
            } description: {
                Text(tr("换个说法试试，或者新建一个自定义食物"))
            } actions: {
                Button(tr("新建自定义食物")) { route = .newFood(name: trimmedQuery, barcode: "") }.buttonStyle(.borderedProminent)
            }
        } else {
            switch currentTab {
            case .recent, .frequent:
                ContentUnavailableView(tr("还没有记录过食物"), systemImage: "clock", description: Text(tr("记录过的食物会出现在这里")))
            case .favorite:
                ContentUnavailableView(tr("还没有收藏"), systemImage: "star", description: Text(tr("在食物上左滑即可收藏")))
            case .mine:
                ContentUnavailableView {
                    Label(tr("还没有自定义食物"), systemImage: "square.and.pencil")
                } description: {
                    Text(tr("照着包装上的营养成分表填一次，以后直接选"))
                } actions: {
                    Button(tr("新建自定义食物")) { route = .newFood(name: "", barcode: "") }.buttonStyle(.borderedProminent)
                }
            case .all:
                ContentUnavailableView(tr("这个分类还没有食物"), systemImage: "fork.knife")
            }
        }
    }

    // MARK: 工具栏和底栏

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(tr("取消")) { if cart.isEmpty { dismiss() } else { confirmDiscard = true } }
                .confirmationDialog(tr("放弃已选的 \(cart.count) 项？"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                    Button(tr("放弃"), role: .destructive) { dismiss() }
                }
        }
        ToolbarItem(placement: .principal) {
            Menu {
                Picker(tr("餐次"), selection: $meal) { ForEach(meals) { Text($0.displayName).tag($0) } }
            } label: {
                HStack(spacing: 4) {
                    Text(tr("添加到\(meal.displayName)")).font(.headline).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .frame(minHeight: 44)
            }
            .tint(.primary)
            .accessibilityLabel(tr("添加到\(meal.displayName)，点按更换餐次"))
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button(tr("扫码"), systemImage: "barcode.viewfinder") { route = .scan }
            Button(tr("新建食物"), systemImage: "plus") { route = .newFood(name: "", barcode: "") }
        }
    }

    private var cartBar: some View {
        HStack(spacing: 12) {
            Button { route = .cart } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("已选 \(cart.count) 项")).font(.subheadline.bold())
                    Text(tr("\(DietText.int(cart.map(\.nutrition).sum().kcal)) 千卡，点按查看")).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Button { commit(cart) } label: { Text(tr("加到\(meal.displayName)")).lineLimit(1).frame(minHeight: 32) }
                .buttonStyle(.borderedProminent)
                .disabled(!CartItem.canCommit(cart))
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: 弹窗

    @ViewBuilder private func sheet(_ route: Route) -> some View {
        switch route {
        case .scan:
            BarcodeScanView { code in
                guard let food = DietService.food(barcode: code, in: context) else { return false }
                self.route = .portion(food, grams: startGrams(food))
                return true
            } onCreate: { code in
                self.route = .newFood(name: "", barcode: code)
            }
        case .portion(let food, let grams):
            let others = cart.filter { $0.id != food.id }
            PortionView(food: food, grams: grams, mealName: meal.displayName, otherCount: others.count) { grams in
                put(food, grams)
                self.route = nil
            } onFinish: { grams in
                commit(others + [CartItem(food: food, grams: grams)])
            }
        case .newFood(let name, let barcode):
            FoodEditorView(name: name, barcode: barcode) { self.route = .portion($0, grams: $0.defaultGrams) }
        case .edit(let food):
            FoodEditorView(food: food) { saved in
                // 被删除的食物从已选里拿掉
                if saved.isArchived { cart.removeAll { $0.id == saved.id } }
                self.route = nil
            }
        case .duplicate(let food):
            FoodEditorView(template: food) { self.route = .portion($0, grams: $0.defaultGrams) }
        case .cart:
            CartView(cart: $cart, mealName: meal.displayName) { commit(cart) }
        }
    }

    // MARK: 操作

    private func startGrams(_ food: FoodItem) -> Double { DietService.lastGrams(food, in: context) ?? food.defaultGrams }

    private func toggle(_ food: FoodItem) {
        if cart.contains(where: { $0.id == food.id }) { cart.removeAll { $0.id == food.id } } else { put(food, startGrams(food)) }
    }

    private func put(_ food: FoodItem, _ grams: Double) {
        if let i = cart.firstIndex(where: { $0.id == food.id }) { cart[i].grams = grams } else { cart.append(CartItem(food: food, grams: grams)) }
    }

    private func toggleFavorite(_ food: FoodItem) {
        food.isFavorite.toggle()
        try? context.save()
    }

    private func commit(_ items: [CartItem]) {
        DietService.add(items.map { ($0.food, $0.grams) }, meal: meal, day: day, in: context)
        dismiss()
    }
}

struct FoodRow: View {
    let food: FoodItem
    var pickedGrams: Double?

    var body: some View {
        HStack(spacing: 12) {
            if let data = food.imageData, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 8)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(food.displayName).lineLimit(2)
                    if food.isFavorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.orange).accessibilityLabel(tr("已收藏")) }
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(2)
                if let pickedGrams {
                    Text(tr("已选 \(DietText.one(pickedGrams)) \(food.baseUnit)，\(DietText.int(food.nutrition(grams: pickedGrams).kcal)) 千卡"))
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    private var detail: String {
        var parts = [tr("\(DietText.int(food.kcal)) 千卡 / 100 \(food.baseUnit)")]
        if let serving = food.servingText { parts.append(serving) }
        if !food.brand.isEmpty { parts.insert(food.brand, at: 0) }
        return parts.joined(separator: " · ")
    }
}

/// 选份量
private struct PortionView: View {
    let food: FoodItem
    @State var grams: Double
    let mealName: String
    let otherCount: Int
    let onPick: (Double) -> Void
    let onFinish: (Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    private var isValid: Bool { grams > 0 && grams <= FoodPickerView.CartItem.maxGrams }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(food.displayName).font(.title3.bold())
                            if !food.brand.isEmpty { Text(food.brand).font(.subheadline).foregroundStyle(.secondary) }
                        }
                        NutritionTiles(nutrition: food.nutrition(grams: grams))
                    }
                    .card()
                    PortionInput(units: food.portionUnits, grams: $grams).card()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tr("每 100 \(food.baseUnit)")).font(.subheadline.bold())
                        Text(tr("\(DietText.one(food.kcal)) 千卡")).font(.subheadline).monospacedDigit()
                        MacroLine(nutrition: food.per100)
                        Text(tr("膳食纤维 \(DietText.one(food.fiber)) 克 · 钠 \(DietText.int(food.sodiumMg)) 毫克")).font(.caption).foregroundStyle(.secondary)
                        Text(food.isCustom ? tr("数值由你填写。") : foodReferenceNote).font(.caption2).foregroundStyle(.secondary)
                    }
                    .card()
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .pageBackground()
            .navigationTitle(tr("选择份量"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(food.isFavorite ? tr("取消收藏") : tr("收藏"), systemImage: food.isFavorite ? "star.fill" : "star") {
                        food.isFavorite.toggle()
                        try? context.save()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button { onPick(grams) } label: { Text(tr("继续选")).frame(maxWidth: .infinity, minHeight: 32) }
                        .buttonStyle(.bordered)
                    Button { onFinish(grams) } label: {
                        Text(otherCount == 0 ? tr("加到\(mealName)") : tr("加到\(mealName)（\(otherCount + 1) 项）")).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .disabled(!isValid)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .presentationDetents([.large])
    }
}

/// 已选食物清单
private struct CartView: View {
    @Binding var cart: [FoodPickerView.CartItem]
    let mealName: String
    let onCommit: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section { NutritionTiles(nutrition: cart.map(\.nutrition).sum()) }
                Section {
                    ForEach(cart) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.food.displayName).lineLimit(2)
                                Text(tr("\(DietText.int(item.nutrition.kcal)) 千卡")).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                            DecimalField(title: tr("\(item.food.displayName)份量"), value: grams(item.id)).frame(minWidth: 60, minHeight: 44)
                            Text(item.food.baseUnit).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { cart.remove(atOffsets: $0) }
                } footer: {
                    if cart.contains(where: { $0.grams > FoodPickerView.CartItem.maxGrams }) {
                        Text(tr("有一项份量太大，请核对。")).foregroundStyle(.orange)
                    } else {
                        Text(tr("左滑可移除，份量填 0 的不会记录。"))
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("已选食物"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("继续选")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("加到\(mealName)"), action: onCommit).disabled(!FoodPickerView.CartItem.canCommit(cart))
                }
            }
            .onChange(of: cart.isEmpty) { if cart.isEmpty { dismiss() } }
        }
    }

    /// 按 id 取值：左滑移除后输入框可能还会读一次，按下标绑定会越界
    private func grams(_ id: UUID) -> Binding<Double> {
        Binding(get: { cart.first { $0.id == id }?.grams ?? 0 }, set: { value in
            if let i = cart.firstIndex(where: { $0.id == id }) { cart[i].grams = value }
        })
    }
}
