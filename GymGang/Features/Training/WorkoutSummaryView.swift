import SwiftData
import SwiftUI

/// 练完了：看成绩、写两句，选发到哪里。没点「完成」之前都能回去接着练。
struct WorkoutSummaryView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(Pref.nickname) private var nickname = ""
    let workout: Workout
    let onClose: () -> Void
    @State private var facts: Facts?
    @State private var summary = WorkoutSummary()
    @State private var sharing: WeChatShareView.Place?
    @State private var signingIn = false
    @State private var isNaming = false
    @FocusState private var writing: Bool
    private var flow: FinishFlow { .shared }

    /// 打开时一次算好，之后不再读会被删除的组
    private struct Facts {
        var title: String, date: Date, card: MomentCard, muscles: [Muscle: Double], rows: [Row], canResume: Bool
    }
    private struct Row: Identifiable {
        let id: Int
        var title: String, best: String, dots: [SetDots.Dot], bestIndex: Int?
    }

    var body: some View {
        ZStack {
            if let facts, let draft = flow.draft { content(facts, draft) } else { Color.page }
        }
        .pageBackground()
        .onAppear(perform: open)
        .onDisappear { VoiceLogger.shared.page = nil }
        .task { summary = await WorkoutSummary.load(workoutID: workout.id, container: context.container) }
        .sheet(item: $sharing) { place in
            if let facts { WeChatShareView(place: place, card: facts.card, date: facts.date, publicPostID: flow.draft?.scope == .everyone && flow.draft?.isSettled == false ? flow.draft?.postID.uuidString.lowercased() : nil) }
        }
        .sheet(isPresented: $signingIn, onDismiss: { if MomentStore.shared.isSignedIn { flow.draft?.scope = MomentPref.scope } }) { NavigationStack { AccountView() } }
        .asksPublicName($isNaming, then: complete)
    }

    private func content(_ facts: Facts, _ draft: FinishFlow.Draft) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(tr("\(facts.title)，练完了")).font(.title2.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.6).padding(.horizontal, 6).padding(.bottom, 12).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    if !facts.muscles.isEmpty { MuscleCallouts(sets: facts.muscles).padding(.vertical, 2).card() }
                    totals(facts.card)
                }
                .tray()
                VStack(spacing: 0) {
                    ForEach(facts.rows) { row in
                        if row.id > 0 { Divider() }
                        line(row)
                    }
                }
                .padding(.horizontal, 10).padding(.top, 8)
                if !draft.isSettled { note(draft).padding(.top, 16) }
                if AccountConfig.isAvailable { share(draft).padding(.top, 8) }
                HStack(spacing: 8) {
                    Button { sharing = .friend } label: { Label(tr("微信好友"), systemImage: "message") }
                    Button { sharing = .timeline } label: { Label(tr("微信朋友圈"), systemImage: "camera.aperture") }
                }
                .buttonStyle(.pill)
                .padding(.top, 14)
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
                VStack(spacing: 0) {
                    HStack { Spacer(); MicKey() }
                    Button(draft.isSettled ? tr("完成", "finish") : draft.scope.map { tr("完成，发到\($0.title)") } ?? tr("完成", "finish")) { complete() }.buttonStyle(.main).accessibilityIdentifier("finishWorkout")
                        .padding(.vertical, 12)
                        .background { Color.page.padding(.horizontal, -20).ignoresSafeArea(edges: .bottom) }
                }
                .padding(.horizontal, 14)
            }
        }
        .overlay(alignment: .bottom) { VoicePanel() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// 一个大数字，其余退后
    private func totals(_ card: MomentCard) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(card.volumeKg > 0 ? unit.fromKg(card.volumeKg).formatted(.number.precision(.fractionLength(0)).locale(.app)) : "\(card.sets)").font(.din(38, relativeTo: .largeTitle))
            Text(card.volumeKg > 0 ? tr("\(unit.label) 总重量") : tr("组")).font(.footnote).foregroundStyle(Color.ink2)
            if let last = summary.last?.totals.volumeKg, last > 0, card.volumeKg > last * 1.005 {
                let percent = Int(((card.volumeKg / last - 1) * 100).rounded())
                Label("\(percent)%", systemImage: "arrow.up").labelStyle(TightLabel()).font(.footnote.weight(.semibold)).foregroundStyle(Color.doneInk).padding(.horizontal, 7).padding(.vertical, 3).background(Color.donePale, in: .rect(cornerRadius: 8)).accessibilityLabel(tr("比上次多 \(percent)%"))
            }
            Spacer(minLength: 6)
            Text(tr("\(max(1, card.seconds / 60)) 分钟，\(card.sets) 组")).font(.footnote).foregroundStyle(Color.ink2)
        }
        .foregroundStyle(Color.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
        .accessibilityElement(children: .combine)
    }

    private func line(_ row: Row) -> some View {
        let records = summary.records.filter { $0.exercise == row.title }
        var dots = row.dots
        if !records.isEmpty, let i = row.bestIndex, dots.indices.contains(i) { dots[i] = .record }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(row.title).font(.subheadline).lineLimit(2)
                    if !records.isEmpty { Text(tr("新纪录")).font(.caption2.weight(.semibold)).foregroundStyle(Color.onGold).padding(.horizontal, 6).padding(.vertical, 2).background(Color.gold, in: .rect(cornerRadius: 6)).fixedSize() }
                }
                if let record = records.first { Text("\(record.pr.title) \(record.pr.text(record.pr.value, unit: unit))").font(.caption).foregroundStyle(Color.ink2) }
            }
            Spacer(minLength: 4)
            SetDots(groups: [Array(dots.prefix(8))], spacing: 3).fixedSize()
            Text(row.best).font(.din(17, relativeTo: .callout)).frame(minWidth: 64, alignment: .trailing)
        }
        .foregroundStyle(Color.ink)
        .frame(minHeight: 46)
        .accessibilityElement(children: .combine)
    }

    private func note(_ draft: FinishFlow.Draft) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 4) {
                TextField(tr("写点什么…"), text: Binding(get: { flow.draft?.text ?? "" }, set: { flow.draft?.text = String($0.prefix(500)) }), axis: .vertical)
                    .lineLimit(1...6)
                    .focused($writing)
                    .padding(.vertical, 13)
                    .accessibilityIdentifier("momentText")
                if AccountConfig.isAvailable { PhotoAdder(photos: Binding(get: { flow.draft?.photos ?? [] }, set: { flow.draft?.photos = $0 })) { Image(systemName: "camera").font(.title3).foregroundStyle(Color.ink).frame(width: 44, height: 48).contentShape(.rect) } }
            }
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .background(Color.fill2, in: .rect(cornerRadius: 18))
            // 训练里写的心得只给自己看，想发要自己点
            if draft.text.isEmpty, !workout.note.isEmpty { Button(tr("用上训练里写的心得")) { flow.draft?.text = String(workout.note.prefix(500)) }.buttonStyle(.pill) }
            if !draft.photos.isEmpty {
                ScrollView(.horizontal) { HStack(spacing: 6) { ForEach(draft.photos, id: \.sha) { photo in DraftPhoto(photo: photo) { flow.draft?.photos.removeAll { $0 == photo } } } } }.scrollIndicators(.hidden)
            }
        }
    }

    @ViewBuilder private func share(_ draft: FinishFlow.Draft) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if draft.isSettled {
                Text(tr("这条已经在朋友圈里改过，这里不会再动它。")).font(.subheadline).foregroundStyle(Color.ink2)
            } else if MomentStore.shared.isSignedIn {
                HStack(spacing: 18) {
                    Text(tr("发到")).font(.subheadline).foregroundStyle(Color.ink2).accessibilityHidden(true)
                    TextTabs(title: tr("发到哪里"), options: [(MomentScope?.some(.everyone), tr("广场")), (.friends, tr("朋友")), (nil, tr("不发"))], selection: Binding(get: { flow.draft?.scope }, set: { flow.draft?.scope = $0 }))
                }
                Text(audience(draft.scope)).font(.subheadline).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
                if let scope = draft.scope, flow.postsAlone { Text(tr("离开 10 分钟后会自动发到\(scope.title)，只有训练成绩，不带文字和照片。")).font(.footnote).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true) }
            } else {
                Button { signingIn = true } label: { Text("\(tr("只保存在训练记录里"))  \(Text(tr("登录后可以发到广场")).foregroundStyle(Color.link))").font(.subheadline).foregroundStyle(Color.ink2).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
    }

    /// 「所有人都能看到。以「阿远」的名字发出」
    private func audience(_ scope: MomentScope?) -> String {
        guard let scope else { return tr("只保存在训练记录里") }
        let name = MomentStore.shared.me?.person.name ?? ""
        return MomentStore.shared.hasName ? tr("\(scope.explanation)。以「\(name.isEmpty ? nickname : name)」的名字发出") : scope.explanation
    }

    // MARK: 操作

    private func open() {
        flow.begin(workout, at: workout.endedAt ?? Date())
        if MomentStore.shared.isSignedIn { UserDefaults.standard.set(true, forKey: MomentPref.knowsSharing) }
        VoiceLogger.shared.page = heard
        guard facts == nil, let card = flow.draft?.card else { return }
        let rows = workout.sortedEntries.enumerated().compactMap { index, entry -> Row? in
            let done = entry.sortedSets.filter(\.isCompleted), best = MomentCard.best(entry)
            guard !done.isEmpty else { return nil }
            let text = best.map { $0.weightKg > 0 && entry.mode == .weightReps ? "\(unit.number($0.weightKg))×\($0.reps)" : SpokenSetWriter.summary([$0.values], mode: entry.mode, unit: unit) }
            return Row(id: index, title: entry.title, best: text ?? "", dots: done.map { _ in .done }, bestIndex: done.firstIndex { $0 === best })
        }
        let shares = workout.sortedEntries.compactMap { entry in entry.exercise.map { MuscleShare(muscle: $0.muscle, secondary: $0.secondary, sets: (entry.sets ?? []).count { $0.isCompleted && $0.kind != .warmup }) } }
        facts = Facts(title: workout.displayName, date: workout.startedAt, card: card, muscles: PlanMath.muscleSets(shares).filter { $0.value > 0 && $0.key != .cardio && $0.key != .fullBody }, rows: rows, canResume: workout.endedAt == nil)
    }

    private func complete() {
        TrainingKeyboard.hide()
        VoiceLogger.shared.stop()
        if let draft = flow.draft, draft.scope != nil, !draft.isSettled, !MomentStore.shared.hasName { return isNaming = true }
        flow.complete(workout, in: context)
        onClose()
    }

    /// 说「发到朋友」「不发」「接着练」照做，别的话写进文字里
    private func heard(_ text: String) -> VoiceLogger.Note? {
        func says(_ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        func done(_ text: String) -> VoiceLogger.Note { .init(exercise: "", detail: text) }
        // l10n: 以下是要听懂的说法，不是界面文字
        if facts?.canResume == true, says(#"接着练|继续练|还没练完|\bkeep (going|training)\b|\bnot done\b"#) {
            Task { VoiceLogger.shared.dismiss(); flow.resume(workout) }
            return done(tr("接着练"))
        }
        let isSettled = flow.draft?.isSettled == true
        if !isSettled, says(#"^\s*(不发|别发|不要发)|\bdon'?t (post|share)\b"#) { flow.draft?.scope = nil; return done(tr("不发，只保存在训练记录里")) }
        if MomentStore.shared.isSignedIn, !isSettled {
            if says(#"^\s*(发到?|改成?)(给)?朋友|\b(post|share) (it )?(to|with) friends\b"#) { flow.draft?.scope = .friends; return done(tr("好，发到朋友")) }
            if says(#"^\s*(发到?|改成?)广场|\b(post|share) (it )?(to|with) (the )?(plaza|everyone)\b"#) { flow.draft?.scope = .everyone; return done(tr("好，发到广场")) }
        }
        if says(#"^\s*(完成|好了|结束)[。.!！]?\s*$|^\s*(done|finish)[.!]?\s*$"#) { Task { complete() }; return done(tr("完成", "finish")) }
        let old = flow.draft?.text ?? ""
        flow.draft?.text = String((old.isEmpty ? text : old + "\n" + text).prefix(500))
        return done(tr("写上了"))
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 2) { configuration.icon.imageScale(.small); configuration.title } }
}
