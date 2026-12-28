import SwiftUI

/// 一个动作用的器械，以及上面装了多少。铃头、配重片的大小跟着重量走
struct GearLoad: Equatable {
    enum Kind { case barbell, smith, tBar, plateLoaded, dumbbell, kettlebell, cable, machine, bodyweight, assisted, band, cardio, other }
    var kind: Kind
    /// 按显示单位；nil 表示还不知道重量
    var value: Double?
    var isPounds: Bool
    var bar: Double
    var plates: [Double] = []
    /// 现有的片配不出来的部分
    var shortage: Double = 0

    private static let platedKinds: [Kind] = [.barbell, .smith, .tBar, .plateLoaded]
    var usesPlates: Bool { Self.platedKinds.contains(kind) }

    @MainActor
    init(exercise: Exercise?, kg: Double?, unit: WeightUnit) { self.init(mode: exercise?.mode ?? .weightReps, equipment: exercise?.equipment ?? .other, kg: kg, unit: unit) }

    /// isStandard：别人的训练按标准杆和全套片来画，和我自己健身房缺什么无关
    @MainActor
    init(mode: TrackingMode, equipment: Equipment, kg: Double?, unit: WeightUnit, isStandard: Bool = false) {
        let kind: Kind = switch (mode, equipment) {
        case (.assisted, _): .assisted
        case (.cardio, _), (_, .cardioMachine): .cardio
        case (_, .barbell): .barbell
        case (_, .smith): .smith
        case (_, .tBar): .tBar
        case (_, .plateLoaded): .plateLoaded
        case (_, .dumbbell): .dumbbell
        case (_, .kettlebell): .kettlebell
        case (_, .cable): .cable
        case (_, .machine): .machine
        case (_, .band): .band
        case (_, .bodyweight): .bodyweight
        case (.bodyweight, _): .bodyweight
        default: .other
        }
        self.init(kind: kind, kg: kg, unit: unit, equipment: equipment, isStandard: isStandard)
    }

    @MainActor
    init(kind: Kind, kg: Double?, unit: WeightUnit, equipment: Equipment = .barbell, isStandard: Bool = false) {
        self.kind = kind
        isPounds = unit == .lb
        // 斤也用公斤片
        let kgUnit: WeightUnit = isPounds ? .lb : .kg
        value = kg.map { kgUnit.fromKg($0) }
        bar = !Self.platedKinds.contains(kind) ? 0 : isStandard ? (kind == .barbell ? (isPounds ? 45 : 20) : 0) : kgUnit.fromKg(BarWeight.current(for: equipment, unit: unit))
        let rack = isStandard ? PlateRack.all(isPounds: isPounds) : PlateRack.plates(isPounds: isPounds)
        guard let value, usesPlates || (kind == .bodyweight && value > 0) else { return }
        // 比空杆还轻时按空杆画
        let result = PlateCalculator.solve(target: value, bar: kind == .bodyweight ? 0 : bar, plates: rack)
        // 腰带上挂片只有一份，按两份算会少画一半
        plates = kind == .bodyweight ? PlateCalculator.solve(target: value * 2, bar: 0, plates: rack)?.perSide ?? [] : result?.perSide ?? []
        if let result, usesPlates { shortage = max(0, value - result.total) }
    }

    /// 「每边 45 + 2.5」；不挂片的器械没有
    var caption: String {
        guard usesPlates, let value else { return "" }
        // 0 是还没填重量，不是比空杆轻
        if value + 0.01 < bar { return value > 0 ? tr("比空杆轻") : "" }
        let short = shortage > 0.01 ? tr("，还差 \(PlateRack.text(shortage))") : ""
        if plates.isEmpty { return (bar > 0 ? tr("空杆 \(PlateRack.text(bar))") : tr("没挂片")) + short }
        return tr("每边 \(PlateRack.summary(plates))") + short
    }
}

/// 画出这个动作真正用的器械
struct GearView: View {
    let load: GearLoad
    /// 杠铃铺满宽度，其他器械靠左，宽度由高度决定
    let height: CGFloat

    var body: some View {
        if load.kind == .barbell {
            BarbellView(plates: load.plates, isPounds: load.isPounds).frame(height: height)
        } else {
            Canvas { context, size in GearArtist(load: load, H: size.height, W: size.width).draw(context) }
                .frame(width: GearArtist(load: load, H: height, W: 0).width, height: height)
                .accessibilityHidden(true)
        }
    }
}

/// 列表左边的小图，占 44 宽
struct GearThumb: View {
    let load: GearLoad
    init(_ load: GearLoad) { self.load = load }
    init(_ exercise: Exercise?, kg: Double?, unit: WeightUnit) { load = GearLoad(exercise: exercise, kg: kg, unit: unit) }

    var body: some View {
        Group {
            if load.kind == .barbell { BarbellView(plates: load.plates, isPounds: load.isPounds, showsNumbers: false).frame(width: 44, height: 19) } else {
                let natural = GearArtist(load: load, H: 28, W: 0).width
                GearView(load: load, height: natural > 44 ? 28 * 44 / natural : 28)
            }
        }
        .frame(width: 44, height: 32)
        .accessibilityHidden(true)
    }
}

/// 训练页和今天页的大图，杠铃上方写每边挂多少
struct GearStage: View {
    let load: GearLoad
    var height: CGFloat = 112

    var body: some View {
        GearView(load: load, height: height)
            .frame(maxWidth: .infinity, alignment: load.kind == .barbell ? .center : .leading)
            .overlay {
                if load.kind == .barbell, !load.caption.isEmpty {
                    GeometryReader { geo in
                        Text(load.caption)
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Color.ink2)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                            .frame(width: geo.size.width * 0.38 - 12, height: max(20, height / 2 - 6), alignment: .bottom)
                            .position(x: geo.size.width / 2, y: height / 4 - 3)
                    }
                }
            }
            .overlay(alignment: .trailing) {
                if load.kind != .barbell, !load.caption.isEmpty { Text(load.caption).font(.footnote.monospacedDigit()).foregroundStyle(Color.ink2) }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(load.caption)
            .accessibilityHidden(load.caption.isEmpty)
    }
}

/// 除杠铃外的器械。尺寸都按高度 H 的比例算
private struct GearArtist {
    let load: GearLoad
    let H: CGFloat
    let W: CGFloat

    private var value: Double? { load.value }
    /// 0...1，哑铃和壶铃按最重 90 lb / 40 kg 算
    private var bellRatio: CGFloat { value.map { min(1, CGFloat($0 / (load.isPounds ? 90 : 40))) } ?? 0.35 }

    private func thickness(_ plate: Double) -> CGFloat { CGFloat(PlateRack.size(plate, isPounds: load.isPounds).thickness) * H }

    var width: CGFloat {
        switch load.kind {
        case .barbell, .smith: return H * 2.3
        case .tBar: return H * 1.7
        case .plateLoaded: return H * 1.62
        case .dumbbell: return H * 0.34 + 4 * H * (0.12 + 0.08 * bellRatio)
        case .kettlebell: return 2 * H * (0.24 + 0.1 * bellRatio) + H * 0.04
        case .cable: return H * 0.98
        case .machine: return H * 0.62
        case .bodyweight: return H * 0.49 + (load.plates.isEmpty ? 0 : H * 0.07 + load.plates.reduce(0) { $0 + thickness($1) * 0.8 + 1.2 })
        case .assisted: return H * 1.24
        case .band: return H * 1.1
        case .cardio: return H * 1.12
        case .other: return H * 0.7
        }
    }

    func draw(_ c: GraphicsContext) {
        let W = W > 0 ? W : width
        switch load.kind {
        case .barbell: break
        case .smith:
            bar(c, .ghost, W * 0.36, 0, H * 0.05, H, 1)
            bar(c, .ghost, W * 0.64 - H * 0.05, 0, H * 0.05, H, 1)
            let L = W * 0.31, collar = max(2.5, H * 0.05), gap = max(1.2, H * 0.02)
            for x in [0, W - L] { bar(c, .sleeve, x, H * 0.45, L, H * 0.1, H * 0.03) }
            bar(c, .sleeve, L, H * 0.475, W - 2 * L, H * 0.05)
            for x in [L, W - L - collar] { bar(c, .sleeve, x, H * 0.38, collar, H * 0.24, 1) }
            plates(c, L - gap, -1, L - H * 0.07)
            plates(c, W - L + gap, 1, L - H * 0.07)
        case .tBar:
            bar(c, .sleeve, H * 0.1, H * 0.475, W - H * 0.1, H * 0.06, 1)
            circle(c, .sleeve, H * 0.12, H / 2, H * 0.11)
            bar(c, .sleeve, W * 0.5, H * 0.38, H * 0.05, H * 0.24, 1)
            plates(c, W * 0.5 + H * 0.08, 1, W * 0.5 - H * 0.14)
        case .plateLoaded:
            let a = H * 0.5, b = (W - a) / 2
            bar(c, .sleeve, 0, H * 0.45, W, H * 0.1, H * 0.03)
            bar(c, .ghost, b, H * 0.12, a, H * 0.76, H * 0.1)
            for y in [0.3, 0.475, 0.65] { bar(c, .sleeve, b + a * 0.2, H * y, a * 0.6, H * 0.05, 1) }
            plates(c, b - H * 0.03, -1, b - H * 0.06)
            plates(c, W - b + H * 0.03, 1, b - H * 0.06)
        case .dumbbell:
            let h = H * (0.4 + 0.5 * bellRatio), t = H * (0.12 + 0.08 * bellRatio), y = (H - h) / 2
            bar(c, .sleeve, t * 1.6, H * 0.44, W - 3.2 * t, H * 0.12, 1)
            bar(c, .plate, t * 0.7 + H * 0.01, y, t, h, min(5, t * 0.35))
            bar(c, .plate, W - t * 1.7 - H * 0.01, y, t, h, min(5, t * 0.35))
            bar(c, .plate, 0, y + h * 0.14, t * 0.65, h * 0.72, min(4, t * 0.3))
            bar(c, .plate, W - t * 0.65, y + h * 0.14, t * 0.65, h * 0.72, min(4, t * 0.3))
        case .kettlebell:
            let a = H * (0.24 + 0.1 * bellRatio), y = H - a * 1.7
            var handle = Path()
            handle.move(to: CGPoint(x: W / 2 - a * 0.62, y: y))
            handle.addCurve(to: CGPoint(x: W / 2 + a * 0.62, y: y), control1: CGPoint(x: W / 2 - a * 0.95, y: H * 0.02), control2: CGPoint(x: W / 2 + a * 0.95, y: H * 0.02))
            line(c, .plate, handle, H * 0.108)
            circle(c, .plate, W / 2, H - a, a)
        case .cable:
            line(c, .sleeve, path((0.23, 0.2), (0.23, 0.06), (0.8, 0.06), (0.8, 0.42)), H * 0.045)
            bar(c, .plate, H * 0.66, H * 0.42, H * 0.28, H * 0.075, 1)
            stack(c, 0, H * 0.2, H * 0.46, H * 0.8)
        case .machine: stack(c, 0, 0, H * 0.5, H)
        case .bodyweight:
            person(c)
            guard !load.plates.isEmpty else { return }
            let a = H * 0.49
            bar(c, .sleeve, a - H * 0.02, H * 0.475, W - a + H * 0.02, H * 0.05, 1)
            var x = a + H * 0.05
            for plate in load.plates {
                let w = thickness(plate) * 0.8, h = CGFloat(PlateRack.size(plate, isPounds: load.isPounds).diameter) * H * 0.8
                bar(c, .plate, x, (H - h) / 2, w, h, min(4, w * 0.32))
                x += w + 1.2
            }
        case .assisted:
            person(c)
            stack(c, H * 0.62, 0, H * 0.5, H)
        case .band:
            c.stroke(Path(roundedRect: CGRect(x: H * 0.08, y: H * 0.32, width: W - H * 0.16, height: H * 0.36), cornerRadius: H * 0.18), with: .color(.plate), lineWidth: H * 0.1)
        case .cardio:
            line(c, .sleeve, path((0.98, 0.76), (0.86, 0.12), (0.6, 0.12)), H * 0.068)
            line(c, .plate, path((0.1, 0.88), (1.02, 0.8)), H * 0.17)
            bar(c, .plate, H * 0.72, H * 0.03, H * 0.24, H * 0.13, 2)
        case .other: c.stroke(Path(ellipseIn: CGRect(x: W / 2 - H * 0.28, y: H * 0.22, width: H * 0.56, height: H * 0.56)), with: .color(.plate), lineWidth: H * 0.14)
        }
    }

    private func bar(_ c: GraphicsContext, _ color: Color, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 0) {
        guard w > 0, h > 0 else { return }
        c.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: min(r, w / 2, h / 2)), with: .color(color))
    }
    private func circle(_ c: GraphicsContext, _ color: Color, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
        c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(color))
    }
    private func path(_ points: (CGFloat, CGFloat)...) -> Path { Path { p in p.addLines(points.map { CGPoint(x: $0.0 * H, y: $0.1 * H) }) } }
    private func line(_ c: GraphicsContext, _ color: Color, _ path: Path, _ width: CGFloat) {
        c.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: max(1.4, width), lineCap: .round, lineJoin: .round))
    }
    /// 从卡口往外一片片排
    private func plates(_ c: GraphicsContext, _ start: CGFloat, _ direction: CGFloat, _ room: CGFloat) {
        let gap = max(1.2, H * 0.024), total = load.plates.reduce(0) { $0 + thickness($1) + gap }
        let k = total > 0 ? min(1, max(0, room) / total) : 1
        var x = start
        for plate in load.plates {
            let w = thickness(plate) * k, h = CGFloat(PlateRack.size(plate, isPounds: load.isPounds).diameter) * H
            bar(c, .plate, direction > 0 ? x : x - w, (H - h) / 2, w, h, min(5, w * 0.32, h * 0.2))
            x += direction * (w + gap * k)
        }
    }
    /// 配重片：插到第几片，上面的就是深色
    private func stack(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        let n = 10, p = h / CGFloat(n), k = value.map { max(1, min(n, Int(($0 / (load.isPounds ? 12 : 5)).rounded()))) } ?? 0
        for i in 0..<n { bar(c, i < k ? .plate : .ghost, x, y + CGFloat(i) * p, w, p * 0.72, min(1.5, p * 0.2)) }
        if k > 0, H >= 60 { circle(c, .plate, x + w + H * 0.07, y + CGFloat(k - 1) * p + p * 0.36, max(1.4, H * 0.036)) }
    }
    private func person(_ c: GraphicsContext) {
        c.fill(BodyFigure.silhouette(.front).applying(CGAffineTransform(translationX: H * 0.245, y: 0).scaledBy(x: H / 202, y: H / 202)), with: .color(.plate))
    }
}
