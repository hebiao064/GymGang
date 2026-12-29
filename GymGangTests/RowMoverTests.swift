import SwiftData
import SwiftUI
import XCTest
@testable import GymGang

/// 按住拖着换顺序
@MainActor
final class RowMoverTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var window: UIWindow!

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, schema: AppSchema.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        try Seed.run(context)
    }
    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    // MARK: 排第几

    private func target(_ i: Int, _ shift: CGFloat, _ heights: [CGFloat] = [60, 60, 60, 60, 60]) -> Int { RowMover.target(from: i, shift: shift, heights: heights, spacing: 6) }

    /// 过了旁边那张的一半就换，不用整张越过去
    func testNeighboursGiveWayAtHalf() {
        XCTAssertEqual(target(1, 0), 1)
        XCTAssertEqual(target(1, 35), 1)
        XCTAssertEqual(target(1, 37), 2)
        XCTAssertEqual(target(1, -35), 1)
        XCTAssertEqual(target(1, -37), 0)
        XCTAssertEqual(target(1, 37 + 66), 3)
    }
    /// 拖得再远也只到头
    func testTargetStaysInside() {
        XCTAssertEqual(target(2, 5000), 4)
        XCTAssertEqual(target(2, -5000), 0)
        XCTAssertEqual(target(0, -100), 0)
        XCTAssertEqual(target(4, 100), 4)
    }
    /// 名字长的动作高一些，按各自的高度算
    func testTargetWithDifferentHeights() {
        let heights: [CGFloat] = [60, 120, 60]
        XCTAssertEqual(target(0, 60, heights), 0)
        XCTAssertEqual(target(0, 70, heights), 1)
        XCTAssertEqual(target(2, -60, heights), 2)
        XCTAssertEqual(target(2, -70, heights), 1)
    }
    /// 靠近上下边缘才滚，越近越快
    func testEdgesScroll() {
        let visible: ClosedRange<CGFloat> = 100...800
        XCTAssertEqual(RowMover.speed(at: 400, in: visible), 0)
        XCTAssertLessThan(RowMover.speed(at: 150, in: visible), 0)
        XCTAssertLessThan(RowMover.speed(at: 110, in: visible), RowMover.speed(at: 150, in: visible))
        XCTAssertGreaterThan(RowMover.speed(at: 790, in: visible), RowMover.speed(at: 740, in: visible))
        XCTAssertEqual(RowMover.speed(at: -500, in: visible), RowMover.speed(at: 100, in: visible), "手指出了屏幕也不会越滚越快")
    }

    // MARK: 整个过程

    /// 三张卡片，第一张展开了。scroll 不在窗口里，手指的位置就是内容里的位置
    private func makeMover() -> (RowMover, UIScrollView) {
        let mover = RowMover(spacing: 6), scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        scroll.contentSize = CGSize(width: 400, height: 2000)
        let window = UIWindow(frame: scroll.frame)
        window.addSubview(scroll)
        self.window = window
        mover.scroll = scroll
        mover.ids = ["a", "b", "c"]
        mover.short = ["a": 60, "b": 60, "c": 60]
        mover.full = ["a": 360, "b": 60, "c": 60]
        return (mover, scroll)
    }

    /// 上面展开的收成一行，空出的地方留在上头：手指底下那张不动
    func testCollapsingKeepsTheRowUnderTheFinger() {
        let (mover, _) = makeMover()
        XCTAssertTrue(mover.lift("b", at: 20, finger: CGPoint(x: 100, y: 500)))
        XCTAssertEqual(mover.lifted, "b")
        XCTAssertEqual(mover.gapAbove, 300)
        XCTAssertEqual(mover.gapBelow, 0)
        XCTAssertFalse(mover.lift("c", at: 20, finger: .zero), "已经拿着一张了")
        let move = mover.drop()
        XCTAssertEqual(move.from, move.to)
        XCTAssertNil(mover.lifted)
        XCTAssertEqual(mover.gapAbove, 0)
    }
    /// 按在展开的第三组上：收起来以后，这一行要到手指底下来
    func testHoldingTheOpenPart() {
        let (mover, _) = makeMover()
        XCTAssertTrue(mover.lift("a", at: 230, finger: CGPoint(x: 100, y: 500)))
        XCTAssertEqual(mover.gapAbove, 200)
        XCTAssertEqual(mover.gapBelow, 100, "整页高度不变")
        _ = mover.drop()
    }
    /// 拖过一张，那张让开；松手才算数。被打断就回到原处
    func testDragThenDrop() async throws {
        let (mover, _) = makeMover()
        XCTAssertTrue(mover.lift("b", at: 20, finger: CGPoint(x: 100, y: 400)))
        mover.drag(to: CGPoint(x: 100, y: 440))
        for _ in 0..<250 where mover.to != 2 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(mover.to, 2)
        XCTAssertEqual(mover.shift, 40, accuracy: 0.5)
        XCTAssertEqual([0, 1, 2].map(mover.yield), [0, 0, -66])
        let move = mover.drop()
        XCTAssertEqual([move.from, move.to], [1, 2])
        XCTAssertEqual(mover.yield(2), 0)

        XCTAssertTrue(mover.lift("b", at: 20, finger: CGPoint(x: 100, y: 400)))
        mover.drag(to: CGPoint(x: 100, y: 360))
        for _ in 0..<250 where mover.to != 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual([0, 1, 2].map(mover.yield), [66, 0, 0])
        let stopped = mover.drop(cancelled: true)
        XCTAssertEqual([stopped.from, stopped.to], [1, 1])
    }
    /// 高度还没量到，或者只有一个动作，就拿不起来
    func testCannotLiftTooEarly() {
        let (mover, _) = makeMover()
        mover.short["c"] = nil
        XCTAssertFalse(mover.lift("a", at: 10, finger: .zero))
        mover.ids = ["a"]
        XCTAssertFalse(mover.lift("a", at: 10, finger: .zero))
    }

    // MARK: 换顺序

    /// 拖着排、排序页、读屏的上移下移都走这里：序号连续，超级组不留单个的
    func testMoveKeepsSupersetsWhole() throws {
        let routine = RoutineService.create(name: "推日", items: ["bench_press", "squat", "deadlift", "pull_up"].map { PlannedExercise($0, sets: [PlannedSet(reps: 8)], rest: 90) }, in: context)
        RoutineService.apply(["s", "s", "", ""], to: routine)
        let names = routine.sortedItems.map { $0.exercise?.seedKey }
        guard names.count == 4 else { return XCTFail("模板没凑够四个动作") }
        RoutineService.move(routine, from: [1], to: 4)
        XCTAssertEqual(routine.sortedItems.map { $0.exercise?.seedKey }, [names[0], names[2], names[3], names[1]])
        XCTAssertEqual(routine.sortedItems.map(\.order), [0, 1, 2, 3])
        XCTAssertEqual(routine.sortedItems.map(\.supersetID), ["", "", "", ""], "拆开了就都不算超级组")

        RoutineService.apply(["s", "s", "", ""], to: routine)
        RoutineService.move(routine, from: [1], to: 0)
        XCTAssertEqual(routine.sortedItems.map(\.supersetID), ["s", "s", "", ""], "组内换个先后还是一组")
        // 别的动作插进中间
        RoutineService.move(routine, from: [3], to: 1)
        XCTAssertEqual(routine.sortedItems.map(\.supersetID), ["", "", "", ""])
    }
}
