import Foundation
import simd

/// 顶点格式（24 字节），直接交给 GPU
struct MotionVertex {
    /// 1/16000 米
    var x: Int16, y: Int16, z: Int16
    var nx: Int8, ny: Int8, nz: Int8
    var ao: UInt8
    // 用元组而不是 SIMD 类型，后者会多出对齐空隙
    var joints: (UInt8, UInt8, UInt8, UInt8)
    var weights: (UInt8, UInt8, UInt8, UInt8)
    /// 肌肉编号；器械用 Prop.Tint（>= 64）
    var muscle: (UInt8, UInt8)
    var share: (UInt8, UInt8)
    var shorts: UInt8 = 0, unused: UInt8 = 0
}

/// 三角网格：顶点 + 索引
struct MotionMesh {
    var vertices: [MotionVertex] = []
    var indices: [UInt16] = []
    /// 画小图用：圆边少切几刀
    var isSmall = false
}

// MARK: - 人体

/// 从 body.mesh 读出来的人体。身体和手各有三档精细度，共用一份顶点：0 详情页、1 小图、2 只用来投影子
struct MotionBody {
    var mesh = MotionMesh()
    /// 每一档在索引里的范围
    private(set) var body: [Range<Int>] = []
    /// 先分左右，再分精细度
    private(set) var fists: [[Range<Int>]] = [], openHands: [[Range<Int>]] = []

    /// 文件格式见 Tools/Motion/bake.swift：只存左半边，这里镜像出右半边
    init?(_ file: Data) {
        guard file.count > 8, file.prefix(4) == Data("GGM2".utf8), let raw = try? (file.dropFirst(8) as NSData).decompressed(using: .lzma) as Data else { return nil }
        var reader = Reader(data: [UInt8](raw))
        for part in 0..<3 {
            guard let (vertices, levels) = reader.part() else { return nil }
            let left = mesh.vertices.count
            mesh.vertices += vertices
            let right = mesh.vertices.count
            mesh.vertices += vertices.map(MotionBody.mirrored)
            guard mesh.vertices.count <= 65536 else { return nil }
            func add(_ level: [Int], _ base: Int, flipped: Bool) -> Range<Int> {
                let start = mesh.indices.count
                for t in stride(from: 0, to: level.count, by: 3) {
                    mesh.indices += [UInt16(base + level[t]), UInt16(base + level[flipped ? t + 2 : t + 1]), UInt16(base + level[flipped ? t + 1 : t + 2])]
                }
                return start..<mesh.indices.count
            }
            if part == 0 {
                body = levels.map { add($0, left, flipped: false).lowerBound..<add($0, right, flipped: true).upperBound }
            } else {
                let hands = [levels.map { add($0, left, flipped: false) }, levels.map { add($0, right, flipped: true) }]
                if part == 1 { fists = hands } else { openHands = hands }
            }
        }
        guard body.count == 3, fists[0].count == 3, openHands[0].count == 3 else { return nil }
    }

    private static func mirrored(_ v: MotionVertex) -> MotionVertex {
        var v = v
        v.x = -v.x
        v.nx = v.nx == -128 ? 127 : -v.nx
        // 中线上的点左右两边的骨头都有，换过来才对
        func other(_ j: UInt8) -> UInt8 { j < 5 ? j : j < 5 + UInt8(Bone.perSide) ? j + UInt8(Bone.perSide) : j - UInt8(Bone.perSide) }
        v.joints = (other(v.joints.0), other(v.joints.1), other(v.joints.2), other(v.joints.3))
        return v
    }

    private struct Reader {
        let data: [UInt8]
        var at = 0
        mutating func number() -> Int? {
            guard at + 4 <= data.count else { return nil }
            defer { at += 4 }
            return (0..<4).reduce(0) { $0 | Int(data[at + $1]) << (8 * $1) }
        }
        /// count 个数，低字节在前、高字节在后各排一列，存的是和上一个的差
        private mutating func words(_ count: Int) -> [Int] {
            var last = 0
            let low = at, high = at + count
            at += count * 2
            return (0..<count).map { i in
                let u = UInt16(data[low + i]) | UInt16(data[high + i]) << 8
                last = Int(Int16(truncatingIfNeeded: last + Int(Int16(bitPattern: (u >> 1) ^ (0 &- (u & 1))))))
                return last
            }
        }
        mutating func part() -> ([MotionVertex], [[Int]])? {
            guard let n = number(), let levels = number(), n > 0, levels > 0, levels < 8 else { return nil }
            var counts: [Int] = []
            for _ in 0..<levels { guard let c = number() else { return nil }; counts.append(c) }
            guard at + n * 24 + counts.reduce(0, +) * 2 <= data.count else { return nil }
            let p = (0..<3).map { _ in words(n) }
            let normals = (0..<3).map { _ -> [Int8] in
                var last = Int8(0)
                defer { at += n }
                return (0..<n).map { let u = data[at + $0]; last = last &+ Int8(bitPattern: (u >> 1) ^ (0 &- (u & 1))); return last }
            }
            let b = at
            at += n * 15
            func byte(_ column: Int, _ i: Int) -> UInt8 { data[b + column * n + i] }
            let vertices = (0..<n).map { i in
                MotionVertex(x: Int16(p[0][i]), y: Int16(p[1][i]), z: Int16(p[2][i]), nx: normals[0][i], ny: normals[1][i], nz: normals[2][i], ao: byte(0, i),
                             joints: (byte(1, i), byte(2, i), byte(3, i), byte(4, i)), weights: (byte(5, i), byte(6, i), byte(7, i), byte(8, i)),
                             muscle: (byte(9, i), byte(10, i)), share: (byte(11, i), byte(12, i)), shorts: byte(13, i))
            }
            let indices = counts.map { words($0).map { $0 & 0xFFFF } }
            guard indices.allSatisfy({ $0.allSatisfy { $0 < n } }) else { return nil }
            return (vertices, indices)
        }
    }
}

// MARK: - 器械

extension MotionMesh {
    mutating func add(_ prop: Prop, joint: UInt8) {
        switch prop.shape {
        case let .box(size, round): box(size, round: min(round, size.min() / 2 - 0.0005), prop.tint, joint)
        case let .tube(r, l):
            // 粗的圆柱两头倒一点角
            let c = min(r * 0.18, l * 0.2, 0.006), h = l / 2
            lathe(r < 0.02 ? [SIMD2(-h, 0), SIMD2(-h, r), SIMD2(h, r), SIMD2(h, 0)] : [SIMD2(-h, 0), SIMD2(-h, r - c), SIMD2(-h + c, r), SIMD2(h - c, r), SIMD2(h, r - c), SIMD2(h, 0)], prop.tint, joint)
        case let .lathe(profile): lathe(profile, prop.tint, joint)
        case let .plate(r, w):
            let h = w / 2, c = min(0.007, h * 0.5)
            let side: [SIMD2<Float>] = isSmall ? [SIMD2(h * 0.6, 0), SIMD2(h * 0.6, r * 0.80), SIMD2(h, r * 0.86), SIMD2(h, r - c), SIMD2(h - c, r)]
                : [SIMD2(h, 0), SIMD2(h, r * 0.27), SIMD2(h * 0.5, r * 0.33), SIMD2(h * 0.5, r * 0.80), SIMD2(h, r * 0.86), SIMD2(h, r - c), SIMD2(h - c, r)]
            lathe(side.map { SIMD2(-$0.x, $0.y) } + side.reversed(), prop.tint, joint)
        case let .pipe(points, r, closed): pipe(points, r, closed, prop.tint, joint)
        case let .link(_, _, r): lathe([SIMD2(-0.5, r), SIMD2(0.5, r)], prop.tint, joint, sides: isSmall ? 6 : 10)
        case let .ball(r):
            let n = isSmall ? 8 : 16
            lathe((0...n).map { let a = Float($0) / Float(n) * .pi; return SIMD2(-cos(a) * r, sin(a) * r) }, prop.tint, joint)
        }
    }

    private mutating func vertex(_ p: V3, _ n: V3, _ tint: Prop.Tint, _ joint: UInt8, ao: Float = 1) {
        let q = p * 16000, m = n * 127
        vertices.append(MotionVertex(x: Int16(clamping: Int(q.x)), y: Int16(clamping: Int(q.y)), z: Int16(clamping: Int(q.z)), nx: Int8(m.x), ny: Int8(m.y), nz: Int8(m.z), ao: UInt8(ao * 255),
                                     joints: (joint, 0, 0, 0), weights: (255, 0, 0, 0), muscle: (tint.rawValue, 0), share: (0, 0)))
    }

    /// 相邻两圈点连成一条带子
    private mutating func band(_ a: Int, _ b: Int, _ columns: Int) {
        for j in 0..<columns {
            let p = a + j, q = b + j
            indices += [p, q, p + 1, p + 1, q, q + 1].map { UInt16($0) }
        }
    }

    /// 绕 X 轴转一圈。profile 从 -X 走到 +X，每个点是 (x, 半径)；夹角小的地方连成圆滑的面，大的地方留棱
    private mutating func lathe(_ profile: [SIMD2<Float>], _ tint: Prop.Tint, _ joint: UInt8, sides: Int? = nil) {
        let widest = profile.map(\.y).max() ?? 0
        let sides = sides ?? (isSmall ? (widest < 0.02 ? 8 : widest < 0.07 ? 14 : 22) : widest < 0.02 ? 14 : widest < 0.07 ? 26 : 48)
        // 每一段朝外的方向
        let normals = zip(profile, profile.dropFirst()).map { a, b -> SIMD2<Float> in let d = b - a; return simd_normalize(SIMD2(-d.y, d.x) + SIMD2(0, 1e-9)) }
        func ring(_ p: SIMD2<Float>, _ n: SIMD2<Float>) -> Int {
            let start = vertices.count
            for j in 0...sides {
                let a = Float(j) / Float(sides) * 2 * .pi
                vertex(V3(p.x, p.y * cos(a), p.y * sin(a)), V3(n.x, n.y * cos(a), n.y * sin(a)), tint, joint)
            }
            return start
        }
        func isSharp(_ i: Int) -> Bool { i <= 0 || i >= normals.count || simd_dot(normals[i - 1], normals[i]) < 0.78 }
        func soft(_ i: Int) -> SIMD2<Float> { simd_normalize(normals[i - 1] + normals[i]) }
        var last = -1
        for i in normals.indices {
            let a = last >= 0 && !isSharp(i) ? last : ring(profile[i], normals[i])
            let b = ring(profile[i + 1], isSharp(i + 1) ? normals[i] : soft(i + 1))
            band(a, b, sides)
            last = b
        }
    }

    /// 沿着一串点弯过去的圆管，拐弯处自动变圆
    private mutating func pipe(_ points: [V3], _ r: Float, _ closed: Bool, _ tint: Prop.Tint, _ joint: UInt8) {
        let n = points.count, steps = isSmall ? 3 : 6, sides = isSmall ? 7 : 12
        func at(_ i: Int) -> V3 { closed ? points[(i + n) % n] : points[min(max(i, 0), n - 1)] }
        var path: [V3] = []
        for i in 0..<(closed ? n : n - 1) { for k in 0..<steps {
            let u = Float(k) / Float(steps), (a, b, c, d) = (at(i - 1), at(i), at(i + 1), at(i + 2)), m0 = (c - a) / 2, m1 = (d - b) / 2, u2 = u * u, u3 = u2 * u
            path.append(b * (2 * u3 - 3 * u2 + 1) + c * (3 * u2 - 2 * u3) + m0 * (u3 - 2 * u2 + u) + m1 * (u3 - u2))
        } }
        path.append(closed ? points[0] : points[n - 1])
        var side = V3.zero, last = -1
        for i in path.indices {
            let next = i + 1 < path.count ? path[i + 1] : closed ? path[1] : path[i], before = i > 0 ? path[i - 1] : closed ? path[path.count - 2] : path[i]
            let along = (next - before).unit(or: .out)
            side = side == .zero ? V3.up.perp(to: along, or: .forward) : side.perp(to: along, or: .up)
            let other = simd_cross(along, side), start = vertices.count
            for j in 0...sides {
                let a = Float(j) / Float(sides) * 2 * .pi, m = side * cos(a) + other * sin(a)
                vertex(path[i] + m * r, m, tint, joint)
            }
            if last >= 0 { band(last, start, sides) }
            last = start
        }
    }

    /// 圆角方块：球面按八个角推开
    private mutating func box(_ size: V3, round r: Float, _ tint: Prop.Tint, _ joint: UInt8) {
        let half = size / 2 - r, steps = isSmall || r < 0.004 ? 1 : r > 0.012 ? 3 : 2, cells = steps * 2 + 1
        // 每条边：角上 steps 段弧，中间一段直的
        func side(_ k: Int) -> (Float, Float) {
            let first = k <= steps, i = first ? k : k - steps - 1
            return (first ? -1 : 1, tan((first ? -45 + Float(i) * 45 / Float(steps) : Float(i) * 45 / Float(steps)).rad))
        }
        for axis in 0..<3 { for s in [Float(-1), 1] {
            let u = (axis + 1) % 3, v = (axis + 2) % 3, start = vertices.count
            for i in 0...cells { for j in 0...cells {
                let (su, tu) = side(i), (sv, tv) = side(j)
                var n = V3.zero, c = V3.zero
                n[axis] = s; n[u] = tu; n[v] = tv
                n = simd_normalize(n)
                c[axis] = s * half[axis]; c[u] = su * half[u]; c[v] = sv * half[v]
                vertex(c + n * r, n, tint, joint)
            } }
            for i in 0..<cells { band(start + i * (cells + 1), start + (i + 1) * (cells + 1), cells) }
        } }
    }
}
