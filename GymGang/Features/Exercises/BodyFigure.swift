import SwiftUI

/// 人体正反面图的几何数据和绘制。
/// 坐标系：x 以身体中线为 0、向外为正，y 从头顶 0 到脚底 200。只画半边，另一半镜像。
enum BodyFigure {
    enum Side: CaseIterable { case front, back }

    /// 一块肌肉。muscle 为空的是只起轮廓作用的部位（膝盖、胫骨前侧等），永远不上色。
    struct Part {
        let side: Side
        let muscle: Muscle?
        let sub: SubMuscle?
        let path: CGPath
    }

    /// 单侧人像的画布尺寸
    static let size = CGSize(width: 100, height: 202)

    // MARK: 轮廓

    /// 头、躯干和四肢合成一整块
    private static let frontOutline: Path = {
        let head = curve(mirrorClosing: "0,1 5,2.2 7.9,6.8 8.3,12.5 7.8,17.5 6.4,22.3 3.8,26.4 1.6,27.8 0,28.1")
        let ear = curve("8,12.2 9.1,12 9.3,14.4 8.4,17.4 7.4,17 7.4,13")
        let trunk = curve(mirrorClosing: """
        0,20 5.8,21 6.1,29.5 9.2,34.3 15.5,37.8 21,40.6 23,50 21.4,60 20.3,69 17.6,78 15.8,87 15.9,94 18,102.5 \
        20.4,113 20.8,125 19,137 16.4,147 15.9,153 17.4,162 16.8,172 13.6,183 12.6,189 14.2,193.5 16.8,197.6 15.4,200 10,200.4 \
        6.9,198.6 7,193.5 7.6,188 6.4,178 4.7,167 5.3,157 5.6,149 4.4,137 2.4,124 0.9,113.5 0,110.5!
        """)
        let arm = curve("""
        15,39.5 21.5,40.2 27.6,42.4 31.8,47.6 33.4,54.6 34.6,62.5 36.4,71 37.3,78.5 39.6,85 42.6,93.5 44,102 44.9,107.5 \
        46.9,111.5 48.6,116 48.9,121.5 48,127.5 46.6,132.2 44.6,133.2 43.4,130.5 42.4,125.5 41.6,121.5 40.9,124.6 39.6,126.4 38.5,124.4 \
        38.9,118.5 39.9,112.5 39.4,107 35.4,99.5 31.4,91.5 28.9,84 26.4,76.5 23.6,69 21.5,61.5 16,56
        """)
        let half = ear.union(arm)
        return head.union(trunk).union(half).union(mirrored(half))
    }()
    /// 背面臀部并拢到更低的位置
    private static let backOutline = frontOutline.union(curve(mirrorClosing: "0,106 5,108 5.6,116 2.6,119.4 0,117.4!"))
    static func silhouette(_ side: Side) -> Path { side == .front ? frontOutline : backOutline }

    // MARK: 肌肉

    static let parts: [Part] = [
        // 正面
        part(.front, nil, nil, "1.1,29.6! 5.4,26.5! 6,31.5 4.6,36.5 1.4,40.6!"),                                   // 颈
        part(.front, .traps, nil, "6.9,31.6! 9.4,35 15.2,38.2 20,40.2! 13.5,40.7 6,39.6! 6.6,35.4"),
        part(.front, .chest, .upperChest, "0.8,43.4! 6.5,41.5 13,41.3 19,42.3! 21.2,45.2 21.4,47.2! 15,49.4 8,49.6 0.8,47.6!"),
        part(.front, .chest, .midLowerChest, "0.8,48.8! 8,50.8 15,50.6 21.7,48.4! 22,53.5 20.4,58.6 15.8,62.2 9,63.2 3.2,61.8 0.8,58.6!"),
        part(.front, .shoulders, .frontDelt, "20.6,41.4! 24.6,42.4 27.2,46.4 27.7,53 26.4,60! 23.6,54.8 22.7,48.4 21.4,44.4"),
        part(.front, .shoulders, .sideDelt, "26.2,42.7! 30.2,46.2 32.2,52 32.7,59.4 30.9,65! 28.2,61! 29,53.5 28.6,46.6"),
        part(.front, .biceps, nil, "25.6,61.4! 29.2,65 32.2,71 33.4,78 32.4,83.6! 29.2,80.2 26,73 23.8,65.6 23.8,61.6!"),
        part(.front, .triceps, nil, "32,65.8! 33.8,64.6! 35.5,72 36.2,78.8 35.2,83! 34.6,77.6 33.5,71"),
        part(.front, .forearms, nil, "35.9,83.6! 39.2,88.4 41.7,95.4 42.9,104.6! 39.8,99.4 36.2,91.8 33.9,86!"),
        part(.front, .forearms, nil, "32.4,85.4! 35.2,92.6 38.8,100.4 41.6,106.6! 39.8,106 35.8,98.6 32.4,91.4 30.1,85!"),
        part(.front, .back, .lats, "21,61.4! 20.6,68 18.2,75.4 16.9,79.4! 17,74.6 19.2,69 19.6,62.8!"),
        part(.front, nil, nil, "14,65.8 17.4,63.7 18.6,64.2 17.8,66.4 14.8,67.9"),                                    // 前锯肌
        part(.front, nil, nil, "14.6,69.6 17.6,67.6 18.3,68.2 17.2,70.6 15.2,71.8"),
        part(.front, nil, nil, "15.4,73.4 17,71.8 17.4,72.4 16.7,74.8 15.9,75.6"),
        part(.front, .core, .obliques, "8.9,66.4! 11.4,66.2 12.8,69.4 14.2,73.6 15.6,78 14.7,84 14.4,90 15.9,98! 12.4,99.6 8.4,102.6! 8.7,92 9,78"),
        part(.front, .core, .abs, "0.7,65! 4.4,64.6 7.6,66! 7.8,72! 0.7,72.4!"),
        part(.front, .core, .abs, "0.7,73.8! 7.8,73.4! 7.8,79.8! 0.7,80.4!"),
        part(.front, .core, .abs, "0.7,81.8! 7.8,81.2! 7.6,87.8! 0.7,88.6!"),
        part(.front, .core, .abs, "0.7,90! 7.5,89.2! 7,97 4.8,103.6 0.7,108.4!"),
        part(.front, .glutes, .gluteMed, "16.8,100! 18.6,105.6 19.4,112.6! 17.4,109.6 15.2,104.4 14,101.6!"),
        part(.front, .legs, .quads, "13.2,104! 16.2,111 17,121 15.2,132 12.6,141.4! 10.4,135 9,125 10,112.6"),
        part(.front, .legs, .quads, "17.8,111.6! 19.9,118 20,127 18,137 15.8,145! 14,142.4! 16.6,132.6 18.3,121.4"),
        part(.front, .legs, .quads, "7.8,126.6! 9,134 11.4,142 11,146.8 8.6,148.2 6.4,144.6 5.6,137!"),
        part(.front, .legs, .adductors, "1.8,112.6! 6.6,107.8 11.6,104.8! 8.6,112.6 7.6,122 5.4,133.4! 3.2,124.4"),
        part(.front, nil, nil, "10.8,148.8 13.4,150.2 13.2,153.8 10.8,155.4 8.4,153.8 8.2,150.2"),                    // 髌骨
        part(.front, nil, nil, "12.4,157! 15,163 14.8,172 12.2,184.6! 11.4,174 11,164"),                              // 胫骨前肌
        part(.front, .calves, .gastrocnemius, "7,157.4! 9,163.4 9.4,171.4 8,179.4! 6.3,172.4 5.5,164"),
        part(.front, .calves, .soleus, "15.6,157.4! 16.9,163.4 16.4,171.4 14.2,180! 15.5,171.6 16,163.6"),
        // 背面
        part(.back, .traps, nil, "0.7,26.6! 4.8,27.4 6.3,32.4 10.6,36.4 20,40.6! 17.6,43! 9,43.4 0.7,46!"),
        part(.back, .back, .upperBack, "0.7,47.4! 9,44.8 16.4,44.6! 11.6,48.6 7.6,56 3.6,66.4 0.7,73.6!"),
        part(.back, .shoulders, .rearDelt, "20,42.6! 24.6,42.9 27.5,46.4 27.9,52.8 25.6,57.8! 22.2,52.8 18.4,46.4!"),
        part(.back, .shoulders, .sideDelt, "26.4,42.8! 30.4,46.4 32.3,52 32.7,58.6 30.2,63.4! 28.2,58.8! 29.4,52.4 28.9,46.6"),
        part(.back, .back, .upperBack, "17.2,46.6! 20.6,52 23.4,57 21.6,60.8! 16,60.8 9.6,57.4! 12.2,51.2"),
        part(.back, .back, .lats, "8.9,58.8! 15.4,62.4 21.4,62.2! 20.4,69.6 17.2,79 14.6,88.4! 10.4,86.6 6.6,81 3.6,73.2! 6.6,66.4"),
        part(.back, .back, .lowerBack, "0.7,76! 2.6,74.4! 5.8,82 10.6,88! 9.8,93.6 6.4,99.6! 0.7,97.4!"),
        part(.back, .core, .obliques, "14.9,89.6! 14.8,94 16,98! 13.4,96.4 11,94! 11.7,88.8!"),
        part(.back, .glutes, .gluteMed, "10.4,95.4! 14.4,98 17.6,102.6 19.4,111.4! 14.6,105.4 7.8,101.4!"),
        part(.back, .glutes, .gluteMax, "0.8,100.6! 6.6,102.4 13.6,106.4 19,113.4! 18.4,119.4 13,122.6 6.4,121.8 1.6,117.6 0.8,112"),
        part(.back, .legs, .hamstrings, "10.6,124.6! 17.6,122! 18.2,130.4 16.4,140.4 15,150.4! 12.8,144 10.9,134.6"),
        part(.back, .legs, .hamstrings, "4.2,123.2! 9.4,124.4! 9.8,134 10.6,142.6 7.8,150.6! 6.2,143 5,133"),
        part(.back, .legs, .quads, "19.9,114.6! 20.2,122.4 19.4,132 17.4,141.4! 18.8,130.4 19.1,121.4"),
        part(.back, .calves, .gastrocnemius, "10.9,153.6! 14.8,152.8! 16.9,160.6 16.5,168.6 13.4,174.4! 11.2,168"),
        part(.back, .calves, .gastrocnemius, "10.1,153.6! 10.3,164 10.1,172 7.8,176.4! 5.6,170 5.3,161.6 6.9,153.2!"),
        part(.back, .calves, .soleus, "7.6,178! 10.4,174.6! 13.2,176! 15,173.6! 13.4,182 12.2,187.4! 8.6,187.4!"),
        part(.back, .triceps, nil, "30,65.2! 33.3,62.6! 35.2,70.4 36.4,78! 34,79.6! 31.4,73"),
        part(.back, .triceps, nil, "23.6,61! 28.8,64.4! 30.2,72.6 32.8,80! 29.8,81.2 26.4,73.4"),
        part(.back, .forearms, nil, "36.9,83.4! 39.8,88.6 42.2,96.4 43.2,105.6! 40.2,99.4 36.6,92 34.9,85.6!"),
        part(.back, .forearms, nil, "30.4,84.6! 33.8,86! 36.2,94 41.9,107! 39.8,106.2 35.8,98.6 32.4,91.4"),
    ]

    private static func part(_ side: Side, _ muscle: Muscle?, _ sub: SubMuscle?, _ points: String) -> Part {
        let half = curve(points)
        var both = half
        both.addPath(mirrored(half))
        return Part(side: side, muscle: muscle, sub: sub, path: both.cgPath)
    }

    // MARK: 曲线

    private struct Node {
        var p: CGPoint
        var corner: Bool
    }

    /// "x,y x,y! …"：依次用平滑曲线连成闭合图形，带 ! 的点是转角
    private static func nodes(_ text: String) -> [Node] {
        text.split(whereSeparator: \.isWhitespace).map { item in
            let corner = item.last == "!"
            let xy = (corner ? item.dropLast() : item).split(separator: ",").compactMap { Double($0) }
            precondition(xy.count == 2, "坐标格式错误：\(item)")
            return Node(p: CGPoint(x: xy[0], y: xy[1]), corner: corner)
        }
    }

    static func curve(_ text: String) -> Path { curve(nodes(text)) }

    /// 只给出右半边、首尾都在中线上的轮廓，自动补上左半边
    static func curve(mirrorClosing text: String) -> Path {
        let half = nodes(text)
        let other = half.dropFirst().dropLast().reversed().map { Node(p: CGPoint(x: -$0.p.x, y: $0.p.y), corner: $0.corner) }
        return curve(half + other)
    }

    /// 切线方向取前后两点连线，长度按各段自身长度缩放，点距不均匀时也不会鼓包
    private static func curve(_ n: [Node]) -> Path {
        let count = n.count
        func tangent(_ i: Int) -> CGVector {
            let a = n[(i + count - 1) % count].p, b = n[(i + 1) % count].p
            let d = max(hypot(b.x - a.x, b.y - a.y), 0.001)
            return CGVector(dx: (b.x - a.x) / d, dy: (b.y - a.y) / d)
        }
        // 转角按小半径磨圆
        let radius = 0.7
        func offset(_ p: CGPoint, toward q: CGPoint) -> CGPoint {
            let d = max(hypot(q.x - p.x, q.y - p.y), 0.001), r = min(radius, d * 0.3)
            return CGPoint(x: p.x + (q.x - p.x) / d * r, y: p.y + (q.y - p.y) / d * r)
        }
        return Path { path in
            for i in 0..<count {
                let a = n[i], b = n[(i + 1) % count]
                let start = a.corner ? offset(a.p, toward: b.p) : a.p
                let end = b.corner ? offset(b.p, toward: a.p) : b.p
                if i == 0 { path.move(to: start) } else if a.corner { path.addQuadCurve(to: start, control: a.p) }
                let k = hypot(end.x - start.x, end.y - start.y) / 3
                let ta = tangent(i), tb = tangent((i + 1) % count)
                let c1 = a.corner ? CGPoint(x: start.x + (end.x - start.x) / 3, y: start.y + (end.y - start.y) / 3) : CGPoint(x: start.x + ta.dx * k, y: start.y + ta.dy * k)
                let c2 = b.corner ? CGPoint(x: end.x - (end.x - start.x) / 3, y: end.y - (end.y - start.y) / 3) : CGPoint(x: end.x - tb.dx * k, y: end.y - tb.dy * k)
                path.addCurve(to: end, control1: c1, control2: c2)
            }
            if n[0].corner { path.addQuadCurve(to: offset(n[0].p, toward: n[1].p), control: n[0].p) }
            path.closeSubpath()
        }
    }

    private static func mirrored(_ path: Path) -> Path { path.applying(CGAffineTransform(scaleX: -1, y: 1)) }

    // MARK: 缩略图取景

    /// 小图只放大目标肌群附近的一块；左右对称的四肢只取一侧，小尺寸才看得清
    static func closeUp(_ muscle: Muscle, _ sub: SubMuscle?) -> (side: Side, crop: CGRect) {
        func square(_ side: Side, _ x: Double, _ y: Double, _ length: Double) -> (Side, CGRect) {
            (side, CGRect(x: x - length / 2, y: y - length / 2, width: length, height: length))
        }
        return switch (muscle, sub) {
        case (.chest, _): square(.front, 0, 54, 62)
        case (.back, .lowerBack): square(.back, 0, 84, 58)
        case (.back, _): square(.back, 0, 64, 62)
        case (.legs, .hamstrings): square(.back, 0, 132, 58)
        case (.legs, .adductors): square(.front, 0, 121, 48)
        case (.legs, _): square(.front, 0, 127, 58)
        case (.shoulders, .rearDelt): square(.back, 20, 53, 42)
        case (.shoulders, _): square(.front, 20, 53, 42)
        case (.traps, _): square(.back, 0, 38, 54)
        case (.biceps, _): square(.front, 26, 70, 42)
        case (.triceps, _): square(.back, 28, 70, 42)
        case (.forearms, _): square(.front, 36, 97, 46)
        case (.glutes, _): square(.back, 0, 108, 52)
        case (.calves, _): square(.back, 0, 167, 50)
        case (.core, .obliques): square(.front, 0, 82, 50)
        case (.core, _): square(.front, 0, 84, 54)
        case (.fullBody, _), (.cardio, _): square(.front, 0, 100, 206)
        }
    }

    // MARK: 绘制

    /// 把一面人像画进 rect。crop 用人像坐标指定只显示哪一块，nil 为全身。
    static func draw(_ side: Side, in rect: CGRect, crop: CGRect? = nil, colors: Colors, shading: MuscleShading, lights: [Muscle: Double] = [:], cg: CGContext) {
        let region = crop ?? CGRect(x: -size.width / 2, y: 0, width: size.width, height: size.height)
        let scale = min(rect.width / region.width, rect.height / region.height)
        cg.saveGState()
        cg.translateBy(x: rect.midX - region.midX * scale, y: rect.midY - region.midY * scale)
        cg.scaleBy(x: scale, y: scale)
        cg.addPath(silhouette(side).cgPath)
        cg.setFillColor(colors.skin)
        cg.fillPath()
        for part in parts where part.side == side {
            let value = shading.value(for: part), light = value > 0 ? part.muscle.flatMap { lights[$0] } ?? 1 : 0
            // 还没全亮的，先画没练到的样子，再把亮的淡淡叠上去
            if light < 1 {
                cg.addPath(part.path)
                cg.setFillColor(colors.muscle)
                cg.fillPath()
            }
            guard light > 0 else { continue }
            cg.setAlpha(light)
            cg.addPath(part.path)
            cg.setFillColor(colors.backing)
            cg.fillPath()
            cg.addPath(part.path)
            // 最浅也有 0.25，避免和没练到的灰色混在一起
            cg.setFillColor(colors.accent.copy(alpha: 0.25 + 0.75 * value) ?? colors.accent)
            cg.fillPath()
            cg.setAlpha(1)
        }
        cg.restoreGState()
    }

    struct Colors {
        let skin, muscle, backing, accent: CGColor
        init(_ environment: EnvironmentValues) {
            // 直接取原来的颜色，不先换算一次；换算过的画出来边缘会差一级
            let traits = UITraitCollection(userInterfaceStyle: environment.colorScheme == .dark ? .dark : .light)
            func color(_ c: Color) -> CGColor { UIColor(c).resolvedColor(with: traits).cgColor }
            (skin, muscle, backing) = (color(.bodySkin), color(.bodyMuscle), color(.bodyBacking))
            accent = Color.brand.resolve(in: environment).cgColor
        }
    }
}
