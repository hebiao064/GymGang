import SwiftData
import SwiftUI

/// 动态没有朋友的模板 ID。只取这次训练中的动作和组次，用已有的「存成我的」流程，不发收藏请求。
extension MomentCard {
    var template: SharedRoutine.Content? {
        guard let exercises, !exercises.isEmpty, exercises.reduce(0, { $0 + $1.sets.count }) == sets else { return nil }
        var items: [SharedRoutine.Item] = []
        for exercise in exercises {
            guard exercise.sets.contains(where: { !$0.isWarmup }) else { return nil }
            let seed = PlanMath.catalog[exercise.key]
            var item = SharedRoutine.Item(key: seed?.key ?? "", name: exercise.name,
                                          muscle: (seed?.muscle ?? .fullBody).rawValue, subMuscle: seed?.sub?.rawValue ?? "",
                                          secondary: seed?.secondary.map(\.rawValue) ?? [], equipment: exercise.equipment,
                                          mode: exercise.mode, superset: exercise.superset ?? 0)
            // 模板里的热身组在前，重量留空，开练时按自己的记录填。
            item.allSets = (exercise.sets.filter(\.isWarmup) + exercise.sets.filter { !$0.isWarmup }).map {
                PlannedSet(reps: $0.reps, weightKg: 0, kind: $0.isWarmup ? .warmup : .normal, durationSeconds: $0.durationSeconds, distanceMeters: $0.distanceMeters)
            }
            items.append(item)
        }
        return .init(name: name, items: items)
    }
}

struct MomentTemplateButton: View {
    let post: MomentPost
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Label(tr("存为模板"), systemImage: "bookmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.link)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("momentTemplate")
        .sheet(isPresented: $showing) { MomentTemplatePreview(post: post) }
    }
}

private struct MomentTemplatePreview: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Routine.order) private var routines: [Routine]
    let post: MomentPost
    @State private var loading = true
    @State private var unavailable = false
    @State private var routine: SharedRoutine?
    @State private var lines: [SharedRoutineLibrary.Line] = []
    private var store: SharedRoutineStore { .shared }

    var body: some View {
        Group {
            if let routine {
                RoutinePage(title: routine.displayName, items: lines.map { ($0.item, $0.exercise) }) {
                    if let copy = store.copy(of: routine, in: routines) {
                        Text(tr("「\(copy.displayName)」已经存过了")).font(.callout).multilineTextAlignment(.center)
                        Button(tr("完成")) { dismiss() }
                    } else {
                        Text(tr("你练的时候，重量按自己上次的来，没练过的先空着。")).font(.footnote).foregroundStyle(Color.ink2)
                        if store.mine?.on == true {
                            Text(tr("你已开启模板分享，存好后朋友也能看到这份模板。"))
                                .font(.footnote).foregroundStyle(Color.ink2)
                        }
                        Button(tr("存成我的")) {
                            store.save(routine, in: context)
                            dismiss()
                        }
                        .accessibilityIdentifier("saveMomentRoutine")
                    }
                } leading: { Button(tr("取消")) { dismiss() } } trailing: { EmptyView() }
            } else {
                NavigationStack {
                    Group {
                        if loading { ProgressView(tr("正在读取…")) } else {
                            ContentUnavailableView {
                                Label(tr("无法存为模板"), systemImage: "bookmark.slash")
                            } description: {
                                Text(unavailable ? tr("需要完整的训练明细，且每个动作至少有一组正式组。") : tr("每组的重量和次数没有读到"))
                            } actions: {
                                if !unavailable { Button(tr("重试")) { loading = true } }
                            }
                        }
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("关闭")) { dismiss() } } }
                }
            }
        }
        .task(id: loading) {
            guard loading else { return }
            var card = post.card
            if card?.exercises == nil {
                let moments = MomentStore.shared
                _ = await moments.reload(post.id)
                guard !Task.isCancelled else { return }
                card = moments.posts[post.id]?.card
            }
            guard let content = card?.template else {
                unavailable = card?.exercises != nil
                loading = false
                return
            }
            let routine = SharedRoutine(routineID: "post-" + post.id, owner: post.author, at: post.at, content: content)
            lines = SharedRoutineLibrary.lines(routine, in: context)
            self.routine = routine
            loading = false
        }
    }
}
