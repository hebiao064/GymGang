import SwiftUI

extension EnvironmentValues {
    /// 首页在最矮的手机上：卡片和模板行都收紧，一屏还看得到两个模板
    @Entry var isTinyHome = false
}

/// 首页最上面的大卡片：今天练什么、一共几组、做到哪一格，下面一个按钮。
/// 右上角是第一个（正在练的）动作
struct TodayCard<Top: View, Time: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isTinyHome) private var isTiny
    let title: String
    var summary = ""
    /// 进度条上面那一行：左边先练什么，右边做了几组
    var line = "", count = ""
    var groups: [[SetDots.Dot]] = []
    var subject: MotionSubject?
    var load: GearLoad?
    /// 屏幕不高时矮一些，下面还要看得到模板
    var isShort = false
    /// 点文字和人偶去哪一页
    var route: TrainingRoute?
    var button: (title: String, label: String, isOn: Bool, action: () -> Void)?
    @ViewBuilder let top: Top
    @ViewBuilder let time: Time
    private var figure: CGSize { isShort ? CGSize(width: 150, height: 125) : CGSize(width: 188, height: 157) }

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 0) {
            top.frame(minHeight: isShort ? 34 : 41)
            opens {
                VStack(alignment: .leading, spacing: isShort ? 3 : 7) {
                    Text(title).sized(isShort ? 32 : 38, .heavy, as: .largeTitle).tracking(-1).foregroundStyle(Color.ink)
                        .lineLimit(2).minimumScaleFactor(0.5).multilineTextAlignment(.leading)
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("todayTitle")
                    VStack(alignment: .leading, spacing: isShort ? 3 : 8) {
                        if !summary.isEmpty { Text(summary).sized(15, .medium, as: .subheadline).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.leading) }
                        time.sized(14, as: .subheadline).foregroundStyle(Color.ink2)
                    }
                }
                // 右边是人偶
                .frame(maxWidth: isLarge ? .infinity : isShort ? 178 : 172, maxHeight: isLarge ? nil : isShort ? 96 : 114, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            Spacer(minLength: 8)
            if !line.isEmpty || !count.isEmpty {
                let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                layout {
                    Text(line).sized(14, .semibold, as: .subheadline).foregroundStyle(Color.ink).lineLimit(isLarge ? 2 : 1).minimumScaleFactor(0.75)
                    if !isLarge { Spacer(minLength: 4) }
                    Text(count).sized(13, .medium, as: .footnote).monospacedDigit().foregroundStyle(Color.ink2).fixedSize()
                }
            }
            if !groups.isEmpty { SetRail(groups: groups, ghost: .stageGhost).padding(.top, 8) }
            if let button {
                Button(action: button.action) { Label(button.title, systemImage: "play.fill").labelStyle(PlayLabel()) }
                    .buttonStyle(MainButtonStyle(height: isTiny ? 48 : 54)).disabled(!button.isOn).accessibilityLabel(button.label)
                    .padding(.top, isShort ? 12 : 16).padding(.horizontal, -1)
            }
        }
        .padding(.top, 12).padding(.horizontal, 18).padding(.bottom, 17)
        .frame(maxWidth: .infinity, minHeight: isLarge ? nil : (isTiny ? 236 : isShort ? 248 : 298) - (button == nil ? 62 : 0) - (groups.isEmpty ? 24 : 0), alignment: .topLeading)
        .background(alignment: .topTrailing) { if !isLarge { ExerciseFigure(subject, load: load, width: figure.width, height: figure.height, moves: true).padding(12) } }
        // 矮的卡片里刻度盘也小一些，不压到右边的「0 / 20 组」和进度条
        .background { StagePlate(dial: isLarge ? 0 : isShort ? 190 : 235, offset: isShort ? CGSize(width: 23, height: -56) : CGSize(width: 30, height: -58)) }
    }

    @ViewBuilder private func opens(@ViewBuilder _ content: () -> some View) -> some View {
        if let route { NavigationLink(value: route, label: content).buttonStyle(.plain).accessibilityHint(tr("查看和调整")) } else { content() }
    }
}
private struct PlayLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 9) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// 一行一个模板或计划：左边会动的动作图，右边名字和上次什么时候练的
struct TemplateRow: View {
    @Environment(\.isTinyHome) private var isTiny
    let title: String
    let detail: String
    var badge = ""
    var subject: MotionSubject?
    var load: GearLoad?
    /// 朋友的模板写明是谁的
    var owner: MomentPerson?

    var body: some View {
        HStack(spacing: 14) {
            FigureThumb(subject, load: load)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(title).sized(18, .semibold, as: .body).tracking(-0.2).foregroundStyle(Color.ink).lineLimit(2)
                    if !badge.isEmpty { Text(badge).font(.caption2.weight(.semibold)).foregroundStyle(Color.onPale).padding(.horizontal, 7).padding(.vertical, 3).background(Color.pale, in: .rect(cornerRadius: 7)).fixedSize() }
                }
                Text(detail).sized(14, as: .subheadline).foregroundStyle(Color.ink2).lineLimit(2)
                if let owner {
                    HStack(spacing: 5) {
                        Avatar(person: owner, size: 18)
                        Text(owner.shownName).font(.caption.weight(.medium)).foregroundStyle(Color.ink2).lineLimit(1).accessibilityLabel(tr("\(owner.shownName)的模板"))
                    }
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.callout.weight(.medium)).foregroundStyle(Color.ink3).frame(width: 24).accessibilityHidden(true)
        }
        .padding(.vertical, isTiny ? 3 : 7)
        .frame(minHeight: isTiny ? 70 : 80)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// 朋友的模板还在路上时先占着位置，一样高，内容到了不会跳
struct TemplateRowPlaceholder: View {
    var body: some View {
        TemplateRow(title: "推日", detail: "3 个动作", owner: MomentPerson(id: "", name: "阿棠", relation: .friend)).redacted(reason: .placeholder).accessibilityHidden(true)  // l10n: 只占位置，看不见
    }
}
