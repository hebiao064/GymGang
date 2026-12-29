import AppKit
import Metal
import simd

// 在 Mac 上把动作示范画成拼图，用来检查姿势。用法见 preview.sh
var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...i + 1) }
    return args[i + 1]
}
let output = option("-o")!, frames = Int(option("-n") ?? "3")!, cell = Int(option("-s") ?? "220")!, dark = option("-dark") != nil
let yaw = option("-yaw").map { Float($0)! }, pitch = option("-pitch").map { Float($0)! }, columns = Int(option("-c") ?? "2")!
let shader = option("-shader")!, meshPath = option("-mesh")!

let device = MTLCreateSystemDefaultDevice()!
let library = try! device.makeLibrary(source: String(contentsOfFile: shader, encoding: .utf8), options: nil)
let resources = MotionResources(device: device, library: library, mesh: try! Data(contentsOf: URL(fileURLWithPath: meshPath)))!

let items = Dictionary(uniqueKeysWithValues: ExerciseCatalog.items.map { ($0.key, $0) })
if args.first == "missing" {
    print(ExerciseCatalog.items.filter { MotionLibrary.motion(for: $0.key) == nil }.map(\.key).joined(separator: " "))
    exit(0)
}
var keys: [String] = args.flatMap { a in items[a] != nil ? [a] : ExerciseCatalog.items.filter { $0.muscle.rawValue == a }.map(\.key) }
keys = keys.filter { MotionLibrary.motion(for: $0) != nil }
guard !keys.isEmpty else { print("没有可画的动作"); exit(1) }

let label = 18, rows = (keys.count + columns - 1) / columns, w = columns * frames * cell, h = rows * (cell + label)
let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let background: CGFloat = dark ? 0.11 : 1
context.setFillColor(CGColor(srgbRed: background, green: background, blue: background, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: w, height: h))
let colors = MotionColors(accent: dark ? SIMD4(0.04, 0.52, 1, 1) : SIMD4(0, 0.48, 1, 1), look: dark ? .night : .day)
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
for (i, key) in keys.enumerated() {
    let item = items[key]!, motion = MotionLibrary.motion(for: key)!
    let renderer = MotionRenderer(motion, resources: resources) { $0.highlight(item.muscle, focus: item.sub, secondary: item.secondary) }
    let x0 = i % columns * frames * cell, y0 = h - (i / columns + 1) * (cell + label)
    for f in 0..<frames {
        // 只有两个姿势时画到顶为止（后半程是原路返回），否则铺满整个循环
        let half = motion.keys.count == 2 && !motion.smooth
        let time = half ? motion.keys[0].hold + motion.keys[0].move * Float(f) / Float(max(frames - 1, 1)) : motion.duration * Float(f) / Float(frames)
        if let image = renderer.image(width: cell * 2, height: cell * 2, time: time, yaw: yaw ?? motion.yaw, pitch: pitch ?? motion.pitch, colors: colors) {
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: x0 + f * cell, y: y0, width: cell, height: cell))
        }
    }
    let text = NSAttributedString(string: "\(key) \(item.name)", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: dark ? NSColor.white : NSColor.black])
    text.draw(at: CGPoint(x: x0 + 6, y: y0 + cell))
    check(key, motion)
}

/// 找出够不到、穿进地面的地方
func check(_ key: String, _ motion: Motion) {
    var problems: [String: (Float, Float)] = [:]
    func note(_ name: String, _ v: Float, _ t: Float) { if v > (problems[name]?.0 ?? 0) { problems[name] = (v, t) } }
    let names = ["左手", "右手", "左脚", "右脚"]
    for i in 0..<24 {
        let u = Float(i) / 24, s = Skeleton(motion.pose(at: motion.duration * u))
        for (j, m) in s.miss.enumerated() where m > 0.012 { note("\(names[j])够不到目标", m, u) }
        for side in Side.allCases {
            let side0 = side == .left ? "左" : "右"
            for (name, p, r) in [("\(side0)脚跟", s[.foot.on(side)].point(V3(0, -0.085, -0.07)), Float(0)), ("\(side0)脚尖", s[.toes.on(side)].point(V3(0, -0.022, 0.06)), 0), ("\(side0)膝", s[.knee.on(side)].p, 0.05),
                                 ("\(side0)肘", s[.elbow.on(side)].p, 0.034), ("\(side0)手", s.grip(side).p, 0.01)] where r - p.y > 0.015 { note("\(name)低于地面", r - p.y, u) }
            let knee = s[.thigh.on(side)].q.inverse * s[.shin.on(side)].q, bend = 2 * acos(min(1, abs(knee.real))) * 180 / .pi
            if bend > 150 { note("\(side0)膝弯曲度数超过 150", bend, u) }
        }
        for (name, bone, r) in [("骨盆", Bone.pelvis, Float(0.10)), ("胸", .chest, 0.10), ("头", .head, 0.05)] where r - s[bone].p.y > 0.02 { note("\(name)低于地面", r - s[bone].p.y, u) }
    }
    // 某一帧的速度远高于前后几帧，说明关节弹了一下（多半是胳膊、腿快伸直时方向突变）
    let step: Float = 1 / 60, n = max(8, Int(motion.duration / step)), all = (0...n + 3).map { Skeleton(motion.pose(at: Float($0) * step)) }
    let speed = (0..<n + 3).map { i in Side.allCases.flatMap { side in [Bone.forearm, .hand, .shin, .foot].map { b in simd_distance(all[i][b.on(side)].p, all[i + 1][b.on(side)].p) } } }
    for i in 2..<n { for j in speed[i].indices {
        let around = max(speed[i - 2][j], speed[i + 2][j])
        if speed[i][j] > 0.035, speed[i][j] > around * 2.5 { note("\(j < 4 ? "左" : "右")\(["肘", "手", "膝", "脚"][j % 4])突然弹动", speed[i][j], Float(i) * step / motion.duration) }
    } }
    if motion.props.count + Bone.allCases.count > 255 { print("\(key)：器械零件太多") }
    for (name, v) in problems.sorted(by: { $0.key < $1.key }) { print("\(key)：\(name) \(v.0 > 20 ? "\(Int(v.0))" : String(format: "%.3f 米", v.0))，在 \(Int(v.1 * 100))% 处") }
}

let image = context.makeImage()!
try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("\(output)  \(w)×\(h)，\(keys.count) 个动作")
