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
    @State private var records: [WorkoutSummary.Record] = []
    @State private var sharing: WeChatShareView.Place?
    @State private var signingIn = false
    @State private var isNaming = false
    @FocusState private var writing: Bool
    private var flow: FinishFlow { .shared }

    /// 打开时一次算好，之后不再读会被删除的组
    private struct Facts {
        var title: String, date: Date, card: MomentCard, load: GearLoad?, lift: String, canResume: Bool
    }

    var body: some View {
        ZStack {
            if let facts, let draft = flow.draft { content(facts, draft) } else { Color.page }
        }
        .pageBackground()
        .onAppear(perform: open)
        .onDisappear { VoiceLogger.shared.page = nil }
        .task { records = await WorkoutSummary.load(workoutID: workout.id, container: context.container).records }
        .sheet(item: $sharing) { place in
            if let facts { WeChatShareView(place: place, card: facts.card, date: facts.date, publicPostID: flow.draft?.scope == .everyone && flow.draft?.isSettled == false ? flow.draft?.postID.uuidString.lowercased() : nil) }
        }
        .sheet(isPresented: $signingIn, onDismiss: { if MomentStore.shared.isSignedIn { flow.draft?.scope = MomentPref.scope } }) { NavigationStack { AccountView() } }
        .asksPublicName($isNaming, then: complete)
    }

    private func content(_ facts: Facts, _ draft: FinishFlow.Draft) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(tr("\(facts.title)，练完了")).font(.system(size: 40, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                if !facts.lift.isEmpty { Text(facts.lift).foregroundStyle(Color.ink2).padding(.top, 4) }
                if let load = facts.load { GearStage(load: load, height: 84).padding(.top, 18) }
                SummaryStats(sets: facts.card.sets, seconds: facts.card.seconds, volumeKg: facts.card.volumeKg, unit: unit).padding(.top, 24)
                if !records.isEmpty { recordLines.padding(.top, 18) }
                if !draft.isSettled { note(draft).padding(.top, 24) }
                if AccountConfig.isAvailable { share(draft).padding(.top, 18) }
                HStack(spacing: 8) {
                    Button { sharing = .friend } label: { Label(tr("微信好友"), systemImage: "message") }
                    Button { sharing = .timeline } label: { Label(tr("微信朋友圈"), systemImage: "camera.aperture") }
                }
                .buttonStyle(.pill)
                .padding(.top, 14)
            }
            .padding(.horizontal, 20)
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
                VStack(spacing: 14) {
                    HStack { Spacer(); MicKey() }
                    Button(draft.isSettled ? tr("完成", "finish") : draft.scope.map { tr("完成，发到\($0.title)") } ?? tr("完成", "finish")) { complete() }.buttonStyle(.main).accessibilityIdentifier("finishWorkout")
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 12)
                .background(alignment: .bottom) { Color.page.frame(height: 82).ignoresSafeArea() }
            }
        }
        .overlay(alignment: .bottom) { VoicePanel() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var recordLines: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(records.prefix(3)) { record in
                Text("\(Text(tr("新纪录")).fontWeight(.semibold))   \(record.exercise) \(record.pr.title) \(record.pr.text(record.pr.value, unit: unit))").font(.subheadline).foregroundStyle(Color.ink)
            }
        }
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
        VStack(alignment: .leading, spacing: 8) {
            if draft.isSettled {
                Text(tr("这条已经在朋友圈里改过，这里不会再动它。")).font(.subheadline).foregroundStyle(Color.ink2)
            } else if MomentStore.shared.isSignedIn {
                SegmentPicker(title: tr("发到哪里"), options: [(MomentScope?.some(.everyone), tr("广场")), (.friends, tr("朋友")), (nil, tr("不发"))], selection: Binding(get: { flow.draft?.scope }, set: { flow.draft?.scope = $0 }))
                Text(audience(draft.scope)).font(.subheadline).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
                if let scope = draft.scope, flow.postsAlone { Text(tr("离开 10 分钟后会自动发到\(scope.title)，只有训练成绩，不带文字和照片。")).font(.footnote).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true) }
            } else {
                Button { signingIn = true } label: { Text("\(tr("只保存在训练记录里"))  \(Text(tr("登录后可以发到广场")).foregroundStyle(Color.link))").font(.subheadline).foregroundStyle(Color.ink2).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain)
            }
        }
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
        let entry = MomentCard.mainEntry(workout), best = entry.flatMap(MomentCard.best)
        var lift = ""
        if let entry, let best {
            lift = "\(entry.title) \(SpokenSetWriter.summary([best.values], mode: entry.mode, unit: unit))"
            // 上次同一个动作最重的一组
            if entry.mode == .weightReps || entry.mode == .bodyweight, let last = entry.exercise?.finishedEntries.first(where: { $0.workout !== workout }).flatMap(MomentCard.best), best.weightKg > last.weightKg + 0.01, last.weightKg > 0 {
                lift = tr("\(lift)，比上次多 \(unit.number(best.weightKg - last.weightKg))")
            }
        }
        facts = Facts(title: workout.displayName, date: workout.startedAt, card: card, load: entry.flatMap { entry in entry.mode.usesReps ? best.map { GearLoad(exercise: entry.exercise, kg: $0.weightKg, unit: unit) } : nil }, lift: lift, canResume: workout.endedAt == nil)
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
