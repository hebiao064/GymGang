import SwiftData
import SwiftUI

/// 新建或编辑学员
struct ClientEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let client: Client?
    @State private var name: String
    @State private var phone: String
    @State private var goal: String
    @State private var note: String
    /// 新建时可以顺便登记购课
    @State private var lessons = 0
    @State private var price = 0.0
    @FocusState private var isNameFocused: Bool

    init(client: Client?) {
        self.client = client
        _name = State(initialValue: client?.name ?? "")
        _phone = State(initialValue: client?.phone ?? "")
        _goal = State(initialValue: client?.goal ?? "")
        _note = State(initialValue: client?.note ?? "")
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    TextField(tr("姓名"), text: $name).focused($isNameFocused)
                    TextField(tr("电话（选填）"), text: $phone).keyboardType(.phonePad)
                    TextField(tr("目标，如增肌、减脂（选填）"), text: $goal)
                }
                Section(tr("备注")) { TextField(tr("伤病、训练习惯等（选填）"), text: $note, axis: .vertical).lineLimit(3...8) }
                if client == nil {
                    Section(tr("首次购课（选填）")) {
                        CountField(title: tr("课时"), unit: tr("节", lessons == 1 ? "one" : "count"), value: $lessons)
                        HStack {
                            Text(tr("金额"))
                            DecimalField(title: tr("金额"), value: $price, fraction: 2)
                            Text(CoachText.currencyUnit).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(client == nil ? tr("添加学员") : tr("编辑资料"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存"), action: save).disabled(trimmedName.isEmpty) }
            }
            .onAppear { if client == nil { isNameFocused = true } }
        }
    }

    private func save() {
        let target = client ?? Client(name: "")
        target.name = String(trimmedName.prefix(40))
        target.phone = phone.trimmingCharacters(in: .whitespaces)
        target.goal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        target.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if client == nil {
            context.insert(target)
            if lessons > 0 {
                let package = ClientPackage(date: Date(), lessons: lessons, price: price)
                context.insert(package)
                package.client = target
            }
        }
        try? context.save()
        dismiss()
    }
}

/// 登记或修改购课
struct PackageEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let client: Client
    let package: ClientPackage?
    @State private var date: Date
    @State private var lessons: Int
    @State private var price: Double
    @State private var note: String

    init(client: Client, package: ClientPackage?) {
        self.client = client
        self.package = package
        _date = State(initialValue: package?.date ?? Date())
        _lessons = State(initialValue: package?.lessons ?? 10)
        _price = State(initialValue: package?.price ?? 0)
        _note = State(initialValue: package?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    DatePicker(tr("日期"), selection: $date, in: ...Date(), displayedComponents: .date)
                    CountField(title: tr("课时"), unit: tr("节", lessons == 1 ? "one" : "count"), value: $lessons)
                    HStack {
                        Text(tr("金额"))
                        DecimalField(title: tr("金额"), value: $price, fraction: 2)
                        Text(CoachText.currencyUnit).foregroundStyle(.secondary)
                    }
                } footer: {
                    if lessons > 0, price > 0 { Text(tr("每节约 \(CoachText.money((price / Double(lessons) * 100).rounded() / 100))")) }
                }
                Section(tr("备注")) { TextField(tr("课程类型、优惠等（选填）"), text: $note, axis: .vertical).lineLimit(2...6) }
            }
            .navigationTitle(package == nil ? tr("登记购课") : tr("修改购课"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存"), action: save).disabled(lessons <= 0) }
            }
        }
    }

    private func save() {
        let target = package ?? ClientPackage(date: date, lessons: lessons, price: price)
        (target.date, target.lessons, target.price) = (date, lessons, price)
        target.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if package == nil {
            context.insert(target)
            target.client = client
        }
        try? context.save()
        dismiss()
    }
}

/// 上课扣课，或修改上课记录
struct LessonEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let client: Client
    let lesson: ClientLesson?
    @State private var date: Date
    @State private var count: Int
    @State private var content: String
    @State private var volumeKg: Double
    @State private var sets: Int
    @State private var recent: [Workout] = []

    init(client: Client, lesson: ClientLesson?) {
        self.client = client
        self.lesson = lesson
        _date = State(initialValue: lesson?.date ?? Date())
        _count = State(initialValue: lesson?.count ?? 1)
        _content = State(initialValue: lesson?.content ?? "")
        _volumeKg = State(initialValue: lesson?.volumeKg ?? 0)
        _sets = State(initialValue: lesson?.setCount ?? 0)
    }

    /// 保存之后的剩余课时
    private var remaining: Int { client.remainingLessons + (lesson?.count ?? 0) - count }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    DatePicker(tr("上课时间"), selection: $date, in: ...Date())
                    Stepper(value: $count, in: 0...20) { LabeledContent(tr("扣课时"), value: tr("\(count) 节")) }
                } footer: {
                    Text(remaining < 0 ? tr("保存后超出已购课时 \(-remaining) 节，记得补登购课。") : tr("保存后剩余 \(remaining) 节。扣 0 节可用来记录体验课或赠课。"))
                }
                Section {
                    TextField(tr("动作、重量、完成情况（选填）"), text: $content, axis: .vertical).lineLimit(4...12)
                    CountField(title: tr("组数"), unit: tr("组"), value: $sets)
                    HStack {
                        Text(tr("容量"))
                        DecimalField(title: tr("容量"), value: Binding { unit.fromKg(volumeKg) } set: { volumeKg = unit.toKg($0) })
                        Text(unit.label).foregroundStyle(.secondary)
                    }
                    if !recent.isEmpty {
                        Menu {
                            ForEach(recent) { w in Button("\(w.displayName) · \(HistoryText.day(w.startedAt))") { fill(from: w) } }
                        } label: {
                            Label(tr("从最近的训练填入"), systemImage: "arrow.down.doc").frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        }
                    }
                } header: {
                    Text(tr("当天训练"))
                } footer: {
                    if !recent.isEmpty { Text(tr("用本 App 记录了这节课的训练时，可以直接带入动作、组数和容量。")) }
                }
            }
            .navigationTitle(lesson == nil ? tr("\(client.name) · 上课") : tr("修改上课记录"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存"), action: save) }
            }
            .onAppear(perform: loadRecent)
        }
    }

    private func loadRecent() {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 8
        recent = (try? context.fetch(d)) ?? []
    }

    private func fill(from workout: Workout) {
        let data = PosterData(HistorySession(workout), unit: unit)
        content = data.rows.map { "\($0.name) \($0.detail)" }.joined(separator: "\n")
        sets = data.sets
        volumeKg = data.volumeKg
    }

    private func save() {
        let target = lesson ?? ClientLesson(date: date)
        (target.date, target.count, target.volumeKg, target.setCount) = (date, count, volumeKg, sets)
        target.content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if lesson == nil {
            context.insert(target)
            target.client = client
        }
        try? context.save()
        dismiss()
    }
}

/// 整数输入，可以直接打字
private struct CountField: View {
    let title: String
    let unit: String
    @Binding var value: Int

    var body: some View {
        HStack {
            Text(title)
            DecimalField(title: title, value: Binding { Double(value) } set: { value = Int(min($0, 9999).rounded()) }, fraction: 0)
            Text(unit).foregroundStyle(.secondary)
        }
    }
}
