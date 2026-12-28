import SwiftUI
import UIKit

// 模板和计划里一个动作的每一组：一组一行，重量和次数各自改

extension PlannedExercise {
    static let maxSets = 20, maxWarmups = 10

    /// 删掉一组。正式组至少留一组
    mutating func removeSet(at i: Int) {
        guard sets.indices.contains(i), sets[i].kind == .warmup || workSets > 1 else { return }
        sets.remove(at: i)
    }

    /// 其他组都改成和这一组一样。热身组和正式组分开算
    mutating func matchSets(to i: Int) {
        guard sets.indices.contains(i) else { return }
        for j in sets.indices where (sets[j].kind == .warmup) == (sets[i].kind == .warmup) {
            let kind = sets[j].kind
            sets[j] = sets[i]
            sets[j].kind = kind
        }
    }

    /// 和开始训练时带出来的重量一样：按公斤定的 60，用磅练带出 135，不是 132.28
    @MainActor
    func loaded(_ unit: WeightUnit, for exercise: Exercise?) -> PlannedExercise {
        guard exercise?.mode.usesReps != false else { return self }
        var item = self
        for i in item.sets.indices { item.sets[i].weightKg = TrainingFlow.prefill(sets[i].weightKg, unit: unit, isBarbell: exercise?.equipment == .barbell) }
        return item
    }

    /// 换成别的动作，组数和次数留着。沿用了原动作的休息时，和训练中换动作一样处理
    @MainActor
    func replacing(_ old: Exercise, with new: Exercise) -> PlannedExercise {
        var item = replaced(by: PlannedExercise(default: new), from: old.mode, to: new.mode)
        if item.restSeconds == restSeconds { item.restSeconds = new.rest(replacing: old, restSeconds, inSuperset: !supersetID.isEmpty) }
        return item
    }
}

/// 正在改哪个动作、哪一组、哪一格
struct SetCell: Hashable {
    enum Field: Hashable { case weight, count, distance }
    var item: AnyHashable, set: Int, field: Field

    static func fields(_ mode: TrackingMode) -> [Field] { mode == .cardio ? [.distance] : [.weight, .count] }

    /// 从左到右、从上到下的下一格；最后一格之后没有了
    func next(in plan: PlannedExercise, _ mode: TrackingMode) -> SetCell? {
        let fields = Self.fields(mode)
        if let i = fields.firstIndex(of: field), i + 1 < fields.count { return SetCell(item: item, set: set, field: fields[i + 1]) }
        return set + 1 < plan.sets.count ? SetCell(item: item, set: set + 1, field: fields[0]) : nil
    }
}

struct SetTable: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let id: AnyHashable
    let exercise: Exercise?
    @Binding var item: PlannedExercise
    let focus: FocusState<SetCell?>.Binding
    private var mode: TrackingMode { exercise?.mode ?? .weightReps }

    var body: some View {
        // 重量按现在的单位显示成练的时候会带出来的数，没改过就不动存着的
        let shown = item.loaded(unit, for: exercise)
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(tr("组", "header")).frame(width: 36)
                ForEach(titles, id: \.self) { Text($0).frame(maxWidth: .infinity) }
                Color.clear.frame(width: 32, height: 1)
            }
            .font(.footnote).foregroundStyle(Color.ink3).lineLimit(1).minimumScaleFactor(0.7).accessibilityHidden(true)
            ForEach(Array(shown.sets.enumerated()), id: \.offset) { i, set in row(i, set, shown) }
            HStack(spacing: 8) {
                Button(tr("加一组"), systemImage: "plus") { withAnimation(.snappy(duration: 0.2)) { item.workSets += 1 } }.disabled(item.workSets >= PlannedExercise.maxSets).accessibilityIdentifier("addSet")
                if mode != .cardio {
                    Button(tr("加热身组"), systemImage: "plus") { withAnimation(.snappy(duration: 0.2)) { item.warmupSets += 1 } }.disabled(item.warmupSets >= PlannedExercise.maxWarmups).accessibilityIdentifier("addWarmup")
                }
            }
            .buttonStyle(MainButtonStyle(.quiet, height: 42))
            .padding(.top, 4)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var titles: [String] {
        switch mode {
        case .weightReps: [unit.label, tr("次", "reps")]
        case .bodyweight: [tr("负重 \(unit.label)"), tr("次", "reps")]
        case .assisted: [tr("辅助 \(unit.label)"), tr("次", "reps")]
        case .duration: [tr("负重 \(unit.label)"), tr("秒")]
        case .cardio: [tr("时长"), "km"]
        }
    }

    private func name(_ i: Int) -> String {
        let warmups = item.warmupSets
        return i < warmups ? tr("热身 \(i + 1)") : tr("第 \(i + 1 - warmups) 组")
    }

    private func row(_ i: Int, _ set: PlannedSet, _ shown: PlannedExercise) -> some View {
        let isWarmup = set.kind == .warmup, number = i + 1 - shown.warmupSets, canRemove = isWarmup || shown.workSets > 1
        return HStack(spacing: 8) {
            Menu {
                if (isWarmup ? shown.warmupSets : shown.workSets) > 1 { Button(tr("其他组都改成这样"), systemImage: "equal") { item.matchSets(to: i) } }
                if canRemove { Button(tr("删掉这一组"), systemImage: "trash", role: .destructive) { remove(i) } }
            } label: {
                Text(isWarmup ? tr("热", "warm-up set") : "\(number)").font(isWarmup ? .subheadline.weight(.semibold) : .din(17, relativeTo: .body))
                    .foregroundStyle(isWarmup ? Color.ink2 : .ink).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: 30, height: 30)
                    .background(isWarmup ? Color.clear : .ghost, in: .rect(cornerRadius: 10))
                    .overlay { if isWarmup { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.ghost, lineWidth: 1.5) } }
                    .frame(width: 36, height: 44).contentShape(.rect)
            }
            .accessibilityLabel(tr("\(name(i))选项"))
            if mode == .cardio {
                DurationField(seconds: bind(i, \.durationSeconds))
                NumberCell(title: tr("\(name(i))，距离，单位千米"), placeholder: "0", cell: cell(i, .distance), focus: focus, value: bind(i, \.distanceMeters)) { kilometers($0) } parse: { WeightUnit.kg.parse($0).map { min($0, 1000) * 1000 } }
            } else {
                NumberCell(title: tr("\(name(i))，重量，单位 \(unit.label)"), placeholder: isWarmup && mode == .weightReps ? tr("自动", "weight") : tr("上次", "weight"), cell: cell(i, .weight), focus: focus, value: bind(i, \.weightKg, shown: set.weightKg)) {
                    $0 > 0 ? unit.number($0) : ""
                } parse: { unit.parse($0).map { min($0, 2000) } }
                let count = mode.usesReps ? bind(i, \.reps) : bind(i, \.durationSeconds), top = mode.usesReps ? 999 : 7200
                NumberCell(title: mode.usesReps ? tr("\(name(i))，次数") : tr("\(name(i))，时长，单位秒"), placeholder: "0", isWhole: true, cell: cell(i, .count), focus: focus, value: Binding { Double(count.wrappedValue) } set: { count.wrappedValue = Int($0) }) {
                    "\(Int($0))"
                } parse: { Int($0).flatMap { (1...top).contains($0) ? Double($0) : nil } }
            }
            Button { remove(i) } label: {
                Image(systemName: "minus.circle.fill").font(.title3).symbolRenderingMode(.hierarchical).foregroundStyle(Color.ink2).frame(width: 32, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!canRemove)
            .opacity(canRemove ? 1 : 0.25)
            .accessibilityLabel(tr("删掉\(name(i))"))
        }
        .id(SetCell(item: id, set: i, field: .weight))
    }

    private func cell(_ i: Int, _ field: SetCell.Field) -> SetCell { SetCell(item: id, set: i, field: field) }
    /// 行正在移走时还可能读写一次
    private func bind<T>(_ i: Int, _ path: WritableKeyPath<PlannedSet, T>, shown: T? = nil) -> Binding<T> {
        Binding { shown ?? (item.sets.indices.contains(i) ? item.sets[i] : PlannedSet())[keyPath: path] } set: { if item.sets.indices.contains(i) { item.sets[i][keyPath: path] = $0 } }
    }
    private func remove(_ i: Int) {
        focus.wrappedValue = nil
        withAnimation(.snappy(duration: 0.2)) { item.removeSet(at: i) }
    }
    private func kilometers(_ meters: Double) -> String { meters > 0 ? (meters / 1000).formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US"))) : "" }
}

/// 一格数字。点进去整个选中，直接打新的
private struct NumberCell: View {
    let title: String
    let placeholder: String
    var isWhole = false
    let cell: SetCell
    let focus: FocusState<SetCell?>.Binding
    @Binding var value: Double
    let format: (Double) -> String
    /// 空表示这样写不行，先不存
    let parse: (String) -> Double?
    @State private var text = ""
    @State private var isTyping = false

    var body: some View {
        let isOn = focus.wrappedValue == cell
        TextField(title, text: $text, prompt: Text(placeholder).font(placeholder == "0" ? .din(19, relativeTo: .body) : .subheadline).foregroundStyle(Color.ink3))
            .keyboardType(isWhole ? .numberPad : .decimalPad)
            .multilineTextAlignment(.center)
            .font(.din(19, relativeTo: .body))
            .foregroundStyle(Color.ink)
            .minimumScaleFactor(0.6)
            .focused(focus, equals: cell)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 44)
            .well(radius: 12)
            .overlay { if isOn { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.brand, lineWidth: 2) } }
            .contentShape(.rect)
            // 四周的留白也能点
            .simultaneousGesture(TapGesture().onEnded { if !isOn { focus.wrappedValue = cell } })
            .accessibilityLabel(title)
            .onAppear { text = format(value) }
            .onChange(of: text) {
                guard focus.wrappedValue == cell, let new = parse(text), new != value else { return }
                isTyping = true
                value = new
            }
            .onChange(of: value) {
                // 自己打的不用改回去，键盘上的加减和「每组都一样」才要
                if isTyping { isTyping = false } else { text = format(value) }
            }
            .onChange(of: isOn) { if !isOn { (isTyping, text) = (false, format(value)) } }
    }
}

/// 键盘上面一排：加减、每组都一样、下一格
struct SetKeyboard: ToolbarContent {
    let focus: FocusState<SetCell?>.Binding
    /// 正在改的动作，用现在的单位
    let editing: (item: Binding<PlannedExercise>, exercise: Exercise?)?
    let unit: WeightUnit

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            if let cell = focus.wrappedValue, let editing, editing.item.wrappedValue.sets.indices.contains(cell.set) {
                let mode = editing.exercise?.mode ?? .weightReps, step = Self.step(cell.field, mode, unit, editing.exercise), text = PlateRack.text(step)
                Button("−\(text)") { change(cell, editing, by: -step) }.accessibilityLabel(tr("减 \(text)"))
                Button("+\(text)") { change(cell, editing, by: step) }.accessibilityLabel(tr("加 \(text)"))
                Spacer()
                let item = editing.item.wrappedValue
                if (item.sets[cell.set].kind == .warmup ? item.warmupSets : item.workSets) > 1 { Button(tr("每组都一样")) { editing.item.wrappedValue.matchSets(to: cell.set) }.accessibilityIdentifier("matchSets") }
                Spacer()
                if let next = cell.next(in: item, mode) { Button(tr("下一格")) { focus.wrappedValue = next }.fontWeight(.semibold).accessibilityIdentifier("nextCell") } else { Button(tr("完成")) { focus.wrappedValue = nil }.fontWeight(.semibold).accessibilityIdentifier("nextCell") }
            } else {
                Spacer()
                Button(tr("收起键盘")) { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
            }
        }
    }

    /// 重量和训练中用同一个刻度：用户给这个动作选过的，没选过就是它的默认值
    static func step(_ field: SetCell.Field, _ mode: TrackingMode, _ unit: WeightUnit, _ exercise: Exercise?) -> Double {
        switch field {
        case .weight: exercise?.step(unit) ?? LoadStep.standard(isPounds: unit == .lb, isJin: unit == .jin)
        case .count: mode.usesReps ? 1 : 5
        case .distance: 0.5
        }
    }

    private func change(_ cell: SetCell, _ editing: (item: Binding<PlannedExercise>, exercise: Exercise?), by step: Double) {
        var item = editing.item.wrappedValue
        let mode = editing.exercise?.mode ?? .weightReps
        switch cell.field {
        case .weight: item.sets[cell.set].weightKg = min(2000, unit.toKg(LoadStep.moved(unit.fromKg(item.loaded(unit, for: editing.exercise).sets[cell.set].weightKg), up: step > 0, step: abs(step))))
        case .count where mode.usesReps: item.sets[cell.set].reps = min(999, max(1, item.sets[cell.set].reps + Int(step)))
        case .count: item.sets[cell.set].durationSeconds = min(7200, max(5, item.sets[cell.set].durationSeconds + Int(step)))
        case .distance: item.sets[cell.set].distanceMeters = min(1_000_000, max(0, item.sets[cell.set].distanceMeters + step * 1000))
        }
        editing.item.wrappedValue = item
    }
}

extension View {
    /// 点进数字格时整个选中，直接打新的就行
    func selectsNumbers() -> some View {
        onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard let field = note.object as? UITextField, [.numberPad, .decimalPad].contains(field.keyboardType) else { return }
            DispatchQueue.main.async { field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument) }
        }
    }
}
