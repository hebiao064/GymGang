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
let meshData = try! Data(contentsOf: URL(fileURLWithPath: meshPath))
let resources = MotionResources(device: device, library: library, mesh: meshData)!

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
    let renderer = MotionRenderer(motion, resources: resources) { $0.highlight(item.muscle, focus: item.sub, secondary: item.secondary) }!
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
}

// 和单元测试用同一份规则
let skin = MotionCheck.Skin(MotionBody(meshData)!, level: 1)
var bad = 0
for key in keys {
    let motion = MotionLibrary.motion(for: key)!, problems = MotionCheck.run(key, motion, skin: skin)
    if motion.props.count + Bone.allCases.count > 255 { print("\(key)：器械零件太多") }
    if !problems.isEmpty { bad += 1; print("\(key)：" + problems.map(\.description).joined(separator: "；")) }
}
print(bad == 0 ? "检查没有发现问题" : "\(bad) 个动作有问题")

let image = context.makeImage()!
try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("\(output)  \(w)×\(h)，\(keys.count) 个动作")
