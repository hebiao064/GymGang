import SwiftData
import SwiftUI

/// 动作库。传入 onPick 时作为选择器使用。
struct ExerciseListView: View {
    private enum Category: Hashable {
        case favorites, recent
        case muscle(Muscle, SubMuscle?)
    }
    private struct GridSection: Identifiable {
        let id: String
        let title: String
        var index = ""
        let items: [Exercise]
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(filter: #Predicate<Exercise> { !$0.isArchived && !$0.isHidden }, sort: \Exercise.name) private var exercises: [Exercise]
    @State private var search = ""
    @State private var searching = false
    @State private var category = Category.muscle(.chest, nil)
    /// 最近 90 天的训练次数，打开「常用」时才统计；nil 表示还没算好
    @State private var usage: [UUID: Int]?
    @State private var opened: Exercise?
    @State private var creating = false
    @ScaledMetric(relativeTo: .subheadline) private var sidebarScale = 1.0
    private let onPick: ((Exercise) -> Void)?

    init(onPick: ((Exercise) -> Void)? = nil) { self.onPick = onPick }
    /// 从训练库进来：先看某个肌群，或者直接开始搜
    init(muscle: Muscle?, searches: Bool = false) {
        onPick = nil
        if let muscle { _category = State(initialValue: .muscle(muscle, nil)) }
        _searching = State(initialValue: searches)
    }

    private var isSearching: Bool { !ExerciseSearch.words(search).isEmpty }

    var body: some View {
        let sections = makeSections()
        HStack(spacing: 0) {
            if !isSearching { sidebar }
            content(sections)
        }
        .pageBackground()
        .searchable(text: $search, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always), prompt: tr("名称、肌群、器材或拼音首字母"))
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .navigationTitle(onPick == nil ? tr("动作") : tr("选择动作"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if onPick != nil {
                ToolbarItem(placement: .topBarLeading) { Button(tr("取消")) { dismiss() } }
            }
            ToolbarItem(placement: .topBarTrailing) { Button(tr("新建动作"), systemImage: "plus") { creating = true } }
        }
        .sheet(isPresented: $creating) {
            ExerciseEditorView(draft: newDraft) { created in
                search = ""
                category = .muscle(created.muscle, nil)
            }
        }
        .navigationDestination(item: $opened) { exercise in
            if let onPick {
                ExerciseDetailView(exercise: exercise, onPick: {
                    onPick(exercise)
                    dismiss()
                })
            } else {
                ExerciseDetailView(exercise: exercise)
            }
        }
        .task(id: category) {
            if category == .recent { usage = await ExerciseStore.background(context) { ExerciseStore.recentUsage(in: $0) } }
        }
    }

    /// 新建时带上当前所在的肌群；搜不到时带上搜索词
    private var newDraft: ExerciseDraft {
        let name = isSearching ? search.trimmingCharacters(in: .whitespaces) : ""
        if case .muscle(let muscle, let sub) = category { return ExerciseDraft(name: name, muscle: muscle, subMuscle: sub) }
        return ExerciseDraft(name: name)
    }

    // MARK: 数据

    private func makeSections() -> [GridSection] {
        if isSearching { return byEquipment(exercises.filter { ExerciseSearch.matches($0, search) }) }
        switch category {
        case .favorites:
            return byEquipment(exercises.filter(\.isFavorite))
        case .recent:
            let usage = usage ?? [:]
            let used = exercises.filter { usage[$0.id] != nil }.sorted { (usage[$0.id] ?? 0, $1.name) > (usage[$1.id] ?? 0, $0.name) }
            return used.isEmpty ? [] : [GridSection(id: "recent", title: tr("最近 90 天"), items: used)]
        case .muscle(let muscle, let sub):
            return byEquipment(exercises.filter { $0.muscle == muscle && (sub == nil || $0.subMuscle == sub) })
        }
    }

    private func byEquipment(_ items: [Exercise]) -> [GridSection] {
        let groups = Dictionary(grouping: items, by: \.equipment)
        return Equipment.allCases.compactMap { equipment in
            groups[equipment].map { GridSection(id: equipment.rawValue, title: equipment.title, index: equipment.indexTitle, items: ExerciseStore.sorted($0)) }
        }
    }

    // MARK: 左侧竖栏

    private var sidebar: some View {
        ScrollView {
            VStack(spacing: 0) {
                sidebarRow(tr("收藏", "list"), .favorites, on: category == .favorites)
                sidebarRow(tr("常用"), .recent, on: category == .recent)
                ForEach(Muscle.allCases) { muscle in
                    let selected = selectedMuscle == muscle
                    sidebarRow(muscle.title, .muscle(muscle, nil), on: selected)
                    if selected {
                        ForEach(muscle.subs) { sub in
                            let on = category == .muscle(muscle, sub)
                            // 再点一次回到整个肌群
                            subRow(sub.title, on ? .muscle(muscle, nil) : .muscle(muscle, sub), on: on)
                        }
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .frame(width: min(84 * sidebarScale, 132))
    }

    private var selectedMuscle: Muscle? {
        if case .muscle(let muscle, _) = category { return muscle }
        return nil
    }

    private func sidebarRow(_ title: String, _ target: Category, on: Bool) -> some View {
        Button { withAnimation(.snappy(duration: 0.2)) { category = target } } label: {
            Text(title)
                .font(.subheadline.weight(on ? .bold : .regular))
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .padding(.leading, 16)
                .overlay(alignment: .leading) { if on { Capsule().fill(Color.accentColor).frame(width: 4, height: 24) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func subRow(_ title: String, _ target: Category, on: Bool) -> some View {
        Button { category = target } label: {
            Text(title)
                .font(.footnote.weight(on ? .semibold : .regular))
                .foregroundStyle(on ? Color.accentColor : Color.primary)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.leading, 20)
                .background(Color(.tertiarySystemFill).opacity(0.6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: 右侧网格

    private func content(_ sections: [GridSection]) -> some View {
        let total = sections.reduce(0) { $0 + $1.items.count }
        let hasIndex = sections.count > 1
        return ScrollViewReader { proxy in
            ScrollView {
                Group {
                    // 单个肌群只有几十个，直接全部布局，滚动时不用再创建；搜索结果可能很多，按需加载
                    if total <= 60 {
                        VStack(alignment: .leading, spacing: 10) { rows(sections) }
                    } else {
                        LazyVStack(alignment: .leading, spacing: 10) { rows(sections) }
                    }
                }
                .padding(.leading, isSearching ? 16 : 8)
                .padding(.trailing, hasIndex ? 30 : 16)
                .padding(.bottom, 24)
            }
            .id(isSearching ? nil : category)   // 换分类时回到顶部
            .scrollDismissesKeyboard(.immediately)
            .overlay { if sections.isEmpty { emptyState } }
            .overlay(alignment: .trailing) {
                if hasIndex {
                    EquipmentIndex(items: sections.map { ($0.id, $0.index, $0.title) }) { proxy.scrollTo($0, anchor: .top) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func rows(_ sections: [GridSection]) -> some View {
        let columns = typeSize.isAccessibilitySize ? 1 : 2
        ForEach(sections) { section in
            Text(section.title)
                .font(.title3.bold())
                .padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
                .id(section.id)
            ForEach(stride(from: 0, to: section.items.count, by: columns).map { Array(section.items[$0..<min($0 + columns, section.items.count)]) }, id: \.first?.id) { row in
                HStack(spacing: 10) {
                    ForEach(row) { card($0) }
                    if row.count < columns { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
                .fixedSize(horizontal: false, vertical: true)   // 同一行的卡片等高
            }
        }
    }

    private func card(_ exercise: Exercise) -> some View {
        Button {
            guard let onPick else { return opened = exercise }
            onPick(exercise)
            dismiss()
        } label: {
            ExerciseCard(exercise: exercise, count: category == .recent && !isSearching ? usage?[exercise.id] : nil)
        }
        .buttonStyle(CardButtonStyle())
        .contextMenu {
            Button(tr("查看详情"), systemImage: "info.circle") { opened = exercise }
            Button(exercise.isFavorite ? tr("取消收藏") : tr("收藏"), systemImage: exercise.isFavorite ? "star.slash" : "star") { exercise.isFavorite.toggle() }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if isSearching {
            ContentUnavailableView {
                Label(tr("没有找到动作"), systemImage: "magnifyingglass")
            } description: {
                Text(tr("换个关键词，或者把它加为自定义动作"))
            } actions: {
                Button(tr("新建「\(search.trimmingCharacters(in: .whitespaces))」")) { creating = true }.buttonStyle(.borderedProminent)
            }
        } else {
            switch category {
            case .favorites: ContentUnavailableView(tr("还没有收藏"), systemImage: "star", description: Text(tr("长按动作卡片就能收藏")))
            case .recent where usage == nil: ProgressView()
            case .recent: ContentUnavailableView(tr("最近没有训练"), systemImage: "clock", description: Text(tr("完成训练后，常练的动作会排在这里")))
            case .muscle: ContentUnavailableView(tr("这里还没有动作"), systemImage: "dumbbell", description: Text(tr("可以点右上角的加号新建")))
            }
        }
    }
}

private struct ExerciseCard: View {
    let exercise: Exercise
    /// 最近练了几次；nil 不显示
    var count: Int?

    var body: some View {
        VStack(spacing: 8) {
            ExerciseThumb(exercise: exercise, size: 84)
            Text(exercise.displayName)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxHeight: .infinity)
            if let count {
                Text(tr("\(count) 次")).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.fill2, in: .rect(cornerRadius: 16))
        .overlay(alignment: .topTrailing) {
            if exercise.isFavorite {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                    .padding(8)
                    .accessibilityLabel(tr("已收藏"))
            }
        }
        .contentShape(.rect(cornerRadius: 16))
    }
}

private struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// 右侧器材索引，点按或上下滑动跳转
private struct EquipmentIndex: View {
    let items: [(id: String, letter: String, title: String)]
    let jump: (String) -> Void
    @State private var current: String?

    var body: some View {
        // 小屏幕弹出键盘时放不下，就把每行压矮一些
        GeometryReader { geo in
            index(rowHeight: min(26, geo.size.height / CGFloat(max(items.count, 1))))
                .frame(maxHeight: .infinity)
        }
        .frame(width: 34)
    }

    private func index(rowHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(items, id: \.id) { item in
                Text(item.letter)
                    .font(.system(size: min(13, rowHeight * 0.75), weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28, height: rowHeight)
            }
        }
        .padding(.leading, 6)   // 往左多留一点触控范围
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let i = min(max(Int(value.location.y / max(rowHeight, 1)), 0), items.count - 1)
                    guard items[i].id != current else { return }
                    current = items[i].id
                    jump(items[i].id)
                }
                .onEnded { _ in current = nil }
        )
        .sensoryFeedback(.selection, trigger: current) { _, new in new != nil }
        .accessibilityRepresentation {
            VStack { ForEach(items, id: \.id) { item in Button(tr("跳到\(item.title)")) { jump(item.id) } } }
        }
    }
}
