import HealthKit
import SwiftData
import XCTest
@testable import GymGang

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
    }
}
