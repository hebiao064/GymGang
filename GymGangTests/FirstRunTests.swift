import SwiftData
import XCTest
@testable import GymGang

/// 第一次打开跟着手机；已经在用的人升级后，语言、单位和记录一点不变
final class FirstRunTests: XCTestCase {
    private let suite = "first-run-test"
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }
    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        AppLanguage.reload()
    }

    private func open(isUpgrade: Bool, phone: AppLanguage = .en, usesPounds: Bool = true) {
        AppLanguage.start(isUpgrade: isUpgrade, phone: phone, in: defaults)
        FirstRun.setUnit(isUpgrade: isUpgrade, usesPounds: usesPounds, in: defaults)
    }
    private var language: String? { defaults.string(forKey: AppLanguage.key) }
    private var unit: String? { defaults.string(forKey: Pref.unit) }

    // MARK: 已经在用的人

    /// 从没选过的人看到的一直是中文和公斤，手机是英文、在美国也不变
    func testUpgradingChangesNothing() {
        for phone in AppLanguage.allCases {
            defaults.removePersistentDomain(forName: suite)
            open(isUpgrade: true, phone: phone)
            XCTAssertEqual([language, unit], ["zh", "kg"])
            // 第二次打开时数据库当然在，之后手机换语言也一样
            open(isUpgrade: true, phone: .en)
            XCTAssertEqual([language, unit], ["zh", "kg"])
            XCTAssertFalse(FirstRun.isGuessed(Pref.unit, in: defaults), "以前就是这样用的，不算猜的，照常同步")
        }
    }

    func testUpgradingKeepsWhatWasChosen() {
        for (chosen, weight) in [("en", "lb"), ("en", "kg"), ("zh", "lb"), ("zh", "jin")] {
            defaults.removePersistentDomain(forName: suite)
            defaults.set(chosen, forKey: AppLanguage.key)
            defaults.set(weight, forKey: Pref.unit)
            for phone in AppLanguage.allCases { open(isUpgrade: true, phone: phone, usesPounds: weight != "lb") }
            XCTAssertEqual([language, unit], [chosen, weight])
        }
    }

    /// 单位只管显示，记录里的重量不动
    @MainActor
    func testRecordsStayInKilograms() throws {
        let container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true)), context = container.mainContext
        try Seed.run(context)
        let workout = Workout(name: "推日", startedAt: Date().addingTimeInterval(-3600))
        context.insert(workout)
        let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()["bench_press"]), to: workout, sets: 3, in: context)
        for (i, set) in entry.sortedSets.enumerated() { (set.weightKg, set.reps, set.isCompleted) = (60 + 2.5 * Double(i), 8, true) }
        workout.endedAt = Date()
        try context.save()
        for isUpgrade in [true, false] {
            defaults.removePersistentDomain(forName: suite)
            open(isUpgrade: isUpgrade)
        }
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<Workout>()).first?.sortedEntries.first?.sortedSets.map(\.weightKg), [60, 62.5, 65])
    }

    // MARK: 第一次用的人

    func testNewPhoneIsFollowed() {
        open(isUpgrade: false, phone: .en, usesPounds: true)
        XCTAssertEqual([language, unit], ["en", "lb"])
        // 没在 App 里选过，手机换了语言就跟着换；单位记下来就不变了，不然出国时训练到一半会变
        open(isUpgrade: true, phone: .zh, usesPounds: false)
        XCTAssertEqual([language, unit], ["zh", "lb"])
        defaults.removePersistentDomain(forName: suite)
        open(isUpgrade: false, phone: .zh, usesPounds: false)
        XCTAssertEqual([language, unit], ["zh", "kg"])
    }

    func testLanguagesOfThePhone() {
        for zh in [["zh-Hans-CN", "en-US"], ["zh-Hant-TW"], ["zh-Hans-US"], ["yue-Hant-HK"]] { XCTAssertEqual(AppLanguage.matching(zh), .zh, "\(zh)") }
        for en in [["en-US", "zh-Hans-CN"], ["ja-JP", "zh-Hans"], ["es-MX"], []] { XCTAssertEqual(AppLanguage.matching(en), .en, "\(en)") }
    }

    func testChoosingALanguageStopsFollowing() {
        let shared = AppLanguage.defaults, before = [AppLanguage.key, AppLanguage.automaticKey].map { ($0, shared.object(forKey: $0)) }, current = AppLanguage.current
        defer {
            AppLanguage.set(current)
            for (key, value) in before { shared.set(value, forKey: key) }
        }
        shared.removeObject(forKey: AppLanguage.key)
        AppLanguage.start(isUpgrade: false, phone: .en, in: shared)
        XCTAssertTrue(shared.bool(forKey: AppLanguage.automaticKey))
        AppLanguage.set(.zh)
        AppLanguage.start(isUpgrade: true, phone: .en, in: shared)
        XCTAssertEqual(shared.string(forKey: AppLanguage.key), "zh")
    }

    // MARK: 猜的单位

    /// 另一台一直用公斤的手机
    private func kilograms(_ work: (UserDefaults) throws -> Void) throws {
        let old = try XCTUnwrap(UserDefaults(suiteName: suite + "-old"))
        defer { old.removePersistentDomain(forName: suite + "-old") }
        old.set("kg", forKey: Pref.unit)
        try work(old)
    }

    /// 新手机猜了磅，账号或备份里一直用公斤：听带来的，也不能把猜的传上去
    func testGuessedUnitGivesWay() throws {
        try kilograms { old in
            open(isUpgrade: false)
            XCTAssertEqual(unit, "lb")
            XCTAssertNil(SyncPreferences.export(optional: [], from: defaults)[Pref.unit])
            SyncPreferences.apply(SyncPreferences.export(optional: [], from: old), to: defaults)
            XCTAssertEqual(unit, "kg")
            XCTAssertNotNil(SyncPreferences.export(optional: [], from: defaults)[Pref.unit])

            defaults.removePersistentDomain(forName: suite)
            open(isUpgrade: false)
            BackupPreferences.restore(BackupPreferences.export(old), overwrite: false, to: defaults)
            XCTAssertEqual(unit, "kg", "合并备份时不覆盖自己选的，但猜的不算")
            XCTAssertFalse(FirstRun.isGuessed(Pref.unit, in: defaults))
        }
    }

    /// 自己选过就和以前一样：会同步，合并备份时不被盖掉
    func testChosenUnitIsKept() throws {
        try kilograms { old in
            open(isUpgrade: false)
            FirstRun.unitIsKnown(in: defaults)
            XCTAssertNotNil(SyncPreferences.export(optional: [], from: defaults)[Pref.unit])
            BackupPreferences.restore(BackupPreferences.export(old), overwrite: false, to: defaults)
            XCTAssertEqual(unit, "lb")
        }
    }
}

/// 按 App Store 地区决定能用什么
final class StoreRegionTests: XCTestCase {
    private var saved: [String: Any?] = [:]
    override func setUp() { for key in [StoreRegion.key, Pref.voiceProvider, Pref.voiceConsent + "claude"] { saved[key] = UserDefaults.standard.object(forKey: key); UserDefaults.standard.removeObject(forKey: key) } }
    override func tearDown() { for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) } }

    /// 取不到地区、大陆以外的地区（包括港澳台）都和以前一样
    func testEverywhereElseHasEverything() {
        for region in [nil, "", "USA", "HKG", "MAC", "TWN", "SGP"] {
            UserDefaults.standard.set(region, forKey: StoreRegion.key)
            XCTAssertTrue(StoreRegion.allowsGoogle && StoreRegion.allowsCloudVoice && StoreRegion.allowsMoments, region ?? "取不到")
            XCTAssertEqual(VoiceProvider.allowed, VoiceProvider.allCases)
        }
    }

    /// 大陆区停用 Google、Claude 和 GPT，选过的和同意过的都留着，换回来接着用
    func testMainlandPausesButKeepsChoices() {
        VoiceProvider.current = .claude
        VoiceProvider.claude.hasConsent = true
        UserDefaults.standard.set("CHN", forKey: StoreRegion.key)
        XCTAssertFalse(StoreRegion.allowsGoogle || AccountConfig.allowsGoogle || StoreRegion.allowsCloudVoice)
        XCTAssertTrue(StoreRegion.allowsMoments, "朋友圈的总开关先都开着")
        XCTAssertEqual(VoiceProvider.allowed, [.onDevice])
        XCTAssertEqual(VoiceProvider.current, .onDevice)
        XCTAssertEqual(UserDefaults.standard.string(forKey: Pref.voiceProvider), "claude")
        UserDefaults.standard.set("USA", forKey: StoreRegion.key)
        XCTAssertEqual(VoiceProvider.current, .claude)
        XCTAssertTrue(VoiceProvider.claude.hasConsent)
    }
}

/// 服务器说有不能发的词时，要告诉用户是哪一类
final class BlockedWordsTests: XCTestCase {
    func testEachReasonHasItsOwnWords() {
        let kinds = ["sexual", "hate", "threat", "illegal", "abuse", "ads"].map { AccountError(code: "blocked_words.\($0)") }
        XCTAssertEqual(Set(kinds.compactMap(\.errorDescription)).count, 6)
        // 旧服务器没有原因，新服务器以后可能加新的原因
        let plain = ["blocked_words", "blocked_words.other", "blocked_words.somethingNew"].map { AccountError(code: $0) }
        XCTAssertEqual(Set(plain.compactMap(\.errorDescription)), ["里面有不能发的词，改一改再发。"])
        XCTAssertTrue((kinds + plain).allSatisfy(\.isBlockedWords))
        XCTAssertFalse(AccountError(code: "offline").isBlockedWords)
    }
}
