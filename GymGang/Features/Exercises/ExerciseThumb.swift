import ImageIO
import SwiftUI

/// 示范的封面图，任何时候都不空着：先放打包在 App 里的，这台手机画好了再换上。
/// moves：就地循环做动作
private struct MotionPicture: View {
    let subject: MotionSubject, size: CGSize, moves: Bool
    @Environment(\.self) private var environment
    @State private var drawn: (subject: MotionSubject, key: String, image: UIImage)?

    var body: some View {
        // 开了「减弱动态效果」就和以前一样是静图
        let moves = moves && !environment.accessibilityReduceMotion, colors = MotionColors(environment), scale = environment.displayScale
        let key = MotionThumbs.key(subject, size: size, scale: scale, colors: colors, moves: moves)
        // 系统在后台会清掉缓存，还会把日间、夜间各画一遍；自己留着画好的那张，外观切回来马上就有
        let image = (drawn?.key == key ? drawn?.image : MotionThumbs.cached(key))
            ?? MotionThumbs.cover(subject, size: size, scale: scale, look: colors.look, framing: moves ? .tile : .still)
            ?? (drawn?.subject == subject ? drawn?.image : nil)
        Group {
            if moves { MotionTile(subject: subject, cover: image, colors: colors, size: size) } else if let image { Image(uiImage: image).resizable().scaledToFit() } else { Color.clear }
        }
        .task(id: key) {
            guard drawn?.key != key, let image = await MotionThumbs.image(subject, key: key, size: size, scale: scale, colors: colors, moves: moves) else { return }
            drawn = (subject, key, image)
        }
    }
}

/// 动作的小缩略图：自定义图片优先，其次是示范的封面姿势，都没有就显示目标肌群
struct ExerciseThumb: View {
    let exercise: Exercise?
    var size: CGFloat = 56
    var moves = false
    @Environment(\.self) private var environment

    var body: some View {
        let subject = exercise.flatMap { $0.imageData == nil ? MotionSubject($0) : nil }
        Group {
            if let subject { MotionPicture(subject: subject, size: CGSize(width: size, height: size), moves: moves) } else if let exercise, let image = ThumbCache.image(for: exercise, size: size, environment: environment) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "dumbbell").font(.system(size: size * 0.36)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .background(Color.well)
        .clipShape(.rect(cornerRadius: size * 0.22))
        .accessibilityHidden(true)
    }
}

/// 只有人偶和器械、没有底色的图，放在卡片上。没有示范的动作画器械
struct ExerciseFigure: View {
    let subject: MotionSubject?
    var load: GearLoad?
    let size: CGSize
    private let moves: Bool

    init(_ subject: MotionSubject?, load: GearLoad? = nil, width: CGFloat, height: CGFloat, moves: Bool = false) { (self.subject, self.load, size, self.moves) = (subject, load, CGSize(width: width, height: height), moves) }
    init(_ exercise: Exercise?, load: GearLoad? = nil, width: CGFloat, height: CGFloat) { self.init(exercise.flatMap { MotionSubject($0) }, load: load, width: width, height: height) }

    var body: some View {
        Group {
            if let subject { MotionPicture(subject: subject, size: size, moves: moves) } else if let load { GearView(load: load, height: size.height * 0.42).frame(maxWidth: size.width * 0.8) }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 导出图片时用：先画好再排版。画不出来就用打包的封面，不能一直等
    static func image(_ subject: MotionSubject?, width: CGFloat, height: CGFloat, environment: EnvironmentValues) async -> UIImage? {
        guard let subject else { return nil }
        let size = CGSize(width: width, height: height), scale = environment.displayScale, colors = MotionColors(environment)
        return await MotionThumbs.image(subject, key: MotionThumbs.key(subject, size: size, scale: scale, colors: colors), size: size, scale: scale, colors: colors, keepsTrying: false)
            ?? MotionThumbs.cover(subject, size: size, scale: scale, look: .day, framing: .still)
    }
}

/// 示范封面图。在后台逐张画，滚过去的不画
@MainActor
enum MotionThumbs {
    /// 够放一百张左右。滚远了清掉的，再滚回来先放打包的封面，马上重画。App 退到后台时系统会清空它
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 << 20
        return cache
    }()
    private static let queue = DispatchQueue(label: "motion-thumbs", qos: .userInitiated)

    /// 颜色也写进去：换了外观或配色，不会拿到旧颜色的图
    static func key(_ subject: MotionSubject, size: CGSize, scale: CGFloat, colors: MotionColors, moves: Bool = false) -> String {
        "\(subject.key)-\(subject.hashValue)-\(size.width)x\(size.height)-\(scale)-\(colors.hashValue)\(moves ? "-moves" : "")"
    }
    /// 内存紧张时清掉。屏幕上的图由页面自己拿着，不受影响
    static func trim() { cache.removeAllObjects() }
    static func cached(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    /// 画好才返回；没画成会等机会再画，见 MotionGate。任务取消时返回空
    static func image(_ subject: MotionSubject, key: String, size: CGSize, scale: CGFloat, colors: MotionColors, moves: Bool = false, keepsTrying: Bool = true) async -> UIImage? {
        if let hit = cached(key) { return hit }
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let image: CGImage? = await MotionGate.shared.draw(on: queue, keepsTrying: keepsTrying) {
            guard let renderer = subject.renderer(moves ? .tile : .still, isSmall: moves && MotionSubject.isSmall(width)) else { return nil }
            let m = renderer.motion
            return renderer.image(width: width, height: height, time: m.time(ofKey: m.cover), yaw: m.yaw, pitch: m.pitch, colors: colors, commit: MotionGate.shared.commit)
        }
        // 画好了，打包的那张就用不着了
        if image != nil { cache.removeObject(forKey: coverKey(subject, size, scale, colors.look, moves ? .tile : .still) as NSString) }
        return image.map { keep($0, key, scale) }
    }

    private static func coverKey(_ subject: MotionSubject, _ size: CGSize, _ scale: CGFloat, _ look: MotionColors.Look, _ framing: MotionRenderer.Framing) -> String {
        "cover-\(subject.key)-\(size.width)x\(size.height)-\(scale)-\(look)-\(framing)"
    }
    /// 打包在 App 里的那张，马上就有
    static func cover(_ subject: MotionSubject, size: CGSize, scale: CGFloat, look: MotionColors.Look, framing: MotionRenderer.Framing) -> UIImage? {
        let key = coverKey(subject, size, scale, look, framing)
        return cached(key) ?? MotionCovers.shared?.image(subject.key, look, framing, width: Int(size.width * scale), height: Int(size.height * scale)).map { keep($0, key, scale) }
    }

    private static func keep(_ image: CGImage, _ key: String, _ scale: CGFloat) -> UIImage {
        let result = UIImage(cgImage: image, scale: scale, orientation: .up)
        cache.setObject(result, forKey: key as NSString, cost: image.bytesPerRow * image.height)
        return result
    }
}

/// 目标肌群相同的动作共用一张图，整个动作库只需要画几十张
@MainActor
private enum ThumbCache {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(for exercise: Exercise, size: CGFloat, environment: EnvironmentValues) -> UIImage? {
        if let data = exercise.imageData {
            return cached("\(exercise.id)-\(data.count)-\(data.hashValue)-\(size)") { ExerciseImage.thumbnail(data, maxPixel: size * environment.displayScale * 1.5) }
                ?? muscleImage(for: exercise, size: size, environment: environment)
        }
        return muscleImage(for: exercise, size: size, environment: environment)
    }

    private static func muscleImage(for exercise: Exercise, size: CGFloat, environment: EnvironmentValues) -> UIImage? {
        cached("\(exercise.muscleRaw)-\(exercise.subMuscleRaw)-\(exercise.secondaryRaw)-\(size)-\(environment.colorScheme)") {
            let shading = MuscleShading(exercise: exercise)
            let (side, crop) = BodyFigure.closeUp(exercise.muscle, exercise.subMuscle)
            let format = UIGraphicsImageRendererFormat()
            format.scale = environment.displayScale
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image {
                BodyFigure.draw(side, in: CGRect(x: 0, y: 0, width: size, height: size), crop: crop, colors: BodyFigure.Colors(environment), shading: shading, cg: $0.cgContext)
            }
        }
    }

    private static func cached(_ key: String, make: () -> UIImage?) -> UIImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard let image = make() else { return nil }
        cache.setObject(image, forKey: key as NSString)
        return image
    }
}

enum ExerciseImage {
    /// 缩小到适合存储的尺寸。原图可能有几十 MB，用 ImageIO 直接解码小图，不把原图读进内存。
    static func compressed(_ data: Data, maxPixel: CGFloat = 1000) -> Data? {
        guard let image = thumbnail(data, maxPixel: maxPixel) else { return nil }
        // 透明背景铺成白色，否则存成 JPEG 会变黑
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).jpegData(withCompressionQuality: 0.8) {
            UIColor.white.setFill()
            $0.fill(CGRect(origin: .zero, size: image.size))
            image.draw(at: .zero)
        }
    }

    static func thumbnail(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
