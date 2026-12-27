import HealthKit
import SwiftData
import XCTest
@testable import LiftLog

@MainActor
final class BodyTests: XCTestCase {
    private let cal = Calendar.training
    /// 2026/3/1 起第 n 天
    private func day(_ n: Int, hour: Int = 0) -> Date {
        cal.date(byAdding: .day, value: n, to: cal.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: hour))!)!
    }

    // MARK: 身体数据

    func testBMIAndAge() throws {
        XCTAssertEqual(try XCTUnwrap(BodyMath.bmi(weightKg: 72, heightCm: 180)), 22.22, accuracy: 0.01)
        XCTAssertNil(BodyMath.bmi(weightKg: 72, heightCm: 0))
        XCTAssertNil(BodyMath.bmi(weightKg: 0, heightCm: 180))
        XCTAssertEqual(BodyMath.age(birthYear: 1996, now: day(0)), 30)
        XCTAssertNil(BodyMath.age(birthYear: 0, now: day(0)))
        XCTAssertNil(BodyMath.age(birthYear: 2090, now: day(0)))
    }

    func testDailyKeepsLastRecordAndAveragesSevenDays() {
        let points = BodyMath.daily([(day(0, hour: 20), 72), (day(0, hour: 8), 70), (day(6), 74), (day(7), 80)])
        XCTAssertEqual(points.map(\.value), [72, 74, 80])
        XCTAssertEqual(points[1].average, 73, accuracy: 0.001)
        // 第 7 天的窗口是第 1–7 天，不含第 0 天
        XCTAssertEqual(points[2].average, 77, accuracy: 0.001)
        XCTAssertTrue(BodyMath.daily([]).isEmpty)
    }

    func testThinKeepsLastPoint() {
        let points = (0..<1000).map { BodyMath.Point(date: day($0), value: Double($0)) }
        let thin = BodyMath.thin(points, limit: 200)
        XCTAssertLessThanOrEqual(thin.count, 200)
        XCTAssertEqual(thin.last, points.last)
        XCTAssertEqual(BodyMath.thin(Array(points.prefix(10))).count, 10)
    }

    func testChartHelpers() {
        let ticks = BodyMath.ticks(in: day(0)...day(80), count: 4)
        XCTAssertEqual(ticks.count, 4)
        XCTAssertGreaterThan(ticks[0], day(0))
        XCTAssertLessThan(ticks[3], day(80))
        let domain = BodyMath.yDomain([70, 70])
        XCTAssertLessThan(domain.lowerBound, 70)
        XCTAssertGreaterThan(domain.upperBound, 70)
        XCTAssertEqual(BodyMath.yDomain([0.2]).lowerBound, 0)
    }

    func testMetricFormatting() {
        XCTAssertEqual(BodyMetricKind.weight.text(72.45, unit: .kg), "72.45 kg")
        XCTAssertEqual(BodyMetricKind.weight.text(72.45, unit: .jin), "144.9 斤")
        XCTAssertEqual(BodyMetricKind.waist.text(80.04, unit: .lb), "80 cm")
        XCTAssertEqual(BodyMetricKind.bodyFat.changeText(-0.5, unit: .kg), "−0.5 %")
        XCTAssertEqual(BodyMetricKind.waist.changeText(0.01, unit: .kg), "持平")
        XCTAssertEqual(BodyMetricKind.weight.stored(BodyMetricKind.weight.display(70, unit: .lb), unit: .lb), 70, accuracy: 0.0001)
        XCTAssertTrue(BodyMetricKind.girths(for: .female).contains(.upperBust))
        XCTAssertFalse(BodyMetricKind.girths(for: .female).contains(.chest))
        XCTAssertTrue(BodyMetricKind.girths(for: .male).contains(.chest))
    }

    func testFriendlyDate() {
        XCTAssertEqual(BodyDate.friendly(day(10, hour: 1), now: day(10, hour: 23)), "今天")
        XCTAssertEqual(BodyDate.friendly(day(9, hour: 23), now: day(10, hour: 1)), "昨天")
        XCTAssertEqual(BodyDate.friendly(day(1), now: day(10)), "3/2")
        XCTAssertEqual(BodyDate.friendly(day(-100), now: day(10)), "2025/11/21")
    }

    // MARK: 经期

    private func bleeding(_ starts: [Int], length: Int = 5) -> [Date] {
        starts.flatMap { s in (0..<length).map { day(s + $0) } }
    }

    func testPeriodsMergeGapsAndIgnoreSpotting() {
        // 第 3 天漏记仍是同一次；第 13 天的点滴出血不算新经期
        let periods = CycleMath.periods([day(0), day(1), day(2), day(4), day(13), day(28), day(29)])
        XCTAssertEqual(periods.map(\.start), [day(0), day(28)])
        XCTAssertEqual(periods.map(\.days), [5, 2])
        // 点滴出血紧接着真正的经期
        XCTAssertEqual(CycleMath.periods([day(0), day(13), day(14), day(16), day(17)]).map(\.start), [day(0), day(16)])
        // 重复日期只算一天
        XCTAssertEqual(CycleMath.periods([day(0), day(0, hour: 9)]).map(\.days), [1])
        XCTAssertTrue(CycleMath.periods([]).isEmpty)
    }

    func testPredictionNeedsTwoCycles() {
        XCTAssertEqual(CycleMath.summary(bleeding: [], today: day(0)).prediction, .insufficient(have: 0))
        let one = CycleMath.summary(bleeding: bleeding([0, 28]), today: day(35))
        XCTAssertEqual(one.prediction, .insufficient(have: 1))
        XCTAssertNil(one.averageCycle)
        XCTAssertNil(CycleMath.phase(one, today: day(35)))
    }

    func testForecast() throws {
        let s = CycleMath.summary(bleeding: bleeding([0, 28, 58]), today: day(70))
        XCTAssertEqual(s.cycles.map(\.length), [28, 30])
        XCTAssertEqual(s.averageCycle, 29)
        XCTAssertEqual(s.averagePeriod, 5)
        let f = try XCTUnwrap(s.forecast)
        XCTAssertEqual(f.next, day(87))
        XCTAssertEqual(f.nextEnd, day(91))
        XCTAssertEqual(f.margin, 1)
        XCTAssertEqual(f.ovulation, day(71)...day(75))
        XCTAssertEqual(CycleMath.dayOfCycle(s, today: day(70)), 13)
    }

    func testPhases() {
        let data = bleeding([0, 28, 56])
        func phase(_ n: Int) -> CycleMath.Phase? {
            let s = CycleMath.summary(bleeding: data, today: day(n))
            return CycleMath.phase(s, today: day(n, hour: 13))
        }
        XCTAssertEqual(phase(57), .period)
        XCTAssertEqual(phase(63), .follicular)
        XCTAssertEqual(phase(70), .ovulation)
        XCTAssertEqual(phase(76), .luteal)
        XCTAssertEqual(phase(85), .late)
        // 晚了一个多月就不再预测
        XCTAssertNil(phase(120))
        XCTAssertEqual(CycleMath.summary(bleeding: data, today: day(120)).prediction, .stale)
    }

    func testOngoingPeriodDoesNotLowerAverage() {
        let s = CycleMath.summary(bleeding: bleeding([0, 28]) + [day(56)], today: day(56))
        XCTAssertEqual(s.averagePeriod, 5)
    }

    func testMissedRecordsAreNotAveraged() {
        // 第二段间隔 84 天，多半漏记了两次
        let s = CycleMath.summary(bleeding: bleeding([0, 28, 112, 140]), today: day(145))
        XCTAssertEqual(s.cycles.map(\.isCounted), [true, false, true])
        XCTAssertEqual(s.averageCycle, 28)
    }

    /// 在上海存的记录，换到更西的时区仍是同一天
    func testStampSurvivesTimeZoneChange() throws {
        func calendar(_ zone: String) throws -> Calendar {
            var c = Calendar.training
            c.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            return c
        }
        let shanghai = try calendar("Asia/Shanghai")
        let midnight = try XCTUnwrap(shanghai.date(from: DateComponents(year: 2026, month: 3, day: 10)))
        let stamp = CycleMath.stamp(midnight, calendar: shanghai)
        for zone in ["Asia/Shanghai", "Asia/Bangkok", "Europe/London", "Asia/Tokyo"] {
            XCTAssertEqual(try calendar(zone).component(.day, from: stamp), 10, zone)
        }
        // 零点本身在曼谷就成了 3/9，这正是要避免的
        XCTAssertEqual(try calendar("Asia/Bangkok").component(.day, from: midnight), 9)
        XCTAssertEqual(CycleMath.periods([stamp, midnight], calendar: shanghai).map(\.days), [1])
    }

    func testMonthGrid() {
        // 2026/3/1 是周日，周一开头时前面空 6 格
        let grid = CycleMath.monthGrid(day(10))
        XCTAssertEqual(grid.prefix(6).compactMap { $0 }.count, 0)
        XCTAssertEqual(grid[6], day(0))
        XCTAssertEqual(grid.count, 37)
    }

    // MARK: 健康

    func testHealthConversion() throws {
        XCTAssertEqual(HealthMapping.toHealth(18, kind: .bodyFat), 0.18, accuracy: 0.0001)
        XCTAssertEqual(HealthMapping.fromHealth(0.18, kind: .bodyFat), 18, accuracy: 0.0001)
        XCTAssertEqual(HealthMapping.toHealth(72, kind: .weight), 72)
        XCTAssertNil(HealthMapping.body(.neck))

        let metric = BodyMetric(date: day(0), kind: .bodyFat, value: 18)
        let sample = try XCTUnwrap(metric.healthSamples().first)
        XCTAssertEqual(sample.quantity.doubleValue(for: .percent()), 0.18, accuracy: 0.0001)
        XCTAssertEqual(sample.metadata?[HKMetadataKeyExternalUUID] as? String, metric.healthKey)
        XCTAssertTrue(BodyMetric(date: day(0), kind: .neck, value: 38).healthSamples().isEmpty)
    }

    func testFoodSamplesSkipZeroAndShareKey() {
        let log = FoodLog(date: day(0), meal: "lunch", name: "鸡胸肉")
        (log.kcal, log.protein, log.fat) = (165, 31, 3.6)
        let samples = log.healthSamples()
        XCTAssertEqual(samples.count, 3)
        XCTAssertEqual(Set(samples.compactMap { $0.metadata?[HKMetadataKeyExternalUUID] as? String }), [log.healthKey])
    }

    func testWritableDate() {
        let now = day(5, hour: 12)
        XCTAssertEqual(HealthMapping.writableDate(day(5, hour: 19), now: now), now)
        XCTAssertEqual(HealthMapping.writableDate(day(4), now: now), day(4))
        XCTAssertNil(HealthMapping.writableDate(day(6), now: now))
    }

    func testDuplicateWorkouts() {
        let existing = [DateInterval(start: day(0, hour: 18), duration: 3600)]
        XCTAssertTrue(HealthMapping.isDuplicate(DateInterval(start: day(0, hour: 18).addingTimeInterval(300), duration: 3600), of: existing))
        XCTAssertFalse(HealthMapping.isDuplicate(DateInterval(start: day(0, hour: 19), duration: 1800), of: existing))
        XCTAssertFalse(HealthMapping.isDuplicate(DateInterval(start: day(1, hour: 18), duration: 3600), of: existing))
        XCTAssertTrue(HealthMapping.isDuplicate(DateInterval(start: day(0, hour: 18).addingTimeInterval(600), duration: 600), of: existing))
    }

    func testNewIntervalsDropsMutualDuplicates() {
        let start = day(0, hour: 18)
        let found = [
            DateInterval(start: start, duration: 3600),
            // 另一个 App 记录的同一次运动
            DateInterval(start: start.addingTimeInterval(120), duration: 3600),
            DateInterval(start: start.addingTimeInterval(4000), duration: 1200),
            // 没有时长
            DateInterval(start: start.addingTimeInterval(9000), duration: 0),
        ]
        XCTAssertEqual(HealthMapping.newIntervals(found, existing: []), [0, 2])
        XCTAssertEqual(HealthMapping.newIntervals(found, existing: [found[2]]), [0])
        XCTAssertEqual(HealthMapping.newIntervals([], existing: found), [])
    }

    func testDurationLimit() {
        // 健康限制最长 4 天
        XCTAssertTrue(HealthMapping.accepts(3600, HealthMapping.energy))
        XCTAssertFalse(HealthMapping.accepts(5 * 86400, HealthMapping.energy))
        XCTAssertFalse(HealthMapping.accepts(5 * 86400, HKObjectType.workoutType()))
        XCTAssertFalse(HealthMapping.accepts(0, HealthMapping.energy))
    }

    func testUpdateMakesRecordBackfillable() throws {
        let container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let own = BodyMetric(date: day(0), kind: .weight, value: 70)
        own.healthKitID = own.healthKey
        let imported = BodyMetric(date: day(0), kind: .weight, value: 71)
        (imported.source, imported.healthKitID) = ("health", "SAMPLE")
        context.insert(own)
        context.insert(imported)
        BodyStore.update(own, value: 69.5, date: day(1), in: context)
        BodyStore.update(imported, value: 70.5, date: day(1), in: context)
        XCTAssertEqual([own.value, imported.value], [69.5, 70.5])
        XCTAssertEqual(own.date, day(1))
        XCTAssertEqual(own.healthKitID, "")
        // 导入的记录要保留样本 ID，否则再次导入会重复
        XCTAssertEqual(imported.healthKitID, "SAMPLE")
    }

    // MARK: 照片

    func testPhotoCompressionLimitsSize() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let original = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 4000), format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 3000, height: 4000))
        }
        let data = try XCTUnwrap(ProgressPhotoImage.compress(try XCTUnwrap(original.jpegData(compressionQuality: 0.9))))
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        XCTAssertEqual(image.height, 1600)
        XCTAssertEqual(image.width, 1200)
        XCTAssertNil(ProgressPhotoImage.compress(Data("不是图片".utf8)))
    }

    func testExifDate() throws {
        let date = try XCTUnwrap(ProgressPhotoImage.parseExifDate("2026:03:02 08:30:00"))
        XCTAssertEqual(date, day(1, hour: 8).addingTimeInterval(30 * 60))
        XCTAssertNil(ProgressPhotoImage.parseExifDate("坏数据"))
    }

    func testDemoDataFills() throws {
        let container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try DemoData.fillBody(container.mainContext)
        let weights = try container.mainContext.fetch(FetchDescriptor<BodyMetric>.recent(.weight, limit: 200))
        XCTAssertGreaterThan(weights.count, 90)
        XCTAssertTrue(weights.allSatisfy { $0.date <= Date() })
        let bleeding = try container.mainContext.fetch(FetchDescriptor<CycleDay>()).map(\.date)
        XCTAssertNotNil(CycleMath.summary(bleeding: bleeding).averageCycle)
    }
}
