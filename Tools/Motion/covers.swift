import AppKit
import Compression
import Metal
import simd

// 画出每个动作的封面，压成一个文件。用法见 covers.sh，文件格式见 MotionCovers.swift
let args = CommandLine.arguments
let device = MTLCreateSystemDefaultDevice()!
let library = try! device.makeLibrary(source: String(contentsOfFile: args[1], encoding: .utf8), options: nil)
let resources = MotionResources(device: device, library: library, mesh: try! Data(contentsOf: URL(fileURLWithPath: args[2])))!
func color(_ hex: String) -> SIMD4<Float> {
    let v = UInt32(hex, radix: 16)!
    return SIMD4(Float(v >> 16 & 255) / 255, Float(v >> 8 & 255) / 255, Float(v & 255) / 255, 1)
}
let looks = zip(MotionCovers.looks, [args[4], args[5]]).map { MotionColors(accent: color($1), look: $0) }

/// 取景框高多少像素：模板卡片 116 点，三倍屏
let height: Float = 348
/// 镜头按这个宽高比取景，和模板卡片一样
let aspect: Float = 150 / 116
/// App 里用到的宽高比都在这中间
let aspects: [Float] = [0.8, 1, 1.3, 1.7, 2.1]

/// 用这一张代替另一种取景，封面姿势上的点最多偏多少，按取景框的高算
func drift(_ shot: MotionCovers.Shot, _ view: MotionView, _ points: [V3]) -> Float {
    let away = view.distance(aspect)
    return points.map { p in
        let flat = SIMD2(p.x, p.y), seen = (flat - shot.center) / (shot.distance - p.z), wanted = (flat - view.center) / (away - p.z)
        return simd_distance((seen * (shot.distance - shot.depth) + shot.center - view.center) / (away - shot.depth), wanted)
    }.max()! / (2 * MotionView.spread)
}

func make(_ item: ExerciseCatalog.Item, _ motion: Motion) -> (MotionCovers.Cover, [[CGImage]]) {
    typealias Framing = MotionRenderer.Framing
    let renderers = Framing.allCases.map { framing in MotionRenderer(motion, resources: resources, framing: framing) { $0.highlight(item.muscle, focus: item.sub, secondary: item.secondary) }! }
    let views = renderers.map { $0.view(yaw: motion.yaw, pitch: motion.pitch) }, points = renderers[Framing.still.rawValue].facing(yaw: motion.yaw, pitch: motion.pitch)
    var cover = MotionCovers.Cover(shots: [], views: views.map(\.trimmed), uses: [0, 0, 0], fingerprint: renderers[0].fingerprint), cameras: [MotionRenderer] = [], images: [[CGImage]] = []
    // 从贴得最近的开始拍。后面的能拿前面的代替，偏不到半个点、也不用放大多少，就不另拍
    for framing in [Framing.still, .tile, .page] {
        let view = views[framing.rawValue], away = view.distance(aspect)
        if let same = cover.shots.firstIndex(where: { $0.distance < away * 1.25 && drift($0, view, points) < 0.004 }) { cover.uses[framing.rawValue] = same } else {
            cover.uses[framing.rawValue] = cover.shots.count
            cameras.append(renderers[framing.rawValue])
            cover.shots.append(.init(center: view.center, distance: away, depth: points.reduce(0) { $0 + $1.z } / Float(points.count), corner: .zero, extent: .one, width: 1, height: 1))
        }
    }
    for i in cover.shots.indices {
        // 用到这一张的取景，配上各种宽高比，最远要看到哪
        var low = SIMD2<Float>(repeating: 0), high = low
        for framing in Framing.allCases where cover.uses[framing.rawValue] == i {
            for a in aspects {
                let unit = cover.place(framing, CGSize(width: CGFloat(a), height: 1)).rect, size = SIMD2(Float(unit.width), Float(unit.height)), from = -SIMD2(Float(unit.minX), Float(unit.minY)) / size
                low = simd_min(low, from); high = simd_max(high, from + SIMD2(a, 1) / size)
            }
        }
        let reach = min(3, max(abs(low).max(), abs(high).max()) / MotionView.spread), side = Int(height * reach)
        cameras[i].wide = (aspect, reach)
        let wide = looks.map { cameras[i].image(width: side, height: side, time: motion.time(ofKey: motion.cover), yaw: motion.yaw, pitch: motion.pitch, colors: $0)! }
        // 四周空着的裁掉
        func pixel(_ t: Float) -> Int { min(side, max(0, Int((t / (MotionView.spread * reach) + 1) / 2 * Float(side)))) }
        var x = (side, -1), y = (side, -1)
        for image in wide {
            let data = image.dataProvider!.data! as Data
            for row in 0..<side { for column in 0..<side where data[(row * side + column) * 4 + 3] > 2 {
                (x.0, x.1, y.0, y.1) = (min(x.0, column), max(x.1, column), min(y.0, row), max(y.1, row))
            } }
        }
        // 图里的行从上往下数
        let left = max(0, x.0 - 1, pixel(low.x)), right = min(side, x.1 + 2, pixel(high.x)), top = max(0, y.0 - 1, side - pixel(high.y)), bottom = min(side, y.1 + 2, side - pixel(low.y))
        let tangent = 2 * MotionView.spread * reach / Float(side)
        cover.shots[i].corner = SIMD2(Float(left), Float(side - bottom)) * tangent - MotionView.spread * reach
        cover.shots[i].extent = SIMD2(Float(right - left), Float(bottom - top)) * tangent
        (cover.shots[i].width, cover.shots[i].height) = (right - left, bottom - top)
        images.append(wide.map { $0.cropping(to: CGRect(x: left, y: top, width: right - left, height: bottom - top))! })
    }
    return (cover, images)
}

/// 挑 64 种颜色：先把颜色最分散的一堆对半分，分够了再挪几轮
func press(_ image: CGImage) -> Data {
    let width = image.width, height = image.height
    var pixels = [UInt32](repeating: 0, count: width * height)
    CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        .draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    func split(_ p: UInt32) -> SIMD4<Float> { SIMD4(Float(p & 255), Float(p >> 8 & 255), Float(p >> 16 & 255), Float(p >> 24)) }
    var counts: [UInt32: Float] = [:]
    for p in pixels { counts[p, default: 0] += 1 }
    // 透明的单独占一种，边上才干净。顺序固定，每次生成的文件才一样
    let colors = counts.filter { $0.key != 0 }.sorted { $0.key < $1.key }.map { (color: split($0.key), weight: min($0.value, 400)) }
    var piles = [colors]
    func spread(_ pile: [(color: SIMD4<Float>, weight: Float)]) -> (Float, Int) {
        var lo = SIMD4<Float>(repeating: 999), hi = SIMD4<Float>(repeating: -1), weight: Float = 0
        for c in pile { lo = simd_min(lo, c.color); hi = simd_max(hi, c.color); weight += c.weight }
        let axis = (0..<4).max { (hi - lo)[$0] < (hi - lo)[$1] }!
        return ((hi - lo)[axis] * weight.squareRoot(), axis)
    }
    while piles.count < MotionCovers.colorCount - 1 {
        let (i, widest) = piles.enumerated().map { ($0.offset, spread($0.element)) }.max { $0.1.0 < $1.1.0 }!
        guard widest.0 > 0, piles[i].count > 1 else { break }
        let sorted = piles[i].sorted { $0.color[widest.1] < $1.color[widest.1] }, half = sorted.reduce(0) { $0 + $1.weight } / 2
        var sum: Float = 0, k = 0
        while k < sorted.count - 1, sum + sorted[k].weight <= half { sum += sorted[k].weight; k += 1 }
        k = max(1, k)
        piles[i] = Array(sorted[..<k])
        piles.append(Array(sorted[k...]))
    }
    var palette = piles.map { pile in pile.reduce(SIMD4<Float>.zero) { $0 + $1.color * $1.weight } / max(1, pile.reduce(0) { $0 + $1.weight }) }
    func nearest(_ c: SIMD4<Float>) -> Int { palette.indices.min { simd_distance_squared(palette[$0], c) < simd_distance_squared(palette[$1], c) }! }
    for _ in 0..<4 {
        var sums = palette.map { _ in SIMD4<Float>.zero }, weights = palette.map { _ in Float(0) }
        for c in colors { let i = nearest(c.color); sums[i] += c.color * c.weight; weights[i] += c.weight }
        for i in palette.indices where weights[i] > 0 { palette[i] = sums[i] / weights[i] }
    }
    let index = Dictionary(uniqueKeysWithValues: counts.keys.map { ($0, $0 == 0 ? UInt8(0) : UInt8(nearest(split($0)) + 1)) })
    let points = pixels.map { index[$0]! }
    var packed = [UInt8](repeating: 0, count: points.count + 4096)
    packed.removeLast(packed.count - compression_encode_buffer(&packed, packed.count, points, points.count, nil, COMPRESSION_LZFSE))
    let table = [0] + palette.map { c -> UInt32 in
        let c = simd_min(c.rounded(.toNearestOrAwayFromZero), SIMD4(repeating: c.w.rounded()))   // 乘过透明度的颜色不能比透明度大
        return UInt32(c.x) | UInt32(c.y) << 8 | UInt32(c.z) << 16 | UInt32(c.w) << 24
    }
    return (table + Array(repeating: 0, count: MotionCovers.colorCount - table.count)).withUnsafeBytes { Data($0) } + packed
}

let items = ExerciseCatalog.items.compactMap { item in MotionLibrary.motion(for: item.key).map { (item, $0) } }
var made = [(key: String, cover: MotionCovers.Cover, pictures: [[Data]])?](repeating: nil, count: items.count)
let lock = NSLock()
DispatchQueue.concurrentPerform(iterations: items.count) { i in
    let (cover, images) = make(items[i].0, items[i].1), pictures = images.map { $0.map(press) }
    lock.withLock { made[i] = (items[i].0.key, cover, pictures) }
}
let data = MotionCovers.pack(made.map { $0! }, colors: looks)
guard let covers = MotionCovers(data), covers.covers.count == items.count, covers.colors == looks else { fatalError("写出来的文件读不回去") }
try! data.write(to: URL(fileURLWithPath: args[3]))
print("\(args[3])  \(items.count) 个动作，\(covers.covers.values.reduce(0) { $0 + $1.shots.count } * looks.count) 张，\(data.count / 1024) KB")

if args.count > 6 {
    // 每个动作三张：日间、夜间，再加一张夜间按会动的格子取景
    let cell = 150, columns = 18, rows = (items.count * 3 + columns - 1) / columns
    let sheet = CGContext(data: nil, width: columns * cell, height: rows * cell, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for (i, (item, _)) in items.enumerated() {
        for (j, (look, framing)) in [(MotionColors.Look.day, MotionRenderer.Framing.still), (.night, .still), (.night, .tile)].enumerated() {
            let n = i * 3 + j, rect = CGRect(x: n % columns * cell, y: (rows - 1 - n / columns) * cell, width: cell, height: cell)
            sheet.setFillColor(gray: look == .day ? 1 : 0.14, alpha: 1)
            sheet.fill(rect)
            sheet.draw(covers.image(item.key, look, framing, width: cell, height: cell)!, in: rect)
        }
    }
    try! NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[6]))
}
