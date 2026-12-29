import ImageIO
import SwiftUI

/// 动作的小缩略图：自定义图片优先，其次是示范的封面姿势，都没有就显示目标肌群
struct ExerciseThumb: View {
    let exercise: Exercise?
    var size: CGFloat = 56
    @Environment(\.self) private var environment
    @State private var drawn: (key: String, image: UIImage)?

    var body: some View {
        let subject = exercise.flatMap { $0.imageData == nil ? MotionSubject($0) : nil }
        Group {
            if let subject {
                let square = CGSize(width: size, height: size), key = MotionThumbs.key(subject, size: square, environment: environment)
                Group {
                    if let image = drawn?.key == key ? drawn?.image : MotionThumbs.cached(key) { Image(uiImage: image).resizable().scaledToFit() } else { Color.clear }
                }
                .task(id: key) {
                    guard drawn?.key != key, let image = await MotionThumbs.image(subject, key: key, size: square, environment: environment) else { return }
                    drawn = (key, image)
                }
            } else if let exercise, let image = ThumbCache.image(for: exercise, size: size, environment: environment) {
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
    @Environment(\.self) private var environment
    @State private var drawn: (key: String, image: UIImage)?

    init(_ subject: MotionSubject?, load: GearLoad? = nil, width: CGFloat, height: CGFloat) { (self.subject, self.load, size) = (subject, load, CGSize(width: width, height: height)) }
    init(_ exercise: Exercise?, load: GearLoad? = nil, width: CGFloat, height: CGFloat) { self.init(exercise.flatMap { MotionSubject($0) }, load: load, width: width, height: height) }

    var body: some View {
        Group {
            if let subject {
                let key = MotionThumbs.key(subject, size: size, environment: environment)
                Group {
                    if let image = drawn?.key == key ? drawn?.image : MotionThumbs.cached(key) { Image(uiImage: image).resizable().scaledToFit() } else { Color.clear }
                }
                .task(id: key) {
                    guard drawn?.key != key, let image = await MotionThumbs.image(subject, key: key, size: size, environment: environment) else { return }
                    drawn = (key, image)
                }
            } else if let load { GearView(load: load, height: size.height * 0.42).frame(maxWidth: size.width * 0.8) }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 导出图片时用：先画好再排版
    static func image(_ subject: MotionSubject?, width: CGFloat, height: CGFloat, environment: EnvironmentValues) async -> UIImage? {
        guard let subject else { return nil }
        let size = CGSize(width: width, height: height)
        return await MotionThumbs.image(subject, key: MotionThumbs.key(subject, size: size, environment: environment), size: size, environment: environment)
    }
}

/// 示范封面图。在后台逐张画，滚过去的不画
@MainActor
private enum MotionThumbs {
    private static let cache = NSCache<NSString, UIImage>()
    private static let queue = DispatchQueue(label: "motion-thumbs", qos: .userInitiated)

    static func key(_ subject: MotionSubject, size: CGSize, environment: EnvironmentValues) -> String {
        "\(subject.key)-\(size.width)x\(size.height)-\(environment.displayScale)-\(environment.colorScheme)\(Sharing.isOn ? "-share" : "")"
    }
    static func cached(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    static func image(_ subject: MotionSubject, key: String, size: CGSize, environment: EnvironmentValues) async -> UIImage? {
        if let hit = cached(key) { return hit }
        let scale = environment.displayScale, colors = MotionColors(environment), width = Int(size.width * scale), height = Int(size.height * scale)
        let cancelled = CancelFlag()
        let image: CGImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                queue.async {
                    guard !cancelled.isSet, let renderer = subject.renderer(still: true) else { return done.resume(returning: nil) }
                    let m = renderer.motion
                    done.resume(returning: renderer.image(width: width, height: height, time: m.time(ofKey: m.cover), yaw: m.yaw, pitch: m.pitch, colors: colors))
                }
            }
        } onCancel: { cancelled.set() }
        guard let image else { return nil }
        let result = UIImage(cgImage: image, scale: scale, orientation: .up)
        cache.setObject(result, forKey: key as NSString)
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
