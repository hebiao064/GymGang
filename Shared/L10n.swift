import Foundation

// 界面文字的中英文切换。源文字就是中文，英文在 Shared/en.lproj 里。
// - 界面文字写成 tr("已同步 \(n) 条")，对应的键是「已同步 %@ 条」。
// - 数据库和内置清单里存的名称一律保持中文原名，显示时用 trName(名称)；存默认名称写 trKey("自由训练")。
// - 改完文字运行 python3 Config/strings.py，会列出没翻译和已经用不到的键。

enum AppLanguage: String, CaseIterable, Identifiable {
    case zh, en
    var id: String { rawValue }
    /// 语言自己的名字，不翻译
    var title: String { self == .zh ? "简体中文" : "English" }
    var locale: Locale { self == .zh ? Self.zhLocale : Self.enLocale }
    private static let zhLocale = Locale(identifier: "zh_CN")
    /// 12 / 24 小时制跟随手机设置
    private static let enLocale: Locale = {
        var c = Locale.Components(identifier: "en_US")
        c.hourCycle = Locale.current.hourCycle
        return Locale(components: c)
    }()

    static let key = "appLanguage"
    /// 没在 App 里选过，跟着手机变
    static let automaticKey = "appLanguageIsAutomatic"
    /// 小组件也要读，所以存在共享空间
    static var defaults: UserDefaults { UserDefaults(suiteName: WidgetSnapshot.appGroup) ?? .standard }

    /// 只在一段代码里换语言，例如导入时要同时认中文和英文的写法
    @TaskLocal static var scoped: AppLanguage?
    nonisolated(unsafe) private static var chosen = saved
    static var current: AppLanguage { scoped ?? chosen }

    static var saved: AppLanguage {
        #if DEBUG
        // 截图和测试用：-appLanguage en
        if let forced = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[key] as? String { return AppLanguage(rawValue: forced) ?? .zh }
        #endif
        return defaults.string(forKey: key).flatMap(AppLanguage.init) ?? initial
    }
    /// 还没存过。App 打开一次就会存下来，所以只有升级以后还没打开过 App 时，小组件和手表会读到这里：
    /// 留下过内容的以前一直是中文，照旧；第一次用的跟着手机
    private static var initial: AppLanguage {
        #if DEBUG
        if isScripted { return .zh }
        #endif
        return ["widgetSnapshot", "watchGlance"].contains { defaults.object(forKey: $0) != nil } ? .zh : phone
    }
    #if DEBUG
    /// 正在跑测试或看演示数据
    static var isScripted: Bool {
        let settings = UserDefaults.standard
        return (settings.bool(forKey: "demo") || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil) && !settings.bool(forKey: "firstRun")
    }
    #endif

    /// 中文的手机显示中文，其他都显示英文
    static func matching(_ languages: [String]) -> AppLanguage { languages.first.map { $0.hasPrefix("zh") || $0.hasPrefix("yue") } == true ? .zh : .en }
    /// 手机的语言。applyToSystem 会改掉这个 App 自己的那份，所以读整台手机的
    private static var phone: AppLanguage {
        matching(UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String] ?? Locale.preferredLanguages)
    }

    /// App 每次打开时调用。没选过的跟着手机；以前的版本没选过就是中文，升级上来的一直是中文
    static func start(isUpgrade: Bool) { start(isUpgrade: isUpgrade, phone: phone, in: defaults) }
    static func start(isUpgrade: Bool, phone: AppLanguage, in defaults: UserDefaults) {
        if defaults.string(forKey: key) == nil {
            defaults.set((isUpgrade ? .zh : phone).rawValue, forKey: key)
            if !isUpgrade { defaults.set(true, forKey: automaticKey) }
        } else if defaults.bool(forKey: automaticKey) { defaults.set(phone.rawValue, forKey: key) }
        reload()
    }

    /// 小组件进程会被系统反复使用，每次刷新前重新读一遍
    static func reload() { chosen = saved }

    static func set(_ language: AppLanguage) {
        defaults.set(language.rawValue, forKey: key)
        defaults.removeObject(forKey: automaticKey)
        chosen = language
        applyToSystem()
    }

    /// 相册、相机等系统界面和权限说明也跟着换，重新打开 App 后生效
    static func applyToSystem() {
        let code = current == .zh ? "zh-Hans" : "en"
        let domain = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
        guard (domain?["AppleLanguages"] as? [String])?.first != code else { return }
        UserDefaults.standard.set([code], forKey: "AppleLanguages")
    }

    // MARK: 英文表

    static let tables = ["Localizable", "Catalog", "Guides"]
    static let english: [String: String] = tables.reduce(into: [:]) { all, name in
        guard let url = Bundle.main.url(forResource: name, withExtension: "strings", subdirectory: nil, localization: "en"),
              let table = NSDictionary(contentsOf: url) as? [String: String] else { return }
        // 同一个词界面和清单里都有时，以界面的为准
        all.merge(table) { old, _ in old }
    }
}

extension AppLanguage {
    /// 内置名称的英文 → 中文原名；几个中文译成同一个英文时不收
    static let originals: [String: String] = {
        guard let url = Bundle.main.url(forResource: "Catalog", withExtension: "strings", subdirectory: nil, localization: "en"),
              let table = NSDictionary(contentsOf: url) as? [String: String] else { return [:] }
        return Dictionary(grouping: table.filter { !$0.key.contains("##") }) { $0.value }.compactMapValues { $0.count == 1 ? $0[0].key : nil }
    }()
}

extension Locale {
    /// 当前界面语言对应的地区格式
    static var app: Locale { AppLanguage.current.locale }
}

/// 只能用字面量构造，这样脚本才能找到所有要翻译的文字
struct TrKey: ExpressibleByStringInterpolation {
    var key: String
    var args: [String] = []

    init(stringLiteral value: String) { key = value }
    init(stringInterpolation: StringInterpolation) { (key, args) = (stringInterpolation.key, stringInterpolation.args) }

    struct StringInterpolation: StringInterpolationProtocol {
        var key = "", args: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) { key.reserveCapacity(literalCapacity + interpolationCount * 2) }
        mutating func appendLiteral(_ literal: String) { key += literal }
        mutating func appendInterpolation(_ value: some CustomStringConvertible) {
            key += "%@"
            args.append(value.description)
        }
    }
}

/// 界面文字。同一个中文在不同地方要译成不同英文时，用 context 区分，键写成「中文##context」。
func tr(_ text: TrKey, _ context: String = "") -> String {
    if AppLanguage.current == .en {
        if let format = AppLanguage.english[context.isEmpty ? text.key : "\(text.key)##\(context)"] ?? AppLanguage.english[text.key] {
            return L10n.fill(format, text.args)
        }
    }
    return text.args.isEmpty ? text.key : L10n.fill(text.key, text.args)
}

/// 内置动作、食物、计划等存成中文的名称。用户自己起的名字查不到，原样显示。
func trName(_ name: String, _ context: String = "") -> String {
    guard AppLanguage.current == .en, !name.isEmpty else { return name }
    if !context.isEmpty, let hit = AppLanguage.english["\(name)##\(context)"] { return hit }
    if let hit = AppLanguage.english[name] { return hit }
    // 「推日（减量）」「推日 副本」「上肢 A」「推日 2」：前面的名称和后缀分开翻译
    for suffix in [trKey("（减量）"), trKey(" 副本")] where name.hasSuffix(suffix) {
        return trName(String(name.dropLast(suffix.count))) + (AppLanguage.english[suffix] ?? suffix)
    }
    if let (base, tail) = splitTail(name), let hit = AppLanguage.english[base] { return hit + tail }
    return name
}

/// 用户在输入框里确认的名称 → 要存的名称。没改动或选的是内置名称时存回中文原名，切换语言后仍能翻译。
func storedName(_ typed: String, original: String = "") -> String {
    if !original.isEmpty, typed == trName(original) { return original }
    return AppLanguage.current == .en ? originalName(typed) : typed
}

/// 英文名称 → 内置的中文原名，查不到原样返回。trName 的反向。
func originalName(_ name: String) -> String {
    if let hit = AppLanguage.originals[name] { return hit }
    for suffix in [trKey("（减量）"), trKey(" 副本")] {
        if let english = AppLanguage.english[suffix], name.hasSuffix(english), case let base = String(name.dropLast(english.count)), case let hit = originalName(base), hit != base { return hit + suffix }
    }
    if let (base, tail) = splitTail(name), let hit = AppLanguage.originals[base] { return hit + tail }
    return name
}

/// 「上肢 A」「推日 2」→（上肢，" A"）
private func splitTail(_ name: String) -> (base: String, tail: String)? {
    guard let space = name.lastIndex(of: " "), case let tail = name[space...], (2...3).contains(tail.count), tail.dropFirst().allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
    return (String(name[..<space]), String(tail))
}

/// 插在句子中间的名称：英文首字母改小写，缩写（BMI）不变
func inline(_ text: String) -> String {
    guard AppLanguage.current == .en, let first = text.first, !(text.dropFirst().first?.isUppercase ?? false) else { return text }
    return first.lowercased() + text.dropFirst()
}

/// 要存进数据库的默认名称：存中文原名，显示时再用 trName 翻译
func trKey(_ name: String) -> String { name }

/// 几点几分：中文 15:05，英文按手机设置显示 3:05 PM 或 15:05
func clockText(_ date: Date) -> String {
    AppLanguage.current == .zh
        ? date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(.app))
        : date.formatted(.dateTime.hour().minute(.twoDigits).locale(.app))
}

/// 星期。weekday 用系统的编号：1 = 周日 … 7 = 周六
enum WeekdayText {
    /// 一 / M
    static func letter(_ weekday: Int) -> String { pick(calendar.veryShortStandaloneWeekdaySymbols, weekday) }
    /// 周一 / Mon
    static func short(_ weekday: Int) -> String { pick(calendar.shortStandaloneWeekdaySymbols, weekday) }
    /// 从 firstWeekday 开始的七个单字
    static func letters(firstWeekday: Int) -> [String] { (0..<7).map { letter($0 + firstWeekday) } }

    private static func pick(_ symbols: [String], _ weekday: Int) -> String { symbols[(weekday + 6) % 7] }
}

/// 月份，1...12
enum MonthText {
    /// 6月 / Jun
    static func short(_ month: Int) -> String { calendar.shortStandaloneMonthSymbols[(month + 11) % 12] }
    /// 六月 / June
    static func long(_ month: Int) -> String { calendar.standaloneMonthSymbols[(month + 11) % 12] }
    /// 2026年6月 / Jun 2026
    static func year(_ year: Int, _ month: Int) -> String { AppLanguage.current == .zh ? "\(year)年\(month)月" : "\(short(month)) \(year)" }
}

private var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.locale = .app
    return c
}

enum L10n {
    /// 英文的大数缩写：12.3K、123K、1.2M
    static func short(_ value: Double) -> String {
        let (scaled, suffix) = abs(value) < 999_500 ? (value / 1e3, "K") : (value / 1e6, "M")
        return scaled.formatted(.number.precision(.fractionLength(0...(abs(scaled) < 99.95 ? 1 : 0))).grouping(.never).locale(.app)) + suffix
    }

    /// 按顺序填 %@，换了语序用 %2$@。{1|set|sets} 按第 1 个参数是不是 1 选单复数。
    static func fill(_ format: String, _ args: [String]) -> String {
        guard format.contains("%") || format.contains("{") else { return format }
        var out = "", next = 0
        var rest = format[...]
        while let c = rest.first {
            if rest.hasPrefix("%@") {
                out += next < args.count ? args[next] : ""
                next += 1
                rest = rest.dropFirst(2)
            } else if c == "%", let end = rest.range(of: "$@"), let n = Int(rest[rest.index(after: rest.startIndex)..<end.lowerBound]) {
                out += args.indices.contains(n - 1) ? args[n - 1] : ""
                rest = rest[end.upperBound...]
            } else if c == "{", let end = rest.firstIndex(of: "}"), case let parts = rest[rest.index(after: rest.startIndex)..<end].split(separator: "|", omittingEmptySubsequences: false),
                      parts.count == 3, let n = Int(parts[0]), args.indices.contains(n - 1) {
                out += args[n - 1].trimmingCharacters(in: .whitespaces) == "1" ? parts[1] : parts[2]
                rest = rest[rest.index(after: end)...]
            } else {
                out.append(c)
                rest = rest.dropFirst()
            }
        }
        return out
    }
}
