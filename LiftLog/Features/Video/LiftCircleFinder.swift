import CoreGraphics
import CoreImage
import Vision

/// 在一帧画面里找圆形的杠铃片。找到的只是候选，由用户确认。
enum LiftCircleFinder {
    /// 圆心和半径，单位与输入的点相同
    struct Circle: Equatable {
        var x: Double
        var y: Double
        var radius: Double
        /// 圆度得分，0...1
        var score = 0.0
    }

    /// 返回的 radius 是「半径 ÷ 画面宽度」，按可能性从高到低。
    /// 杠铃片常和身体、背景颜色接近而连成一片，所以换不同通道、不同明暗分界各找一遍，总有一档能把它分出来。
    static func candidates(in image: CGImage, limit: Int = 5) throws -> [Circle] {
        let full = CIImage(cgImage: image), k = min(1, 768 / max(full.extent.width, full.extent.height))
        let small = full.transformed(by: CGAffineTransform(scaleX: k, y: k))
        let size = small.extent.size, shorter = min(size.width, size.height)
        let context = CIContext(options: [.cacheIntermediates: false])
        // 亮度、红、蓝：彩色片在亮度上可能和背景一样，在单色通道里通常不一样
        let channels = [CIVector(x: 0.21, y: 0.72, z: 0.07), CIVector(x: 1, y: 0, z: 0), CIVector(x: 0, y: 0, z: 1)]
        var found: [Circle] = []
        for channel in channels {
            let gray = small.applyingFilter("CIColorMatrix", parameters: ["inputRVector": channel, "inputGVector": channel, "inputBVector": channel])
            for level in stride(from: 0.12, through: 0.84, by: 0.12) {
                try Task.checkCancellation()
                // Core Image 在线性光下计算，把感知亮度换算过去
                let binary = gray.applyingFilter("CIColorThreshold", parameters: ["inputThreshold": pow(level, 2.2)])
                guard let mask = context.createCGImage(binary, from: small.extent) else { continue }
                for points in try contours(in: mask) {
                    // Vision 的原点在左下
                    let pixels = points.map { CGPoint(x: Double($0.x) * size.width, y: (1 - Double($0.y)) * size.height) }
                    if let circle = fit(pixels, minRadius: shorter * 0.035, maxRadius: shorter * 0.45) { found.append(circle) }
                }
            }
        }
        return distinct(found).prefix(limit).map { Circle(x: $0.x / size.width, y: $0.y / size.height, radius: $0.radius / size.width, score: $0.score) }
    }

    private static func contours(in mask: CGImage) throws -> [[SIMD2<Float>]] {
        let request = VNDetectContoursRequest()
        request.contrastAdjustment = 1
        request.maximumImageDimension = 768
        try VNImageRequestHandler(cgImage: mask).perform([request])
        guard let result = request.results?.first else { return [] }
        return (0..<result.contourCount).compactMap { i in
            guard let contour = try? result.contour(at: i), contour.pointCount >= 40 else { return nil }
            return contour.normalizedPoints
        }
    }

    /// 判断一条轮廓里有没有圆。整条不圆时，用长短不同的窗口沿轮廓找圆弧，再看整条轮廓有多少点落在这个圆上。
    static func fit(_ points: [CGPoint], minRadius: Double, maxRadius: Double) -> Circle? {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard points.count >= 24, let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(),
              max(x1 - x0, y1 - y0) >= minRadius * 1.5 else { return nil }
        // 点太多时抽稀，够用即可
        let step = max(1, points.count / 1200)
        let p = stride(from: 0, to: points.count, by: step).map { points[$0] }
        var best: Circle?
        var length = p.count
        while length >= 16 {
            for start in stride(from: 0, to: length == p.count ? 1 : p.count, by: max(1, length / 2)) {
                let arc = (0..<length).map { p[(start + $0) % p.count] }
                // 先看这一段本身是不是圆弧，直线和乱线在这里就排除了
                guard var circle = leastSquares(arc), circle.radius >= minRadius * 0.8, circle.radius <= maxRadius * 1.2, error(arc, circle) < 0.05 || length == p.count else { continue }
                let near = p.filter { abs(hypot($0.x - circle.x, $0.y - circle.y) - circle.radius) < circle.radius * 0.06 }
                guard near.count >= 16, let refined = leastSquares(near) else { continue }
                circle = refined
                guard (minRadius...maxRadius).contains(circle.radius) else { continue }
                circle.score = roundness(near, circle)
                if circle.score > (best?.score ?? 0.6) { best = circle }
            }
            if let best, best.score > 0.85 { return best }
            length /= 2
        }
        return best
    }

    /// 点到圆的平均距离 ÷ 半径
    private static func error(_ points: [CGPoint], _ circle: Circle) -> Double {
        points.reduce(0) { $0 + abs(hypot($1.x - circle.x, $1.y - circle.y) / circle.radius - 1) } / Double(points.count)
    }

    /// 圆周被覆盖的比例，再按点到圆的平均误差打折
    static func roundness(_ points: [CGPoint], _ circle: Circle) -> Double {
        var bins = Set<Int>(), error = 0.0
        for p in points {
            let distance = hypot(p.x - circle.x, p.y - circle.y) / circle.radius - 1
            guard abs(distance) < 0.06 else { continue }
            bins.insert(Int((atan2(p.y - circle.y, p.x - circle.x) + .pi) / (2 * .pi) * 35.999))
            error += abs(distance)
        }
        guard !points.isEmpty else { return 0 }
        return Double(bins.count) / 36 * max(0, 1 - 4 * error / Double(points.count))
    }

    /// 最小二乘拟合圆：x² + y² = 2ax + 2by + c
    static func leastSquares(_ points: [CGPoint]) -> Circle? {
        guard points.count >= 3 else { return nil }
        let n = Double(points.count)
        let mx = points.reduce(0) { $0 + $1.x } / n, my = points.reduce(0) { $0 + $1.y } / n
        var uu = 0.0, vv = 0.0, uv = 0.0, uz = 0.0, vz = 0.0
        for p in points {
            let u = p.x - mx, v = p.y - my, z = u * u + v * v
            uu += u * u; vv += v * v; uv += u * v; uz += u * z; vz += v * z
        }
        let det = uu * vv - uv * uv
        guard det > 1e-6 * max(uu * vv, 1e-12) else { return nil }   // 共线
        let a = (uz * vv - vz * uv) / det / 2, b = (vz * uu - uz * uv) / det / 2
        let r = (a * a + b * b + (uu + vv) / n).squareRoot()
        return r.isFinite ? Circle(x: a + mx, y: b + my, radius: r) : nil
    }

    /// 去掉重复的圆，最像的在前。同心的几个圆里外圈优先，因为标定需要的是外沿。
    static func distinct(_ circles: [Circle]) -> [Circle] {
        func rank(_ c: Circle) -> Double {
            let inner = circles.filter { $0.radius < c.radius * 0.85 && $0.radius > c.radius * 0.5 && hypot($0.x - c.x, $0.y - c.y) < c.radius * 0.15 }
            return pow(max(c.score, inner.map(\.score).max() ?? 0), 3) * c.radius.squareRoot()
        }
        var kept: [Circle] = []
        for (c, _) in circles.map({ ($0, rank($0)) }).sorted(by: { $0.1 > $1.1 }) {
            let same = kept.contains { hypot($0.x - c.x, $0.y - c.y) < $0.radius * 0.25 && abs($0.radius - c.radius) < $0.radius * 0.15 }
            if !same { kept.append(c) }
        }
        return kept
    }
}
