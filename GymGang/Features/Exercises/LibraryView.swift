import SwiftData
import SwiftUI

/// 动作库现在看哪些动作：左边选的部位、上面选的器械、搜的词
struct LibraryFilter: Equatable {
    enum Place: Hashable { case all, recent, favorites, muscle(Muscle, SubMuscle?) }
    struct Section: Identifiable {
        let id: String, title: String
        var index = ""
        let items: [Exercise]
    }

    var place = Place.all
    /// 换部位和搜索时都保留
    var equipment: Equipment?
    var search = ""

    var isSearching: Bool { !ExerciseSearch.words(search).isEmpty }

    /// 按部位看，不管搜的词。常用按练的次数排成一段，其他都按器械分段
    func browse(_ exercises: [Exercise], uses: [String: ExerciseUse]) -> [Section] {
        let items = exercises.filter { equipment == nil || $0.equipment == equipment }
        switch place {
        case .all: return byEquipment(items)
        case .favorites: return byEquipment(items.filter(\.isFavorite))
        case .muscle(let muscle, let sub): return byEquipment(items.filter { $0.muscle == muscle && (sub == nil || $0.subMuscle == sub) })
        case .recent:
            let used = ExerciseStore.sorted(items).map { ($0, uses[$0.refKey]?.count ?? 0) }.filter { $0.1 > 0 }.enumerated()
                .sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }.map(\.element.0)
            return used.isEmpty ? [] : [Section(id: "recent", title: tr("最近 90 天"), items: used)]
        }
    }

    /// 搜索时在全部部位里找
    func found(_ exercises: [Exercise]) -> [Section] {
        let words = ExerciseSearch.words(search)
        return byEquipment(exercises.filter { (equipment == nil || $0.equipment == equipment) && ExerciseSearch.matches($0, words: words) })
    }

    private func byEquipment(_ items: [Exercise]) -> [Section] {
        let groups = Dictionary(grouping: items, by: \.equipment)
        return Equipment.allCases.compactMap { equipment in
            groups[equipment].map { Section(id: equipment.rawValue, title: equipment.title, index: equipment.indexTitle, items: ExerciseStore.sorted($0)) }
        }
    }
}

/// 一个动作最近一年练得怎么样
struct ExerciseUse: Equatable, Sendable {
    /// 最近 90 天练过几次
    var count = 0
    var bestKg = 0.0
    var last = SetValues()
    /// 最近几次每次最重的一组，从旧到新
    var trend: [Double] = []

    /// sessions 从新到旧或从旧到新都行
    static func load(_ sessions: [HistorySession], now: Date = Date()) -> [String: ExerciseUse] {
        var result: [String: ExerciseUse] = [:]
        for session in sessions.sorted(by: { $0.start < $1.start }) {
            for lift in session.lifts {
                guard let top = lift.workingSets.max(by: { ($0.weightKg, $0.reps) < ($1.weightKg, $1.reps) }) else { continue }
                var use = result[lift.key] ?? .init()
                if now.timeIntervalSince(session.start) < 90 * 86400 { use.count += 1 }
                use.bestKg = max(use.bestKg, top.weightKg)
                use.last = SetValues(weightKg: top.weightKg, reps: top.reps, durationSeconds: top.seconds, distanceMeters: top.meters)
                use.trend = Array((use.trend + [top.weightKg]).suffix(8))
                result[lift.key] = use
            }
        }
        return result
    }
}

/// 「动作库」：打开就是全部动作。左边换部位，上面搜索、选器械，右边一列按器械跳转
struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(filter: #Predicate<Exercise> { !$0.isArchived && !$0.isHidden }) private var exercises: [Exercise]
    @State private var filter = LibraryFilter()
    /// nil 表示还没算好
    @State private var uses: [String: ExerciseUse]?
    @State private var version = 0
    @State private var isCreating = false
    /// 刚新建的动作，列表要滚到它
    @State private var made: UUID?
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                searchField
                Button { isCreating = true } label: { SquareKey(symbol: "plus") }.buttonStyle(.plain).accessibilityLabel(tr("新建动作"))
            }
            .padding(.leading, 14).padding(.trailing, 8)
            ChipPicker(options: [(nil, tr("全部器械"))] + Equipment.allCases.map { ($0, $0.title) }, selection: $filter.equipment)
                .contentMargins(.horizontal, 14, for: .scrollContent)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(tr("器材"))
            ZStack {
                // 搜索时盖在上面，不拆掉下面的列表：清掉搜索后还在原来的位置
                HStack(spacing: 0) {
                    LibrarySidebar(place: $filter.place)
                    NextFrame {
                        LibraryGrid(sections: filter.browse(exercises, uses: uses ?? [:]), uses: uses ?? [:], showsMost: filter.place == .recent, focus: $made) { emptyPlace }
                            .id([AnyHashable(filter.place), AnyHashable(filter.equipment)])   // 换部位和器械时从头看
                    }
                }
                .opacity(filter.isSearching ? 0 : 1)
                .allowsHitTesting(!filter.isSearching)
                .accessibilityHidden(filter.isSearching)
                .figuresMove(!filter.isSearching)
                if filter.isSearching { LibraryGrid(sections: filter.found(exercises), uses: uses ?? [:], leading: 14) { notFound }.id(filter.equipment).figuresMove() }
            }
        }
        .pageBackground()
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle(tr("动作库"))
        // 不用 NavigationLink { 页面 }：那样打开的页面如果自己还会再打开下一页，会不停重画
        .navigationDestination(for: Exercise.self) { ExerciseDetailView(exercise: $0) }
        .sheet(isPresented: $isCreating) {
            ExerciseEditorView(draft: draft) { created in
                filter = LibraryFilter(place: .muscle(created.muscle, nil))
                made = created.id
            }
        }
        .onChange(of: isCreating) { if isCreating { isTyping = false } }   // 不然新建完键盘又弹出来
        .task { await ExerciseSearch.prepare(exercises) }
        .task(id: version) { await load() }
        .onDataSaved { version += 1 }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.callout.weight(.medium)).foregroundStyle(Color.ink3).accessibilityHidden(true)
            TextField(tr("搜索动作"), text: $filter.search, prompt: Text(typeSize > .xLarge ? tr("搜索动作") : tr("名称、肌群、器材或拼音首字母")).foregroundStyle(Color.ink3))
                .focused($isTyping)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .minimumScaleFactor(0.6)
                .accessibilityIdentifier("librarySearch")
            if !filter.search.isEmpty {
                Button { filter.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.ink3).frame(width: 40, height: 44).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("清除搜索"))
            }
        }
        .padding(.leading, 12).padding(.trailing, filter.search.isEmpty ? 12 : 0)
        .frame(minHeight: 44)
        .well(radius: 14)
        .contentShape(.rect)
        .onTapGesture { isTyping = true }
    }

    /// 新建时带上现在选的部位和器械；搜不到时带上搜的词
    private var draft: ExerciseDraft {
        var draft = ExerciseDraft(name: filter.isSearching ? filter.search.trimmingCharacters(in: .whitespaces) : "")
        if case .muscle(let muscle, let sub) = filter.place { (draft.muscle, draft.subMuscle) = (muscle, sub) }
        if let equipment = filter.equipment { draft.equipment = equipment }
        return draft
    }

    @ViewBuilder private var emptyPlace: some View {
        if filter.place == .recent, uses == nil {
            ProgressView()
        } else if filter.equipment != nil {
            ContentUnavailableView { Label(tr("这里还没有动作"), systemImage: "dumbbell") } actions: { allEquipment }
        } else {
            switch filter.place {
            case .favorites: ContentUnavailableView(tr("还没有收藏"), systemImage: "star", description: Text(tr("长按动作卡片就能收藏")))
            case .recent: ContentUnavailableView(tr("最近没有训练"), systemImage: "clock", description: Text(tr("完成训练后，常练的动作会排在这里")))
            default: ContentUnavailableView(tr("这里还没有动作"), systemImage: "dumbbell", description: Text(tr("可以点右上角的加号新建")))
            }
        }
    }

    private var notFound: some View {
        ContentUnavailableView {
            Label(tr("没有找到动作"), systemImage: "magnifyingglass")
        } description: {
            Text(tr("换个关键词，或者把它加为自定义动作"))
        } actions: {
            if filter.equipment != nil { allEquipment }
            Button(tr("新建「\(filter.search.trimmingCharacters(in: .whitespaces))」")) { isCreating = true }.buttonStyle(.key)
        }
    }

    private var allEquipment: some View { Button(tr("看全部器械")) { filter.equipment = nil }.buttonStyle(.pill) }

    private func load() async {
        if uses != nil { try? await Task.sleep(for: .milliseconds(300)) }
        guard !Task.isCancelled else { return }
        if context.hasChanges { try? context.save() }
        let now = Date()
        let sessions = await HistoryLoader.sessions(context.container, in: DateInterval(start: now.addingTimeInterval(-365 * 86400), end: now.addingTimeInterval(86400)))
        guard !Task.isCancelled else { return }
        let new = await Task.detached { ExerciseUse.load(sessions) }.value
        if new != uses { uses = new }
    }
}

/// 左边一列部位，选中的展开细分
private struct LibrarySidebar: View {
    @Binding var place: LibraryFilter.Place
    @ScaledMetric(relativeTo: .subheadline) private var scale = 1.0

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                row(tr("全部"), .all)
                row(tr("常用"), .recent)
                row(tr("收藏", "list"), .favorites)
                ForEach(Muscle.allCases) { muscle in
                    row(muscle.title, .muscle(muscle, nil), isOpen: isOpen(muscle))
                    if isOpen(muscle), !muscle.subs.isEmpty {
                        VStack(spacing: 0) { ForEach(muscle.subs) { sub in subRow(sub.title, muscle, sub) } }
                            .padding(.vertical, 2)
                            .well(radius: 12)
                    }
                }
            }
            .padding(.leading, 8)
            .padding(.top, 4)
            .padding(.bottom, 20)
            .answersTouchesAtOnce()
        }
        .scrollIndicators(.hidden)
        .frame(width: min(88 * scale, 132))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("部位"))
    }

    private func isOpen(_ muscle: Muscle) -> Bool { if case .muscle(muscle, _) = place { true } else { false } }

    private func row(_ title: String, _ target: LibraryFilter.Place, isOpen: Bool = false) -> some View {
        let isOn = place == target || isOpen
        return Button { withAnimation(.snappy(duration: 0.2)) { place = target } } label: {
            Text(title)
                .font(.subheadline.weight(isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Color.ink : .ink2)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.leading, 12).padding(.trailing, 4)
                .background { if isOn { Surface(color: .fill2, radius: 12) } }
                .overlay(alignment: .leading) { if isOn { Capsule().fill(Color.brand).frame(width: 3.5, height: 20) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// 再点一次回到整个部位
    private func subRow(_ title: String, _ muscle: Muscle, _ sub: SubMuscle) -> some View {
        let isOn = place == .muscle(muscle, sub)
        return Button { place = .muscle(muscle, isOn ? nil : sub) } label: {
            Text(title)
                .font(.footnote.weight(isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Color.link : .ink2)
                .lineLimit(title.contains(" ") ? 2 : 1)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.leading, 12).padding(.trailing, 4)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// 右边的动作图，按器械分段。滚到才画
private struct LibraryGrid<Empty: View>: View {
    let sections: [LibraryFilter.Section]
    let uses: [String: ExerciseUse]
    /// 练得最多的放大排在最前面
    var showsMost = false
    var leading: CGFloat = 8
    /// 要滚到的动作，滚完就清掉
    var focus: Binding<UUID?> = .constant(nil)
    @ViewBuilder let empty: Empty
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg

    var body: some View {
        let hasIndex = sections.count > 1, most = showsMost ? sections.first?.items.first : nil
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    if let most, let use = uses[most.refKey] { NavigationLink(value: most) { MostTrained(exercise: most, use: use) }.buttonStyle(.plain).padding(.top, 4) }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: typeSize > .xLarge ? 1 : 2), spacing: 8) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(section.items.filter { $0 !== most }) { card($0) }
                            } header: {
                                SmallHeader(section.title, tr("\(section.items.count) 个", "exercises")).padding(.top, section.id == sections.first?.id ? -14 : 0).id(section.id)
                            }
                        }
                    }
                }
                .padding(.leading, leading)
                .padding(.trailing, hasIndex ? 30 : 14)
                .padding(.bottom, 12)
            }
            .scrollIndicators(hasIndex ? .hidden : .automatic)   // 不和索引叠在一起
            .scrollDismissesKeyboard(.immediately)
            .overlay { if sections.isEmpty { empty } }
            .overlay(alignment: .trailing) { if hasIndex { EquipmentIndex(items: sections.map { ($0.id, $0.index, $0.title) }) { proxy.scrollTo($0, anchor: .top) } } }
            .task(id: focus.wrappedValue) {
                guard let id = focus.wrappedValue else { return }
                try? await Task.sleep(for: .milliseconds(150))   // 等新动作进到列表里
                guard !Task.isCancelled else { return }
                proxy.scrollTo(id, anchor: .center)
                focus.wrappedValue = nil
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func card(_ exercise: Exercise) -> some View {
        NavigationLink(value: exercise) { LibraryCard(exercise: exercise, use: uses[exercise.refKey], showsCount: showsMost, unit: unit) }
            .buttonStyle(CardButtonStyle())
            .accessibilityIdentifier("exerciseCard")
            .contextMenu {
                Button(exercise.isFavorite ? tr("取消收藏") : tr("收藏"), systemImage: exercise.isFavorite ? "star.slash" : "star") { exercise.isFavorite.toggle() }
            }
    }
}

/// 一个动作：图、名称、练哪里，练过的左上角写上次的成绩
private struct LibraryCard: View {
    let exercise: Exercise
    let use: ExerciseUse?
    let showsCount: Bool
    let unit: WeightUnit

    var body: some View {
        // 高度按两行名称算好，每张都一样：来回滚动时位置不会变。名称只有一行时图在空出来的地方居中
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 92)
            texts(name: " ", detail: " ").lineLimit(2, reservesSpace: true).hidden()
        }
        .overlay {
            VStack(spacing: 0) {
                Group {
                    if exercise.imageData == nil, let subject = MotionSubject(exercise) { ExerciseFigure(subject, width: 106, height: 88, moves: true) } else { ExerciseThumb(exercise: exercise, size: 72) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                texts(name: exercise.displayName, detail: showsCount ? tr("\(use?.count ?? 0) 次") : exercise.subMuscle?.title ?? exercise.muscle.title).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topLeading) {
            if let use {
                Text(use.last.text(exercise.mode, unit: unit)).font(.din(13, relativeTo: .caption)).foregroundStyle(Color.ink2).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(Color.well, in: .rect(cornerRadius: 7)).padding(7)
                    .padding(.trailing, exercise.isFavorite ? 22 : 0)
                    .accessibilityLabel(tr("上次 \(SpokenSetWriter.summary([use.last], mode: exercise.mode, unit: unit))"))
            }
        }
        .overlay(alignment: .topTrailing) { if exercise.isFavorite { Image(systemName: "star.fill").font(.caption).foregroundStyle(Color.link).padding(9).accessibilityLabel(tr("已收藏")) } }
        .surface(radius: 16)
        .contentShape(.rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    /// 名称的行数由外面定
    private func texts(name: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            Text(detail).font(.caption).foregroundStyle(Color.ink2).lineLimit(1, reservesSpace: true)
        }
        .minimumScaleFactor(0.7)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.bottom, 10)
    }
}

/// 常用里的第一个：最好成绩和最近几次的走势
private struct MostTrained: View {
    let exercise: Exercise
    let use: ExerciseUse
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg

    var body: some View {
        let subject = MotionSubject(exercise), load = GearLoad(exercise: exercise, kg: use.bestKg, unit: unit)
        Group {
            // 字大时左右放不下，图放到上面
            if typeSize > .xLarge {
                VStack(alignment: .leading, spacing: 4) {
                    ExerciseFigure(subject, load: load, width: 168, height: 126, moves: true).frame(maxWidth: .infinity)
                    texts
                }
                .card(padding: 14)
            } else {
                StageCard(subject: subject, load: load, figure: 160, minHeight: 168, moves: true) { texts.frame(maxWidth: 128, alignment: .leading) }
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tr("练得最多")).font(.footnote).foregroundStyle(Color.ink2)
            Text(exercise.displayName).font(.headline).foregroundStyle(Color.ink).lineLimit(2)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(use.bestKg > 0 ? unit.number(use.bestKg) : "\(use.last.reps)").font(.din(38, relativeTo: .largeTitle)).foregroundStyle(Color.ink)
                Text(use.bestKg > 0 ? unit.label : tr("次", "reps")).font(.footnote).foregroundStyle(Color.ink2)
            }
            .padding(.top, 6)
            if use.trend.count > 1, use.bestKg > 0 { TrendBlocks(values: use.trend).padding(.top, 4) }
        }
        .multilineTextAlignment(.leading)
    }
}

/// 一小排方块：最近几次的最好成绩，最后一次是蓝的
private struct TrendBlocks: View {
    let values: [Double]
    var body: some View {
        let low = values.min() ?? 0, span = max((values.max() ?? 0) - low, 0.01)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                VStack(spacing: 2) {
                    ForEach(0..<(3 + Int(((value - low) / span * 4).rounded())), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1.5).fill(index == values.count - 1 ? Color.brand : .ghost).frame(width: 7, height: 4)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
