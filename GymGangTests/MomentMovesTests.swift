import XCTest
@testable import GymGang

/// 信息流里的训练卡片：列哪些动作、组数对不对得上、怎么排
@MainActor
final class MomentMovesTests: XCTestCase {
    private func move(_ i: Int) -> MomentMove { .init(key: "move_\(i)", name: "动作 \(i)", equipment: "barbell", mode: "weightReps", sets: 3) }
    private func moves(_ n: Int) -> [MomentMove] { (0..<n).map(move) }
    private let bench = MomentExercise(key: "bench_press", name: "杠铃卧推", equipment: "barbell", mode: "weightReps", sets: [.init(weightKg: 20, reps: 12, isWarmup: true), .init(weightKg: 40, reps: 8, isWarmup: true), .init(weightKg: 80, reps: 5), .init(weightKg: 80, reps: 5), .init(weightKg: 80, reps: 5)])
    private let own = MomentExercise(key: "", name: "自己编的划船", equipment: "cable", mode: "weightReps", sets: [.init(weightKg: 30, reps: 12)])

    /// 本机的明细和服务器给的清单算出来一样，热身和正式分得开，合起来是总组数
    func testCountsMatchTheDetail() throws {
        var mine = MomentCard()
        (mine.name, mine.sets, mine.seconds, mine.exercises) = ("推日", 6, 3720, [bench, own])
        let json = #"{"name":"推日","sets":6,"seconds":3720,"volumeKg":0,"lift":"","liftKey":"","equipment":"","mode":"","weightKg":0,"reps":0,"isPounds":false,"hasExercises":true,"moveCount":2,"moves":[{"key":"bench_press","name":"杠铃卧推","equipment":"barbell","mode":"weightReps","sets":3,"warmupSets":2},{"key":"","name":"自己编的划船","equipment":"cable","mode":"weightReps","sets":1,"warmupSets":0}]}"#
        let listed = try JSONDecoder().decode(MomentCard.self, from: Data(json.utf8))
        for card in [mine, listed] {
            let list = try XCTUnwrap(card.listed)
            XCTAssertEqual(list.moves.map(\.warmupSets), [2, 0])
            XCTAssertEqual(list.moves.map(\.sets), [3, 1])
            XCTAssertEqual(list.moves.reduce(0) { $0 + $1.total }, card.sets)
            XCTAssertEqual(list.count, 2)
            XCTAssertEqual(list.moves[0].dots, [.warmup, .warmup, .past, .past, .past])
            // 读屏念得出动作名和组数，不念重量
            XCTAssertEqual(card.spoken(list.moves, count: list.count), "推日、6 组、62 分钟、杠铃卧推 热身 2 组 + 3 组、自己编的划船 1 组")
        }
        XCTAssertEqual(try XCTUnwrap(listed.listed).moves, try XCTUnwrap(mine.listed).moves)
    }

    /// 以前发的动态和旧服务器没有清单，照旧显示主要动作
    func testOldPostsKeepTheirCard() throws {
        let json = #"{"name":"推日","sets":17,"seconds":3720,"volumeKg":5230,"lift":"杠铃卧推","liftKey":"bench_press","equipment":"barbell","mode":"weightReps","weightKg":80,"reps":5,"isPounds":false}"#
        XCTAssertNil(try JSONDecoder().decode(MomentCard.self, from: Data(json.utf8)).listed)
        XCTAssertNil(try JSONDecoder().decode(MomentCard.self, from: Data(json.replacingOccurrences(of: "}", with: #","hasExercises":true}"#).utf8)).listed, "服务器还没更新")
        var empty = MomentCard()
        (empty.moves, empty.moveCount) = ([], 0)
        XCTAssertNil(empty.listed)
    }

    /// 每行排满，最多两行 8 格，动作和「还有几个」加起来是总数
    func testGrid() {
        let expected: [(count: Int, given: Int, rows: [Int], more: Int)] = [
            (1, 1, [1], 0), (2, 2, [2], 0), (3, 3, [3], 0), (4, 4, [4], 0), (5, 5, [2, 3], 0), (6, 6, [3, 3], 0), (7, 7, [3, 4], 0), (8, 8, [4, 4], 0),
            (9, 9, [4, 3], 2), (30, 12, [4, 3], 23),
            // 清单比总数短，也不能少算
            (6, 5, [3, 2], 1),
        ]
        for (count, given, rows, more) in expected {
            let grid = MomentGrid(moves(given), count: count), shown = grid.rows.flatMap { $0 }
            XCTAssertEqual(grid.rows.map(\.count), rows, "\(count) 个动作")
            XCTAssertEqual(grid.more, more, "\(count) 个动作")
            XCTAssertEqual(shown, moves(shown.count), "按训练顺序")
            XCTAssertEqual(shown.count + grid.more, count)
        }
        let large = MomentGrid(moves(6), count: 6, limit: 3) { [$0] }
        XCTAssertEqual([large.rows.flatMap { $0 }.count, large.more], [2, 4])
    }

    func testNamesBreakInTheMiddle() {
        for (name, lines) in [("卧推", "卧推"), ("上斜哑铃卧推", "上斜哑\n铃卧推"), ("Bench Press", "Bench\nPress"), ("Incline Dumbbell Bench Press", "Incline Dumbbell\nBench Press"), ("Deadlift", "Deadlift")] {
            XCTAssertEqual(MomentMovesCard.twoLines(name), lines)
        }
        // 四个字的平时不断，实在放不下才断
        XCTAssertEqual(MomentMovesCard.twoLines("杠铃深蹲"), "杠铃深蹲")
        XCTAssertEqual(MomentMovesCard.twoLines("杠铃深蹲", over: 3), "杠铃\n深蹲")
    }
}
