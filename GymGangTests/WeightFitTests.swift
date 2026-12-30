import SwiftData
import SwiftUI
import XCTest
@testable import GymGang

/// 动作名再长、字再大，重量也要整个看得到：不变成「5…」
@MainActor
final class WeightFitTests: XCTestCase {
    private var window: UIWindow!
    private var before: (language: AppLanguage, unit: String?)!
    private var container: ModelContainer!

    override func setUp() async throws {
        before = (AppLanguage.current, UserDefaults.standard.string(forKey: Pref.unit))
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true))
        try Seed.run(container.mainContext)
    }
    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        FinishFlow.shared.draft = nil
        AppLanguage.set(before.language)
        UserDefaults.standard.set(before.unit, forKey: Pref.unit)
    }

    /// 上次轻、这次重，每个动作都破纪录：右边的重量和下面的纪录都在
    private func workout() throws -> Workout {
        AppLanguage.set(.en)
        let context = container.mainContext, exercises = try context.exercisesByKey()
        // 名字最长的几个、最短的一个，再加自重、辅助、计时和有氧
        let long = PlanMath.catalog.values.filter { $0.mode == .weightReps }.sorted { trName($0.name).count > trName($1.name).count }.prefix(3).map(\.key)
        var last: Workout!
        for (days, kg) in [(7.0, 60.0), (0, 102.5)] {
            let workout = Workout(name: "推日", startedAt: Date().addingTimeInterval(-days * 86400 - 4000))
            context.insert(workout)
            for key in ["incline_db_bench"] + long + ["squat", "pull_up", "assisted_pull_up", "plank", "treadmill_run"] {
                let entry = WorkoutService.add(try XCTUnwrap(exercises[key], key), to: workout, sets: 3, in: context)
                for set in entry.sortedSets {
                    (set.weightKg, set.reps, set.isCompleted, set.completedAt) = (entry.mode == .cardio ? 0 : kg, 12, true, workout.startedAt)
                    if entry.mode == .duration { set.durationSeconds = 3725 + Int(kg) }
                    if entry.mode == .cardio { (set.durationSeconds, set.distanceMeters) = (3725 + Int(kg), 10_250 + kg) }
                }
            }
            workout.endedAt = workout.startedAt.addingTimeInterval(3900)
            last = workout
        }
        try context.save()
        return last
    }

    /// 画出来，数一数有几段字被截断。本来就只写一行的名字，用 allowing 写明有几个
    private func check<V: View>(_ name: String, _ view: @autoclosure () -> V, height: CGFloat = 2600, allowing: Int = 0, after: Duration = .milliseconds(350), then: ((UIView) -> Bool)? = nil) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (language, unit) in [(AppLanguage.en, WeightUnit.lb), (.zh, .kg)] {
            AppLanguage.set(language)
            UserDefaults.standard.set(unit.rawValue, forKey: Pref.unit)
            for (width, size) in [(393.0, DynamicTypeSize.large), (375, .large), (320, .large), (375, .xxxLarge), (375, .accessibility5)] {
                var cut: [CGRect] = []
                let page = view().environment(\.dynamicTypeSize, size).modelContainer(container)
                    .overlayPreferenceValue(Text.LayoutKey.self) { texts in
                        GeometryReader { geo in
                            let found = texts.filter(\.layout.isTruncated).map { text in
                                text.layout.reduce(CGRect.null) { $0.union($1.typographicBounds.rect) }.offsetBy(dx: geo[text.origin].x, dy: geo[text.origin].y)
                            }
                            Color.clear.onChange(of: found, initial: true) { cut = found }
                        }
                        .allowsHitTesting(false)
                    }
                let controller = UIHostingController(rootView: page)
                window?.isHidden = true
                window = UIWindow(windowScene: scene)
                window.frame = CGRect(x: 0, y: 0, width: width, height: height)
                window.rootViewController = controller
                window.isHidden = false
                window.layoutIfNeeded()
                try await Task.sleep(for: after)
                if let then {
                    // 电脑忙的时候，页面要多等一会儿才排出来
                    var isDone = then(controller.view)
                    for _ in 0..<40 where !isDone {
                        try await Task.sleep(for: .milliseconds(100))
                        isDone = then(controller.view)
                    }
                    XCTAssertTrue(isDone, "\(name)：没找到分段")
                    try await Task.sleep(for: after)
                }
                window.layoutIfNeeded()
                let title = "\(name)-\(language.rawValue)-\(Int(width))-\(size)"
                let image = UIGraphicsImageRenderer(bounds: window.bounds, format: { $0.scale = 1.5; return $0 }(UIGraphicsImageRendererFormat())).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                let shot = XCTAttachment(image: image)
                shot.name = title
                shot.lifetime = ProcessInfo.processInfo.environment["KEEP_SHOTS"] == nil ? .deleteOnSuccess : .keepAlways
                add(shot)
                XCTAssertLessThanOrEqual(cut.count, allowing, "\(title)：被截断的在 \(cut.map { "(\(Int($0.minX)), \(Int($0.minY)), 宽 \(Int($0.width)))" })")
            }
        }
    }

    func testFinishPage() async throws {
        let workout = try workout()
        // 不播练完那一刻的动画
        _ = Celebration.isDue(workout)
        try await check("练完", WorkoutSummaryView(workout: workout) {})
    }

    func testPastWorkout() async throws {
        let workout = try workout()
        try await check("训练详情", NavigationStack { WorkoutDetailView(workout: workout) }.environment(Session()))
    }

    func testHistoryRows() async throws {
        let key = "incline_db_bench"
        func name() -> String { trName(PlanMath.catalog[key]?.name ?? "") }
        func session() -> HistorySession {
            HistorySession(name: name(), start: Date(), duration: 5400, lifts: [HistoryLift(key: key, name: name(), sets: Array(repeating: HistorySet(weightKg: 1102.5, loadKg: 1102.5, reps: 12), count: 8))])
        }
        // 练了哪些动作只写一行，可以截
        try await check("记录", ScrollView { VStack(spacing: 20) {
            HistoryRow(session: session(), showsDate: true)
            HistoryRankRow(rank: 1, name: name(), value: "123,456 kg", fraction: 0.7)
            PlainRow(title: name(), detail: tr("\(tr("估算 1RM \("102.5") \("kg")"))，比上月多 \("2.5")")) { Color.gray.frame(width: 44, height: 44) }
        }.padding(16) }, height: 1000, allowing: 1)
    }

    func testMomentDetail() async throws {
        var card = MomentCard(try workout(), until: Date())
        card.isPounds = true
        try await check("朋友圈详情", ScrollView { VStack { MomentCardView(card: card, isDetail: true); MomentDetail(card: card) { _ in } }.padding(16) })
    }

    func testExercisePage() async throws {
        let workout = try workout(), exercise = try XCTUnwrap(workout.sortedEntries[0].exercise)
        func pick(_ tab: Int) -> (UIView) -> Bool {
            { root in
                func find(_ view: UIView) -> UISegmentedControl? { (view as? UISegmentedControl) ?? view.subviews.lazy.compactMap(find).first }
                guard let control = find(root) else { return false }
                control.selectedSegmentIndex = tab
                control.sendActions(for: .valueChanged)
                return true
            }
        }
        // 历史里日期旁边的训练名只写一行，可以截，两次训练各一个
        for (name, tab) in [("动作历史", 1), ("动作图表", 2)] { try await check(name, NavigationStack { ExerciseDetailView(exercise: exercise) }, height: 2000, allowing: tab == 1 ? 2 : 0, then: pick(tab)) }
    }
}
