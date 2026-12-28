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

/// 动态里的训练：主项最重的一组是大数字，人偶站在后面，一个点就是一组
struct MomentCardView: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let card: MomentCard
    var isCompact = false

    var body: some View {
        let big = headline
        StageCard(subject: MotionSubject(key: card.liftKey), load: card.tracking.usesReps ? card.load(unit) : nil, figure: isCompact ? 138 : 190, rise: isCompact ? 0 : 16, minHeight: isCompact ? 120 : 146) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("\(trName(card.name))，\(PlanText.seconds(max(60, card.seconds / 60 * 60)))")).font(.subheadline).foregroundStyle(Color.ink2).lineLimit(2)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(big.value).font(.din(isCompact ? 32 : 42, relativeTo: .largeTitle)).foregroundStyle(Color.ink)
                    Text(big.label).font(.footnote.weight(.medium)).foregroundStyle(Color.ink2).lineLimit(2)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                SetDots(groups: stride(from: 0, to: min(card.sets, 40), by: 10).map { Array(repeating: .past, count: min(10, min(card.sets, 40) - $0)) }, spacing: 4).frame(maxWidth: 112, alignment: .leading).padding(.top, 4)
            }
            .frame(maxWidth: isCompact ? 150 : 200, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("\(trName(card.name))，\(card.line(unit))"))
    }

    private var headline: (value: String, label: String) {
        let name = trName(card.lift)
        if card.weightKg > 0 { return ("\(card.tracking == .assisted ? "−" : card.tracking == .bodyweight ? "+" : "")\(unit.number(card.shownWeight(unit)))", "\(unit.label) \(name)") }
        if card.reps > 0, !name.isEmpty { return ("\(card.reps)", tr("次", "reps") + " " + name) }
        return ("\(card.sets)", [tr("组"), name].filter { !$0.isEmpty }.joined(separator: " "))
    }
}

/// 组、时长、总重量
struct SummaryStats: View {
    let sets: Int, seconds: Int, volumeKg: Double, unit: WeightUnit
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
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

/// 预览要发到微信的图。没有接微信的 SDK，由系统分享面板打开微信。
struct WeChatShareView: View {
    enum Place: String, Identifiable { case friend, timeline; var id: String { rawValue } }
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(Pref.nickname) private var nickname = ""
    let place: Place
    let card: MomentCard
    let date: Date
    /// 发到广场的才有自己的网页
    let publicPostID: String?
    @State private var image: UIImage?
    @State private var shared: SharedItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: MomentPoster.width)
                        .clipShape(.rect(cornerRadius: 18))
                        .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
                        .padding(28)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(tr("海报预览"))
                        .accessibilityIdentifier("poster")
                }
            }
            .pageBackground()
            .safeAreaInset(edge: .bottom) {
                Button(tr("去微信发送")) { shared = image.map { SharedItem(value: $0) } }.buttonStyle(.main).disabled(image == nil).padding(.horizontal, 20).padding(.vertical, 12).background(Color.page)
            }
            .navigationTitle(place == .friend ? tr("分享给微信好友") : tr("分享到微信朋友圈"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("关闭")) { dismiss() } } }
        }
        .task(id: unit) { await render() }
        .sheet(item: $shared) { ShareSheet(items: [$0.value]).presentationDetents([.medium, .large]).ignoresSafeArea() }
    }

    private func render() async {
        var me = MomentStore.shared.me?.person ?? .init(id: "", name: nickname)
        // 还没确认公开名字的先用本机昵称，发之前自己看得到这张图
        if me.name.isEmpty { me.name = nickname }
        var avatar: UIImage?
        if let sha = me.avatar, let api = AccountStore.shared.signedIn { avatar = try? await MomentImage.load(sha) { try await api.avatar(me.id, sha) } }
        let link = AccountConfig.server.map { server in publicPostID.map { server.appending(path: "w/\($0)") } ?? server }
        var light = EnvironmentValues()
        (light.colorScheme, light.displayScale) = (.light, 3)
        let figure = await ExerciseFigure.image(MotionSubject(key: card.liftKey), width: 220, height: 190, environment: light)
        image = ImageExport.render(MomentPoster(card: card, person: me, date: date, avatar: avatar, link: link, unit: unit, figure: figure), dark: false)
    }
}
