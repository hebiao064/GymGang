import SwiftUI

// 动态卡片中主项下的一排柱子：一组一根，同一个动作的挨在一起，越重越高。

enum SetBars {
    /// 每组一根的高度，1 到 100，每个动作一排，热身在前。
    /// 重量按整张卡片最重的一组比，开方压缩差距，轻的动作也看得出高低。没有重量的在自己这个动作里比：看次数，计时的看时长，高度取中间；自重看另外加的重量。
    /// 信息流里的由服务器算好（Server/src/moments.ts 的 setBars），两边的测试共用 Server/test/bars.json，要一起改
    static func levels(_ exercises: [MomentExercise]) -> [[Int]] {
        let heaviest = exercises.filter { $0.tracking == .weightReps }.flatMap(\.sets).map(\.weightKg).max() ?? 0
        return exercises.map { exercise in
            let measures: [(MomentSet) -> Double] = (exercise.tracking == .bodyweight ? [\.weightKg] : []) + [{ Double($0.reps) }, { Double($0.durationSeconds) }, \.distanceMeters]
            let measure = measures.first { value in exercise.sets.contains { value($0) > 0 } }, most = measure.flatMap { exercise.sets.map($0).max() } ?? 0
            return (exercise.sets.filter(\.isWarmup) + exercise.sets.filter { !$0.isWarmup }).map { set in
                if exercise.tracking == .weightReps, set.weightKg > 0 { return Int((15 + 85 * (set.weightKg / heaviest).squareRoot()).rounded()) }
                return measure.map { Int((35 + 30 * $0(set) / most).rounded()) } ?? 50
            }
        }
    }

    /// 只知道做了几组的，画一样高的。有一个动作对不上，整排都画一样高，免得真真假假混在一起
    static func levels(_ moves: [MomentMove]) -> [[Int]] {
        let known = moves.compactMap { move in move.bars.flatMap { $0.count == move.total && $0.allSatisfy((1...100).contains) ? $0 : nil } }
        return known.count == moves.count ? known : moves.map { Array(repeating: 55, count: max(0, $0.total)) }
    }

    /// 信息流只带前 12 个动作。漏掉的组和尚无清单的旧动态用短刻线表示，不编造重量。
    /// 正常高度为 1...100，0 只用来标记缺明细。总数上限与动态接口一致。
    static func levels(_ moves: [MomentMove], total: Int) -> [[Int]] {
        var visible = levels(moves)
        let missing = min(1000, total) - visible.reduce(0) { $0 + $1.count }
        if missing > 0 { visible.append(Array(repeating: 0, count: missing)) }
        return visible
    }

    /// 柱子多宽、隔多远、两个动作隔多远，从宽到窄
    private static let fits: [(bar: CGFloat, gap: CGFloat, space: CGFloat)] = [(4, 2, 6), (3.5, 2, 5.5), (3, 2, 5), (3, 1.5, 4.5), (2.5, 1.5, 4), (2, 1.5, 3.5), (2, 1, 3), (1.5, 1, 2.5)]
    private static func width(_ levels: [[Int]], _ fit: (bar: CGFloat, gap: CGFloat, space: CGFloat)) -> CGFloat {
        let groups = levels.filter { !$0.isEmpty }
        return groups.reduce(0) { $0 + CGFloat($1.count) * (fit.bar + fit.gap) - fit.gap } + fit.space * CGFloat(max(0, groups.count - 1))
    }
    /// 卡片中横向铺开。动作之间留出双倍间距，少数组限制柱宽，超长训练也不丢组。
    static func chart(_ levels: [[Int]], in size: CGSize) -> [[CGRect]] {
        let n = levels.reduce(0) { $0 + $1.count }
        let groups = levels.count { !$0.isEmpty }
        guard n > 0, size.width > 0 else { return [] }
        let unit = min(9, size.width / CGFloat(3 * n - 1 + (groups - 1) * 2))
        let stride = 3 * unit
        let width = stride * CGFloat(n) - unit + 2 * unit * CGFloat(groups - 1)
        var x = (size.width - width) / 2
        return levels.map { group in
            defer { if !group.isEmpty { x += 2 * unit } }
            return group.map { level in
                defer { x += stride }
                let height = size.height * CGFloat(level) / 100
                return CGRect(x: x, y: size.height - height, width: 2 * unit, height: height)
            }
        }
    }

    /// 最少要多宽
    static func narrowest(_ levels: [[Int]]) -> CGFloat { width(levels, fits[fits.count - 1]) }

    /// 靠右排开，底边对齐。放不下就变细、变密；最细的也放不下就是空的，不截一半
    static func rects(_ levels: [[Int]], in size: CGSize) -> [[CGRect]] {
        guard levels.contains(where: { !$0.isEmpty }), let fit = fits.first(where: { width(levels, $0) <= size.width }) else { return [] }
        var x = size.width - width(levels, fit)
        return levels.map { group in
            defer { if !group.isEmpty { x += fit.space - fit.gap } }
            return group.map { level in
                defer { x += fit.bar + fit.gap }
                let height = size.height * CGFloat(level) / 100
                return CGRect(x: x, y: size.height - height, width: fit.bar, height: height)
            }
        }
    }
}

/// 一排柱子，整排是一个图形。热身的淡一点
struct SetBarsView: View {
    let levels: [[Int]], warmups: [Int], compact: Bool

    init(_ moves: [MomentMove], total: Int, compact: Bool = false) {
        levels = SetBars.levels(moves, total: total)
        warmups = moves.map(\.warmupSets) + [0]
        self.compact = compact
    }

    var body: some View {
        ZStack {
            Bars(levels: levels, warmups: warmups, compact: compact, isWarmup: false).fill(Color.setBar)
            Bars(levels: levels, warmups: warmups, compact: compact, isWarmup: true).fill(Color.setBarWarmup)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private struct Bars: Shape {
        let levels: [[Int]], warmups: [Int], compact: Bool, isWarmup: Bool
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let narrow = compact && SetBars.narrowest(levels) <= rect.width ? SetBars.rects(levels, in: rect.size) : []
            let bars = narrow.isEmpty ? SetBars.chart(levels, in: rect.size) : narrow
            for (group, warmups) in zip(bars, warmups) {
                for bar in isWarmup ? group.prefix(warmups) : group.dropFirst(warmups) {
                    if bar.height == 0 {
                        path.addRect(CGRect(x: rect.minX + bar.minX, y: rect.maxY - 3, width: bar.width, height: 3))
                        continue
                    }
                    let r = min(bar.width / 2, bar.height / 2, 4)
                    path.addPath(Path(roundedRect: bar.offsetBy(dx: rect.minX, dy: rect.minY), cornerRadii: .init(topLeading: r, topTrailing: r)))
                }
            }
            return path
        }
    }
}
