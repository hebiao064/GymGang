import Compression
import CoreGraphics
import Foundation
import simd

/// 从固定的角度看过去：画面中心在哪，镜头退多远才刚好装得下
struct MotionView: Equatable {
    /// 镜头竖着张开 22 度，一半的正切
    static let spread = tan(Float(11).rad)
    var center: SIMD2<Float>
    /// 竖着装得下要退多远
    var tall: Float
    /// 横着：每个点要退到 x + y / 宽高比
    var wide: [SIMD2<Float>]

    /// points 已经转到镜头的方向，z 朝着镜头
    init(_ points: [V3]) {
        var lo = V3(repeating: .infinity), hi = V3(repeating: -.infinity)
        for p in points { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        let c = (lo + hi) / 2
        center = SIMD2(c.x, c.y)
        tall = points.reduce(1) { max($0, $1.z + abs($1.y - c.y) / Self.spread) }
        wide = points.map { SIMD2($0.z, abs($0.x - c.x) / Self.spread) }
    }
    init(center: SIMD2<Float>, tall: Float, wide: [SIMD2<Float>]) { (self.center, self.tall, self.wide) = (center, tall, wide) }

    func distance(_ aspect: Float) -> Float { wide.reduce(tall) { max($0, $1.x + $1.y / aspect) } * 1.05 }

    /// 上千个点里，各种宽高比下真正顶到边的只有几个，只留它们
    var trimmed: MotionView {
        var kept: [SIMD2<Float>] = []
        for i in 0...60 {
            let flat = 0.3 + Float(i) * 0.04   // 宽高比的倒数
            if let edge = wide.max(by: { $0.x + $0.y * flat < $1.x + $1.y * flat }), !kept.contains(edge) { kept.append(edge) }
        }
        return MotionView(center: center, tall: tall, wide: kept)
    }
}

/// 打包在 App 里的封面图：每个内置动作日间、夜间各一张，画面还没画好时先放它。
/// 由 Tools/Motion/covers.sh 生成。改了动作、器械、身体模型、机位或配色都要重新生成，忘了的话 CoverTests 会报错。
/// 记着每张是从哪拍的，按要的取景和大小缩放、挪动；三种取景差得多的才各拍一张。
/// 64 种颜色，解开一张不到一毫秒，可以在主线程上用
struct MotionCovers: @unchecked Sendable {
    struct Cover: Equatable {
        var shots: [Shot]
        /// 三种取景，顺序同 MotionRenderer.Framing.allCases；各用第几张
        var views: [MotionView], uses: [Int]
        /// 生成时的姿势、器械和肌肉，见 MotionRenderer.fingerprint
        var fingerprint: SIMD4<Float>

        /// 要一张 size 大的图时，用哪张、放在哪。原点在左下
        func place(_ framing: MotionRenderer.Framing, _ size: CGSize) -> (shot: Shot, rect: CGRect) {
            let shot = shots[uses[framing.rawValue]]
            return (shot, shot.place(views[framing.rawValue], size))
        }
    }
    struct Shot: Equatable {
        /// 拍的时候镜头对着哪、离多远；身体大约在多深的地方
        var center: SIMD2<Float>, distance: Float, depth: Float
        /// 图的左下角和宽高，按镜头的正切
        var corner: SIMD2<Float>, extent: SIMD2<Float>
        var width: Int, height: Int
        /// 日间、夜间的图在文件里的位置
        var files: [Range<Int>] = []

        /// 按这个取景该放在哪
        func place(_ view: MotionView, _ size: CGSize) -> CGRect {
            let aspect = Float(size.width / size.height), away = view.distance(aspect) - depth
            let half = SIMD2(MotionView.spread * aspect, MotionView.spread), pixels = SIMD2(Float(size.width), Float(size.height)) / 2
            let low = ((corner * (distance - depth) + center - view.center) / away / half + 1) * pixels, area = extent * (distance - depth) / away / half * pixels
            return CGRect(x: CGFloat(low.x), y: CGFloat(low.y), width: CGFloat(area.x), height: CGFloat(area.y))
        }
    }

    let covers: [String: Cover]
    /// 画的时候用的颜色，日间、夜间
    let colors: [MotionColors]
    private let data: Data
    static let colorCount = 64
    static let looks: [MotionColors.Look] = [.day, .night]

    static let shared: MotionCovers? = Bundle.main.url(forResource: "covers", withExtension: "pack").flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) }.flatMap(MotionCovers.init)

    // MARK: 取图

    /// 和现画的一样大、一样取景的封面。没有这个动作时为空
    func image(_ key: String, _ look: MotionColors.Look, _ framing: MotionRenderer.Framing, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, let (shot, rect) = covers[key]?.place(framing, CGSize(width: width, height: height)), let picture = picture(shot, look),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: Self.space, bitmapInfo: Self.layout) else { return nil }
        context.interpolationQuality = .high
        context.draw(picture, in: rect)
        return context.makeImage()
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let layout = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    private func picture(_ shot: Shot, _ look: MotionColors.Look) -> CGImage? {
        guard let i = Self.looks.firstIndex(of: look), shot.files.indices.contains(i) else { return nil }
        let count = shot.width * shot.height, bytes = Self.colorCount * 4
        let pixels: Data? = data.withUnsafeBytes { raw in
            let file = UnsafeRawBufferPointer(rebasing: raw[shot.files[i]])
            guard file.count > bytes else { return nil }
            return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: count) { index in
                guard compression_decode_buffer(index.baseAddress!, count, file.baseAddress! + bytes, file.count - bytes, nil, COMPRESSION_LZFSE) == count else { return nil }
                var pixels = Data(count: count * 4)
                pixels.withUnsafeMutableBytes { out in
                    let out = out.bindMemory(to: UInt32.self)
                    for j in 0..<count { out[j] = file.loadUnaligned(fromByteOffset: min(Int(index[j]), Self.colorCount - 1) * 4, as: UInt32.self) }
                }
                return pixels
            }
        }
        return pixels.flatMap { CGDataProvider(data: $0 as CFData) }.flatMap {
            CGImage(width: shot.width, height: shot.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: shot.width * 4, space: Self.space, bitmapInfo: CGBitmapInfo(rawValue: Self.layout), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    // MARK: 文件
    // 开头是标记和目录的长度，然后是目录（全是四个字节一个的数），最后是一张张图：64 种颜色（BGRA，已经乘过透明度），接着压缩过的每个点用第几种

    private static let mark: UInt32 = 0x31564347   // GCV1

    init?(_ data: Data) {
        guard data.count > 8, data.withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }) == Self.mark else { return nil }
        let start = 8 + Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
        guard start <= data.count else { return nil }
        var words: [UInt32] = [], at = 0
        data.withUnsafeBytes { raw in words = stride(from: 8, to: start - 3, by: 4).map { raw.loadUnaligned(fromByteOffset: $0, as: UInt32.self) } }
        func count() -> Int {
            defer { at += 1 }
            return at < words.count ? Int(words[at]) : 0
        }
        func number() -> Float { Float(bitPattern: UInt32(count())) }
        func pair() -> SIMD2<Float> { SIMD2(number(), number()) }
        func four() -> SIMD4<Float> { SIMD4(number(), number(), number(), number()) }

        var covers: [String: Cover] = [:], position = start
        colors = Self.looks.map { look in
            var c = MotionColors(accent: four(), look: look)
            (c.skin, c.shorts, c.shadow, c.rim) = (four(), four(), four(), number())
            c.tints = (0..<count()).map { _ in four() }
            return c
        }
        for _ in 0..<count() {
            let letters = (0..<count()).map { _ in UInt8(truncatingIfNeeded: count()) }
            let shots = (0..<count()).map { _ in
                var shot = Shot(center: pair(), distance: number(), depth: number(), corner: pair(), extent: pair(), width: count(), height: count())
                for _ in Self.looks {
                    let length = count()
                    shot.files.append(position..<position + length)
                    position += length
                }
                return shot
            }
            let views = MotionRenderer.Framing.allCases.map { _ in MotionView(center: pair(), tall: number(), wide: (0..<count()).map { _ in pair() }) }, uses = views.map { _ in count() }
            guard uses.allSatisfy(shots.indices.contains) else { return nil }
            covers[String(decoding: letters, as: UTF8.self)] = Cover(shots: shots, views: views, uses: uses, fingerprint: four())
        }
        guard at == words.count, position == data.count else { return nil }
        (self.data, self.covers) = (data, covers)
    }

    /// pictures 是每次拍的日间、夜间两张，已经压好
    static func pack(_ all: [(key: String, cover: Cover, pictures: [[Data]])], colors: [MotionColors]) -> Data {
        var words: [UInt32] = [], body = Data()
        func add(_ n: Int) { words.append(UInt32(n)) }
        func add(_ v: Float) { words.append(v.bitPattern) }
        func add(_ v: SIMD2<Float>) { add(v.x); add(v.y) }
        func add(_ v: SIMD4<Float>) { for i in 0..<4 { add(v[i]) } }
        for c in colors {
            [c.accent, c.skin, c.shorts, c.shadow].forEach(add)
            add(c.rim); add(c.tints.count)
            c.tints.forEach(add)
        }
        add(all.count)
        for (key, cover, pictures) in all {
            add(key.utf8.count)
            key.utf8.forEach { add(Int($0)) }
            add(cover.shots.count)
            for (shot, pictures) in zip(cover.shots, pictures) {
                add(shot.center); add(shot.distance); add(shot.depth); add(shot.corner); add(shot.extent); add(shot.width); add(shot.height)
                for picture in pictures { add(picture.count); body += picture }
            }
            for view in cover.views {
                add(view.center); add(view.tall); add(view.wide.count)
                view.wide.forEach(add)
            }
            cover.uses.forEach(add)
            add(cover.fingerprint)
        }
        return ([mark, UInt32(words.count * 4)] + words).withUnsafeBytes { Data($0) } + body
    }
}
