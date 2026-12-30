import Foundation

/// 第一次打开时，语言和重量单位跟着手机来。以前的版本没选过就是中文和公斤，升级上来的要一直是这样，所以替他们记下来。
/// 记录里的重量一律存公斤，这里只管显示。
enum FirstRun {
    /// 单位是按手机的地区猜的，用户还没选过。猜的不同步出去，有同步或备份带来的就听它们的：别的手机上可能一直用着公斤
    static let guessedUnit = "unitIsGuessed"

    /// 要在打开数据库之前调用：有没有数据库就是有没有用过
    static func prepare() {
        #if DEBUG
        // 测试和截图一直按中文、公斤来，要看第一次打开的样子就加 -firstRun YES
        if AppLanguage.isScripted { return }
        #endif
        let isUpgrade = FileManager.default.fileExists(atPath: URL.applicationSupportDirectory.appending(path: "default.store").path)
        AppLanguage.start(isUpgrade: isUpgrade)
        setUnit(isUpgrade: isUpgrade, usesPounds: Locale.current.measurementSystem == .us)
    }

    static func setUnit(isUpgrade: Bool, usesPounds: Bool, in defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: Pref.unit) == nil else { return }
        defaults.set((usesPounds && !isUpgrade ? WeightUnit.lb : .kg).rawValue, forKey: Pref.unit)
        if !isUpgrade { defaults.set(true, forKey: guessedUnit) }
    }
    static func isGuessed(_ key: String, in defaults: UserDefaults) -> Bool { key == Pref.unit && defaults.bool(forKey: guessedUnit) }
    /// 用户选了，或者从别处带来了
    static func unitIsKnown(in defaults: UserDefaults = .standard) { defaults.removeObject(forKey: guessedUnit) }
}
