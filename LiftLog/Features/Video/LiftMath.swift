import Foundation

/// 杠铃轨迹的纯计算，不依赖界面和视频
enum LiftMath {
    /// 单位米；h 向上为正
    struct Sample: Equatable {
        var t: Double
        var x: Double
        var h: Double
    }

    struct CurvePoint: Identifiable, Equatable {
        var t: Double
        var x: Double
        var h: Double
        /// 竖直速度，向上为正，m/s
        var v: Double
        /// 追踪中断过的话分成几段，各段互不相连
        var segment = 0
        var id: Double { t }
    }

    struct Rep: Identifiable, Equatable {
        /// 上升阶段
        var up: ClosedRange<Double>
        /// 下放阶段；没拍到为 nil
        var down: ClosedRange<Double>?
        /// 上升行程，米
        var travel: Double
        var meanVelocity: Double
        var peakVelocity: Double
        /// 上升过程中离起点竖直线最远的水平距离，米
        var drift: Double
        /// 与上一次之间停了多久；第一次，或中间追踪断开过时为 nil
        var gap: Double?
        var isIgnored = false

        var id: Double { up.lowerBound }
        var start: Double { min(up.lowerBound, down?.lowerBound ?? .infinity) }
        var end: Double { max(up.upperBound, down?.upperBound ?? -.infinity) }
        var eccentricTime: Double? { down.map { $0.upperBound - $0.lowerBound } }
        var concentricTime: Double { up.upperBound - up.lowerBound }
    }

    struct Report: Equatable {
        var curve: [CurvePoint] = []
        var reps: [Rep] = []
        var counted: [Rep] { reps.filter { !$0.isIgnored } }
        var summary = LiftSummary()
    }

    // MARK: 入口

    static func report(_ analysis: LiftAnalysis) -> Report {
        let width = analysis.calibration.metersPerWidth
        let samples = analysis.track.map { Sample(t: $0.t, x: $0.x * width, h: -$0.y * width / analysis.aspect) }
        return report(samples, ignored: analysis.ignored)
    }

    static func report(_ samples: [Sample], ignored: [Double] = []) -> Report {
        var result = Report()
        for (n, part) in split(samples).enumerated() {
            let curve = smooth(part, segment: n)
            var found = reps(in: curve)
            for i in found.indices {
                if i > 0 { found[i].gap = max(0, found[i].start - found[i - 1].end) }
                found[i].isIgnored = ignored.contains { abs($0 - found[i].id) < 0.25 }
            }
            result.curve += curve
            result.reps += found
        }
        result.summary = summary(result.counted)
        return result
    }

    static func summary(_ reps: [Rep]) -> LiftSummary {
        guard let last = reps.last, let best = reps.map(\.meanVelocity).max() else { return LiftSummary() }
        return LiftSummary(
            reps: reps.count,
            meanVelocity: mean(reps.map(\.meanVelocity)),
            bestVelocity: best,
            velocityLoss: reps.count > 1 && best > 0 ? (best - last.meanVelocity) / best * 100 : nil
        )
    }

    // MARK: 平滑

    /// 相邻两帧隔得太久说明中间没有追踪到，分开计算
    static func split(_ samples: [Sample], gap: Double = 0.3) -> [[Sample]] {
        var parts: [[Sample]] = []
        for s in samples where s.t.isFinite && s.x.isFinite && s.h.isFinite {
            if let last = parts.last?.last, s.t <= last.t { continue }   // 时间必须递增
            if let last = parts.last?.last, s.t - last.t <= gap { parts[parts.count - 1].append(s) } else { parts.append([s]) }
        }
        return parts.filter { $0.count >= 5 }
    }

    /// 去掉跳点 → 等间隔重采样 → 局部二次拟合（Savitzky–Golay），同时得到位置和速度
    static func smooth(_ samples: [Sample], window: Double = 0.1, segment: Int = 0) -> [CurvePoint] {
        guard samples.count >= 5, let first = samples.first, let last = samples.last else { return [] }
        let intervals = zip(samples.dropFirst(), samples).map { $0.t - $1.t }.sorted()
        let dt = min(max(intervals[intervals.count / 2], 1.0 / 120), 0.1)
        let xs = removeSpikes(samples.map(\.x)), hs = removeSpikes(samples.map(\.h))
        let count = Int(((last.t - first.t) / dt + 1e-6).rounded(.down)) + 1

        var gridX: [Double] = [], gridH: [Double] = []
        gridX.reserveCapacity(count); gridH.reserveCapacity(count)
        var j = 0
        for i in 0..<count {
            let t = first.t + Double(i) * dt
            while j < samples.count - 2, samples[j + 1].t < t { j += 1 }
            let k = min(max((t - samples[j].t) / (samples[j + 1].t - samples[j].t), 0), 1)
            gridX.append(xs[j] + (xs[j + 1] - xs[j]) * k)
            gridH.append(hs[j] + (hs[j + 1] - hs[j]) * k)
        }
        let half = min(max(2, Int((window / dt).rounded())), (count - 1) / 2)
        let x = savitzkyGolay(gridX, half: half).value
        let h = savitzkyGolay(gridH, half: half)
        return (0..<count).map { CurvePoint(t: first.t + Double($0) * dt, x: x[$0], h: h.value[$0], v: h.slope[$0] / dt, segment: segment) }
    }

    /// 与前后各两帧的中位数相差超过 limit（米）的点视为跳点，换成中位数
    static func removeSpikes(_ values: [Double], limit: Double = 0.03) -> [Double] {
        guard values.count >= 5 else { return values }
        return values.indices.map { i in
            let from = min(max(0, i - 2), values.count - 5)
            let median = values[from..<from + 5].sorted()[2]
            return abs(values[i] - median) > limit && i >= 2 && i < values.count - 2 ? median : values[i]
        }
    }

    /// 二次多项式的 Savitzky–Golay 滤波。slope 是每个采样间隔的变化量。两端按点对称延伸，保持趋势。
    static func savitzkyGolay(_ y: [Double], half m: Int) -> (value: [Double], slope: [Double]) {
        guard m >= 1, y.count > m else { return (y, y.map { _ in 0 }) }
        let n = y.count, M = Double(m)
        func at(_ i: Int) -> Double {
            if i < 0 { return 2 * y[0] - y[-i] }
            if i >= n { return 2 * y[n - 1] - y[2 * (n - 1) - i] }
            return y[i]
        }
        let norm = (2 * M - 1) * (2 * M + 1) * (2 * M + 3)
        let weights = (-m...m).map { 3 * (3 * M * M + 3 * M - 1 - 5 * Double($0 * $0)) / norm }
        let squares = M * (M + 1) * (2 * M + 1) / 3
        var value = [Double](repeating: 0, count: n), slope = value
        for i in 0..<n {
            for k in -m...m {
                let p = at(i + k)
                value[i] += weights[k + m] * p
                slope[i] += Double(k) * p / squares
            }
        }
        return (value, slope)
    }

    // MARK: 分次

    /// 交替出现的高低点，相邻两点高度差都不小于 threshold
    static func turningPoints(_ h: [Double], threshold: Double) -> [Int] {
        guard h.count > 1 else { return [] }
        var result: [Int] = [], low = 0, high = 0, direction = 0
        for i in h.indices {
            if direction <= 0, h[i] <= h[low] { low = i }
            if direction >= 0, h[i] >= h[high] { high = i }
            if direction <= 0, h[i] - h[low] >= threshold {
                result.append(low)
                direction = 1
                high = i
            } else if direction >= 0, h[high] - h[i] >= threshold {
                result.append(high)
                direction = -1
                low = i
            }
        }
        if direction != 0 { result.append(direction > 0 ? high : low) }
        return result
    }

    static func reps(in curve: [CurvePoint]) -> [Rep] {
        let h = curve.map(\.h)
        // 先用 5 cm 找出所有起落，再判断「一次」的典型行程，
        // 出杠、回杠、把杠从地上拿起来都不算
        let rough = turningPoints(h, threshold: 0.05)
        let rises = zip(rough, rough.dropFirst()).map { h[$1] - h[$0] }.filter { $0 > 0 }.sorted()
        guard let typical = typicalTravel(rises) else { return [] }
        let points = turningPoints(h, threshold: max(0.05, 0.4 * typical))
        let swings = Array(zip(points, points.dropFirst()))
        let kept = swings.indices.filter {
            let travel = h[swings[$0].1] - h[swings[$0].0]
            return travel >= 0.5 * typical && (travel <= 1.8 * typical || rises.count < 4)
        }
        guard let first = kept.first else { return [] }
        func isDescent(_ i: Int, for up: Int) -> Bool {
            swings.indices.contains(i) && h[swings[i].0] - h[swings[i].1] >= 0.5 * (h[swings[up].1] - h[swings[up].0])
        }
        // 深蹲、卧推先放后推；硬拉、划船先拉后放
        let lowersFirst = isDescent(first - 1, for: first)

        return kept.compactMap { i in
            guard let up = phase(curve, swings[i].0, swings[i].1, rising: true) else { return nil }
            let start = curve[up.lowerBound], end = curve[up.upperBound]
            guard end.t > start.t else { return nil }
            let d = lowersFirst ? i - 1 : i + 1
            let down = isDescent(d, for: i) ? phase(curve, swings[d].0, swings[d].1, rising: false) : nil
            let part = curve[up]
            return Rep(
                up: start.t...end.t,
                down: down.map { curve[$0.lowerBound].t...curve[$0.upperBound].t },
                travel: end.h - start.h,
                meanVelocity: (end.h - start.h) / (end.t - start.t),
                peakVelocity: part.map(\.v).max() ?? 0,
                drift: part.map { abs($0.x - start.x) }.max() ?? 0
            )
        }
    }

    /// 把相近的行程归成一类，取「次数多且幅度大」的那一类的平均值
    static func typicalTravel(_ rises: [Double]) -> Double? {
        let groups = rises.map { v in rises.filter { (v * 0.7...v * 1.4).contains($0) } }
        func weight(_ g: [Double]) -> Double { pow(Double(g.count), 1.5) * mean(g) }
        return groups.max { weight($0) < weight($1) }.map(mean)
    }

    private static func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }

    /// 两个转折点之间真正在移动的部分，去掉顶部、底部的停顿
    private static func phase(_ curve: [CurvePoint], _ a: Int, _ b: Int, rising: Bool) -> ClosedRange<Int>? {
        guard a < b else { return nil }
        func moved(_ i: Int) -> Double { abs(curve[i].h - curve[a].h) }
        func speed(_ i: Int) -> Double { rising ? curve[i].v : -curve[i].v }
        let travel = moved(b), margin = max(0.008, travel * 0.04)
        // 低于这个速度视为静止
        let still = max(0.03, 0.05 * ((a...b).map(speed).max() ?? 0))
        // 先按位置避开停顿时的晃动，再按速度往外找到真正的起止点
        guard var from = (a...b).last(where: { moved($0) <= margin }) else { return nil }
        guard var to = (from...b).first(where: { moved($0) >= travel - margin }) else { return nil }
        while from > a, speed(from) > still { from -= 1 }
        while to < b, speed(to) > still { to += 1 }
        return from < to ? from...to : nil
    }

    // MARK: 查询

    /// 时刻 t 的位置和速度；不在追踪范围内返回 nil
    static func value(at t: Double, in curve: [CurvePoint]) -> CurvePoint? {
        guard let i = nearest(t, count: curve.count, time: { curve[$0].t }), abs(curve[i].t - t) < 0.15 else { return nil }
        let j = t > curve[i].t ? i + 1 : i - 1
        guard curve.indices.contains(j), curve[j].segment == curve[i].segment else { return curve[i] }
        let k = (t - curve[i].t) / (curve[j].t - curve[i].t)
        var p = curve[i]
        p.t = t
        p.x += (curve[j].x - p.x) * k
        p.h += (curve[j].h - p.h) * k
        p.v += (curve[j].v - p.v) * k
        return p
    }

    /// 按时间排好序的数组里离 t 最近的下标
    static func nearest(_ t: Double, count: Int, time: (Int) -> Double) -> Int? {
        guard count > 0 else { return nil }
        var low = 0, high = count - 1
        while low < high {
            let mid = (low + high) / 2
            if time(mid) < t { low = mid + 1 } else { high = mid }
        }
        return low > 0 && t - time(low - 1) < time(low) - t ? low - 1 : low
    }

    // MARK: 角度

    struct Angles: Equatable {
        var knee: Double?
        var hip: Double?
        var shoulder: Double?
        var elbow: Double?
        var isEmpty: Bool { knee == nil && hip == nil && shoulder == nil && elbow == nil }
    }

    /// 三点夹角（0...180°），顶点是 b。归一化坐标要先按画面比例还原，否则竖屏视频的角度会变形。
    static func angle(_ a: LiftPoint?, _ b: LiftPoint?, _ c: LiftPoint?, aspect: Double) -> Double? {
        guard let a, let b, let c else { return nil }
        let u = (x: (a.x - b.x) * aspect, y: a.y - b.y), w = (x: (c.x - b.x) * aspect, y: c.y - b.y)
        let lengths = hypot(u.x, u.y) * hypot(w.x, w.y)
        guard lengths > 1e-9 else { return nil }
        return acos(min(max((u.x * w.x + u.y * w.y) / lengths, -1), 1)) * 180 / .pi
    }

    static func angles(_ pose: LiftPose, left: Bool, aspect: Double) -> Angles {
        let shoulder = pose[left ? .leftShoulder : .rightShoulder], elbow = pose[left ? .leftElbow : .rightElbow], wrist = pose[left ? .leftWrist : .rightWrist]
        let hip = pose[left ? .leftHip : .rightHip], knee = pose[left ? .leftKnee : .rightKnee], ankle = pose[left ? .leftAnkle : .rightAnkle]
        return Angles(
            knee: angle(hip, knee, ankle, aspect: aspect),
            hip: angle(shoulder, hip, knee, aspect: aspect),
            shoulder: angle(hip, shoulder, elbow, aspect: aspect),
            elbow: angle(shoulder, elbow, wrist, aspect: aspect)
        )
    }

    /// 离 t 最近的姿态，超过 0.2 秒视为没有
    static func pose(at t: Double, in poses: [LiftPose]) -> LiftPose? {
        guard let i = nearest(t, count: poses.count, time: { poses[$0].t }), abs(poses[i].t - t) <= 0.2 else { return nil }
        return poses[i]
    }
}
