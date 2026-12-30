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
        let json = #"{"name":"推日","sets":6,"seconds":3720,"volumeKg":0,"lift":"","liftKey":"","equipment":"","mode":"","weightKg":0,"reps":0,"isPounds":false,"hasExercises":true,"moveCount":2,"moves":[{"key":"bench_press","name":"杠铃卧推","equipment":"barbell","mode":"weightReps","sets":3,"warmupSets":2,"bars":[58,75,100,100,100]},{"key":"","name":"自己编的划船","equipment":"cable","mode":"weightReps","sets":1,"warmupSets":0,"bars":[67]}]}"#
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
        let large = MomentGrid(moves(6), count: 6, limit: 3) { [[$0]] }
        XCTAssertEqual([large.rows.flatMap { $0 }.count, large.more], [2, 4])
    }

    /// 每个数字是一个动作的超级组编号，0 不是
    private func grouped(_ supersets: [Int]) -> [MomentMove] { supersets.enumerated().map { i, n in var move = move(i); move.superset = n == 0 ? nil : n; return move } }
    /// 「1:1-2」是编号 1 的占第 1 到第 2 格，< 表示上一行还有，> 表示后面还有
    private func marks(_ grid: MomentGrid) -> [[String]] { grid.supersets.map { $0.map { "\($0.startsBefore ? "<" : "")\($0.id):\($0.cells.lowerBound + 1)-\($0.cells.upperBound + 1)\($0.continues ? ">" : "")" } } }

    /// 超级组连着画，尽量不拆到两行；拆开了、收进「+N」了要看得出还有
    func testGridKeepsSupersetsTogether() {
        let expected: [(supersets: [Int], count: Int, rows: [Int], marks: [[String]])] = [
            ([1, 1], 2, [2], [["1:1-2"]]),
            ([0, 1, 1], 3, [3], [["1:2-3"]]),
            ([1, 1, 2, 2], 4, [4], [["1:1-2", "2:3-4"]]),
            // 照常排会拆开的，换一种排法
            ([0, 1, 1, 0, 0], 5, [3, 2], [["1:2-3"], []]),
            ([0, 0, 1, 1, 0, 0], 6, [2, 4], [[], ["1:1-2"]]),
            ([0, 1, 1, 1, 0, 0], 6, [4, 2], [["1:2-4"], []]),
            ([0, 0, 1, 1, 0, 0, 0], 7, [4, 3], [["1:3-4"], []]),
            ([1, 1, 0, 2, 2, 0, 0], 7, [3, 4], [["1:1-2"], ["2:1-2"]]),
            // 两排都是 4 格，只能拆开
            ([0, 0, 0, 1, 1, 0, 0, 0], 8, [4, 4], [["1:4-4>"], ["<1:1-1"]]),
            // 收进「+N」的
            ([0, 0, 0, 0, 0, 0, 1, 1, 0], 9, [4, 3], [[], ["1:3-3>"]]),
            ([0, 0, 0, 1, 1, 1, 1, 1, 0, 0, 0, 0], 13, [4, 3], [["1:4-4>"], ["<1:1-3>"]]),
            ([0, 0, 0, 0, 0, 0, 0, 1, 1], 9, [4, 3], [[], []]),
            // 只剩一个动作的不算
            ([0, 1, 0], 3, [3], [[]]),
        ]
        for (supersets, count, rows, marks) in expected {
            let grid = MomentGrid(grouped(supersets), count: count)
            XCTAssertEqual(grid.rows.map(\.count), rows, "\(supersets)")
            XCTAssertEqual(self.marks(grid), marks, "\(supersets)")
            XCTAssertEqual(grid.rows.flatMap { $0 }, Array(grouped(supersets).prefix(grid.rows.reduce(0) { $0 + $1.count })), "顺序不变")
        }
        XCTAssertEqual(marks(MomentGrid(grouped([0, 1, 1, 0]), count: 4, limit: 3) { [[$0]] }), [["1:2-2>"]], "字很大时只列前两个")
    }

    /// 读屏念得出哪几个是一组
    func testSpokenSupersets() {
        var card = MomentCard()
        (card.name, card.sets, card.seconds) = ("推日", 12, 3600)
        XCTAssertEqual(card.spoken(grouped([0, 1, 1, 2]), count: 6), "推日、12 组、60 分钟、动作 0 3 组、超级组，动作 1 3 组和动作 2 3 组、动作 3 3 组、还有 2 个动作")
    }

    /// 新服务器带来的编号认得，旧服务器和以前的动态没有也能读
    func testDecodesSupersets() throws {
        let one = #"{"key":"","name":"a","equipment":"cable","mode":"weightReps","sets":1,"warmupSets":0"#
        let json = #"{"name":"推日","sets":6,"seconds":3720,"volumeKg":0,"lift":"","liftKey":"","equipment":"","mode":"","weightKg":0,"reps":0,"isPounds":false,"hasExercises":true,"moveCount":3,"moves":["# + "\(one)},\(one),\"superset\":1},\(one),\"superset\":1}]}"
        XCTAssertEqual(try JSONDecoder().decode(MomentCard.self, from: Data(json.utf8)).listed?.moves.map(\.superset), [nil, 1, 1])
    }

    // MARK: 柱子

    /// 和服务器用同一组例子，写动态时的预览和发出来的一样高
    func testBarsMatchTheServer() throws {
        struct Example: Decodable {
            struct Exercise: Decodable { var mode: String, sets: [Values] }
            struct Values: Decodable { var weightKg: Double?, reps: Int?, durationSeconds: Int?, distanceMeters: Double?, isWarmup: Bool? }
            var name: String, exercises: [Exercise], bars: [[Int]]
        }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Server/test/bars.json")
        let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: file))
        XCTAssertFalse(examples.isEmpty)
        for example in examples {
            let exercises = example.exercises.map { MomentExercise(name: "a", equipment: "other", mode: $0.mode, sets: $0.sets.map { .init(weightKg: $0.weightKg ?? 0, reps: $0.reps ?? 0, durationSeconds: $0.durationSeconds ?? 0, distanceMeters: $0.distanceMeters ?? 0, isWarmup: $0.isWarmup ?? false) }) }
            XCTAssertEqual(SetBars.levels(exercises), example.bars, example.name)
        }
    }

    /// 旧服务器没有、长度或数字不对的，都画一样高，一组还是一根
    func testBarsWithoutHeights() {
        var good = move(0), other = move(1)
        (good.bars, good.warmupSets) = ([40, 60, 80, 100], 1)
        other.bars = [50, 50, 50]
        XCTAssertEqual(SetBars.levels([good, other]), [[40, 60, 80, 100], [50, 50, 50]])
        for bars in [nil, [], [50], [50, 50, 50, 50], [0, 50, 50], [50, 50, 101]] {
            other.bars = bars
            XCTAssertEqual(SetBars.levels([good, other]), [[55, 55, 55, 55], [55, 55, 55]], "\(String(describing: bars))")
        }
        XCTAssertEqual(SetBars.levels([MomentMove]()), [])
    }

    /// 顺序和动作一致，同一个动作的挨在一起，靠右、底边对齐；放不下先变细，再放不下就不画
    func testBarsFit() {
        let levels = [[50, 100], [25, 25, 25]], size = CGSize(width: 200, height: 40)
        let bars = SetBars.rects(levels, in: size)
        XCTAssertEqual(bars.map { $0.map(\.height) }, [[20, 40], [10, 10, 10]])
        XCTAssertTrue(bars.joined().allSatisfy { $0.maxY == 40 && $0.width == 4 })
        XCTAssertEqual(bars.joined().map(\.minX), [168, 174, 184, 190, 196])
        for width in stride(from: 0.0, through: 400, by: 7) {
            for levels in [levels, Array(repeating: Array(repeating: 80, count: 5), count: 12), [[10], [], [20, 30]]] {
                let all = SetBars.rects(levels, in: CGSize(width: width, height: 36)).flatMap { $0 }
                guard !all.isEmpty else { continue }
                XCTAssertEqual(all.count, levels.joined().count, "要么都画，要么都不画")
                XCTAssertGreaterThanOrEqual(all[0].minX, -0.001, "不能压到左边的字")
                XCTAssertEqual(try XCTUnwrap(all.last).maxX, width, accuracy: 0.001)
                XCTAssertTrue(zip(all, all.dropFirst()).allSatisfy { $1.minX - $0.maxX > 0.99 }, "不挨在一起")
            }
        }
        XCTAssertEqual(SetBars.rects(levels, in: CGSize(width: 12, height: 36)), [], "放不下就不画")
        XCTAssertEqual(SetBars.rects(Array(repeating: Array(repeating: 80, count: 5), count: 12), in: CGSize(width: 150, height: 36)).flatMap { $0 }, [])
        XCTAssertEqual(SetBars.rects([], in: size), [])
        // 标题留够 narrowest 就一定画得出来
        for levels in [levels, [[10], [], [20, 30]], [[], [5]]] {
            let least = SetBars.narrowest(levels)
            XCTAssertFalse(SetBars.rects(levels, in: CGSize(width: least, height: 36)).isEmpty)
            XCTAssertTrue(SetBars.rects(levels, in: CGSize(width: least - 0.1, height: 36)).isEmpty)
        }
        XCTAssertEqual(SetBars.narrowest([[], []]), 0)
    }

    func testWideSetChartKeepsEverySetAndSeparatesExercises() {
        let size = CGSize(width: 310, height: 36)
        let bars = SetBars.chart([[50, 100], [], [25, 25, 25]], in: size)
        XCTAssertEqual(bars.map { $0.map(\.height) }, [[18, 36], [], [9, 9, 9]])
        XCTAssertGreaterThan(bars[2][0].minX - bars[0][1].maxX, bars[0][1].minX - bars[0][0].maxX)
        XCTAssertEqual(bars[0][0].minX, size.width - bars[2][2].maxX, accuracy: 0.001)
        let long = SetBars.chart(Array(repeating: Array(repeating: 75, count: 10), count: 30), in: size).flatMap { $0 }
        XCTAssertEqual(long.count, 300)
        XCTAssertTrue(long.allSatisfy { $0.minX >= -0.001 && $0.maxX <= 310.001 && $0.maxY == 36 })
        XCTAssertEqual(SetBars.chart([[], []], in: size), [])
        let partial = SetBars.levels([MomentMove(sets: 2, bars: [80, 100])], total: 5)
        XCTAssertEqual(partial, [[80, 100], [0, 0, 0]])
        XCTAssertEqual(SetBars.levels([], total: 2), [[0, 0]])
        XCTAssertEqual(SetBars.levels([], total: 0), [])
    }

    func testPostTemplateKeepsRepsAndSupersetsButNotOtherPeoplesLoads() throws {
        var first = bench, second = own
        first.superset = 1
        second.superset = 1
        var card = MomentCard(name: "推日", sets: 6, exercises: [first, second])
        let template = try XCTUnwrap(card.template)
        XCTAssertEqual(template.name, card.name)
        XCTAssertEqual(template.items.map(\.superset), [1, 1])
        XCTAssertEqual(template.items.map(\.warmupSets), [2, 0])
        XCTAssertEqual(template.items.map(\.sets), [3, 1])
        XCTAssertEqual(template.items[0].allSets.map(\.reps), [12, 8, 5, 5, 5])
        XCTAssertTrue(template.items.flatMap(\.allSets).allSatisfy { $0.weightKg == 0 })
        XCTAssertEqual(template.items[1].name, own.name)
        card.sets += 1
        XCTAssertNil(card.template, "不能把缺了动作的清单存成完整模板")
        card.sets = 2
        first.sets.removeLast(3)
        card.exercises = [first]
        XCTAssertNil(card.template, "不能给只做热身的动作编造一组正式组")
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
