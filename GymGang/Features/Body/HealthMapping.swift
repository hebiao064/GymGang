import Foundation
import HealthKit
import SwiftData

/// 模型 ↔ HealthKit 样本的转换，不涉及授权和读写
enum HealthMapping {
    static let diet: [HKQuantityType] = [HKQuantityType(.dietaryEnergyConsumed), HKQuantityType(.dietaryProtein), HKQuantityType(.dietaryCarbohydrates), HKQuantityType(.dietaryFatTotal)]
    static let water = HKQuantityType(.dietaryWater)
    static let energy = HKQuantityType(.activeEnergyBurned)
    static let heartRate = HKQuantityType(.heartRate)
    static let bpm = HKUnit.count().unitDivided(by: .minute())

    static func body(_ kind: BodyMetricKind) -> (type: HKQuantityType, unit: HKUnit)? {
        switch kind {
        case .weight: (HKQuantityType(.bodyMass), .gramUnit(with: .kilo))
        case .bodyFat: (HKQuantityType(.bodyFatPercentage), .percent())
        case .waist: (HKQuantityType(.waistCircumference), .meterUnit(with: .centi))
        default: nil
        }
    }
    static let bodyKinds: [BodyMetricKind] = [.weight, .bodyFat, .waist]
    static var bodyTypes: [HKQuantityType] { bodyKinds.compactMap { body($0)?.type } }

    /// 健康里的百分比是 0…1，本 App 存 0…100
    static func toHealth(_ value: Double, kind: BodyMetricKind) -> Double { kind.unit == .percent ? value / 100 : value }
    static func fromHealth(_ value: Double, kind: BodyMetricKind) -> Double { kind.unit == .percent ? value * 100 : value }

    /// 健康不接受未来的时间：今天稍晚的记录按现在写，之后日期的不写
    static func writableDate(_ date: Date, now: Date = Date(), calendar: Calendar = .training) -> Date? {
        if date <= now { return date }
        return calendar.isDate(date, inSameDayAs: now) ? now : nil
    }

    static func sample(_ type: HKQuantityType, _ value: Double, _ unit: HKUnit, date: Date, key: String, extra: [String: Any] = [:]) -> HKQuantitySample? {
        guard value > 0, value.isFinite, let date = writableDate(date) else { return nil }
        let metadata = extra.merging([HKMetadataKeyExternalUUID: key, HKMetadataKeyWasUserEntered: true]) { a, _ in a }
        return HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: value), start: date, end: date, metadata: metadata)
    }

    /// 健康限制单个样本最长 4 天，超出时创建样本会直接抛异常崩溃，要提前挡住
    static func accepts(_ duration: TimeInterval, _ type: HKSampleType) -> Bool {
        duration > 0 && (!type.isMaximumDurationRestricted || duration < type.maximumAllowedDuration)
    }

    /// 与已有训练重叠超过较短一方的一半，视为同一次训练（例如同时用手表自带的体能训练记录）
    static func isDuplicate(_ interval: DateInterval, of existing: [DateInterval]) -> Bool {
        existing.contains { other in
            guard let overlap = interval.intersection(with: other)?.duration else { return false }
            return overlap > 0 && overlap >= min(interval.duration, other.duration) / 2
        }
    }

    /// 去掉与已有训练重复的，以及彼此重复的（两个 App 记录了同一次运动时只留先开始的）。返回保留项的下标。
    static func newIntervals(_ found: [DateInterval], existing: [DateInterval]) -> [Int] {
        var taken = existing
        return found.indices.filter { i in
            guard found[i].duration > 0, !isDuplicate(found[i], of: taken) else { return false }
            taken.append(found[i])
            return true
        }
    }

    static func title(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .traditionalStrengthTraining, .functionalStrengthTraining: trKey("力量训练")
        case .coreTraining: trKey("核心训练")
        case .highIntensityIntervalTraining: trKey("高强度间歇")
        case .crossTraining: trKey("综合体能训练")
        case .mixedCardio: trKey("混合有氧")
        case .running: trKey("跑步")
        case .walking: trKey("步行")
        case .hiking: trKey("徒步")
        case .cycling: trKey("骑行")
        case .swimming: trKey("游泳")
        case .rowing: trKey("划船")
        case .elliptical: trKey("椭圆机")
        case .stairClimbing, .stairs, .stepTraining: trKey("爬楼")
        case .jumpRope: trKey("跳绳")
        case .yoga: trKey("瑜伽")
        case .pilates: trKey("普拉提")
        case .flexibility, .cooldown, .preparationAndRecovery: trKey("拉伸放松")
        case .cardioDance, .socialDance, .barre: trKey("舞蹈")
        case .boxing, .kickboxing, .martialArts: trKey("搏击")
        case .climbing: trKey("攀岩")
        case .basketball: trKey("篮球")
        case .soccer: trKey("足球")
        case .badminton: trKey("羽毛球")
        case .tableTennis: trKey("乒乓球")
        case .tennis: trKey("网球")
        case .volleyball: trKey("排球")
        case .golf: trKey("高尔夫")
        case .downhillSkiing, .crossCountrySkiing, .snowboarding: trKey("滑雪")
        case .skatingSports: trKey("滑冰")
        default: trKey("其他运动")
        }
    }
}

/// 能写成健康样本的记录。
/// healthKitID 存的是写入样本 metadata 里的 ExternalUUID，也就是记录自己的 id：
/// 一条饮食对应多个营养样本，用同一个 ID 才能一起更新和删除；写一半中断再重写也不会重复。
@MainActor
protocol HealthRecord: PersistentModel {
    var healthKitID: String { get set }
    var healthKey: String { get }
    /// 从健康导入的记录不回写
    var isImported: Bool { get }
    static var healthTypes: [HKQuantityType] { get }
    func healthSamples() -> [HKQuantitySample]
}

extension FoodLog: HealthRecord {
    var healthKey: String { (id as UUID).uuidString }
    var isImported: Bool { false }
    static var healthTypes: [HKQuantityType] { HealthMapping.diet }
    func healthSamples() -> [HKQuantitySample] {
        let units: [(Double, HKUnit)] = [(kcal, .kilocalorie()), (protein, .gram()), (carbs, .gram()), (fat, .gram())]
        return zip(HealthMapping.diet, units).compactMap { type, value in
            HealthMapping.sample(type, value.0, value.1, date: date, key: healthKey, extra: name.isEmpty ? [:] : [HKMetadataKeyFoodType: name])
        }
    }
}

extension WaterLog: HealthRecord {
    var healthKey: String { (id as UUID).uuidString }
    var isImported: Bool { false }
    static var healthTypes: [HKQuantityType] { [HealthMapping.water] }
    func healthSamples() -> [HKQuantitySample] {
        [HealthMapping.sample(HealthMapping.water, ml, .literUnit(with: .milli), date: date, key: healthKey)].compactMap { $0 }
    }
}

extension BodyMetric: HealthRecord {
    var healthKey: String { (id as UUID).uuidString }
    var isImported: Bool { source == "health" }
    static var healthTypes: [HKQuantityType] { HealthMapping.bodyTypes }
    func healthSamples() -> [HKQuantitySample] {
        guard let (type, unit) = HealthMapping.body(kind) else { return [] }
        return [HealthMapping.sample(type, HealthMapping.toHealth(value, kind: kind), unit, date: date, key: healthKey)].compactMap { $0 }
    }
}
