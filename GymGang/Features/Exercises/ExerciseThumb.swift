import ImageIO
import SwiftUI

/// 示范的封面图。moves：画好以后就地循环做动作，只给动作库和挑动作的列表用，别处的小图不动
private struct MotionPicture: View {
    let subject: MotionSubject, size: CGSize, moves: Bool
    @Environment(\.self) private var environment
    @State private var drawn: (key: String, image: UIImage)?

    var body: some View {
        // 开了「减弱动态效果」就和以前一样是静图
        let moves = moves && !environment.accessibilityReduceMotion, colors = MotionColors(environment)
        let key = MotionThumbs.key(subject, size: size, scale: environment.displayScale, colors: colors, moves: moves)
        let image = drawn?.key == key ? drawn?.image : MotionThumbs.cached(key)
        Group {
            if moves { MotionTile(subject: subject, cover: image, colors: colors, size: size) } else if let image { Image(uiImage: image).resizable().scaledToFit() } else { Color.clear }
        }
        .task(id: key) {
            guard drawn?.key != key, let image = await MotionThumbs.image(subject, key: key, size: size, scale: environment.displayScale, colors: colors, moves: moves) else { return }
            drawn = (key, image)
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

    /// 导出图片时用：先画好再排版
    static func image(_ subject: MotionSubject?, width: CGFloat, height: CGFloat, environment: EnvironmentValues) async -> UIImage? {
        guard let subject else { return nil }
        let size = CGSize(width: width, height: height), scale = environment.displayScale, colors = MotionColors(environment)
        return await MotionThumbs.image(subject, key: MotionThumbs.key(subject, size: size, scale: scale, colors: colors), size: size, scale: scale, colors: colors)
    }
}

/// 示范封面图。在后台逐张画，滚过去的不画
@MainActor
private enum MotionThumbs {
    /// 一整个动作库约 70 MB；日夜两套都看过时也不会一直涨
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 100 << 20
        return cache
    }()
    private static let queue = DispatchQueue(label: "motion-thumbs", qos: .userInitiated)

    /// 颜色也写进去：换了外观或配色，不会拿到旧颜色的图
    static func key(_ subject: MotionSubject, size: CGSize, scale: CGFloat, colors: MotionColors, moves: Bool = false) -> String {
        "\(subject.key)-\(subject.hashValue)-\(size.width)x\(size.height)-\(scale)-\(colors.hashValue)\(moves ? "-moves" : "")"
    }
    static func cached(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    static func image(_ subject: MotionSubject, key: String, size: CGSize, scale: CGFloat, colors: MotionColors, moves: Bool = false) async -> UIImage? {
        if let hit = cached(key) { return hit }
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let cancelled = CancelFlag()
        let image: CGImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                queue.async {
                    guard !cancelled.isSet, let renderer = subject.renderer(moves ? .tile : .still, isSmall: moves && MotionSubject.isSmall(width)) else { return done.resume(returning: nil) }
                    let m = renderer.motion
                    done.resume(returning: renderer.image(width: width, height: height, time: m.time(ofKey: m.cover), yaw: m.yaw, pitch: m.pitch, colors: colors))
                }
            }
        } onCancel: { cancelled.set() }
        guard let image else { return nil }
        let result = UIImage(cgImage: image, scale: scale, orientation: .up)
        cache.setObject(result, forKey: key as NSString, cost: image.bytesPerRow * image.height)
        return result
    }

    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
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
