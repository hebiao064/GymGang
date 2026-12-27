import PhotosUI
import SwiftData
import SwiftUI

/// 新建或修改自定义食物
struct FoodEditorView: View {
    private let food: FoodItem?
    private let onDone: (FoodItem) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var brand: String
    @State private var category: FoodCategory
    @State private var barcode: String
    @State private var servingName: String
    @State private var draft: FoodDraft
    @State private var imageData: Data?
    @State private var photo: PhotosPickerItem?
    @State private var photoFailed = false
    @State private var scanning = false
    @State private var confirmDelete = false

    /// - Parameters:
    ///   - food: 要修改的食物；为空表示新建
    ///   - template: 以某个食物的数值为底稿新建
    ///   - onDone: 保存或删除后回调，由调用方关闭或换成下一个弹窗；删除时 isArchived 为 true
    init(food: FoodItem? = nil, template: FoodItem? = nil, name: String = "", barcode: String = "", onDone: @escaping (FoodItem) -> Void) {
        self.food = food
        self.onDone = onDone
        let source = food ?? template
        _name = State(initialValue: source?.displayName ?? name)
        _brand = State(initialValue: source?.brand ?? "")
        _category = State(initialValue: source?.foodCategory ?? .other)
        _barcode = State(initialValue: food?.barcode ?? barcode)
        _servingName = State(initialValue: source.map { $0.servingGrams > 0 ? trName(PortionUnit.cleanName($0.servingName)) : "" } ?? "")
        _imageData = State(initialValue: food?.imageData)
        var draft = FoodDraft()
        if let source {
            draft.energy = source.kcal
            draft.protein = source.protein
            draft.carbs = source.carbs
            draft.fat = source.fat
            draft.fiber = source.fiber
            draft.sodiumMg = source.sodiumMg
            draft.servingGrams = source.servingGrams
        }
        _draft = State(initialValue: draft)
    }

    private var unit: String { category == .drink ? tr("毫升") : tr("克") }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedName.isEmpty && draft.per100 != nil }
    private var cleanBarcode: String { Barcode.clean(barcode) }
    /// 条码已经属于另一个食物
    private var barcodeOwner: FoodItem? {
        guard cleanBarcode.count >= 8, let owner = DietService.food(barcode: cleanBarcode, in: context), owner !== food else { return nil }
        return owner
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(tr("名称（必填）"), text: $name)
                    TextField(tr("品牌（可不填）"), text: $brand)
                    Picker(tr("分类"), selection: $category) { ForEach(FoodCategory.allCases) { Text($0.title).tag($0) } }
                }
                servingSection
                nutritionSection
                barcodeSection
                photoSection
                if let food, !food.isArchived {
                    Section {
                        Button(tr("删除这个食物"), role: .destructive) { confirmDelete = true }
                            .confirmationDialog(tr("删除「\(food.displayName)」？"), isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button(tr("删除"), role: .destructive) {
                                    DietService.archive(food, in: context)
                                    onDone(food)
                                }
                            } message: {
                                Text(tr("以前的饮食记录会保留。"))
                            }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(food == nil ? tr("新建食物") : tr("编辑食物"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存"), action: save).disabled(!canSave) }
            }
            .sheet(isPresented: $scanning) {
                BarcodeScanView { code in
                    barcode = code
                    scanning = false
                    return true
                }
            }
            .onChange(of: photo) { loadPhoto() }
        }
    }

    private var servingSection: some View {
        Section {
            HStack {
                Text(tr("份量名称"))
                TextField(tr("如 个、包、碗"), text: $servingName).multilineTextAlignment(.trailing)
            }
            NumberRow(title: tr("每份重量"), unit: unit, value: $draft.servingGrams)
        } header: {
            Text(tr("常用份量"))
        } footer: {
            if draft.servingGrams <= 0, !servingName.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(tr("还要填每份重量，否则份量名称不会保存。")).foregroundStyle(.orange)
            } else {
                Text(tr("可不填。填了以后可以按「个」「包」来记录。"))
            }
        }
    }

    private var nutritionSection: some View {
        Section {
            Picker(tr("标注方式"), selection: $draft.isPerServing) {
                Text(tr("每 100 \(unit)")).tag(false)
                Text(tr("每份")).tag(true)
            }
            .pickerStyle(.segmented)
            HStack {
                Text(tr("热量"))
                DecimalField(title: tr("热量，单位\(draft.isKilojoule ? tr("千焦") : tr("千卡"))"), value: $draft.energy).frame(minWidth: 60)
                Picker(tr("热量单位"), selection: $draft.isKilojoule) {
                    Text(tr("千卡")).tag(false)
                    Text(tr("千焦")).tag(true)
                }
                .labelsHidden()
            }
            NumberRow(title: tr("蛋白质"), unit: tr("克"), value: $draft.protein)
            NumberRow(title: tr("碳水化合物"), unit: tr("克"), value: $draft.carbs)
            NumberRow(title: tr("脂肪"), unit: tr("克"), value: $draft.fat)
            NumberRow(title: tr("膳食纤维"), unit: tr("克"), value: $draft.fiber)
            NumberRow(title: tr("钠"), unit: tr("毫克"), value: $draft.sodiumMg, fraction: 0)
        } header: {
            Text(tr("营养成分"))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if draft.per100 == nil {
                    Text(tr("按每份填写时，请先填上面的每份重量。")).foregroundStyle(.orange)
                } else if let warning = draft.warning {
                    Text(warning).foregroundStyle(.orange)
                }
                if let n = draft.per100, draft.isKilojoule || draft.isPerServing {
                    Text(tr("换算后：每 100 \(unit) \(DietText.int(n.kcal)) 千卡"))
                }
                Text(tr("包装上的热量通常标的是千焦（kJ），注意选对单位。"))
            }
        }
    }

    private var barcodeSection: some View {
        Section {
            HStack {
                TextField(tr("条码（可不填）"), text: $barcode).keyboardType(.numberPad)
                Button(tr("扫码"), systemImage: "barcode.viewfinder") { scanning = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .frame(minWidth: 44, minHeight: 44)
            }
        } footer: {
            if let barcodeOwner {
                Text(tr("「\(barcodeOwner.displayName)」已经用了这个条码，保存后扫码会优先找到其中一个。")).foregroundStyle(.orange)
            } else if Barcode.isChecksumValid(cleanBarcode) == false {
                Text(tr("校验位对不上，请核对条码数字。")).foregroundStyle(.orange)
            }
        }
    }

    private var photoSection: some View {
        Section {
            if let imageData, let image = UIImage(data: imageData) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(maxWidth: .infinity).frame(height: 180)
                    .clipShape(.rect(cornerRadius: 12))
                    .accessibilityLabel(tr("食物图片"))
                Button(tr("移除图片"), role: .destructive) { self.imageData = nil; photo = nil }
            }
            PhotosPicker(imageData == nil ? tr("添加图片") : tr("更换图片"), selection: $photo, matching: .images)
        } footer: {
            if photoFailed { Text(tr("这张图片读取失败，请换一张。")).foregroundStyle(.orange) }
        }
    }

    private func loadPhoto() {
        guard let photo else { return }
        Task {
            let data = try? await photo.loadTransferable(type: Data.self)
            let small = data.flatMap { Self.downsample($0, maxPixel: 800) }
            photoFailed = small == nil
            if let small { imageData = small }
        }
    }

    /// 缩小后再存，避免几 MB 的原图进数据库
    static func downsample(_ data: Data, maxPixel: CGFloat) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixel,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
    }

    private func save() {
        guard let per100 = draft.per100, let factor = draft.factor else { return }
        let target = food ?? FoodItem(name: trimmedName)
        target.name = trimmedName
        target.brand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        target.category = category.rawValue
        target.barcode = cleanBarcode
        target.per100 = per100
        target.fiber = draft.fiber * factor
        target.sodiumMg = draft.sodiumMg * factor
        target.servingGrams = draft.servingGrams
        target.servingName = draft.servingGrams > 0 ? storedName(PortionUnit.cleanName(servingName)) : ""
        target.imageData = imageData
        if food == nil { context.insert(target) }
        try? context.save()
        onDone(target)
    }
}

/// 自定义食物管理
struct MyFoodsView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<FoodItem> { $0.seedKey == "" && !$0.isArchived }, sort: \FoodItem.name) private var foods: [FoodItem]
    @State private var editing: FoodItem?
    @State private var creating = false
    @State private var deleting: FoodItem?

    var body: some View {
        List {
            ForEach(foods) { food in
                Button { editing = food } label: { FoodRow(food: food) }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(tr("删除"), systemImage: "trash") { deleting = food }.tint(.red)
                    }
            }
        }
        .overlay {
            if foods.isEmpty {
                ContentUnavailableView {
                    Label(tr("还没有自定义食物"), systemImage: "square.and.pencil")
                } description: {
                    Text(tr("照着包装上的营养成分表填一次，以后直接选"))
                } actions: {
                    Button(tr("新建食物")) { creating = true }.buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle(tr("我的食物"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button(tr("新建食物"), systemImage: "plus") { creating = true } }
        .sheet(item: $editing) { FoodEditorView(food: $0) { _ in editing = nil } }
        .sheet(isPresented: $creating) { FoodEditorView { _ in creating = false } }
        .confirmationDialog(tr("删除「\(deleting?.displayName ?? "")」？"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { food in
            Button(tr("删除"), role: .destructive) { DietService.archive(food, in: context) }
        } message: { _ in
            Text(tr("以前的饮食记录会保留。"))
        }
    }
}
