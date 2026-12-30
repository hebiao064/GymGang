import SwiftData
import SwiftUI
import XCTest
@testable import GymGang

/// 休息时说话，面板从底下升起来：「接下来」整块让到它上面，放不下就先收起来，不露出半行字
@MainActor
final class RestPageTests: XCTestCase {
    private var window: UIWindow!
    private var before: AppLanguage!

    override func setUp() async throws { before = .current }
    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        AppLanguage.set(before)
    }

    func testMakesRoomForVoicePanel() async throws {
        let container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true))
        let context = container.mainContext
        try Seed.run(context)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        // 普通、最大、矮的和窄的屏幕上，标题和底下按钮中间剩下的地方
        let sizes = [CGSize(width: 362, height: 574), CGSize(width: 400, height: 656), CGSize(width: 335, height: 524), CGSize(width: 335, height: 440), CGSize(width: 280, height: 400)]
        for language in [AppLanguage.zh, .en] {
            AppLanguage.set(language)
            let workout = Workout(name: "推日", startedAt: Date().addingTimeInterval(-900))
            context.insert(workout)
            let exercise = try XCTUnwrap(context.exercisesByKey()["incline_db_bench"])
            let entry = WorkoutService.add(exercise, to: workout, sets: 4, in: context), sets = entry.sortedSets
            for set in sets { (set.weightKg, set.reps) = (102.5, 12) }
            (sets[0].isCompleted, sets[0].completedAt) = (true, Date().addingTimeInterval(-20))
            for size in sizes {
                for partner in [nil, "杠铃划船"] {
                    for covered in [0.0, 44, 60, 90, 150] {
                        var texts: [CGRect] = [], cut: [CGRect] = []
                        let page = ScrollView { RestPage(step: .init(entry: entry, set: sets[1]), last: sets[0], size: size, covered: covered, isNewEntry: false, partner: partner, rested: Rested(), nextWarmup: { SetValues() },
                                            onFix: { _ in }, onPair: {}, onKind: { _ in }, onWarmup: {})
                            .frame(width: size.width)
                            .frame(minHeight: size.height, alignment: .top)
                            .overlayPreferenceValue(Text.LayoutKey.self) { found in
                                GeometryReader { geo in
                                    let all = found.map { text in text.layout.reduce(CGRect.null) { $0.union($1.typographicBounds.rect) }.offsetBy(dx: geo[text.origin].x, dy: geo[text.origin].y) }
                                    let short = zip(found, all).filter { $0.0.layout.isTruncated }.map(\.1)
                                    Color.clear.onChange(of: all, initial: true) { texts = all }.onChange(of: short, initial: true) { cut = short }
                                }
                                .allowsHitTesting(false)
                            } }
                            .overlay(alignment: .bottom) { Rectangle().fill(.gray.opacity(0.5)).frame(height: max(0, covered - 8)) }
                            .frame(height: size.height, alignment: .top)
                            .ignoresSafeArea()
                            .environment(RestTimer())
                            .modelContainer(container)
                        window?.isHidden = true
                        window = UIWindow(windowScene: scene)
                        window.frame = CGRect(origin: .zero, size: size)
                        window.rootViewController = UIHostingController(rootView: page)
                        window.isHidden = false
                        window.layoutIfNeeded()
                        try await Task.sleep(for: .milliseconds(120))
                        window.layoutIfNeeded()
                        let title = "休息-\(language.rawValue)-\(Int(size.width))x\(Int(size.height))-\(partner == nil ? "" : "轮着做-")\(Int(covered))"
                        let shot = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds, format: { $0.scale = 1; return $0 }(UIGraphicsImageRendererFormat())).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) })
                        shot.name = title
                        shot.lifetime = ProcessInfo.processInfo.environment["KEEP_SHOTS"] == nil ? .deleteOnSuccess : .keepAlways
                        add(shot)
                        XCTAssertGreaterThanOrEqual(texts.count, 6, title)
                        XCTAssertEqual(cut.count, 0, "\(title)：有字被截断 \(cut)")
                        let edge = size.height - covered
                        // 没有面板时，最小的屏幕本来就要滚一点
                        if covered > 0 { XCTAssertEqual(texts.filter { $0.maxY > edge + 1 }.map { "\(Int($0.minY))–\(Int($0.maxY))" }, [], "\(title)：被面板盖住的字（面板从 \(Int(edge)) 开始）") }
                        XCTAssertEqual(texts.filter { $0.minY < -1 }.count, 0, title)
                    }
                }
            }
        }
    }
}
