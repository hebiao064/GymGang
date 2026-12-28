import SwiftData
import SwiftUI

/// 一键加水的杯量按钮
struct CupButtons: View {
    let cups: [Double]
    let onAdd: (Double) -> Void
    @State private var count = 0

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(cups, id: \.self) { ml in
                    Button { onAdd(ml); count += 1 } label: {
                        Text("+\(DietText.int(ml))")
                            .font(.subheadline.monospacedDigit().weight(.medium))
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(Color(.tertiarySystemFill), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("喝了 \(DietText.int(ml)) 毫升"))
                }
            }
        }
        .scrollIndicators(.hidden)
        .sensoryFeedback(.success, trigger: count)
    }
}

struct WaterView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.waterGoalMl) private var goal = 2000.0
    @AppStorage(DietPref.cups) private var cupsRaw = DietPref.defaultCups
    @Query private var logs: [WaterLog]
    @State private var custom: Double = 0
    @State private var editingGoal = false

    init(day: Date) {
        self.day = day
        let (start, end) = DietService.dayRange(day)
        _logs = Query(filter: #Predicate { $0.date >= start && $0.date < end }, sort: \.date, order: .reverse)
    }

    private var total: Double { logs.reduce(0) { $0 + $1.ml } }

    var body: some View {
        PageList {
            Section {
                VStack(spacing: 12) {
                    ProgressRing(progress: goal > 0 ? min(1, total / goal) : 0, lineWidth: 16) {
                        VStack(spacing: 4) {
                            Text(DietText.int(total)).font(.largeTitle.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.4)
                            Text(goal > 0 ? tr("/ \(DietText.int(goal)) 毫升") : tr("毫升")).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
                        }
                    }
                    .frame(width: 190, height: 190)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(tr("饮水"))
                    .accessibilityValue(tr("\(DietText.int(total)) 毫升，目标 \(DietText.int(goal)) 毫升"))
                    Text(status).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            Section {
                CupButtons(cups: DietPref.cups(cupsRaw)) { DietService.addWater($0, day: day, in: context) }
                HStack {
                    NumberRow(title: tr("其他"), unit: tr("毫升"), value: $custom, fraction: 0)
                    Button(tr("记录")) {
                        dietEndEditing()
                        DietService.addWater(custom, day: day, in: context)
                        custom = 0
                    }
                    .buttonStyle(.bordered)
                    .disabled(custom <= 0 || custom > 3000)
                }
            } header: {
                Text(tr("记一杯"))
            } footer: {
                if custom > 3000 { Text(tr("一次最多记 3000 毫升。")).foregroundStyle(.orange) } else { Text(tr("常用杯量可以在「自定义页面」里修改。")) }
            }
            Section(tr("记录")) {
                if logs.isEmpty {
                    Text(tr("还没有喝水记录")).foregroundStyle(.secondary)
                }
                ForEach(logs) { log in
                    HStack {
                        Text(clockText(log.date)).foregroundStyle(.secondary)
                        Spacer()
                        Text(tr("\(DietText.int(log.ml)) 毫升"))
                    }
                    .monospacedDigit()
                    .accessibilityElement(children: .combine)
                }
                .onDelete { offsets in DietService.delete(offsets.map { logs[$0] }, in: context) }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(Calendar.training.isDateInToday(day) ? tr("饮水") : tr("饮水 · \(day.formatted(.dateTime.month().day().locale(.app)))"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button(tr("目标")) { editingGoal = true } }
        .sheet(isPresented: $editingGoal) { WaterGoalView(goal: $goal) }
        .onChange(of: goal) { AppEvents.dietChanged(in: context) }
    }

    private var status: String {
        guard goal > 0 else { return tr("还没有设置目标") }
        return total >= goal ? tr("已达到目标") : tr("还差 \(DietText.int(goal - total)) 毫升")
    }
}

private struct WaterGoalView: View {
    @Binding var goal: Double
    @State private var draft = 0.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    NumberRow(title: tr("每日目标"), unit: tr("毫升"), value: $draft, fraction: 0)
                    ChipPicker(options: [1500.0, 2000, 2500, 3000].map { ($0, DietText.int($0)) }, selection: Binding(get: { draft }, set: { dietEndEditing(); draft = $0 }))
                } footer: {
                    if draft > 6000 { Text(tr("喝得过多也有风险，目标请不要超过 6000 毫升。")).foregroundStyle(.orange) }
                    else { Text(tr("一般成年人每天约 1500–2000 毫升，天热或训练日可以多一些。")) }
                }
            }
            .navigationTitle(tr("饮水目标"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存")) { goal = draft; dismiss() }.disabled(!(200...6000).contains(draft)) }
            }
        }
        .onAppear { draft = goal }
        .presentationDetents([.medium])
    }
}
