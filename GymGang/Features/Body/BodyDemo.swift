#if DEBUG
import SwiftData
import UIKit

extension DemoData {
    /// 近 120 天身体数据：男性 178 cm，缓慢减脂
    static func fillBody(_ context: ModelContext) throws {
        // 只注册默认值，不写进用户设置
        if isEnabled { UserDefaults.standard.register(defaults: [Pref.heightCm: 178.0, Pref.birthYear: 1996, Pref.gender: Gender.male.rawValue]) }
        let cal = Calendar.training
        let today = cal.startOfDay(for: Date())
        func add(_ kind: BodyMetricKind, _ value: Double, daysAgo: Int) {
            let date = min(Date(), today.addingTimeInterval(Double(-daysAgo) * 86400 + 7.5 * 3600))
            context.insert(BodyMetric(date: date, kind: kind, value: (value * 10).rounded() / 10))
        }
        for n in stride(from: 119, through: 0, by: -1) {
            let t = Double(119 - n) / 119
            // 固定的起伏，每次截图结果一致
            let noise = sin(Double(n) * 1.7) * 0.35 + sin(Double(n) * 0.6) * 0.25
            if n % 9 != 4 { add(.weight, 78.6 - 4.2 * t + noise, daysAgo: n) }
            if n % 7 == 0 { add(.bodyFat, 20.5 - 3.8 * t + noise * 0.4, daysAgo: n) }
            if n % 15 == 0 {
                add(.waist, 86.5 - 5 * t + noise * 0.5, daysAgo: n)
                add(.chest, 100 + 1.6 * t, daysAgo: n)
                add(.hip, 98.5 - 1.8 * t, daysAgo: n)
                add(.leftArm, 34.6 + 1.1 * t, daysAgo: n)
                add(.rightArm, 35.1 + 1.0 * t, daysAgo: n)
                add(.leftThigh, 56.8 + 0.9 * t, daysAgo: n)
                add(.rightThigh, 57.2 + 0.9 * t, daysAgo: n)
            }
        }
        for (i, start) in [118, 90, 61, 33, 5].enumerated() {
            for d in 0..<(i % 2 == 0 ? 5 : 6) where start - d >= 0 {
                let record = CycleDay(date: today.addingTimeInterval(Double(d - start) * 86400), flow: [2, 3, 3, 2, 1, 1][d])
                if d == 0 { record.symptoms = "痛经,疲劳" }
                context.insert(record)
            }
        }
        for (daysAgo, scale) in [(115, 1.0), (3, 0.9)] {
            for pose in ProgressPhotoPose.allCases {
                if let data = placeholder(pose, scale: scale) {
                    context.insert(ProgressPhoto(date: today.addingTimeInterval(Double(-daysAgo) * 86400), pose: pose.rawValue, imageData: data))
                }
            }
        }
    }

    /// 预览用的示意人形
    private static func placeholder(_ pose: ProgressPhotoPose, scale: Double) -> Data? {
        let size = CGSize(width: 450, height: 600)
        let name = pose == .side ? "figure.walk" : "figure.stand"
        let config = UIImage.SymbolConfiguration(pointSize: 400)
        guard let figure = UIImage(systemName: name, withConfiguration: config)?.withTintColor(.darkGray, renderingMode: .alwaysOriginal) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            (scale < 1 ? UIColor(white: 0.88, alpha: 1) : UIColor(white: 0.8, alpha: 1)).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let height = 520.0, width = height * figure.size.width / figure.size.height * scale
            figure.draw(in: CGRect(x: (size.width - width) / 2, y: 40, width: width, height: height))
        }.jpegData(compressionQuality: 0.8)
    }
}
#endif
