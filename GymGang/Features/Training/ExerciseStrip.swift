import SwiftUI

/// 这次训练的全部动作排成一条，点哪个就做哪个，不用按顺序。右边的按钮看完整列表
struct ExerciseStrip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let workout: Workout
    let current: WorkoutEntry?
    let onPick: (WorkoutEntry) -> Void
    /// 和现在这个轮着做
    let onPair: (WorkoutEntry) -> Void
    /// 不轮着做了
    let onUnpair: (WorkoutEntry) -> Void
    let onSettings: (WorkoutEntry) -> Void
    let onAll: () -> Void

    var body: some View {
        let entries = workout.sortedEntries, now = TrainingFlow.next(in: workout)?.set
        HStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 7) {
                        ForEach(Array(entries.enumerated()), id: \.element.persistentModelID) { i, entry in
                            if i > 0, isPaired(entry, entries[i - 1]) { Image(systemName: "arrow.left.arrow.right").font(.caption2.weight(.bold)).foregroundStyle(Color.ink3).accessibilityHidden(true) }
                            chip(entry, now: now).id(entry.persistentModelID)
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.leading, 20)
                    .padding(.trailing, 4)
                    .answersTouchesAtOnce()
                }
                .scrollIndicators(.hidden)
                .onChange(of: current?.persistentModelID, initial: true) { old, id in
                    guard let id else { return }
                    withAnimation(old == id || reduceMotion ? nil : .snappy) { proxy.scrollTo(id, anchor: .center) }
                }
            }
            Button(action: onAll) {
                Image(systemName: "list.bullet").font(.callout.weight(.semibold)).foregroundStyle(Color.ink).frame(width: 46, height: 53).background { KeyCap(fill: .row, radius: 14) }.contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 20)
            .accessibilityLabel(tr("全部动作"))
            .accessibilityIdentifier("allEntries")
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func isPaired(_ a: WorkoutEntry, _ b: WorkoutEntry) -> Bool { !a.supersetID.isEmpty && a.supersetID == b.supersetID }

    private func chip(_ entry: WorkoutEntry, now: SetEntry?) -> some View {
        let isOn = entry === current, superset = TrainingFlow.superset(entry), sets = entry.sortedSets, done = sets.filter(\.isCompleted).count
        return Button { onPick(entry) } label: {
            HStack(spacing: 5) {
                ExerciseFigure(entry.exercise, load: GearLoad(exercise: entry.exercise, kg: nil, unit: .kg), width: 36, height: 38)
                VStack(alignment: .leading, spacing: 7) {
                    Text(entry.title).sized(13, .semibold, as: .footnote).foregroundStyle(isOn ? Color.link : .ink).lineLimit(1)
                    // 点得开的大小里最多画得清 10 组
                    SetRail(groups: [Array(SetDots.groups(entry, now: isOn ? now : nil).prefix(10))], height: 4, ghost: isOn ? .stageGhost : .ghost)
                }
                .frame(minWidth: 46, maxWidth: 116, alignment: .leading)
            }
            .padding(.leading, 5)
            .padding(.trailing, 9)
            .frame(height: 56)
            .background(isOn ? Color.highlight : .row, in: .rect(cornerRadius: 15))
            .overlay { if isOn { RoundedRectangle(cornerRadius: 15).strokeBorder(Color.link, lineWidth: 1.6) } }
            .contentShape(.rect(cornerRadius: 15))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .contextMenu { actions(entry) }
        // 读屏不用长按，上下滑就能选
        .accessibilityActions { actions(entry) }
        .accessibilityLabel(tr("\(entry.title)，\(done) / \(sets.count) 组"))
        .accessibilityValue(superset.isEmpty ? "" : SupersetRule.spoken(superset.map(\.title)))
        .accessibilityHint(isOn ? "" : tr("换到这个动作"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("entryChip")
    }

    @ViewBuilder private func actions(_ entry: WorkoutEntry) -> some View {
        if let current, entry !== current, !isPaired(entry, current) { Button(tr("和\(current.title)轮着做"), systemImage: "arrow.left.arrow.right") { onPair(entry) } }
        let others = TrainingFlow.superset(entry).filter { $0 !== entry }
        if !others.isEmpty { Button(tr("不和\(others.map(\.title).joined(separator: tr("、", "separator")))轮着做了"), systemImage: "arrow.left.arrow.right.circle") { onUnpair(entry) } }
        Button(tr("动作设置"), systemImage: "slider.horizontal.3") { onSettings(entry) }
    }
}
