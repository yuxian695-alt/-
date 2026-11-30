import XCTest
@testable import Core

final class CourseLookTests: XCTestCase {
    func testKeywordColorsMatchDesktop() {
        XCTAssertEqual(CourseLook.art("观光学原理"), CourseLook.arts[0])
        XCTAssertEqual(CourseLook.art("经营学原理"), CourseLook.arts[1])
        XCTAssertEqual(CourseLook.art("文化娱乐理解"), CourseLook.arts[2])
        // 名字里有“文化”，先按文化算成绿色（和电脑版一样）
        XCTAssertEqual(CourseLook.art("韩国的历史与文化"), CourseLook.arts[2])
        XCTAssertEqual(CourseLook.art("韩国史"), CourseLook.arts[3])
        XCTAssertEqual(CourseLook.art("韩语会话"), CourseLook.arts[5])
        XCTAssertEqual(CourseLook.art("日语会话"), CourseLook.arts[5])
        XCTAssertEqual(CourseLook.art("未归类"), CourseLook.grey)
        XCTAssertEqual(CourseLook.art(""), CourseLook.grey)
    }

    func testHashMatchesWebVersion() {
        // 期望值由网页版 ui.js 的同一个散列算出来
        XCTAssertEqual(CourseLook.hash("统计学"), 4)
        XCTAssertEqual(CourseLook.hash("Calculus"), 1)
        XCTAssertEqual(CourseLook.hash("데이터 과학"), 0)
        XCTAssertEqual(CourseLook.hash("心理学入门"), 1)
    }

    func testGlyph() {
        XCTAssertEqual(CourseLook.glyph("경영학원론"), "경영")
        XCTAssertEqual(CourseLook.glyph("经营学原理"), "经营")
        XCTAssertEqual(CourseLook.glyph("未归类"), "기타")
    }

    func testDates() {
        XCTAssertNotNil(CourseLook.parseDate("2026-11-30T12:01:02+09:00"))
        XCTAssertNotNil(CourseLook.parseDate("2026-11-30 12:01:02"))
        XCTAssertNotNil(CourseLook.parseDate("2026-11-30 12:01:02.123456"))
        XCTAssertNotNil(CourseLook.parseDate("2026-11-30"))
        XCTAssertNil(CourseLook.parseDate(""))
    }
}
