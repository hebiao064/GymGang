import CoreGraphics
import CoreText
import Foundation

struct LiftOverlayOptions: Equatable {
    var path = true
    var skeleton = true
    var angles = true
    var speed = true
}

/// 画在视频上的轨迹、骨架、角度和速度。回放与导出共用，用 CoreGraphics 绘制。
/// 传入的 CGContext 必须是左上原点、y 向下。
struct LiftOverlay {
    /// 同一方向的一段轨迹，坐标归一化
    private struct Run {
        var times: [Double]
        var points: [CGPoint]
        var rising: Bool
        let full: CGPath
    }

    private enum Ink {
        static let rising = CGColor(srgbRed: 0.30, green: 0.66, blue: 1, alpha: 1)
        static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        static let dim = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.7)
        static let shade = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.6)
    }

    let analysis: LiftAnalysis
    let report: LiftMath.Report
    private let runs: [Run]

    init(analysis: LiftAnalysis, report: LiftMath.Report) {
        self.analysis = analysis
        self.report = report
        let width = analysis.calibration.metersPerWidth
        runs = Self.split(report.curve).map { part in
            let points = part.points.map { CGPoint(x: $0.x / width, y: -$0.h * analysis.aspect / width) }
            let path = CGMutablePath()
            path.addLines(between: points)
            return Run(times: part.points.map(\.t), points: points, rising: part.rising, full: path)
        }
    }

    /// 按上升、下放切开；静止时沿用之前的方向，避免停顿处切得太碎。相邻两段共用端点，画出来才连续。
    static func split(_ curve: [LiftMath.CurvePoint]) -> [(points: [LiftMath.CurvePoint], rising: Bool)] {
        var parts: [(points: [LiftMath.CurvePoint], rising: Bool)] = []
        for p in curve {
            guard let part = parts.last, let last = part.points.last, last.segment == p.segment else {
                parts.append(([p], p.v > 0.03))
                continue
            }
            let rising = abs(p.v) > 0.03 ? p.v > 0 : part.rising
            if rising == part.rising { parts[parts.count - 1].points.append(p) } else { parts.append(([last, p], rising)) }
        }
        return parts.filter { $0.points.count > 1 }
    }

    /// 时刻 t 所在的（或刚结束的）是第几次，从 1 开始；0 表示还没开始
    func repNumber(at t: Double) -> Int { report.counted.lastIndex { $0.start <= t }.map { $0 + 1 } ?? 0 }

    // MARK: 视频叠加

    func draw(in c: CGContext, size: CGSize, at t: Double, options: LiftOverlayOptions) {
        let unit = min(size.width, size.height) / 390
        c.setLineCap(.round)
        c.setLineJoin(.round)
        let pose = options.skeleton || options.angles ? LiftMath.pose(at: t, in: analysis.poses) : nil
        if options.skeleton, let pose { drawSkeleton(pose, in: c, size: size, unit: unit) }
        if options.path { drawPath(in: c, size: size, at: t, unit: unit) }
        if options.angles, let pose { drawAngles(pose, in: c, size: size, unit: unit) }
        if options.speed, let now = LiftMath.value(at: t, in: report.curve) {
            let n = repNumber(at: t)
            let speed = String(format: "%.2f m/s", abs(now.v)) + (now.v > 0.03 ? " ↑" : now.v < -0.03 ? " ↓" : "")
            pill(n > 0 ? tr("第 \(n) 次  \(speed)") : speed, at: CGPoint(x: 14 * unit, y: 14 * unit), fontSize: 17 * unit, minWidth: 0, in: c)
        }
    }

    private func drawPath(in c: CGContext, size: CGSize, at t: Double, unit: Double) {
        let current = report.reps.last { $0.start <= t }?.start ?? -.infinity
        var scale = CGAffineTransform(scaleX: size.width, y: size.height)
        for run in runs {
            guard let first = run.times.first, let last = run.times.last, first <= t else { break }
            var path = run.full
            if last > t {
                let part = CGMutablePath()
                part.addLines(between: zip(run.times, run.points).prefix { $0.0 <= t }.map(\.1))
                path = part
            }
            guard let scaled = path.copy(using: &scale) else { continue }
            c.saveGState()
            c.setAlpha(last <= current ? 0.35 : 1)   // 之前几次淡一些
            for (color, width) in [(Ink.shade, 5.0), (run.rising ? Ink.rising : Ink.white, 3.0)] {
                c.addPath(scaled)
                c.setStrokeColor(color)
                c.setLineWidth(width * unit)
                c.strokePath()
            }
            c.restoreGState()
        }
        guard let now = LiftMath.value(at: t, in: report.curve) else { return }
        let width = analysis.calibration.metersPerWidth
        let center = CGPoint(x: now.x / width * size.width, y: -now.h * analysis.aspect / width * size.height)
        let radius = analysis.calibration.radius * size.width
        c.setStrokeColor(Ink.dim)
        c.setLineWidth(1.5 * unit)
        c.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        dot(center, radius: 5 * unit, color: Ink.rising, in: c)
    }

    private func drawSkeleton(_ pose: LiftPose, in c: CGContext, size: CGSize, unit: Double) {
        func at(_ p: LiftPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height) }
        for (color, width) in [(Ink.shade, 4.5), (Ink.dim, 2.5)] {
            c.setStrokeColor(color)
            c.setLineWidth(width * unit)
            for (a, b) in LiftJoint.bones {
                guard let p = pose[a], let q = pose[b] else { continue }
                c.move(to: at(p))
                c.addLine(to: at(q))
            }
            c.strokePath()
        }
        for p in pose.joints.compactMap({ $0 }) { dot(at(p), radius: 3.5 * unit, color: Ink.white, in: c) }
    }

    private func drawAngles(_ pose: LiftPose, in c: CGContext, size: CGSize, unit: Double) {
        let left = analysis.usesLeftSide
        let angles = LiftMath.angles(pose, left: left, aspect: analysis.aspect)
        let labels: [(String, Double?, LiftJoint)] = [
            (tr("肩", "joint"), angles.shoulder, left ? .leftShoulder : .rightShoulder), (tr("肘"), angles.elbow, left ? .leftElbow : .rightElbow),
            (tr("髋"), angles.hip, left ? .leftHip : .rightHip), (tr("膝"), angles.knee, left ? .leftKnee : .rightKnee),
        ]
        for (name, value, joint) in labels {
            guard let value, let p = pose[joint] else { continue }
            let x = p.x * size.width + 10 * unit, y = p.y * size.height - 10 * unit
            pill("\(name) \(Int(value.rounded()))°", at: CGPoint(x: x, y: y), fontSize: 12 * unit, minWidth: 0, in: c, within: size)
        }
    }

    private func dot(_ p: CGPoint, radius: Double, color: CGColor, in c: CGContext) {
        c.setFillColor(Ink.shade)
        c.fillEllipse(in: CGRect(x: p.x - radius * 1.35, y: p.y - radius * 1.35, width: radius * 2.7, height: radius * 2.7))
        c.setFillColor(color)
        c.fillEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
    }

    private func pill(_ string: String, at origin: CGPoint, fontSize: Double, minWidth: Double, in c: CGContext, within size: CGSize? = nil) {
        let text = LiftText(string, size: fontSize, bold: true)
        let padX = fontSize * 0.6, padY = fontSize * 0.32
        var box = CGRect(x: origin.x, y: origin.y, width: max(minWidth, text.width + 2 * padX), height: text.height + 2 * padY)
        if let size {
            box.origin.x = min(max(0, box.minX), size.width - box.width)
            box.origin.y = min(max(0, box.minY), size.height - box.height)
        }
        c.setFillColor(Ink.shade)
        c.addPath(CGPath(roundedRect: box, cornerWidth: box.height / 2, cornerHeight: box.height / 2, transform: nil))
        c.fillPath()
        text.draw(at: CGPoint(x: box.minX + padX, y: box.minY + padY), color: Ink.white, in: c)
    }

    // MARK: 片尾总结

    /// 在画面上盖一层半透明底，写整组数据和每次速度
    func drawSummary(in c: CGContext, size: CGSize, title: String, detail: String) {
        c.setFillColor(CGColor(srgbRed: 0.05, green: 0.06, blue: 0.08, alpha: 0.93))
        c.fill(CGRect(origin: .zero, size: size))
        let unit = min(size.width, size.height) / 390
        let width = min(size.width - 48 * unit, 460 * unit), left = (size.width - width) / 2
        let reps = report.counted, summary = report.summary
        var y = max(24 * unit, (size.height - 330 * unit) / 2)

        LiftText(title, size: 24 * unit, bold: true, maxWidth: width).draw(at: CGPoint(x: left, y: y), color: Ink.white, in: c)
        y += 34 * unit
        LiftText(detail, size: 14 * unit, maxWidth: width).draw(at: CGPoint(x: left, y: y), color: Ink.dim, in: c)
        y += 40 * unit

        let tiles = [
            ("\(reps.count)", tr("次数")),
            (reps.isEmpty ? "—" : String(format: "%.2f", summary.meanVelocity), tr("平均速度 m/s")),
            (summary.velocityLoss.map { String(format: "%.0f%%", $0) } ?? "—", tr("速度损失")),
        ]
        for (i, tile) in tiles.enumerated() {
            let x = left + width / 3 * Double(i)
            LiftText(tile.0, size: 28 * unit, bold: true).draw(at: CGPoint(x: x, y: y), color: Ink.white, in: c)
            LiftText(tile.1, size: 12 * unit).draw(at: CGPoint(x: x, y: y + 36 * unit), color: Ink.dim, in: c)
        }
        y += 76 * unit
        guard !reps.isEmpty else { return }

        LiftText(tr("每次平均向心速度（m/s）"), size: 12 * unit).draw(at: CGPoint(x: left, y: y), color: Ink.dim, in: c)
        y += 38 * unit
        let height = 90 * unit, slot = width / Double(max(reps.count, 4)), bar = min(30 * unit, slot * 0.62)
        let top = max(summary.bestVelocity, 0.01)
        // 次数太多时隔几个标一次，避免文字挤在一起
        let every = max(1, Int((30 * unit / slot).rounded(.up)))
        for (i, rep) in reps.enumerated() {
            let h = max(4 * unit, rep.meanVelocity / top * height), center = left + slot * (Double(i) + 0.5), radius = min(4 * unit, h / 2, bar / 2)
            let box = CGRect(x: center - bar / 2, y: y + height - h, width: bar, height: h)
            let path = CGMutablePath()   // 只有柱顶是圆角
            path.move(to: CGPoint(x: box.minX, y: box.maxY))
            path.addArc(tangent1End: CGPoint(x: box.minX, y: box.minY), tangent2End: CGPoint(x: box.midX, y: box.minY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.minY), tangent2End: CGPoint(x: box.maxX, y: box.maxY), radius: radius)
            path.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            path.closeSubpath()
            c.setFillColor(Ink.rising)
            c.addPath(path)
            c.fillPath()
            guard i % every == 0 else { continue }
            let value = LiftText(String(format: "%.2f", rep.meanVelocity), size: 11 * unit, bold: true), index = LiftText("\(i + 1)", size: 11 * unit)
            value.draw(at: CGPoint(x: center - value.width / 2, y: box.minY - 16 * unit), color: Ink.white, in: c)
            index.draw(at: CGPoint(x: center - index.width / 2, y: y + height + 5 * unit), color: Ink.dim, in: c)
        }
    }
}

/// 一行文字。直接用 CoreText，回放和后台导出都能画。
private struct LiftText {
    let width: Double
    let height: Double
    private let ascent: Double
    private let string: String
    private let font: CTFont
    private let maxWidth: Double?

    init(_ string: String, size: Double, bold: Bool = false, maxWidth: Double? = nil) {
        self.string = string
        self.maxWidth = maxWidth
        let base = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, "zh-Hans" as CFString) ?? CTFontCreateWithName("PingFangSC-Regular" as CFString, size, nil)
        // 等宽数字，速度变化时文字不抖动
        let descriptor = CTFontDescriptorCreateCopyWithFeature(CTFontCopyFontDescriptor(base), kNumberSpacingType as CFNumber, kMonospacedNumbersSelector as CFNumber)
        font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        var up: CGFloat = 0, down: CGFloat = 0
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        width = min(CTLineGetTypographicBounds(line, &up, &down, nil), maxWidth ?? .infinity)
        ascent = up
        height = up + down
    }

    func draw(at origin: CGPoint, color: CGColor, in c: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        if let maxWidth {
            let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
            line = CTLineCreateTruncatedLine(line, maxWidth, .end, dots) ?? line
        }
        c.saveGState()
        c.textMatrix = .identity
        c.translateBy(x: origin.x, y: origin.y + ascent)
        c.scaleBy(x: 1, y: -1)
        c.textPosition = .zero
        CTLineDraw(line, c)
        c.restoreGState()
    }
}
