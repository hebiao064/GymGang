import Foundation

/// 杠铃片计算。目标、杠重、片重用同一单位即可（kg 或 lb）。
enum PlateCalculator {
    struct Result: Equatable {
        /// 单侧的片，从大到小
        var perSide: [Double]
        /// 实际能配出的总重，不超过目标
        var total: Double
    }

    static let kgPlates: [Double] = [25, 20, 15, 10, 5, 2.5, 1.25, 0.5]
    static let lbPlates: [Double] = [45, 35, 25, 20, 15, 10, 5, 2.5, 1.25]

    /// 目标小于杠重时返回 nil
    static func solve(target: Double, bar: Double, plates: [Double]) -> Result? {
        guard target.isFinite, bar >= 0, target < 5000, target + 1e-6 >= bar else { return nil }
        let step = 0.25
        let goal = Int(((target - bar) / 2 / step + 1e-6).rounded(.down))
        let sizes = plates.map { Int(($0 / step).rounded()) }.filter { $0 > 0 }.sorted(by: >)
        guard goal > 0, !sizes.isEmpty else { return Result(perSide: [], total: bar) }

        // 求恰好凑出每个重量的最少片数。片不齐时从大到小硬凑会配不出来，例如只有 20 和 15 时的单侧 30。
        var count = [Int](repeating: .max, count: goal + 1)
        var used = [Int](repeating: 0, count: goal + 1)
        count[0] = 0
        for weight in 1...goal {
            for size in sizes where size <= weight && count[weight - size] != .max && count[weight - size] + 1 < count[weight] {
                count[weight] = count[weight - size] + 1
                used[weight] = size
            }
        }
        var rest = count.lastIndex { $0 != .max } ?? 0
        let total = bar + Double(rest) * step * 2
        var perSide: [Double] = []
        while rest > 0 {
            perSide.append(Double(used[rest]) * step)
            rest -= used[rest]
        }
        return Result(perSide: perSide.sorted(by: >), total: total)
    }
}

/// 健身房有哪些片。磅和公斤各一套
enum PlateRack {
    static func key(isPounds: Bool) -> String { "training.missingPlates.\(isPounds ? "lb" : "kg")" }
    static func all(isPounds: Bool) -> [Double] { isPounds ? PlateCalculator.lbPlates : PlateCalculator.kgPlates }
    /// 多数健身房没有的片，默认不用。逗号分隔
    static func usuallyMissing(isPounds: Bool) -> String { isPounds ? "1.25,35" : "0.5,25" }

    static func plates(isPounds: Bool, missing: String? = nil) -> [Double] {
        let missing = missing ?? UserDefaults.standard.string(forKey: key(isPounds: isPounds)) ?? usuallyMissing(isPounds: isPounds)
        let gone = Set(missing.split(separator: ",").map(String.init))
        return all(isPounds: isPounds).filter { !gone.contains(text($0)) }
    }
    static func toggled(_ plate: Double, in missing: String) -> String {
        var gone = Set(missing.split(separator: ",").map(String.init))
        if gone.remove(text(plate)) == nil { gone.insert(text(plate)) }
        return gone.sorted().joined(separator: ",")
    }

    static func text(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US")))
    }
    /// 「45×2 + 5」
    static func summary(_ plates: [Double]) -> String {
        Set(plates).sorted(by: >).map { size in
            let n = plates.filter { $0 == size }.count
            return text(size) + (n > 1 ? "×\(n)" : "")
        }
        .joined(separator: " + ")
    }

    /// 另一种单位里差不多的那片：45 lb ≈ 20 kg，健身房里就是这样换着用的
    static func twin(_ plate: Double, isPounds: Bool) -> Double {
        let pairs: [Double: Double] = isPounds ? [45: 20, 35: 15, 25: 10, 20: 9, 15: 7, 10: 5, 5: 2.5, 2.5: 1.25, 1.25: 0.5] : [25: 55, 20: 45, 15: 35, 10: 25, 5: 10, 2.5: 5, 1.25: 2.5, 0.5: 1.25]
        return pairs[plate] ?? (isPounds ? (plate / 2.2046).rounded() : (plate * 2.2046).rounded())
    }

    /// 直径和厚度，按 45 lb 片的直径为 1。公斤片按差不多的磅片画
    static func size(_ plate: Double, isPounds: Bool) -> (diameter: Double, thickness: Double) {
        let table: [Double: (Double, Double)] = [45: (1, 0.2), 35: (0.88, 0.195), 25: (0.74, 0.185), 20: (0.69, 0.175), 15: (0.64, 0.165), 10: (0.59, 0.15), 5: (0.43, 0.12), 2.5: (0.37, 0.1), 1.25: (0.32, 0.08)]
        let twins: [Double: Double] = [25: 45, 20: 45, 15: 35, 10: 25, 5: 10, 2.5: 5, 1.25: 2.5, 0.5: 1.25]
        let (d, t) = table[isPounds ? plate : twins[plate] ?? plate] ?? (0.5, 0.12)
        return (d, !isPounds && plate == 25 ? 0.235 : t)
    }
}

/// 加减重量和换单位。都用显示的数字，不是 kg
enum LoadStep {
    static func size(isPounds: Bool, isJin: Bool = false) -> Double { isPounds || isJin ? 5 : 2.5 }

    /// 加减一档。数字不在整档上时（多半是从另一种单位换来的）先到最近的整档
    static func moved(_ value: Double, up: Bool, step: Double, floor: Double = 0) -> Double {
        let half = step / 2, isOnGrid = abs(value / half - (value / half).rounded()) < 0.004
        let next = isOnGrid ? ((value / half).rounded() * half) + (up ? step : -step) : (up ? (value / step).rounded(.up) : (value / step).rounded(.down)) * step
        return max(min(floor, value), max(0, next))
    }

    /// 换单位时换成杠上真能装出来的重量：全是 45 lb 片就一片换一片 20 kg（135 lb 就是 60 kg），其他取最近的一档
    static func converted(_ value: Double, toPounds: Bool, isBarbell: Bool) -> Double {
        guard value > 0 else { return value }
        let (bar, plate) = toPounds ? (20.0, 20.0) : (45.0, 45.0)
        let pairs = (value - bar) / 2 / plate
        if isBarbell, pairs > -0.001, abs(pairs - pairs.rounded()) < 0.001 { return toPounds ? 45 + 90 * pairs.rounded() : 20 + 40 * pairs.rounded() }
        return toPounds ? (value * 2.2046226218 / 5).rounded() * 5 : (value / 2.2046226218 / 2.5).rounded() * 2.5
    }
}
