import SwiftData
import SwiftUI

/// 动作库现在看哪些动作：部位、器械、搜索词
struct LibraryFilter: Equatable {
    enum Place: Hashable { case all, recent, favorites, muscle(Muscle, SubMuscle?) }
    struct Section: Identifiable {
        let id: String, title: String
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
        case .all:
            // 首屏常用只是置顶，不把一个动作列两次。「常用」标签可以看完整的 90 天排行。
            let top = Array(frequent(items, uses: uses).prefix(5))
            guard !top.isEmpty else { return byEquipment(items) }
            let pinned = Set(top.map(\.id))
            return [Section(id: "recent", title: tr("常用"), items: top)] + byEquipment(items.filter { !pinned.contains($0.id) })
        case .favorites: return byEquipment(items.filter(\.isFavorite))
        case .muscle(let muscle, let sub): return byEquipment(items.filter { $0.muscle == muscle && (sub == nil || $0.subMuscle == sub) })
        case .recent:
            let used = frequent(items, uses: uses)
            return used.isEmpty ? [] : [Section(id: "recent", title: tr("最近 90 天"), items: used)]
        }
    }

    private func frequent(_ items: [Exercise], uses: [String: ExerciseUse]) -> [Exercise] {
        guard !uses.isEmpty else { return [] }
        let trained = items.filter { (uses[$0.refKey]?.count ?? 0) > 0 }
        // SwiftData 的属性访问不放在排序比较里反复做。
        return ExerciseStore.sorted(trained).map { ($0, uses[$0.refKey]?.count ?? 0) }
            .sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// 搜索时在全部部位里找
    func found(_ exercises: [Exercise]) -> [Section] {
        let words = ExerciseSearch.words(search)
        return byEquipment(exercises.filter { (equipment == nil || $0.equipment == equipment) && ExerciseSearch.matches($0, words: words) })
    }

    private func byEquipment(_ items: [Exercise]) -> [Section] {
        let groups = Dictionary(grouping: items, by: \.equipment)
        return Equipment.allCases.compactMap { equipment in
            groups[equipment].map { Section(id: equipment.rawValue, title: equipment.title, items: ExerciseStore.sorted($0)) }
        }
    }
}

/// 一次训练中同一动作只贡献一个点，不计热身。自重看次数，计时和有氧看时长。
struct ExerciseUse: Equatable, Sendable {
    var count = 0    // 近 90 天
    var bestKg = 0.0
    var last = SetValues()
    var trend: [Double] = []

    static func load(_ sessions: [HistorySession], now: Date = Date()) -> [String: ExerciseUse] {
        var result: [String: ExerciseUse] = [:]
        for session in sessions.sorted(by: { $0.start < $1.start }) {
            var tops: [String: (set: HistorySet, value: Double)] = [:]
            for lift in session.lifts {
                for set in lift.sets where !set.isWarmup {
                    let value: Double = switch lift.mode {
                    case .weightReps: set.weightKg
                    case .assisted: -set.weightKg
                    case .bodyweight: Double(set.reps)
                    case .cardio, .duration: Double(set.seconds)
                    }
                    guard value.isFinite else { continue }
                    if let old = tops[lift.key], (old.value, old.set.reps, old.set.weightKg) >= (value, set.reps, set.weightKg) { continue }
                    tops[lift.key] = (set, value)
                }
            }
            for (key, point) in tops {
                let top = point.set
                var use = result[key] ?? .init()
                if now.timeIntervalSince(session.start) < 90 * 86400 { use.count += 1 }
                if now.timeIntervalSince(session.start) < 365 * 86400 { use.bestKg = max(use.bestKg, top.weightKg) }
                use.last = SetValues(weightKg: top.weightKg, reps: top.reps, durationSeconds: top.seconds, distanceMeters: top.meters)
                use.trend.append(point.value)
                if use.trend.count > 8 { use.trend.removeFirst() }
                result[key] = use
            }
        }
        return result
    }
}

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

    @State private var jump: Equipment?

    var body: some View {
        VStack(spacing: 0) {
            PageTitle(tr("动作库"), count: exercises.count, showsMark: false) {
                Button { isCreating = true } label: { RoundKey(symbol: "plus", kind: .blue) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("新建动作"))
            }
            .padding(.horizontal, 20)
            searchField.padding(.horizontal, 20).padding(.top, 5)
            listTitle
            ZStack {
                // 搜索时不拆掉下面的列表，清掉搜索后还在原来的位置。
                HStack(spacing: 0) {
                    LibrarySidebar(place: $filter.place)
                    NextFrame {
                        LibraryRows(sections: filter.browse(exercises, uses: uses ?? [:]), uses: uses, ranking: filter.place == .recent, focus: $made, jump: filter.isSearching ? .constant(nil) : $jump) { emptyPlace }
                            .id([AnyHashable(filter.place), AnyHashable(filter.equipment)])
                    }
                }
                .opacity(filter.isSearching ? 0 : 1)
                .allowsHitTesting(!filter.isSearching)
                .accessibilityHidden(filter.isSearching)
                .figuresMove(!filter.isSearching)
                if filter.isSearching {
                    LibraryRows(sections: filter.found(exercises), uses: uses, inSearch: true, jump: $jump) { notFound }
                        .id(filter.equipment)
                        .figuresMove()
                }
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
            Image(systemName: "magnifyingglass").font(.headline).foregroundStyle(Color.ink3).accessibilityHidden(true)
            TextField(tr("搜索动作"), text: $filter.search, prompt: Text(typeSize > .xLarge ? tr("搜索动作") : tr("搜索动作，比如「卧推」")).foregroundStyle(Color.ink3))
                .font(.callout)
                .focused($isTyping)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityHint(tr("名称、肌群、器材或拼音首字母"))
                .accessibilityIdentifier("librarySearch")
            if !filter.search.isEmpty {
                Button { filter.search = ""; isTyping = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.ink3).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("清除搜索"))
            }
            // 旧版右侧的器械索引收到这里，仍可跳段，不改变器械筛选。
            Menu {
                if filter.equipment != nil || filter.place == .recent || filter.isSearching {
                    equipmentChoices
                } else {
                    Menu(tr("器材")) { equipmentChoices }
                    Divider()
                    LibraryIndex(filter: filter, exercises: exercises, uses: uses ?? [:], jump: $jump)
                }
            } label: {
                Image(systemName: "slider.horizontal.3").foregroundStyle(Color.link).frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel(tr("筛选"))
            .accessibilityIdentifier("libraryFilter")
        }
        .padding(.leading, 15).padding(.trailing, 3)
        .frame(minHeight: 48)
        .background(Color.row, in: .rect(cornerRadius: 16))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var equipmentChoices: some View {
        Picker(tr("器材"), selection: $filter.equipment) {
            Text(tr("全部器械")).tag(Equipment?.none)
            ForEach(Equipment.allCases) { Text($0.title).tag(Optional($0)) }
        }
        .pickerStyle(.inline)
    }

    private var listTitle: some View {
        HStack(spacing: 8) {
            Menu { equipmentChoices } label: {
                HStack(spacing: 5) {
                    Text(filter.equipment?.title ?? tr("全部器械")).font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption)
                }
                .foregroundStyle(Color.link)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityIdentifier("libraryEquipment")
            .accessibilityAddTraits(filter.equipment == nil ? .isSelected : [])
            Spacer(minLength: 0)
            Text(tr("近 8 次训练")).font(.footnote).foregroundStyle(Color.ink3).padding(.trailing, 23)
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .frame(minHeight: 52)
        .padding(.horizontal, 20)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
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
        let sessions = await HistoryLoader.sessions(context.container)
        guard !Task.isCancelled else { return }
        let new = await Task.detached { ExerciseUse.load(sessions) }.value
        guard !Task.isCancelled else { return }
        if new != uses { uses = new }
    }
}

private struct LibraryIndex: View {
    let filter: LibraryFilter
    let exercises: [Exercise]
    let uses: [String: ExerciseUse]
    @Binding var jump: Equipment?

    var body: some View {
        let sections = filter.browse(exercises, uses: uses)
        ForEach(sections) { section in
            if let equipment = Equipment(rawValue: section.id) {
                Button(tr("跳到\(section.title)")) { jump = equipment }
            }
        }
    }
}

/// 左边一列部位，选中的展开细分
private struct LibrarySidebar: View {
    @Binding var place: LibraryFilter.Place
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        .frame(width: min(88 * scale, 112))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("部位"))
    }

    private func isOpen(_ muscle: Muscle) -> Bool { if case .muscle(muscle, _) = place { true } else { false } }

    private func row(_ title: String, _ target: LibraryFilter.Place, isOpen: Bool = false) -> some View {
        let isOn = place == target || isOpen
        return Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { place = target } } label: {
            Text(title)
                .font(.subheadline.weight(isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Color.ink : .ink2)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.leading, 12).padding(.trailing, 4)
                .background { if isOn { RoundedRectangle(cornerRadius: 12).fill(Color.row) } }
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

private struct LibraryRows<Empty: View>: View {
    let sections: [LibraryFilter.Section]
    let uses: [String: ExerciseUse]?
    var ranking = false, inSearch = false
    var focus: Binding<UUID?> = .constant(nil)
    @Binding var jump: Equipment?
    @ViewBuilder let empty: Empty
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg

    var body: some View {
        GeometryReader { geometry in
            rows(width: geometry.size.width - (inSearch ? 40 : 28))
        }
    }

    private func rows(width: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.items) { exercise in
                                NavigationLink(value: exercise) {
                                    LibraryRow(exercise: exercise, use: uses?[exercise.refKey], loaded: uses != nil, unit: unit,
                                               ranking: ranking, first: ranking && exercise === section.items.first, width: width)
                                }
                                .buttonStyle(CardButtonStyle())
                                .accessibilityIdentifier("exerciseCard")
                                .contextMenu {
                                    Button(exercise.isFavorite ? tr("取消收藏") : tr("收藏"), systemImage: exercise.isFavorite ? "star.slash" : "star") { exercise.isFavorite.toggle() }
                                }
                            }
                        } header: {
                            if ranking || section.id != sections.first?.id {
                                SmallHeader(section.title, tr("\(section.items.count) 个", "exercises")).id(section.id)
                            }
                        }
                    }
                }
                .padding(.leading, inSearch ? 20 : 12).padding(.trailing, inSearch ? 20 : 16).padding(.bottom, 12)
                .answersTouchesAtOnce()
            }
            .scrollDismissesKeyboard(.immediately)
            .overlay { if sections.isEmpty { empty } }
            .onChange(of: jump) {
                guard let jump, sections.contains(where: { $0.id == jump.rawValue }) else { return }
                if jump.rawValue == sections.first?.id, let first = sections.first?.items.first {
                    proxy.scrollTo(first.id, anchor: .top)
                } else { proxy.scrollTo(jump.rawValue, anchor: .top) }
                self.jump = nil
            }
            .task(id: focus.wrappedValue) {
                guard let id = focus.wrappedValue else { return }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                proxy.scrollTo(id, anchor: .center)
                focus.wrappedValue = nil
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct LibraryRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let exercise: Exercise
    let use: ExerciseUse?
    let loaded: Bool
    let unit: WeightUnit
    let ranking: Bool, first: Bool
    let width: CGFloat

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize || width < 220 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { figure; Spacer(minLength: 0); chart; chevron }
                    labels
                }
            } else {
                HStack(spacing: width >= 320 ? 12 : 8) {
                    figure
                    if typeSize > .large || width < 244 {
                        VStack(alignment: .leading, spacing: 4) { labels; chart }
                    } else {
                        labels
                        chart
                    }
                    chevron
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 10)
        .frame(minHeight: 96)
        .overlay(alignment: .bottom) { Color.hairline.frame(height: 0.75) }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var figure: some View {
        FigureThumb(exercise, load: exercise.isCustom ? GearLoad(exercise: exercise, kg: nil, unit: unit) : nil, width: width < 270 ? 66 : 78, height: width < 270 ? 61 : 71)
            .overlay(alignment: .topTrailing) {
                if exercise.isFavorite {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(Color.link)
                        .padding(3).background(Color.page, in: .circle)
                        .accessibilityLabel(tr("已收藏"))
                }
            }
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(exercise.displayName).font(.headline).foregroundStyle(Color.ink)
            detail.sized(14, as: .subheadline).foregroundStyle(Color.ink3)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
            if ranking, let use {
                Text([first ? tr("练得最多") : "", tr("\(use.count) 次"),
                      first && use.bestKg > 0 ? tr("近一年最高 \(unit.text(use.bestKg))") : ""]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Color.ink2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.medium)).foregroundStyle(Color.ink3).accessibilityHidden(true)
    }

    private var area: String {
        switch exercise.muscle {
        case .chest: tr("胸部")
        case .back: tr("背部")
        case .legs: tr("腿部")
        case .shoulders: tr("肩部")
        default: exercise.muscle.title
        }
    }

    /// 窄屏先去掉乘号后重复的「次」，再给成绩让出部位占用的空间。读屏始终念完整句。
    @ViewBuilder private var detail: some View {
        if let use {
            let result = record(use.last)
            ViewThatFits(in: .horizontal) {
                Text(area + " · " + result).lineLimit(1)
                if exercise.mode == .weightReps {
                    Text(area + " · " + unit.text(use.last.weightKg) + " × \(use.last.reps)").lineLimit(1)
                }
                Text(result).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text(untrained)
        }
    }

    private var untrained: String { loaded ? area + " · " + tr("还没练过") : area }

    private func record(_ value: SetValues) -> String {
        if exercise.mode == .weightReps {
            return unit.text(value.weightKg) + " × " + tr("\(value.reps) 次", "reps")
        }
        if exercise.mode == .bodyweight && value.weightKg == 0 { return tr("\(value.reps) 次", "reps") }
        return HistoryText.set(HistorySet(weightKg: value.weightKg, reps: value.reps, seconds: value.durationSeconds, meters: value.distanceMeters), mode: exercise.mode, unit: unit)
    }

    private var spoken: String {
        guard let use else { return untrained }
        let last = SpokenSetWriter.summary([use.last], mode: exercise.mode, unit: unit)
        return (exercise.subMuscle?.title ?? area) + tr("、") + tr("上次 \(last)")
    }

    @ViewBuilder private var chart: some View {
        if let use, use.trend.count > 1 {
            ExerciseSparkline(values: use.trend)
                .frame(width: width < 320 && !typeSize.isAccessibilitySize ? 48 : 64, height: 36)
                .accessibilityElement()
                .accessibilityLabel(tr("近 \(use.trend.count) 次训练"))
                .accessibilityValue(use.trend.map { value in
                    switch exercise.mode {
                    case .weightReps, .assisted: unit.load(abs(value))
                    case .bodyweight: tr("\(Int(value)) 次", "reps")
                    case .duration, .cardio: durationText(value)
                    }
                }.joined(separator: tr("、")))
        }
    }
}

/// 最多八个点，用一块画布画完线、填充和末尾圆点。
private struct ExerciseSparkline: View {
    let values: [Double]

    var body: some View {
        Canvas { context, size in
            guard values.count > 1, let low = values.min(), let high = values.max() else { return }
            var path = Path()
            for (i, value) in values.enumerated() {
                let ratio = high == low ? 0.5 : (value - low) / (high - low)
                let point = CGPoint(x: 3 + (size.width - 6) * CGFloat(i) / CGFloat(values.count - 1), y: 6 + (size.height - 16) * (1 - ratio))
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            guard let end = path.currentPoint else { return }
            context.stroke(path, with: .color(.brand), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            path.addLine(to: CGPoint(x: end.x, y: size.height))
            path.addLine(to: CGPoint(x: 3, y: size.height))
            path.closeSubpath()
            context.fill(path, with: .color(.brand.opacity(0.10)))
            context.fill(Path(ellipseIn: CGRect(x: end.x - 2.7, y: end.y - 2.7, width: 5.4, height: 5.4)), with: .color(.brand))
        }
    }
}
