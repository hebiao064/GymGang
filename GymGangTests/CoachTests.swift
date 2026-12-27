import XCTest
@testable import GymGang

final class CoachTests: XCTestCase {
    private let cal = Calendar.training
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    func testMonthStats() {
        let period = CoachRange.month.period(anchor: day(2026, 12, 15), from: Date(), to: Date())
        XCTAssertEqual(period.start, day(2026, 12, 1, 0))
        XCTAssertEqual(period.end, day(2027, 1, 1, 0))
        let stats = CoachStats([
            CoachLesson(date: day(2026, 12, 1), sets: 12, volumeKg: 1000), CoachLesson(date: day(2026, 12, 31, 23), count: 2, sets: 8, volumeKg: 500),
            CoachLesson(date: day(2026, 11, 30)), CoachLesson(date: day(2027, 1, 1, 0)),
        ], in: period)
        XCTAssertEqual(stats.total, .init(sessions: 2, lessons: 3, sets: 20, volumeKg: 1500))
        XCTAssertEqual(stats.bars.count, 5)
        XCTAssertEqual(stats.bars.map(\.total.sessions), [1, 0, 0, 0, 1])
        XCTAssertEqual(CoachRange.month.title(period), "2026年12月")
    }

    func testWeekAndYearBuckets() {
        let week = CoachRange.week.period(anchor: day(2026, 12, 26), from: Date(), to: Date())
        XCTAssertEqual(week.start, day(2026, 12, 21, 0))
        let bars = CoachStats([], in: week).bars
        XCTAssertEqual(bars.map(\.label), ["12/21", "12/22", "12/23", "12/24", "12/25", "12/26", "12/27"])
        let year = CoachStats([CoachLesson(date: day(2026, 6, 3))], in: CoachRange.year.period(anchor: day(2026, 12, 26), from: Date(), to: Date()))
        XCTAssertEqual(year.bars.count, 12)
        XCTAssertEqual(year.bars[5].total.sessions, 1)
        XCTAssertEqual(year.bars[5].label, "6月")
    }

    func testCustomRangeIncludesBothEndsAndUniqueLabels() {
        let period = CoachRange.custom.period(anchor: Date(), from: day(2026, 3, 20), to: day(2025, 1, 5))
        let stats = CoachStats([CoachLesson(date: day(2025, 1, 5, 0)), CoachLesson(date: day(2026, 3, 20, 23))], in: period)
        XCTAssertEqual(stats.total.sessions, 2)
        XCTAssertEqual(Set(stats.bars.map(\.label)).count, stats.bars.count)
    }

    func testShift() {
        XCTAssertEqual(CoachRange.month.shift(day(2026, 1, 31), by: 1), day(2026, 2, 28))
        XCTAssertEqual(CoachRange.custom.shift(day(2026, 1, 31), by: 1), day(2026, 1, 31))
    }

    func testAxisLabels() {
        XCTAssertEqual(CoachStats.axisLabels((1...12).map { "\($0)月" }), ["2月", "4月", "6月", "8月", "10月", "12月"])
        XCTAssertEqual(CoachStats.axisLabels((21...27).map { "12/\($0)" }).count, 7)
        XCTAssertEqual(CoachStats.axisLabels(["a", "b"]), ["a", "b"])
        XCTAssertEqual(CoachStats.axisLabels([]), [])
        XCTAssertLessThanOrEqual(CoachStats.axisLabels((1...48).map { "2025/1\($0)" }).count, 4)
    }

    func testLowAndSearch() {
        XCTAssertTrue(CoachMath.isLow(remaining: 3, purchased: 10, threshold: 3))
        XCTAssertTrue(CoachMath.isLow(remaining: -1, purchased: 10, threshold: 3))
        XCTAssertFalse(CoachMath.isLow(remaining: 4, purchased: 10, threshold: 3))
        XCTAssertFalse(CoachMath.isLow(remaining: 0, purchased: 0, threshold: 3))
        XCTAssertTrue(CoachMath.matches(name: "王小明", phone: "138 0013-8000", goal: "减脂", query: "小明 减脂"))
        XCTAssertTrue(CoachMath.matches(name: "王小明", phone: "138 0013-8000", goal: "", query: "13800138"))
        XCTAssertTrue(CoachMath.matches(name: "王小明", phone: "138-0013-8000", goal: "", query: "138-0013"))
        XCTAssertFalse(CoachMath.matches(name: "王小明", phone: "", goal: "", query: "李"))
        XCTAssertTrue(CoachMath.matches(name: "王小明", phone: "", goal: "", query: " "))
    }
}
