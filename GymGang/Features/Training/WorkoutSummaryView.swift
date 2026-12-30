import SwiftData
import SwiftUI

/// 练完了：看成绩、写两句，点「结束」或「结束并分享」。没点之前都能回去接着练。
struct WorkoutSummaryView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(Pref.nickname) private var nickname = ""
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    let workout: Workout
    let onClose: () -> Void
    @State private var facts: Facts?
    /// 点了结束以后这一页还要垫在「更新模板？」后面，留着它最后的样子
    @State private var closing: FinishFlow.Draft?
    @State private var summary = WorkoutSummary()
    @State private var signingIn = false
    @State private var isNaming = false
    @State private var opened: Extra?
    private enum Extra: String, Identifiable { case muscles, image; var id: String { rawValue } }
    @FocusState private var writing: Bool
    /// 练完那一刻播到第几秒，见 Celebration
    @State private var time = Celebration.over
    /// 省电时只滚数字，其余直接是最终样子
    @State private var isBrief = false
    private var showTime: Double { isBrief ? Celebration.over : time }
    private var flow: FinishFlow { .shared }

    /// 打开时一次算好，之后不再读会被删除的组
    private struct Facts {
        var title: String, date: Date, card: MomentCard, muscles: [Muscle: Double], groups: [RowGroup], canResume: Bool
        /// 全部的组，没做的也在
        var rail: [[SetDots.Dot]]
        var isAllDone: Bool { !rail.joined().contains(.left) }
        var doneCount: Int { rail.joined().count { $0 == .done } }
        var rows: [Row] { groups.flatMap(\.rows) }
    }
    private struct Row: Identifiable {
        let id: Int
        var title: String, best: String, sets: Int, subject: MotionSubject?, load: GearLoad?
    }
    /// 一个动作，或者轮着做的几个。顺序和分组跟发出去的动态一样
    private struct RowGroup: Identifiable {
        var superset: String?, rows: [Row]
        var id: Int { rows[0].id }
    }

    var body: some View {
        ZStack {
            if let facts, let draft = flow.draft ?? closing { content(facts, draft) } else { Color.page }
        }
        .pageBackground()
        // 点了哪里都直接显示最终样子，点的那一下照样有用
        .gesture(TouchDown(action: showAll))
        .onAppear(perform: open)
        // 在后台打开的，回到前台再播；播到一半离开的，不留半截的样子
        .onChange(of: phase) { if phase == .active { celebrate() } else if phase == .background { showAll() } }
        .onDisappear { VoiceLogger.shared.page = nil }
        .task { summary = await WorkoutSummary.load(workoutID: workout.id, container: context.container) }
        .sheet(isPresented: $signingIn) { NavigationStack { AccountView() } }
        .asksPublicName($isNaming) { finish(.share) }
        .sheet(item: $opened) { extra in if let facts, let draft = flow.draft ?? closing { sheet(extra, facts, draft) } }
    }

    private func content(_ facts: Facts, _ draft: FinishFlow.Draft) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(tr("\(facts.title)，练完了")).sized(31, .bold, as: .title).tracking(-0.6).lineLimit(2).minimumScaleFactor(0.6).padding(.top, 7).padding(.bottom, 15).accessibilityAddTraits(.isHeader)
                totals(facts)
                SectionHead(tr("训练明细")) {
                    if !facts.muscles.isEmpty { Button { opened = .muscles } label: { LinkLabel(title: tr("肌群分布"), goes: true) }.buttonStyle(.plain).accessibilityIdentifier("muscles") }
                }
                .padding(.top, 11)
                list(facts)
                note(draft).padding(.top, 14)
                if AccountConfig.isAvailable, MomentStore.shared.isSignedIn, MomentStore.shared.hasName { sharedName.padding(.top, 10) }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                if facts.canResume {
                    Button { flow.resume(workout) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left").font(.callout.weight(.semibold)).accessibilityHidden(true)
                            Text(tr("接着练")).sized(16, .semibold, as: .callout)
                        }
                        .foregroundStyle(Color.link).frame(minHeight: 48).contentShape(.rect)
                    }
                }
                Spacer()
                if writing { Button(tr("收起键盘")) { writing = false }.font(.body).foregroundStyle(Color.link).frame(minHeight: 48) } else {
                    Button { opened = .image } label: { RoundKey(symbol: "square.and.arrow.up") }.accessibilityLabel(tr("分享成绩图")).accessibilityIdentifier("shareImage")
                }
            }
            .buttonStyle(.plain)
            .frame(minHeight: 58)
            .padding(.horizontal, 20)
            .background(Color.page)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !writing {
                Group {
                    if AccountConfig.isAvailable { endings(draft) } else {
                        // 不能分享时只有一个键
                        HStack(spacing: 12) {
                            endKey(.main)
                            MicKey(size: 56)
                        }
                    }
                }
                .padding(.top, 10).padding(.bottom, 8).padding(.horizontal, 20)
                .background { Color.page.ignoresSafeArea(edges: .bottom).overlay(alignment: .top) { Color.hairline.frame(height: 1) } }
            }
        }
        .overlay(alignment: .bottom) { VoicePanel() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// 肌群图和成绩图在各自的小弹窗里
    private func sheet(_ extra: Extra, _ facts: Facts, _ draft: FinishFlow.Draft) -> some View {
        NavigationStack {
            ScrollView {
                switch extra {
                case .muscles:
                    VStack(alignment: .leading, spacing: 4) {
                        MuscleCallouts(sets: facts.muscles).padding(.bottom, 14)
                        ForEach(facts.muscles.sorted { ($0.value, $1.key.rawValue) > ($1.value, $0.key.rawValue) }, id: \.key) { muscle, sets in
                            HStack {
                                Text(muscle.title)
                                Spacer()
                                Text(tr("\(sets.formatted(.number.precision(.fractionLength(0...1)).locale(.app))) 组")).monospacedDigit().foregroundStyle(Color.ink2)
                            }
                            .font(.callout).foregroundStyle(Color.ink).frame(minHeight: 40).accessibilityElement(children: .combine)
                        }
                    }
                    .padding(20)
                case .image: ShareImageRow(source: .init(card: facts.card, date: facts.date, publicPostID: publicPostID(draft))).padding(20)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle(extra == .muscles ? tr("肌群分布") : tr("分享成绩图"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("好", "done")) { opened = nil } } }
        }
        .presentationDetents(extra == .muscles ? [.medium, .large] : typeSize.isAccessibilitySize ? [.medium] : [.height(210)])
        .presentationBackground(Color.sheet)
    }

    /// 左边是「结束」，右边从上到下是发给谁、谁能看到、「结束并分享」，一看就是一组。
    /// 字太大放不下时上下排
    @ViewBuilder private func endings(_ draft: FinishFlow.Draft) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 14) {
                sharing(draft)
                HStack(spacing: 10) {
                    endKey(.quiet)
                    noteKey
                    MicKey(size: 44, isPale: true)
                }
            }
        } else {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 13) {
                    HStack(spacing: 10) {
                        MicKey(size: 44, isPale: true)
                        noteKey
                    }
                    endKey(.quiet)
                }
                .frame(maxWidth: 122)
                sharing(draft)
            }
        }
    }

    private var noteKey: some View {
        Button { writing = true } label: { RoundKey(symbol: "square.and.pencil") }.buttonStyle(.plain).accessibilityLabel(tr("写感受")).accessibilityIdentifier("writeNote")
    }

    private func endKey(_ kind: MainButtonStyle.Kind) -> some View {
        Button(tr("结束", "finish")) { finish(.save) }.buttonStyle(MainButtonStyle(kind)).accessibilityIdentifier("finishWorkout")
    }

    /// 选了只是选了，点「结束并分享」才发
    private func sharing(_ draft: FinishFlow.Draft) -> some View {
        let scope = draft.scope ?? MomentPref.scope, isSignedIn = MomentStore.shared.isSignedIn
        return VStack(spacing: 7) {
            if isSignedIn {
                SegmentPicker(title: tr("分享到哪里"), options: [(MomentScope.everyone, tr("广场")), (.friends, tr("朋友"))], symbols: [.everyone: MomentScope.everyone.symbol, .friends: MomentScope.friends.symbol], selection: Binding(get: { scope }, set: { flow.draft?.scope = $0 }))
                Text(draft.card?.hasDetail != true ? scope.explanation : scope == .everyone ? tr("发出后所有人能看到每组重量和次数") : tr("发出后只有朋友能看到每组重量和次数"))
                    .font(.caption)
                    .foregroundStyle(Color.ink2)
                    .multilineTextAlignment(.center)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(0.7)
            } else {
                Button { signingIn = true } label: { Text(tr("先登录，再分享")).font(.subheadline.weight(.medium)).foregroundStyle(Color.link).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }.buttonStyle(.plain)
            }
            Button { finish(.share) } label: {
                HStack(spacing: 7) {
                    if isSignedIn { Image(systemName: scope.symbol).font(.callout.weight(.semibold)).contentTransition(.symbolEffect(.replace)).accessibilityHidden(true) }
                    Text(tr("结束并分享"))
                }
            }
            .buttonStyle(.main)
            .accessibilityValue(isSignedIn ? scope.title : "")
            .accessibilityIdentifier("finishAndShare")
        }
    }

    /// 发到广场的才有自己的网页，成绩图上的二维码打开它；没发的会打开 App 介绍
    private func publicPostID(_ draft: FinishFlow.Draft) -> String? {
        MomentStore.shared.isSignedIn && (draft.scope ?? MomentPref.scope) == .everyone ? draft.postID.uuidString.lowercased() : nil
    }

    /// 绿色卡片：做完没有、三个数字、把每一格填满
    private func totals(_ facts: Facts) -> some View {
        let card = facts.card, count = facts.rail.joined().count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.callout.weight(.bold)).accessibilityHidden(true)
                Text(facts.isAllDone ? tr("\(facts.rows.count) 个动作全部完成") : tr("做完了 \(facts.doneCount) / \(count) 组")).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                if let percent = gain(card) { Label("\(percent)%", systemImage: "arrow.up").labelStyle(TightLabel()).fixedSize().accessibilityLabel(tr("比上次多 \(percent)%")) }
            }
            .sized(15, .semibold, as: .subheadline).foregroundStyle(Color.doneInk)
            let numbers = [(card.volumeKg > 0 ? unit.fromKg(card.volumeKg).formatted(.number.precision(.fractionLength(0)).locale(.app)) : "", unit.label, tr("总重量")),
                           ("\(max(1, card.seconds / 60))", tr("分钟"), tr("训练时长")), ("\(card.sets)", tr("组"), tr("完成组数"))].filter { !$0.0.isEmpty }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
            layout {
                ForEach(Array(numbers.enumerated()), id: \.offset) { index, number in
                    if index > 0, !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Group { if index == 0 { RollingNumber(text: number.0, time: time) } else { Text(number.0) } }.sized(31, .bold, as: .title).monospacedDigit()
                            Text(number.1).sized(14, .semibold, as: .subheadline)
                        }
                        Text(number.2).font(.footnote).foregroundStyle(Color.ink2)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Color.ink)
            .padding(.top, 13).padding(.bottom, 17)
            Playing(time: showTime) { time in SetRail(groups: facts.rail, ghost: .ghost) { Celebration.dot($0, of: count, at: time) } }
        }
        .padding(18)
        .background(Color.donePale, in: .rect(cornerRadius: 24))
    }

    /// 总重量比上次同名的训练多了百分之几
    private func gain(_ card: MomentCard) -> Int? {
        guard let last = summary.last?.totals.volumeKg, last > 0, card.volumeKg > last * 1.005 else { return nil }
        return Int(((card.volumeKg / last - 1) * 100).rounded())
    }

    /// 一列对勾连成一条线，一行一个动作。轮着做的几个之间是蓝线
    private func list(_ facts: Facts) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(facts.groups) { group in
                if let letter = group.superset { SupersetTitle(letter: letter, count: group.rows.count).padding(.leading, 34).padding(.top, 8) }
                ForEach(group.rows) { row in
                    let isFirst = row.id == 0, isLast = row.id == facts.rows.count - 1
                    Playing(time: showTime) { line(row, of: facts, at: $0) }
                        .background(alignment: .leading) {
                            VStack(spacing: 0) {
                                (isFirst ? Color.clear : row.id == group.rows[0].id || group.superset == nil ? .donePale : .link).frame(width: 2)
                                (isLast ? Color.clear : row.id == group.rows.last?.id || group.superset == nil ? .donePale : .link).frame(width: 2)
                            }
                            .padding(.leading, 10.5)
                        }
                }
            }
        }
    }

    private func line(_ row: Row, of facts: Facts, at time: Double) -> some View {
        let records = summary.records.filter { $0.exercise == row.title }
        // 第几个破纪录的动作，一个接一个盖
        let order = records.isEmpty ? 0 : facts.rows.count { above in above.id < row.id && summary.records.contains { $0.exercise == above.title } }
        let stamp = Celebration.stamp(order, at: time)
        return HStack(spacing: 11) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Color.onDone).frame(width: 23, height: 23).background(Color.done, in: .circle)
                .scaleEffect(max(0.01, Celebration.dot(row.id, of: facts.rows.count, at: time)))
                .accessibilityHidden(true)
            if !typeSize.isAccessibilitySize { ExerciseFigure(row.subject, load: row.load, width: 46, height: 46) }
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).sized(16, .semibold, as: .callout).lineLimit(2).minimumScaleFactor(0.85)
                HStack(spacing: 6) {
                    Text(tr("\(row.sets) 组")).font(.footnote).foregroundStyle(Color.ink2)
                    if let record = records.first {
                        HStack(spacing: 4) {
                            Image(systemName: "trophy").imageScale(.small)
                            Text("\(record.pr.title) \(record.pr.text(record.pr.value, unit: unit))").lineLimit(1)
                        }
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.goldInk).padding(.horizontal, 6).padding(.vertical, 3).background(Color.goldPale, in: .rect(cornerRadius: 7))
                        .minimumScaleFactor(0.8)
                        .scaleEffect(stamp.scale).opacity(stamp.opacity)
                        .accessibilityElement(children: .ignore).accessibilityLabel(tr("新纪录") + " \(record.pr.title) \(record.pr.text(record.pr.value, unit: unit))")
                    }
                }
            }
            Spacer(minLength: 4)
            Text(row.best).sized(15, .semibold, as: .subheadline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).layoutPriority(-1)
        }
        .foregroundStyle(Color.ink)
        .frame(minHeight: 62)
        .overlay {
            if !records.isEmpty, let x = Celebration.shine(order, at: time) {
                LinearGradient(colors: [.goldShine.opacity(0), .goldShine, .goldShine.opacity(0)], startPoint: .init(x: x - 0.3, y: 0), endPoint: .init(x: x + 0.3, y: 1))
                    .clipShape(.rect(cornerRadius: 12)).padding(.horizontal, -8).allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func note(_ draft: FinishFlow.Draft) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 4) {
                TextField(tr("写点什么…"), text: Binding(get: { (flow.draft ?? closing)?.text ?? "" }, set: { flow.draft?.text = String($0.prefix(500)) }), axis: .vertical)
                    .lineLimit(1...6)
                    .focused($writing)
                    .padding(.vertical, 13)
                    .accessibilityIdentifier("momentText")
                if AccountConfig.isAvailable { PhotoAdder(photos: Binding(get: { flow.draft?.photos ?? [] }, set: { flow.draft?.photos = $0 })) { Image(systemName: "camera").font(.title3).foregroundStyle(Color.ink).frame(width: 44, height: 48).contentShape(.rect) } }
            }
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .background(Color.row, in: .rect(cornerRadius: 18))
            // 训练里写的心得只给自己看，想发要自己点
            if draft.text.isEmpty, !workout.note.isEmpty { Button(tr("用上训练里写的心得")) { flow.draft?.text = String(workout.note.prefix(500)) }.buttonStyle(.pill) }
            if !draft.photos.isEmpty {
                ScrollView(.horizontal) { HStack(spacing: 6) { ForEach(draft.photos, id: \.sha) { photo in DraftPhoto(photo: photo) { flow.draft?.photos.removeAll { $0 == photo } } } } }.scrollIndicators(.hidden)
            }
        }
    }

    private var sharedName: some View {
        let name = MomentStore.shared.me?.person.name ?? ""
        return Text(tr("分享时用「\(name.isEmpty ? nickname : name)」这个名字。"))
            .font(.footnote)
            .foregroundStyle(Color.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
    }

    // MARK: 练完那一刻

    /// 这一场第一次看到总结时播。要先画出还没开始的样子，下一帧再动，不然排这一页的时间会吃掉开头
    private func celebrate() {
        guard facts != nil, phase == .active, Celebration.isDue(workout), !UIAccessibility.isReduceMotionEnabled, !UIAccessibility.isVoiceOverRunning else { return }
        (time, isBrief) = (0, ProcessInfo.processInfo.isLowPowerModeEnabled)
        let length = isBrief ? Celebration.shortLength : Celebration.length
        Task {
            await nextFrame()
            // 这一帧里已经点过了
            guard time == 0 else { return }
            withAnimation(.linear(duration: length)) { time = length } completion: { showAll() }
        }
    }

    private func showAll() {
        guard time != Celebration.over else { return }
        var now = Transaction()
        now.disablesAnimations = true
        withTransaction(now) { time = Celebration.over }
    }

    // MARK: 操作

    private func open() {
        flow.begin(workout, at: workout.endedAt ?? Date())
        VoiceLogger.shared.page = heard
        guard facts == nil, let card = flow.draft?.card else { return }
        let entries = workout.doneGroups, letters = SupersetRule.letters(entries.joined().map(\.supersetID))
        var count = 0
        func row(_ entry: WorkoutEntry) -> Row {
            defer { count += 1 }
            let done = entry.sortedSets.filter(\.isCompleted), best = MomentCard.best(entry)
            let text = best.map { $0.weightKg > 0 && entry.mode == .weightReps ? "\(unit.number($0.weightKg)) \(unit.label) × \($0.reps)" : SpokenSetWriter.summary([$0.values], mode: entry.mode, unit: unit) }
            return Row(id: count, title: entry.title, best: text ?? "", sets: done.count, subject: entry.exercise.flatMap { MotionSubject($0) }, load: GearLoad(exercise: entry.exercise, kg: best?.weightKg, unit: unit))
        }
        let groups = entries.map { RowGroup(superset: letters[$0[0].supersetID], rows: $0.map(row)) }
        let shares = workout.sortedEntries.compactMap { entry in entry.exercise.map { MuscleShare(muscle: $0.muscle, secondary: $0.secondary, sets: (entry.sets ?? []).count { $0.isCompleted && $0.kind != .warmup }) } }
        facts = Facts(title: workout.displayName, date: workout.startedAt, card: card, muscles: PlanMath.muscleSets(shares).filter { $0.value > 0 && $0.key != .cardio && $0.key != .fullBody }, groups: groups, canResume: workout.endedAt == nil,
                      rail: SetDots.groups(workout).map { $0.map { $0 == .done ? .done : .left } })
        celebrate()
    }

    private func finish(_ ending: FinishFlow.Ending) {
        // 连点时第二下已经结束了
        guard flow.isFinishing(workout) else { return }
        TrainingKeyboard.hide()
        VoiceLogger.shared.stop()
        if ending == .share {
            // 登录好了回到这一页，看过发到哪里再点一次
            if !MomentStore.shared.isSignedIn { return signingIn = true }
            if !MomentStore.shared.hasName { return isNaming = true }
        }
        closing = flow.draft
        flow.complete(workout, in: context, ending)
        onClose()
    }

    /// 说「结束」「结束并分享」「发到朋友」「不发」「接着练」照做，别的话写进文字里
    private func heard(_ text: String) -> VoiceLogger.Note? {
        func says(_ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        func done(_ text: String) -> VoiceLogger.Note { .init(exercise: "", detail: text) }
        // l10n: 以下是要听懂的说法，不是界面文字
        if facts?.canResume == true, says(#"接着练|继续练|还没练完|\bkeep (going|training)\b|\bnot done\b"#) {
            Task { VoiceLogger.shared.dismiss(); flow.resume(workout) }
            return done(tr("接着练"))
        }
        if says(#"^\s*(不发|别发|不要发)|\bdon'?t (post|share)\b"#) { return done(tr("不发，只保存在训练记录里")) }
        if MomentStore.shared.isSignedIn {
            if says(#"^\s*(发到?|改成?)(给)?朋友|\b(post|share) (it )?(to|with) friends\b"#) { flow.draft?.scope = .friends; return done(tr("选了朋友，点「结束并分享」就发")) }
            if says(#"^\s*(发到?|改成?)广场|\b(post|share) (it )?(to|with) (the )?(plaza|everyone)\b"#) { flow.draft?.scope = .everyone; return done(tr("选了广场，点「结束并分享」就发")) }
        }
        if AccountConfig.isAvailable, says(#"^\s*((完成|结束)(训练)?(并|，|,)?)?(分享|发布)[。.!！]?\s*$|^\s*(finish (and|&) )?(share|post)( it)?[.!]?\s*$"#) { Task { finish(.share) }; return done(tr("结束并分享")) }
        if says(#"^\s*(完成|好了|结束)[。.!！]?\s*$|^\s*(done|finish)[.!]?\s*$"#) { Task { finish(.save) }; return done(tr("结束", "finish")) }
        let old = flow.draft?.text ?? ""
        flow.draft?.text = String((old.isEmpty ? text : old + "\n" + text).prefix(500))
        return done(tr("写上了"))
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 2) { configuration.icon.imageScale(.small); configuration.title } }
}
