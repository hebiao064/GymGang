import Foundation
import StoreKit

/// 大陆和海外是同一个 App，按 App Store 的地区决定哪些功能能用。所有按地区的判断都写在这里。
/// 只看商店地区，不看语言，也不看手机的地区设置。取不到就按海外；取到过的记着，下次打开时马上能用。
enum StoreRegion {
    /// 三位的国家代码，如 USA、CHN。测试时可以用启动参数 -storeRegion CHN 指定
    static let key = "storeRegion"
    private static var isMainland: Bool { UserDefaults.standard.string(forKey: key) == "CHN" }

    static var allowsGoogle: Bool { !isMainland }
    /// 由 Claude 或 GPT 听懂。不能用的地区只是停用，选过的和填过的 key 都留着，换回来接着用
    static var allowsCloudVoice: Bool { !isMainland }
    /// 朋友圈、朋友和朋友的模板。现在哪里都开着，界面还没有按它隐藏
    static var allowsMoments: Bool { true }

    /// 一直听着，换了商店地区马上生效
    static func follow() async {
        // 自己电脑上装的不经过 App Store，什么都不少
        #if !LOCAL_BUILD
        if let now = await Storefront.current { save(now) }
        for await new in Storefront.updates { save(new) }
        #endif
    }
    private static func save(_ storefront: Storefront) {
        guard UserDefaults.standard.string(forKey: key) != storefront.countryCode else { return }
        UserDefaults.standard.set(storefront.countryCode, forKey: key)
    }
}
