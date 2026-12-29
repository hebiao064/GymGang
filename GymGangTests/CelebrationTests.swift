import SwiftData
import SwiftUI
import XCTest
@testable import GymGang

/// 练完那一刻：只播一次，播完和没有动画时一模一样
@MainActor
final class CelebrationTests: XCTestCase {
    /// 时间到了每一样都已经停在最后的样子，换成不动的那一版时不会跳一下
    func testEverythingHasLandedWhenItEnds() {
        for time in [Celebration.length, Celebration.over] {
            for place in 0..<7 { for digit in 0...9 { XCTAssertEqual(Celebration.turn(digit, place: place, at: time), Double(place > 0 && digit < 5 ? digit + 10 : digit), accuracy: 0.03) } }
            for count in [1, 4, 11] { for i in 0..<count { XCTAssertEqual(Celebration.light(i, of: count, at: time), 1) } }
            for count in [1, 9, 24, 60] { for i in 0..<count { XCTAssertEqual(Celebration.dot(i, of: count, at: time), 1, accuracy: 0.002) } }
            for i in 0..<6 {
                XCTAssertEqual(Celebration.stamp(i, at: time).scale, 1, accuracy: 0.002)
                XCTAssertEqual(Celebration.stamp(i, at: time).opacity, 1)
                XCTAssertTrue(Celebration.isStamped(i, at: time))
                XCTAssertNil(Celebration.shine(i, at: time))
            }
        }
        // 省电时只滚数字，也要滚完
        for place in 0..<6 { XCTAssertEqual(Celebration.turn(4, place: place, at: Celebration.shortLength), place > 0 ? 14 : 4, accuracy: 0.05) }
    }

    /// 从头开始：数字是 0，部位没亮，点没出来，也没盖章。先练得多的先亮
    func testItStartsFromNothingAndGoesInOrder() {
        XCTAssertEqual(Celebration.turn(6, place: 0, at: 0), 0)
        XCTAssertEqual(Celebration.light(0, of: 4, at: 0), 0)
        XCTAssertEqual(Celebration.dot(0, of: 9, at: 0), 0)
        XCTAssertEqual(Celebration.stamp(0, at: 0).opacity, 0)
        XCTAssertNil(Celebration.shine(0, at: 0))
        for step in 0...42 {
            let time = Double(step) * 0.05
            for i in 1..<4 { XCTAssertGreaterThanOrEqual(Celebration.light(i - 1, of: 4, at: time), Celebration.light(i, of: 4, at: time)) }
            // 弹的时候只稍微过一点，不晃
            for i in 0..<9 { XCTAssertLessThan(Celebration.dot(i, of: 9, at: time), 1.1) }
        }
        // 光从左扫到右
        let shine = stride(from: 1.2, through: 2.1, by: 0.05).compactMap { Celebration.shine(0, at: $0) }
        XCTAssertGreaterThan(shine.count, 5)
        XCTAssertEqual(shine, shine.sorted())
    }

    /// 从别的页面回来、十分钟内重新打开 App 都不重播；接着练又多做了一组，成绩变了才再播
    func testItPlaysOncePerResult() throws {
        let container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true)), context = container.mainContext
        try Seed.run(context)
        let name = "celebration-\(UUID().uuidString)", store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        func workout() throws -> Workout {
            let workout = Workout(name: "推日", startedAt: Date())
            context.insert(workout)
            _ = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()["bench_press"]), to: workout, sets: 3, in: context)
            return workout
        }
        let first = try workout(), second = try workout()
        first.sortedEntries[0].sortedSets[0].isCompleted = true
        XCTAssertTrue(Celebration.isDue(first, in: store))
        XCTAssertFalse(Celebration.isDue(first, in: store))
        XCTAssertFalse(Celebration.isDue(first, in: try XCTUnwrap(UserDefaults(suiteName: name))), "重新打开 App 也记得")
        first.sortedEntries[0].sortedSets[1].isCompleted = true
        XCTAssertTrue(Celebration.isDue(first, in: store))
        XCTAssertFalse(Celebration.isDue(first, in: store))
        XCTAssertTrue(Celebration.isDue(second, in: store))
    }

    /// 都亮完的人体图和不带动画的一样；一块都没亮的和没练过的一样
    func testLitFigureIsTheUsualFigure() throws {
        let sets: [Muscle: Double] = [.chest: 9, .triceps: 6, .shoulders: 3, .back: 4], shading = MuscleShading(intensity: PlanMath.intensity(sets))
        func image(_ shading: MuscleShading, _ lights: [Muscle: Double], _ side: BodyFigure.Side, _ scheme: ColorScheme) throws -> Data {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            let size = CGSize(width: 200, height: 404)
            let image = UIGraphicsImageRenderer(size: size).image { BodyFigure.draw(side, in: CGRect(origin: .zero, size: size), colors: .init(environment), shading: shading, lights: lights, cg: $0.cgContext) }
            return try XCTUnwrap(image.pngData())
        }
        for side in BodyFigure.Side.allCases {
            for scheme in [ColorScheme.light, .dark] {
                let usual = try image(shading, [:], side, scheme), rest = try image(MuscleShading(intensity: [:]), [:], side, scheme)
                XCTAssertEqual(try image(shading, sets.mapValues { _ in 1 }, side, scheme), usual)
                XCTAssertEqual(try image(shading, sets.mapValues { _ in 0 }, side, scheme), rest)
                XCTAssertNotEqual(usual, rest)
            }
        }
    }
}
