import SwiftUI
import XCTest
@testable import GymGang

/// 日间、夜间和分享图三套颜色
@MainActor
final class PaletteTests: XCTestCase {
    private func color(_ color: Color, _ style: UIUserInterfaceStyle = .light) -> UIColor { UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)) }
    private func parts(_ color: UIColor) -> [Double] {
        var (r, g, b, a) = (CGFloat.zero, CGFloat.zero, CGFloat.zero, CGFloat.zero)
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map(Double.init)
    }
    private func hex(_ color: UIColor) -> UInt32 { parts(color).reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) } }
    private func contrast(_ a: Color, _ b: Color) -> Double {
        func light(_ c: Color) -> Double {
            let v = parts(color(c)).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]
        }
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private let grounds: [(String, Color)] = [("page", .page), ("tray", .tray), ("card", .fill2), ("row", .row), ("raised", .raised), ("well", .well), ("fill", .fill), ("key", .key), ("stage", .stage), ("highlight", .highlight)]

    /// 日间：字和底色至少 4.5:1
    func testDayTextIsReadable() {
        let texts: [(String, Color)] = [("ink", .ink), ("ink2", .ink2), ("ink3", .ink3), ("link", .link), ("danger", .danger), ("doneInk", .doneInk), ("good", .good), ("warn", .warn), ("bad", .bad), ("trophy", .trophy), ("accent", Color("AccentColor"))]
        for (name, text) in texts { for (ground, fill) in grounds { XCTAssertGreaterThanOrEqual(contrast(text, fill), 4.5, "\(name) / \(ground)") } }
        for (name, text, fill) in [("主按钮", Color.onBrand, Color.brand), ("完成", .onDone, .done), ("选中", .onPale, .pale), ("做完的组", .doneInk, .donePale), ("练过的日子", .onTrained, .trained), ("新纪录", .onGold, .gold), ("新纪录的小奖牌", .goldInk, .goldPale), ("练完卡片", .ink2, .donePale)] {
            XCTAssertGreaterThanOrEqual(contrast(text, fill), 4.5, name)
        }
    }

    /// 日间：按钮、点和图标至少 3:1
    func testDayShapesStandOut() {
        for (name, shape) in [("brand", Color.brand), ("done", .done), ("plate", .plate), ("sleeve", .sleeve), ("phaseWork", .phaseWork), ("phaseRest", .phaseRest), ("phaseSetRest", .phaseSetRest)] {
            for (ground, fill) in grounds { XCTAssertGreaterThanOrEqual(contrast(shape, fill), 3, "\(name) / \(ground)") }
        }
        // 小橙点会放在凹下去的浅灰格子里；日历的橙格和金色标签只放在白底上
        for (ground, fill) in [("page", Color.page), ("tray", .tray), ("card", .fill2), ("well", .well)] { XCTAssertGreaterThanOrEqual(contrast(.trainedDot, fill), 3, "trainedDot / \(ground)") }
        XCTAssertGreaterThanOrEqual(contrast(.trained, .fill2), 3)
        XCTAssertGreaterThanOrEqual(contrast(.gold, .tray), 3)
    }

    /// 日间的底色是白的，灰里不带紫
    func testDayIsWhiteAndNeutral() {
        XCTAssertEqual(hex(color(.page)), 0xFFFFFF)
        // 大卡片和选中的小块是浅蓝的
        for (name, gray) in grounds.filter({ !["stage", "highlight"].contains($0.0) }) + [("hairline", Color.hairline), ("disc", .disc), ("discGroove", .discGroove), ("ghost", .ghost), ("sleeve", .sleeve), ("ink", .ink), ("ink2", .ink2), ("ink3", .ink3), ("bodySkin", .bodySkin), ("bodyMuscle", .bodyMuscle)] {
            let c = parts(color(gray))
            XCTAssertLessThanOrEqual(c[0], c[1] + 0.001, "\(name) 红比绿多就会发紫")
            XCTAssertLessThan(c.max()! - c.min()!, 0.07, "\(name) 要是灰的")
        }
    }

    /// 夜间和分享图是定稿，改日间时不能带着变
    func testNightAndShareImagesStayPut() {
        let fixed: [(String, Color, night: UInt32, share: UInt32)] = [
            ("brand", .brand, 0x5AB9F9, 0x5AB9F9), ("onBrand", .onBrand, 0x06213A, 0x06213A), ("pale", .pale, 0x1D3E57, 0xCFE9FC), ("onPale", .onPale, 0xBFE4FD, 0x0A4F84), ("link", .link, 0x7CC7FB, 0x0A62A3),
            ("done", .done, 0x71D769, 0x71D769), ("onDone", .onDone, 0x0B2A0C, 0x0B2A0C), ("donePale", .donePale, 0x233922, 0xD9F3D6), ("doneInk", .doneInk, 0x8BE183, 0x1B7021),
            ("trained", .trained, 0xFF9F2E, 0xFF9F2E), ("trainedDot", .trainedDot, 0xFF9F2E, 0xFF9F2E), ("onTrained", .onTrained, 0x3A1D00, 0x3A1D00), ("gold", .gold, 0xF2C94C, 0xF2C94C), ("onGold", .onGold, 0x2E2200, 0x2E2200),
            ("ink", .ink, 0xF7F5FB, 0x15101F), ("ink2", .ink2, 0xB4AFC1, 0x5D576D), ("ink3", .ink3, 0x9891AB, 0x6E677F),
            ("page", .page, 0x0E0A18, 0xE9E8F1), ("tray", .tray, 0x191524, 0xF4F3F9), ("card", .fill2, 0x262133, 0xFFFFFF), ("row", .row, 0x262133, 0xFFFFFF), ("raised", .raised, 0x3A3349, 0xFFFFFF), ("well", .well, 0x120E1C, 0xE4E2EC), ("fill", .fill, 0x3A3349, 0xDCD9E6), ("hairline", .hairline, 0x2F2A3E, 0xDAD7E4),
            ("rim", .rim, 0x3B354B, 0xFFFFFF), ("disc", .disc, 0x2E283D, 0xF0EEF6), ("discGroove", .discGroove, 0x211C2E, 0xE1DEEB), ("segment", .segment, 0x4A4260, 0xFFFFFF), ("plate", .plate, 0xE8E4F0, 0x2B2639), ("sleeve", .sleeve, 0x6B6183, 0xA9A3BA), ("ghost", .ghost, 0x453D57, 0xCFCBDB), ("danger", .danger, 0xFF7A70, 0xC62828),
            ("bodySkin", .bodySkin, 0x4C4462, 0xE0DEE9), ("bodyMuscle", .bodyMuscle, 0x5F5977, 0xD0CEDD), ("bodyBacking", .bodyBacking, 0x332D42, 0xFFFFFF),
        ]
        for (name, c, night, share) in fixed {
            XCTAssertEqual(hex(color(c, .dark)), night, "\(name) 夜间")
            XCTAssertEqual(Sharing.$isOn.withValue(true) { hex(color(c)) }, share, "\(name) 分享图")
        }
        for (name, c, system) in [("good", Color.good, UIColor.systemGreen), ("warn", .warn, .systemOrange), ("bad", .bad, .systemRed), ("trophy", .trophy, .systemOrange), ("phasePrepare", .phasePrepare, .systemOrange), ("phaseWork", .phaseWork, .systemGreen), ("phaseRest", .phaseRest, .systemBlue), ("phaseSetRest", .phaseSetRest, .systemPurple)] {
            XCTAssertEqual(hex(color(c, .dark)), hex(system.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))), name)
        }
        XCTAssertEqual(color(.cardLine, .dark).cgColor.alpha, 0, "细描边只有日间才有")
    }

    /// 动作人偶：三种外观的灰不一样，只有日间没有亮边
    func testFigureLooks() {
        let looks = [MotionColors.Look.day, .night, .paper].map { MotionColors(accent: .one, look: $0) }
        XCTAssertEqual(looks.map(\.rim), [0, 1, 1])
        XCTAssertEqual(looks[1].skin, SIMD4(0.70, 0.70, 0.70 * 1.02, 1))
        XCTAssertEqual(looks[2].skin, SIMD4(0.86, 0.86, 0.86 * 1.02, 1))
        XCTAssertEqual(Set(looks.map(\.skin)).count, 3)
        XCTAssertTrue(looks.allSatisfy { $0.tints.count == 6 })
    }
}
