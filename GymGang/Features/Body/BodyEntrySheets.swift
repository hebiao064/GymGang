import SwiftData
import SwiftUI

/// 数值输入行：左边名称和说明，右边输入框和单位
private struct BodyValueRow: View {
    let kind: BodyMetricKind
    let unit: WeightUnit
    /// 存储单位（kg / % / cm），0 表示没填
    @Binding var value: Double
    var hint = ""

    var body: some View {
        let invalid = value > 0 && !kind.validRange.contains(value)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                if invalid {
                    Text(tr("数值超出合理范围")).font(.caption).foregroundStyle(Color.bad)
                } else if !hint.isEmpty {
                    Text(hint).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            DecimalField(title: tr("\(kind.title)，单位 \(kind.unitLabel(unit))"),
                         value: Binding { kind.display(value, unit: unit) } set: { value = kind.stored($0, unit: unit) },
                         fraction: 2)
                .frame(minHeight: 44)
            Text(kind.unitLabel(unit)).foregroundStyle(.secondary).frame(minWidth: 28, alignment: .leading).accessibilityHidden(true)
        }
    }
}

private struct BodyKeyboardDone: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button(tr("完成")) { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
    }
}

/// 快速记录：一次填多项，只保存填了的
struct BodyQuickEntrySheet: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(Pref.gender) private var gender = Gender.male
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var values: [BodyMetricKind: Double] = [:]
    @State private var last: [BodyMetricKind: Double] = [:]

    private var filled: [(BodyMetricKind, Double)] {
        BodyMetricKind.allCases.compactMap { k in values[k].flatMap { $0 > 0 ? (k, $0) : nil } }
    }
    private var canSave: Bool { !filled.isEmpty && filled.allSatisfy { $0.0.validRange.contains($0.1) } }

    var body: some View {
        NavigationStack {
            PageForm {
                DatePicker(tr("时间"), selection: $date, in: ...Date())
                Section(tr("基础")) { rows([.weight, .bodyFat, .muscleMass]) }
                Section(tr("围度")) { rows(BodyMetricKind.girths(for: gender)) }
                Section {
                    rows(BodyMetricKind.pairs.flatMap { [$0.left, $0.right] })
                } header: {
                    Text(tr("四肢"))
                } footer: {
                    Text(tr("只保存填写了的项目。建议固定在同一时间、同一位置测量，方便前后比较。"))
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("记录身体数据"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!filled.isEmpty)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存"), action: save).disabled(!canSave) }
                BodyKeyboardDone()
            }
            .onAppear {
                for kind in BodyMetricKind.allCases {
                    last[kind] = (try? context.fetch(.recent(kind, limit: 1)))?.first?.value
                }
            }
        }
    }

    private func rows(_ kinds: [BodyMetricKind]) -> some View {
        ForEach(kinds) { kind in
            BodyValueRow(kind: kind, unit: unit, value: Binding { values[kind] ?? 0 } set: { values[kind] = $0 },
                         hint: last[kind].map { tr("上次 \(kind.text($0, unit: unit))") } ?? "")
        }
    }

    private func save() {
        for (kind, value) in filled { BodyStore.add(kind, value: value, date: date, in: context) }
        dismiss()
    }
}

/// 单条记录的新增和编辑
struct BodyMetricEditor: View {
    let kind: BodyMetricKind
    let metric: BodyMetric?
    /// 用户确认删除；由上一级页面在本页关闭后真正删除
    let onDelete: () -> Void
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var value: Double
    @State private var confirmsDelete = false

    init(kind: BodyMetricKind, metric: BodyMetric?, onDelete: @escaping () -> Void = {}) {
        self.kind = kind
        self.metric = metric
        self.onDelete = onDelete
        _date = State(initialValue: metric?.date ?? Date())
        _value = State(initialValue: metric?.value ?? 0)
    }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    BodyValueRow(kind: kind, unit: unit, value: $value)
                    DatePicker(tr("时间"), selection: $date, in: ...max(Date(), metric?.date ?? .distantPast))
                } footer: {
                    if metric?.source == "health" { Text(tr("这条记录来自 Apple 健康。在这里修改或删除只影响本 App。")) }
                }
                if metric != nil {
                    Button(tr("删除记录"), role: .destructive) { confirmsDelete = true }
                        .frame(maxWidth: .infinity)
                        .confirmationDialog(tr("删除这条\(inline(kind.title))记录？"), isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button(tr("删除"), role: .destructive) {
                                onDelete()
                                dismiss()
                            }
                        }
                }
            }
            .navigationTitle(metric == nil ? tr("添加\(inline(kind.title))") : tr("编辑\(inline(kind.title))"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存"), action: save).disabled(!kind.validRange.contains(value)) }
                BodyKeyboardDone()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        if let metric {
            BodyStore.update(metric, value: value, date: date, in: context)
        } else {
            BodyStore.add(kind, value: value, date: date, in: context)
        }
        dismiss()
    }
}

/// 性别、身高、出生年。点「完成」才写入，取消或下滑关闭时都不改动
struct BodyProfileSheet: View {
    @AppStorage(Pref.gender) private var savedGender = Gender.male
    @AppStorage(Pref.heightCm) private var savedHeight = 0.0
    @AppStorage(Pref.birthYear) private var savedBirthYear = 0
    @Environment(\.dismiss) private var dismiss
    @State private var gender = Gender.male
    @State private var height = 0.0
    @State private var birthYear = 0

    private var heightIsValid: Bool { height == 0 || (80...250).contains(height) }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    Picker(tr("性别"), selection: $gender) {
                        ForEach(Gender.allCases) { Text($0.title).tag($0) }
                    }
                    HStack {
                        Text(tr("身高"))
                        DecimalField(title: tr("身高，单位厘米"), value: $height).frame(minHeight: 44)
                        Text("cm").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    Picker(tr("出生年"), selection: $birthYear) {
                        Text(tr("未填")).tag(0)
                        ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                    }
                } footer: {
                    if heightIsValid {
                        Text(tr("用于计算 BMI 和选择围度项目。切换性别不会删除已有数据。"))
                    } else {
                        Text(tr("身高请填 80–250 cm")).foregroundStyle(Color.bad)
                    }
                }
            }
            .navigationTitle(tr("个人信息"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("完成")) {
                        (savedGender, savedHeight, savedBirthYear) = (gender, height, birthYear)
                        dismiss()
                    }
                    .disabled(!heightIsValid)
                }
                BodyKeyboardDone()
            }
            .onAppear { (gender, height, birthYear) = (savedGender, savedHeight, savedBirthYear) }
        }
        .presentationDetents([.medium, .large])
    }

    private var years: [Int] {
        let now = Calendar.training.component(.year, from: Date())
        var list = Array((now - 100)...(now - 6)).reversed() as [Int]
        // 其他地方可能写入范围外的值，保证选择器总能显示当前值
        if savedBirthYear > 0, !list.contains(savedBirthYear) { list.insert(savedBirthYear, at: 0) }
        return list
    }
}
