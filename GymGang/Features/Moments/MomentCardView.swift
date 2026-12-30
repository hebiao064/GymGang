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

/// 列表、发帖预览和待发送的动态统一只显示动作和组数，旧动态缺少清单时也不展示重量。
struct MomentCardView: View {
    let card: MomentCard
    var isCompact = false, isDetail = false, leavesCorner = false

    var body: some View {
        let listed = card.listed
        if isDetail {
            MomentDetailHighlight(card: card, listed: listed)
        } else {
            MomentMovesCard(card: card, moves: listed?.moves ?? [], count: listed?.count ?? 0,
                            isCompact: isCompact, leavesCorner: leavesCorner)
        }
    }
}

/// 点进详情后才展示这次的主项和成绩，包括读屏。
private struct MomentDetailHighlight: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(\.dynamicTypeSize) private var typeSize
    let card: MomentCard
    let listed: (moves: [MomentMove], count: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading
            lead(only: listed?.count == 1 ? listed?.moves.first : nil)
            if card.sets > 0 {
                SetBarsView(listed?.moves ?? [], total: card.sets)
                    .frame(height: listed == nil ? 3 : 48)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 17)
        .padding(.horizontal, 20)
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

    private func lead(only: MomentMove?) -> some View {
        let title = trName(card.lift.isEmpty ? only?.name ?? "" : card.lift)
        let subject = MotionSubject(key: card.liftKey.isEmpty ? only?.key ?? "" : card.liftKey)
        let load = card.lift.isEmpty ? only?.gear : card.load(unit)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                amount
                if !title.isEmpty { Text(title).font(.callout.weight(.semibold)).foregroundStyle(Color.ink) }
                if let only, only.warmupSets > 0 {
                    Text(only.setsText).font(.footnote).foregroundStyle(Color.ink2)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if subject != nil || load != nil {
                ExerciseFigure(subject, load: load, width: 151, height: 140)
            }
        }
    }

    /// 人偶旁边放不下时先小一点，再把「kg × 10」放到数的下面。重量不截断
    private var amount: some View {
        let text = result
        func number(_ size: CGFloat) -> some View { Text(text.value).font(.big(size)).tracking(-1) }
        func line(_ size: CGFloat) -> some View { HStack(alignment: .firstTextBaseline, spacing: 5) { number(size); Text(text.unit).font(.headline) } }
        func pile(_ size: CGFloat) -> some View { VStack(alignment: .leading, spacing: 0) { number(size); Text(text.unit).font(.headline) } }
        return ViewThatFits(in: .horizontal) { line(50); line(42); line(36); pile(50); pile(42); pile(34); pile(28).minimumScaleFactor(0.5) }
            .foregroundStyle(Color.ink)
            .lineLimit(1)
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
                if let avatar { Image(uiImage: avatar).resizable().scaledToFill().frame(width: 36, height: 36).clipShape(.circle) } else { Avatar(person: .init(id: person.id, name: person.name), size: 36) }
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
