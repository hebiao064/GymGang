import SwiftUI

/// 人偶站在大杠铃片前面的卡片：左边是字，下面可以放一个按钮
struct StageCard<Content: View, Action: View>: View {
    var subject: MotionSubject?
    var load: GearLoad?
    /// 人偶的宽；高按 0.86 算
    var figure: CGFloat = 214
    /// 人偶高出卡片多少
    var rise: CGFloat = 0
    var minHeight: CGFloat = 196
    /// 人偶循环做动作
    var moves = false
    /// 人偶后面露出半片大杠铃片。动态里不要；没有人偶时也不画，光一片看着像靶子
    var showsPlate = true
    @ViewBuilder var content: Content
    @ViewBuilder var action: Action

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            content.frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            action
        }
        .padding(14)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .background(alignment: .topTrailing) { ExerciseFigure(subject, load: load, width: figure, height: figure * 0.86, moves: moves).offset(x: 6, y: -rise) }
        .background {
            Surface(color: .fill2, radius: 18)
                .overlay(alignment: .topTrailing) { if showsPlate, subject != nil { BigPlate().frame(width: figure * 1.12, height: figure * 1.12).offset(x: figure * 0.2, y: -figure * 0.1) } }
                .clipShape(.rect(cornerRadius: 18))
                .shadow(color: .cardShadow, radius: 8, y: 5)
        }
    }
}
extension StageCard where Action == EmptyView {
    init(subject: MotionSubject?, load: GearLoad? = nil, figure: CGFloat = 214, rise: CGFloat = 0, minHeight: CGFloat = 196, moves: Bool = false, showsPlate: Bool = true, @ViewBuilder content: () -> Content) {
        self.init(subject: subject, load: load, figure: figure, rise: rise, minHeight: minHeight, moves: moves, showsPlate: showsPlate, content: content) { EmptyView() }
    }
}

/// 一个模板或计划：上面是循环做动作的人偶，下面是名字。两列排在托盘里
struct FigureTile: View {
    let title: String
    let detail: String
    var badge = ""
    var subject: MotionSubject?
    var load: GearLoad?
    /// 朋友的模板写明是谁的
    var owner: MomentPerson?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ExerciseFigure(subject, load: load ?? GearLoad(kind: .barbell, kg: nil, unit: .kg), width: 150, height: 116, moves: true)
                .frame(maxWidth: .infinity, minHeight: 112, maxHeight: 112)
                .surface()
                .overlay(alignment: .topLeading) {
                    if !badge.isEmpty { Text(badge).font(.caption2.weight(.semibold)).foregroundStyle(Color.onPale).padding(.horizontal, 7).padding(.vertical, 3).background(Color.pale, in: .rect(cornerRadius: 7)).padding(8) }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(Color.ink2).lineLimit(2)
                if let owner {
                    HStack(spacing: 5) {
                        Avatar(person: owner, size: 18)
                        Text(owner.shownName).font(.caption.weight(.medium)).foregroundStyle(Color.ink2).lineLimit(1).accessibilityLabel(tr("\(owner.shownName)的模板"))
                    }
                    .padding(.top, 4)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 8)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// 两列的托盘；字调得很大时变一列
struct TileTray<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: Content
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 6) { content }.tray()
    }
}

/// 图块还在路上时先占着位置，和朋友的模板一样高，内容到了不会跳
struct TilePlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 112).surface()
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "推日").font(.subheadline.weight(.semibold))  // l10n: 只占位置，看不见
                Text(verbatim: "3 个动作").font(.caption)  // l10n: 只占位置，看不见
                Text(verbatim: "阿棠").font(.caption).frame(minHeight: 18).padding(.top, 4)  // l10n: 只占位置，看不见
            }
            .redacted(reason: .placeholder).foregroundStyle(Color.ink3).padding(8)
        }
        .accessibilityHidden(true)
    }
}
