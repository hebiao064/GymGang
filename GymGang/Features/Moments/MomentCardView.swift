import CoreImage.CIFilterBuiltins
import SwiftUI

extension MomentCard {
    /// 看的人用自己的单位：135 磅的杠铃在公斤用户那里是 60 公斤
    func shownWeight(_ unit: WeightUnit) -> Double { shownWeight(weightKg, gear: gear, unit) }
    /// 轻的重量换成整档会差很多（1 公斤变成 0 磅），这时照实换，只取到半磅、半公斤
    func shownWeight(_ kg: Double, gear: Equipment, _ unit: WeightUnit) -> Double {
        let toPounds = unit == .lb
        guard toPounds != isPounds, kg > 0 else { return kg }
        let (from, to): (WeightUnit, WeightUnit) = (isPounds ? .lb : .kg, toPounds ? .lb : .kg)
        let exact = to.fromKg(kg), loaded = LoadStep.converted(from.fromKg(kg), toPounds: toPounds, isBarbell: gear == .barbell)
        return to.toKg(abs(loaded - exact) <= exact * 0.05 ? loaded : max(0.5, (exact * 2).rounded() / 2))
    }
    var gear: Equipment { Equipment(rawValue: equipment) ?? .other }
    var tracking: TrackingMode { TrackingMode(rawValue: mode) ?? .weightReps }
    @MainActor func load(_ unit: WeightUnit) -> GearLoad { GearLoad(mode: tracking, equipment: gear, kg: shownWeight(unit), unit: unit, isStandard: true) }

    /// 「卧推 140 lb」
    func liftText(_ unit: WeightUnit, withReps: Bool = false) -> String {
        guard !lift.isEmpty else { return "" }
        let weight = weightKg > 0 ? "\(tracking == .assisted ? "−" : tracking == .bodyweight ? "+" : "")\(unit.number(shownWeight(unit))) \(unit.label)" : ""
        let count = withReps && reps > 0 ? weight.isEmpty ? tr("\(reps) 次", "reps") : "× \(reps)" : ""
        return [trName(lift), weight, count].filter { !$0.isEmpty }.joined(separator: " ")
    }
    /// 「20 组 · 52 分钟 · 卧推 140 lb」
    func line(_ unit: WeightUnit) -> String {
        [tr("\(sets) 组"), PlanText.seconds(max(60, seconds / 60 * 60)), liftText(unit)].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// 列表和详情共用本次主项与每组一根的柱图。旧动态没有动作清单，仍然只显示摘要。
struct MomentCardView: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(\.dynamicTypeSize) private var typeSize
    let card: MomentCard
    var isCompact = false, isDetail = false, leavesCorner = false

    var body: some View {
        let listed = card.listed
        let grid = !isDetail && (listed?.count ?? 0) > 1
        let compact = isCompact || grid
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            heading.padding(.trailing, leavesCorner ? 32 : 0)
            if !card.lift.isEmpty || !grid {
                lead(only: listed?.count == 1 ? listed?.moves.first : nil, compact: compact)
            }
            if card.sets > 0 {
                SetBarsView(listed?.moves ?? [], total: card.sets, compact: isCompact)
                    .frame(height: listed == nil ? 3 : compact ? 32 : 48)
            }
            if grid, let listed {
                MomentMovesCard(moves: listed.moves, count: listed.count, isCompact: isCompact)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, compact ? 14 : 17)
        .padding(.horizontal, compact ? 14 : 20)
        .background(Color.row, in: .rect(cornerRadius: 24))
        .contentShape([.interaction, .accessibility], .rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(listed))
        .accessibilityValue(card.liftText(unit, withReps: true))
    }

    private func spoken(_ listed: (moves: [MomentMove], count: Int)?) -> String {
        listed.map { card.spoken($0.moves, count: $0.count) }
            ?? [trName(card.name), tr("\(card.sets) 组"), time].joined(separator: tr("、"))
    }

    private var time: String { PlanText.seconds(max(60, card.seconds / 60 * 60)) }

    private var heading: some View {
        let name = Text(trName(card.name)).font(.headline).foregroundStyle(Color.ink)
        let stats = Text([time, tr("\(card.sets) 组")].joined(separator: " · ")).font(.subheadline).foregroundStyle(Color.ink3)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                name
                Circle().fill(Color.ink3).frame(width: 3, height: 3).offset(y: -4)
                stats
            }
            VStack(alignment: .leading, spacing: 4) { name; stats }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func lead(only: MomentMove?, compact: Bool) -> some View {
        let title = trName(card.lift.isEmpty ? only?.name ?? "" : card.lift)
        let subject = MotionSubject(key: card.liftKey.isEmpty ? only?.key ?? "" : card.liftKey)
        let load = card.lift.isEmpty ? only?.gear : card.load(unit)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                let text = result
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(text.value).font(.big(compact ? 39 : 50)).tracking(-1)
                    Text(text.unit).font(.headline)
                }
                .foregroundStyle(Color.ink)
                .lineLimit(1).minimumScaleFactor(0.56)
                if !title.isEmpty { Text(title).font(.callout.weight(.semibold)).foregroundStyle(Color.ink) }
                if let only, only.warmupSets > 0 {
                    Text(only.setsText).font(.footnote).foregroundStyle(Color.ink2)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if subject != nil || load != nil {
                ExerciseFigure(subject, load: load, width: compact ? 118 : 151, height: compact ? 82 : 140)
            }
        }
    }

    private var result: (value: String, unit: String) {
        if card.weightKg > 0 {
            let sign = card.tracking == .assisted ? "−" : card.tracking == .bodyweight ? "+" : ""
            let reps = card.reps > 0 ? " × \(card.reps)" : ""
            return (sign + unit.number(card.shownWeight(unit)), unit.label + reps)
        }
        if card.reps > 0 { return ("\(card.reps)", tr("次", "reps")) }
        return ("\(card.sets)", tr("组"))
    }
}

/// 组、时长、总重量
struct SummaryStats: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let sets: Int, seconds: Int, volumeKg: Double, unit: WeightUnit
    var body: some View {
        // 字很大时三个并排放不下，一行一个
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 0))
        layout {
            item("\(sets)", "", tr("组"))
            item("\(max(1, seconds / 60))", tr("分钟"), tr("时长"))
            if volumeKg > 0 { item(unit.fromKg(volumeKg).formatted(.number.precision(.fractionLength(0)).locale(.app)), unit.label, tr("总重量")) }
        }
    }
    private func item(_ value: String, _ unit: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.din(26, relativeTo: .title2))
                if !unit.isEmpty { Text(unit).font(.footnote).foregroundStyle(Color.ink2) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(label).font(.footnote).foregroundStyle(Color.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

enum QRCode {
    @MainActor static func image(_ text: String, scale: CGFloat = 12) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: .init(scaleX: scale, y: scale)), let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// 发到微信的图。二维码打开这次训练的网页；没公开的只打开 App 介绍。
struct MomentPoster: View {
    static let width: CGFloat = 300
    let card: MomentCard, person: MomentPerson, date: Date, avatar: UIImage?, link: URL?
    let unit: WeightUnit
    /// 主项的人偶；要先画好，导出图片时等不了
    var figure: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if let avatar { Image(uiImage: avatar).resizable().scaledToFill().frame(width: 36, height: 36).clipShape(.rect(cornerRadius: 11.5)) } else { Avatar(person: .init(id: person.id, name: person.name), size: 36) }
                Text(person.shownName).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text(date.formatted(.dateTime.month().day().locale(.app))).font(.system(size: 14)).foregroundStyle(Color.ink2)
            }
            Text(trName(card.name)).font(.system(size: 34, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.5).padding(.top, 22)
            Text(card.liftText(unit, withReps: true)).font(.system(size: 17, weight: .medium)).foregroundStyle(Color.ink2).lineLimit(2).padding(.top, 2)
            if let figure {
                Image(uiImage: figure).resizable().scaledToFit().frame(maxWidth: .infinity).frame(height: 190).background { BigPlate().frame(width: 220, height: 220) }.padding(.top, 14)
            } else if card.tracking.usesReps, !card.lift.isEmpty {
                let load = card.load(unit)
                GearView(load: load, height: load.kind == .barbell ? 62 : 72).padding(.top, 20)
            }
            SummaryStats(sets: card.sets, seconds: card.seconds, volumeKg: card.volumeKg, unit: unit).padding(.top, 18)
            Color.hairline.frame(height: 1).padding(.top, 26)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("GymGang").font(.system(size: 18, weight: .bold))
                    if link != nil { Text(tr("扫码看我的训练")).font(.system(size: 13)).foregroundStyle(Color.ink2) }
                }
                Spacer()
                if let link, let code = QRCode.image(link.absoluteString) { Image(uiImage: code).interpolation(.none).resizable().frame(width: 60, height: 60) }
            }
            .padding(.top, 16)
        }
        .foregroundStyle(Color.ink)
        .padding(24)
        .frame(width: Self.width)
        .background(Color.page)
    }
}
