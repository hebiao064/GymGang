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
        var rows: [Row] { groups.flatMap(\.rows) }
    }
    private struct Row: Identifiable {
        let id: Int
        var title: String, best: String, dots: [SetDots.Dot], bestIndex: Int?
        /// 第一个点是整页的第几个
        var firstDot = 0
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
    }

    private func content(_ facts: Facts, _ draft: FinishFlow.Draft) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(tr("\(facts.title)，练完了")).font(.title2.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.6).padding(.horizontal, 6).padding(.bottom, 12).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    if !facts.muscles.isEmpty { MuscleCallouts(sets: facts.muscles, time: showTime).padding(.vertical, 2).card() }
                    totals(facts.card)
                    ShareImageRow(source: .init(card: facts.card, date: facts.date, publicPostID: publicPostID(draft))).padding(.top, 10).padding(.bottom, 8)
                }
                .tray()
                VStack(spacing: 0) {
                    ForEach(facts.groups) { group in
                        if group.id > 0 { Divider() }
                        if let letter = group.superset {
                            VStack(alignment: .leading, spacing: 0) {
                                SupersetTitle(letter: letter, count: group.rows.count).padding(.top, 10)
                                ForEach(group.rows) { row in Playing(time: showTime) { line(row, of: facts, at: $0) } }
                            }
                            // 和编辑模板时一样，左边一条竖线把几个连起来
                            .overlay(alignment: .leading) { Capsule().fill(Color.link).frame(width: 3).padding(.vertical, 8).offset(x: -10).accessibilityHidden(true) }
                        } else { ForEach(group.rows) { row in Playing(time: showTime) { line(row, of: facts, at: $0) } } }
                    }
                }
                .padding(.horizontal, 10).padding(.top, 8)
                note(draft).padding(.top, 16)
                if AccountConfig.isAvailable, MomentStore.shared.isSignedIn, MomentStore.shared.hasName { sharedName.padding(.top, 10) }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                if facts.canResume { Button(tr("接着练")) { flow.resume(workout) }.font(.body).foregroundStyle(Color.ink).frame(minHeight: 48).contentShape(.rect) }
                Spacer()
                if writing { Button(tr("收起键盘")) { writing = false }.font(.body).foregroundStyle(Color.link).frame(minHeight: 48) }
            }
            .buttonStyle(.plain)
            .frame(minHeight: 48)
            .padding(.horizontal, 20)
            .background(Color.page)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !writing {
                if AccountConfig.isAvailable {
                    endings(draft).padding(.top, 10).padding(.bottom, 12).padding(.horizontal, 14).background { Color.page.ignoresSafeArea(edges: .bottom) }
                } else {
                    // 不能分享时只有一个键，话筒浮在内容上
                    VStack(alignment: .trailing, spacing: 0) {
                        MicKey()
                        endKey(.main).padding(.vertical, 12).background { Color.page.padding(.horizontal, -20).ignoresSafeArea(edges: .bottom) }
                    }
                    .padding(.horizontal, 14)
                }
            }
        }
        .overlay(alignment: .bottom) { VoicePanel() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// 左边是「结束」，右边从上到下是发给谁、谁能看到、「结束并分享」，一看就是一组。两个键一样大。
    /// 字太大放不下时上下排
    @ViewBuilder private func endings(_ draft: FinishFlow.Draft) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 14) {
                sharing(draft)
                HStack(spacing: 10) {
                    endKey(.quiet)
                    MicKey(isFloating: false)
                }
            }
        } else {
            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 14) {
                    MicKey(isFloating: false)
                    endKey(.quiet)
                }
                sharing(draft)
            }
        }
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

    /// 一个大数字，其余退后
    private func totals(_ card: MomentCard) -> some View {
        let length = Text(tr("\(max(1, card.seconds / 60)) 分钟，\(card.sets) 组")).font(.footnote).foregroundStyle(Color.ink2)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                biggest(card)
                Spacer(minLength: 6)
                if !typeSize.isAccessibilitySize { length }
            }
            // 字很大时一行放不下
            if typeSize.isAccessibilitySize { length }
        }
        .foregroundStyle(Color.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func biggest(_ card: MomentCard) -> some View {
        RollingNumber(text: card.volumeKg > 0 ? unit.fromKg(card.volumeKg).formatted(.number.precision(.fractionLength(0)).locale(.app)) : "\(card.sets)", time: time).font(.din(38, relativeTo: .largeTitle))
        Text(card.volumeKg > 0 ? tr("\(unit.label) 总重量") : tr("组")).font(.footnote).foregroundStyle(Color.ink2)
        if let last = summary.last?.totals.volumeKg, last > 0, card.volumeKg > last * 1.005 {
            let percent = Int(((card.volumeKg / last - 1) * 100).rounded())
            Label("\(percent)%", systemImage: "arrow.up").labelStyle(TightLabel()).font(.footnote.weight(.semibold)).foregroundStyle(Color.doneInk).padding(.horizontal, 7).padding(.vertical, 3).background(Color.donePale, in: .rect(cornerRadius: 8)).accessibilityLabel(tr("比上次多 \(percent)%"))
        }
    }

    private func line(_ row: Row, of facts: Facts, at time: Double) -> some View {
        let records = summary.records.filter { $0.exercise == row.title }
        // 第几个破纪录的动作，一个接一个盖
        let order = records.isEmpty ? 0 : facts.rows.count { above in above.id < row.id && summary.records.contains { $0.exercise == above.title } }
        let stamp = Celebration.stamp(order, at: time), total = facts.rows.last.map { $0.firstDot + min(8, $0.dots.count) } ?? 0
        var dots = row.dots
        if !records.isEmpty, let i = row.bestIndex, dots.indices.contains(i), Celebration.isStamped(order, at: time) { dots[i] = .record }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(row.title).font(.subheadline).lineLimit(2)
                    if !records.isEmpty { Text(tr("新纪录")).font(.caption2.weight(.semibold)).foregroundStyle(Color.onGold).padding(.horizontal, 6).padding(.vertical, 2).background(Color.gold, in: .rect(cornerRadius: 6)).fixedSize().scaleEffect(stamp.scale).opacity(stamp.opacity) }
                }
                if let record = records.first { Text("\(record.pr.title) \(record.pr.text(record.pr.value, unit: unit))").font(.caption).foregroundStyle(Color.ink2) }
            }
            Spacer(minLength: 4)
            SetDots(groups: [Array(dots.prefix(8))], spacing: 3, scale: { Celebration.dot(row.firstDot + $0, of: total, at: time) }).fixedSize()
            Text(row.best).font(.din(17, relativeTo: .callout)).frame(minWidth: 64, alignment: .trailing)
        }
        .foregroundStyle(Color.ink)
        .frame(minHeight: 46)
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
        var count = 0, dots = 0
        func row(_ entry: WorkoutEntry) -> Row {
            defer { count += 1 }
            let done = entry.sortedSets.filter(\.isCompleted), best = MomentCard.best(entry)
            let text = best.map { $0.weightKg > 0 && entry.mode == .weightReps ? "\(unit.number($0.weightKg))×\($0.reps)" : SpokenSetWriter.summary([$0.values], mode: entry.mode, unit: unit) }
            defer { dots += min(8, done.count) }
            return Row(id: count, title: entry.title, best: text ?? "", dots: done.map { _ in .done }, bestIndex: done.firstIndex { $0 === best }, firstDot: dots)
        }
        let groups = entries.map { RowGroup(superset: letters[$0[0].supersetID], rows: $0.map(row)) }
        let shares = workout.sortedEntries.compactMap { entry in entry.exercise.map { MuscleShare(muscle: $0.muscle, secondary: $0.secondary, sets: (entry.sets ?? []).count { $0.isCompleted && $0.kind != .warmup }) } }
        facts = Facts(title: workout.displayName, date: workout.startedAt, card: card, muscles: PlanMath.muscleSets(shares).filter { $0.value > 0 && $0.key != .cardio && $0.key != .fullBody }, groups: groups, canResume: workout.endedAt == nil)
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
