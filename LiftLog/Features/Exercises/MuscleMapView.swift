import SwiftUI

/// 人体正反面肌群图。intensity 取 0...1，值越大颜色越深。
struct MuscleMapView: View {
    let intensity: [Muscle: Double]
    private let shading: MuscleShading
    @Environment(\.self) private var environment

    init(intensity: [Muscle: Double]) { self.init(MuscleShading(intensity: intensity)) }
    init(primary: [Muscle], secondary: [Muscle] = []) { self.init(MuscleShading(primary: primary, secondary: secondary)) }
    /// 会突出细分肌群，比如上斜卧推里上胸比中下胸深
    init(exercise: Exercise) { self.init(MuscleShading(exercise: exercise)) }

    private init(_ shading: MuscleShading) {
        self.shading = shading
        intensity = shading.intensity
    }

    var body: some View {
        let figure = BodyFigure.size
        let colors = BodyFigure.Colors(environment)
        Canvas { context, size in
            context.withCGContext { cg in
                let half = size.width / 2
                BodyFigure.draw(.front, in: CGRect(x: 0, y: 0, width: half, height: size.height), colors: colors, shading: shading, cg: cg)
                BodyFigure.draw(.back, in: CGRect(x: half, y: 0, width: half, height: size.height), colors: colors, shading: shading, cg: cg)
            }
        }
        .aspectRatio(figure.width * 2 / figure.height, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(tr("肌群图"))
        .accessibilityValue(summary)
        .accessibilityAddTraits(.isImage)
    }

    private var summary: String {
        let active = intensity.filter { $0.value > 0 }.sorted { ($0.value, $1.key.rawValue) > ($1.value, $0.key.rawValue) }.map(\.key.title)
        return active.isEmpty ? tr("没有练到任何肌群") : active.joined(separator: tr("、"))
    }
}

/// 决定图上每一块肌肉的深浅
struct MuscleShading {
    var intensity: [Muscle: Double]
    /// 只强调肌群的一部分（如上胸）时，同肌群的其他部分画浅一些
    var focus: SubMuscle?

    init(intensity: [Muscle: Double], focus: SubMuscle? = nil) {
        self.intensity = intensity
        self.focus = focus
    }
    init(primary: [Muscle], secondary: [Muscle] = [], focus: SubMuscle? = nil) {
        var map: [Muscle: Double] = [:]
        secondary.forEach { map[$0] = 0.4 }
        primary.forEach { map[$0] = 1 }
        self.init(intensity: map, focus: focus)
    }
    init(exercise: Exercise) {
        self.init(primary: [exercise.muscle], secondary: exercise.secondary, focus: exercise.subMuscle)
    }

    /// 有氧主要用到躯干和腿
    private static let cardioMuscles: Set<Muscle> = [.chest, .back, .core, .legs, .glutes, .calves]

    func value(for part: BodyFigure.Part) -> Double { value(muscle: part.muscle, sub: part.sub) }

    /// 0...1。具体肌群优先，「全身」和「有氧」只做整体的浅色。
    func value(muscle: Muscle?, sub: SubMuscle?) -> Double {
        guard let muscle else { return 0 }
        var value = intensity[muscle] ?? 0
        if let focus, focus.parent == muscle, let sub, sub != focus { value *= 0.35 }
        value = max(value, (intensity[.fullBody] ?? 0) * 0.3)
        if Self.cardioMuscles.contains(muscle) { value = max(value, (intensity[.cardio] ?? 0) * 0.65) }
        return value.isFinite ? min(1, max(0, value)) : 0
    }
}
