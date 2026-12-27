import XCTest
@testable import GymGang

final class ProfileTests: XCTestCase {
    private let cal = Calendar.training
    /// 2026/12/26 是周六
    private let now = Calendar.training.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))!
    private func ago(_ days: Int) -> Date { cal.date(byAdding: .day, value: -days, to: now)! }

    func testTotals() {
        let rows = [
            StatsData.WorkoutRow(start: ago(7), end: ago(7).addingTimeInterval(3600), sets: 10, volumeKg: 1000),
            StatsData.WorkoutRow(start: ago(0), end: ago(0).addingTimeInterval(1800), sets: 5, volumeKg: 500),
            StatsData.WorkoutRow(start: ago(0).addingTimeInterval(3600), end: ago(0).addingTimeInterval(5400), sets: 5, volumeKg: 0),
        ]
        let t = ProfileTotals(rows, now: now)
        XCTAssertEqual(t.sessions, 3)
        XCTAssertEqual(t.days, 2)
        XCTAssertEqual(t.seconds, 7200)
        XCTAssertEqual(t.volumeKg, 1500)
        XCTAssertEqual(t.streakWeeks, 2)
        XCTAssertEqual(ProfileTotals([], now: now), ProfileTotals())
    }

    func testStreak() {
        XCTAssertEqual(ProfileTotals.streak([ago(0), ago(7), ago(14), ago(28)], now: now), 3)
        // 本周还没练，不算中断
        XCTAssertEqual(ProfileTotals.streak([ago(7), ago(14)], now: now), 2)
        XCTAssertEqual(ProfileTotals.streak([ago(14), ago(21)], now: now), 0)
        // 跨年
        let january = cal.date(from: DateComponents(year: 2027, month: 1, day: 5))!
        XCTAssertEqual(ProfileTotals.streak([january, ago(-3), ago(0)], now: january), 3)
    }

    private func session(_ lifts: [HistoryLift]) -> HistorySession { HistorySession(name: "推日", start: now, duration: 3600, lifts: lifts) }

    func testPosterMergesEqualSetsAndSkipsWarmup() {
        let data = PosterData(session([
            HistoryLift(key: "a", name: "卧推", muscle: .chest, secondary: [.triceps], sets: [
                HistorySet(weightKg: 40, loadKg: 40, reps: 10, isWarmup: true), HistorySet(weightKg: 80, loadKg: 80, reps: 8), HistorySet(weightKg: 80, loadKg: 80, reps: 8),
                HistorySet(weightKg: 82.5, loadKg: 82.5, reps: 6), HistorySet(weightKg: 80, loadKg: 80, reps: 8)]),
        ]), unit: .kg)
        XCTAssertEqual(data.rows, [.init(name: "卧推", sets: 4, detail: "80 kg × 8（2 组）、82.5 kg × 6、80 kg × 8", best: "最好 82.5 kg × 6")])
        XCTAssertEqual(data.sets, 4)
        XCTAssertEqual(data.volumeKg, 80 * 8 * 3 + 82.5 * 6)
        XCTAssertEqual(data.muscles[.chest], 1)
        XCTAssertEqual(data.muscles[.triceps], 0.5)
    }

    func testPosterForCardioAndEmptyWorkout() {
        let run = PosterData(session([HistoryLift(key: "r", name: "跑步", muscle: .cardio, mode: .cardio, sets: [HistorySet(seconds: 1800, meters: 5000)])]), unit: .kg)
        XCTAssertEqual(run.muscles, [.cardio: 1])
        XCTAssertEqual(run.rows.first?.detail, "30:00 · 5 km")
        let empty = PosterData(session([]), unit: .lb)
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertTrue(empty.muscles.isEmpty)
    }

    func testPosterBestSet() {
        let sets = [HistorySet(weightKg: 30, reps: 8), HistorySet(weightKg: 20, reps: 6), HistorySet(weightKg: 30, reps: 9)]
        XCTAssertEqual(PosterData.best(sets, mode: .weightReps)?.reps, 9)
        XCTAssertEqual(PosterData.best(sets, mode: .assisted)?.reps, 6)
        XCTAssertNil(PosterData.best([], mode: .cardio))
    }

    func testPosterVisibleRows() {
        XCTAssertEqual(PosterData.visibleCount(total: 5, capacity: 9), 5)
        XCTAssertEqual(PosterData.visibleCount(total: 9, capacity: 9), 9)
        XCTAssertEqual(PosterData.visibleCount(total: 10, capacity: 9), 8)
        XCTAssertEqual(PosterData.visibleCount(total: 3, capacity: 0), 0)
    }
}
