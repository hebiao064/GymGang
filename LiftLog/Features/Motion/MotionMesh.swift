import Foundation
import simd

/// 顶点格式（24 字节），body.mesh 里存的就是这个布局，直接交给 GPU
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
}

/// 器械的几何体
extension MotionMesh {
    mutating func add(_ prop: Prop, joint: UInt8) {
        switch prop.shape {
        case let .box(size, round): box(size, round: min(round, size.min() / 2 - 0.0005), prop.tint, joint)
        case let .tube(r, l): tube(r, l, prop.tint, joint)
        case let .link(_, _, r): tube(r, 1, prop.tint, joint, sides: 8)
        case let .ball(r): grid(12, 16, prop.tint, joint) { u, v in
            let a = u * .pi, b = v * 2 * .pi, n = V3(cos(a), sin(a) * cos(b), sin(a) * sin(b))
            return (n * r, n)
        }
        }
    }

    private mutating func vertex(_ p: V3, _ n: V3, _ tint: Prop.Tint, _ joint: UInt8) {
        let q = p * 16000, m = n * 127
        vertices.append(MotionVertex(x: Int16(clamping: Int(q.x)), y: Int16(clamping: Int(q.y)), z: Int16(clamping: Int(q.z)), nx: Int8(m.x), ny: Int8(m.y), nz: Int8(m.z), ao: 255,
                                     joints: (joint, 0, 0, 0), weights: (255, 0, 0, 0), muscle: (tint.rawValue, 0), share: (0, 0)))
    }

    /// 参数曲面
    private mutating func grid(_ rows: Int, _ columns: Int, _ tint: Prop.Tint, _ joint: UInt8, _ surface: (Float, Float) -> (V3, V3)) {
        let base = vertices.count
        for i in 0...rows { for j in 0...columns {
            let (p, n) = surface(Float(i) / Float(rows), Float(j) / Float(columns))
            vertex(p, n, tint, joint)
        } }
        for i in 0..<rows { for j in 0..<columns {
            let a = base + i * (columns + 1) + j, b = a + columns + 1
            indices += [a, b, a + 1, a + 1, b, b + 1].map { UInt16($0) }
        } }
    }

    private mutating func tube(_ r: Float, _ length: Float, _ tint: Prop.Tint, _ joint: UInt8, sides: Int = 28) {
        grid(1, sides, tint, joint) { u, v in
            let a = v * 2 * .pi, n = V3(0, cos(a), sin(a))
            return (n * r + V3((u - 0.5) * length, 0, 0), n)
        }
        for s in [Float(-1), 1] {
            grid(1, sides, tint, joint) { u, v in
                let a = v * 2 * .pi
                return (V3(s * length / 2, cos(a) * r * u, sin(a) * r * u), V3(s, 0, 0))
            }
        }
    }

    /// 圆角方块：球面按八个角推开
    private mutating func box(_ size: V3, round r: Float, _ tint: Prop.Tint, _ joint: UInt8) {
        let half = size / 2 - r, steps = 3
        for axis in 0..<3 { for s in [Float(-1), 1] {
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            // 每条边：角上 steps 段弧，中间一段直的
            func side(_ t: Float) -> (Float, Float) {
                let k = Int((t * Float(steps * 2 + 1)).rounded())
                let first = k <= steps, i = first ? k : k - steps - 1
                let angle = (first ? -45 + Float(i) * 45 / Float(steps) : Float(i) * 45 / Float(steps)).rad
                return (first ? -1 : 1, tan(angle))
            }
            grid(steps * 2 + 1, steps * 2 + 1, tint, joint) { a, b in
                let (su, tu) = side(a), (sv, tv) = side(b)
                var n = V3.zero, c = V3.zero
                n[axis] = s; n[u] = tu; n[v] = tv
                n = simd_normalize(n)
                c[axis] = s * half[axis]; c[u] = su * half[u]; c[v] = sv * half[v]
                return (c + n * r, n)
            }
        } }
    }
}
