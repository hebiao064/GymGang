import SensitiveContentAnalysis
import SwiftUI

/// 别人发的照片可能有裸露内容时先挡住，点一下再看。用苹果的本机检查，照片和结果都不离开手机，也不能拿结果去举报谁。
///
/// 现在没有打开：要付费的开发者账号才能用。打开的步骤：
/// 1. 在开发者网站给 App 打开 Sensitive Content Analysis，在 Config/App.entitlements 里加上
///    com.apple.developer.sensitivecontentanalysis.client，值是只有一项 analysis 的数组。
/// 2. 把 isOn 改成 true，在真机上试。用户没打开系统的「敏感内容警告」或「通信安全」时，系统什么都不查，照片照常显示。
enum PhotoSafety {
    private static let isOn = false

    static func isSensitive(_ image: UIImage) async -> Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "coverPhotos") { return true }
        #endif
        let analyzer = SCSensitivityAnalyzer()
        guard isOn, analyzer.analysisPolicy != .disabled, let image = image.cgImage else { return false }
        return (try? await analyzer.analyzeImage(image).isSensitive) ?? false
    }
}

/// 盖在照片上的一层
struct SensitiveCover: View {
    let show: () -> Void
    var body: some View {
        Button(action: show) {
            Image(systemName: "eye.slash").font(.title3).foregroundStyle(Color.ink2).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.fill).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("可能是敏感内容，点一下查看"))
    }
}
