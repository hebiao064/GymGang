import XCTest
@testable import GymGang

/// 手表第一次用时教转表冠的引导
final class CrownGuideTests: XCTestCase {
    func testLearnsByDoingThenNeverComesBack() {
        var guide = CrownGuide()
        guide.appear(on: "1")
        XCTAssertEqual(guide.hint(isWeight: false, hasWeight: true), .turn)
        XCTAssertTrue(guide.turned(isWeight: false, hasWeight: true), "第一次转过要夸一句")
        XCTAssertEqual(guide.hint(isWeight: false, hasWeight: true), .tapWeight)
        XCTAssertFalse(guide.turned(isWeight: false, hasWeight: true), "继续转次数不再打断")
        XCTAssertEqual(guide.hint(isWeight: false, hasWeight: true), .tapWeight)
        XCTAssertEqual(guide.hint(isWeight: true, hasWeight: true), .turn, "点了重量，接着提示转表冠")
        XCTAssertTrue(guide.turned(isWeight: true, hasWeight: true))
        XCTAssertEqual(guide.step, .done)
        guide.appear(on: "2")
        XCTAssertNil(guide.hint(isWeight: false, hasWeight: true))
        XCTAssertFalse(guide.turned(isWeight: true, hasWeight: true))
        XCTAssertFalse(guide.shouldRemind)
    }

    func testFinishingTheSetEndsTheSecondStep() {
        var guide = CrownGuide()
        guide.appear(on: "1")
        _ = guide.turned(isWeight: false, hasWeight: true)
        guide.completed()
        XCTAssertEqual(guide.step, .done)
        XCTAssertFalse(guide.shouldRemind, "转过表冠的不用再提醒")
    }

    func testStartingWithWeightSkipsTheSecondStep() {
        var guide = CrownGuide()
        XCTAssertTrue(guide.turned(isWeight: true, hasWeight: true))
        XCTAssertEqual(guide.step, .done)
    }

    func testNoWeightSkipsTheSecondStep() {
        var guide = CrownGuide()
        XCTAssertTrue(guide.turned(isWeight: false, hasWeight: false))
        XCTAssertEqual(guide.step, .done)
        // 学到一半换到跑步机：不提示点重量，换回来还在
        guide = CrownGuide()
        _ = guide.turned(isWeight: false, hasWeight: true)
        XCTAssertNil(guide.hint(isWeight: false, hasWeight: false))
        XCTAssertEqual(guide.hint(isWeight: false, hasWeight: true), .tapWeight)
    }

    func testShowsInThreeSetsAtMost() {
        var guide = CrownGuide()
        for set in ["1", "2", "3"] {
            guide.appear(on: set)
            guide.appear(on: set) // 滑走再回来还是同一组
            XCTAssertEqual(guide.hint(isWeight: false, hasWeight: true), .turn, "第 \(set) 组")
            guide.completed()
        }
        XCTAssertEqual(guide.step, .done, "第三组做完就结束，第四组不会闪一下")
        XCTAssertTrue(guide.shouldRemind)
        XCTAssertFalse(guide.turned(isWeight: false, hasWeight: true))
        XCTAssertFalse(guide.shouldRemind, "转过一次就不再提醒")
    }

    func testSwitchingSetsWithoutFinishingAlsoCounts() {
        var guide = CrownGuide()
        for set in ["1", "2", "3", "4"] { guide.appear(on: set) }
        XCTAssertNil(guide.hint(isWeight: false, hasWeight: true))
    }

    func testRemembersWhereItWas() throws {
        var guide = CrownGuide()
        guide.appear(on: "1")
        _ = guide.turned(isWeight: false, hasWeight: true)
        XCTAssertEqual(try JSONDecoder().decode(CrownGuide.self, from: JSONEncoder().encode(guide)), guide)
    }
}
