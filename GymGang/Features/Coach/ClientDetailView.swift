import SwiftData
import SwiftUI

/// 学员详情：课时、上课和购课明细
struct ClientDetailView: View {
    private enum Sheet: Identifiable {
        case edit, lesson(ClientLesson?), package(ClientPackage?)
        var id: String {
            switch self {
            case .edit: "edit"
            case .lesson(let l): "lesson\(l?.id.uuidString ?? "")"
            case .package(let p): "package\(p?.id.uuidString ?? "")"
            }
        }
    }
    /// 文字在弹出前就取好：确认之后弹窗还在收起，那时不能再读已删除的记录
    private struct Deletion {
        enum Target { case client, lesson(ClientLesson), package(ClientPackage) }
        let target: Target
        let title: String
        let message: String

        init(_ client: Client) {
            target = .client
            title = tr("删除\(client.name)？")
            message = tr("这位学员的购课和上课记录会一起删除，无法恢复。只是暂时不上课的话可以归档。")
        }
        init(_ lesson: ClientLesson) {
            target = .lesson(lesson)
            title = tr("删除 \(HistoryText.day(lesson.date)) 的上课记录？")
            message = lesson.count > 0 ? tr("扣掉的 \(lesson.count) 节课时会退回。") : tr("这条记录没有扣课时，删除后无法恢复。")
        }
        init(_ package: ClientPackage) {
            target = .package(package)
            title = tr("删除 \(HistoryText.day(package.date)) 的购课记录？")
            message = tr("剩余课时会减少 \(package.lessons) 节。")
        }
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(CoachPref.lowLessons) private var threshold = CoachPref.defaultLowLessons
    let client: Client
    @State private var showsPackages = false
    @State private var sheet: Sheet?
    @State private var deletion: Deletion?
    /// 确认删除学员后先返回列表，页面消失再真正删除，避免读取已删除的数据
    @State private var isLeaving = false

    var body: some View {
        if client.isDeleted || client.modelContext == nil {
            Color(.systemGroupedBackground).ignoresSafeArea()
        } else {
            content
        }
    }

    private var content: some View {
        List {
            Section { balance }
            if !client.phone.isEmpty || !client.goal.isEmpty || !client.note.isEmpty { Section(tr("资料")) { profile } }
            Section { NavigationLink { CoachStatsView(client: client) } label: { Label(tr("上课统计"), systemImage: "chart.bar") } }
            Section {
                Picker(tr("明细"), selection: $showsPackages) {
                    Text(tr("上课记录")).tag(false)
                    Text(tr("购课记录")).tag(true)
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                if showsPackages { packages } else { lessons }
            }
        }
        .navigationTitle(client.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu(tr("更多"), systemImage: "ellipsis.circle") {
                Button(tr("编辑资料"), systemImage: "pencil") { sheet = .edit }
                Button(client.isArchived ? tr("恢复学员") : tr("归档学员"), systemImage: client.isArchived ? "arrow.uturn.backward" : "archivebox") {
                    client.isArchived.toggle()
                    try? context.save()
                }
                Divider()
                Button(tr("删除学员"), systemImage: "trash", role: .destructive) { deletion = Deletion(client) }
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .edit: ClientEditor(client: client)
            case .lesson(let lesson): LessonEditor(client: client, lesson: lesson)
            case .package(let package): PackageEditor(client: client, package: package)
            }
        }
        .confirmationDialog(deletion?.title ?? "", isPresented: Binding { deletion != nil } set: { if !$0 { deletion = nil } }, titleVisibility: .visible, presenting: deletion) { item in
            Button(tr("删除"), role: .destructive) { confirm(item.target) }
        } message: { Text($0.message) }
        .onDisappear { if isLeaving { delete(client) } }
    }

    // MARK: 课时

    private var balance: some View {
        let remaining = client.remainingLessons
        let isLow = CoachMath.isLow(remaining: remaining, purchased: client.purchasedLessons, threshold: threshold)
        return VStack(spacing: 16) {
            VStack(spacing: 2) {
                Text(tr("剩余课时")).font(.subheadline).foregroundStyle(.secondary)
                Text("\(remaining)").font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit().foregroundStyle(isLow ? .orange : .primary)
                Text(tr("已购 \(client.purchasedLessons) 节 · 已上 \(client.usedLessons) 节")).font(.subheadline).foregroundStyle(.secondary)
                if isLow {
                    Label(remaining < 0 ? tr("已超出 \(-remaining) 节，请补登购课") : tr("课时不足，可以提醒续课"), systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline).foregroundStyle(.orange).padding(.top, 4)
                }
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 12) {
                Button { sheet = .lesson(nil) } label: { Label(tr("上课扣课"), systemImage: "checkmark.circle").frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.borderedProminent)
                Button { sheet = .package(nil) } label: { Label(tr("登记购课"), systemImage: "plus.circle").frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.bordered)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var profile: some View {
        if !client.phone.isEmpty {
            Button {
                if let url = URL(string: "tel:\(client.phone.filter { $0.isNumber || $0 == "+" })") { openURL(url) }
            } label: {
                LabeledContent(tr("电话")) { Label(client.phone, systemImage: "phone").foregroundStyle(Color.accentColor) }
            }
            .foregroundStyle(Color.primary)
        }
        if !client.goal.isEmpty { LabeledContent(tr("目标"), value: client.goal) }
        if !client.note.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("备注"))
                Text(client.note).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 明细

    @ViewBuilder private var lessons: some View {
        let list = (client.lessons ?? []).sorted { $0.date > $1.date }
        if list.isEmpty { Text(tr("还没有上课记录")).foregroundStyle(.secondary) }
        ForEach(list) { lesson in
            row(date: lesson.date, value: lesson.count > 0 ? tr("−\(lesson.count) 节") : tr("不扣课"), detail: detail(lesson), note: lesson.content) { sheet = .lesson(lesson) } onDelete: { deletion = Deletion(lesson) }
        }
    }

    @ViewBuilder private var packages: some View {
        let list = (client.packages ?? []).sorted { $0.date > $1.date }
        if list.isEmpty { Text(tr("还没有购课记录")).foregroundStyle(.secondary) }
        ForEach(list) { package in
            row(date: package.date, value: tr("+\(package.lessons) 节"), detail: package.price > 0 ? CoachText.money(package.price) : "", note: package.note) {
                sheet = .package(package)
            } onDelete: { deletion = Deletion(package) }
        }
    }

    private func detail(_ lesson: ClientLesson) -> String {
        [lesson.setCount > 0 ? tr("\(lesson.setCount) 组") : "", lesson.volumeKg > 0 ? tr("容量 \(unit.volume(lesson.volumeKg))") : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func row(date: Date, value: String, detail: String, note: String, onEdit: @escaping () -> Void, onDelete: @escaping () -> Void) -> some View {
        Button(action: onEdit) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(HistoryText.fullDay(date))
                    if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                    if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(.secondary).lineLimit(3) }
                }
                .multilineTextAlignment(.leading)
                Spacer()
                Text(value).font(.headline.monospacedDigit()).fixedSize()
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(tr("修改这条记录"))
        .swipeActions(allowsFullSwipe: false) { Button(tr("删除"), systemImage: "trash", action: onDelete).tint(.red) }
    }

    // MARK: 删除

    private func confirm(_ item: Deletion.Target) {
        switch item {
        case .client:
            isLeaving = true
            dismiss()
        case .lesson(let lesson):
            client.lessons?.removeAll { $0 === lesson }
            delete(lesson)
        case .package(let package):
            client.packages?.removeAll { $0 === package }
            delete(package)
        }
    }

    private func delete(_ model: any PersistentModel) {
        context.delete(model)
        try? context.save()
    }
}

enum CoachText {
    /// 中文按人民币；英文跟随手机地区
    private static var currency: String { AppLanguage.current == .zh ? "¥" : Locale.current.currencySymbol ?? "$" }
    /// 金额输入框后面的单位
    static var currencyUnit: String { AppLanguage.current == .zh ? "元" : currency }   // l10n: 英文用地区的货币符号
    /// 最多两位小数，整数不带小数点
    static func money(_ value: Double) -> String {
        currency + value.formatted(.number.precision(.fractionLength(0...2)).locale(.app))
    }
}
