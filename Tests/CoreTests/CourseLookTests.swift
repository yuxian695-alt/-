import XCTest
@testable import Core

final class CourseLookTests: XCTestCase {
    func testKeywordColorsMatchDesktop() {
        XCTAssertEqual(CourseLook.art("观光学原理"), CourseLook.arts[0])
        XCTAssertEqual(CourseLook.art("经营学原理"), CourseLook.arts[1])
        XCTAssertEqual(CourseLook.art("文化娱乐理解"), CourseLook.arts[2])
        // 和电脑版 design.py 一样先看“历史”：紫色柱子（1.3 先看“文化”算成了绿色音符，和电脑对不上）
        XCTAssertEqual(CourseLook.art("韩国的历史与文化"), CourseLook.arts[3])
        XCTAssertEqual(CourseLook.icon("韩国的历史与文化"), .column)
        XCTAssertEqual(CourseLook.icon("文娱产业"), .note)
        XCTAssertEqual(CourseLook.icon("韩国电影"), .note)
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

    func testDatesWithoutZoneAreKoreanSchoolTime() {
        // 电脑存的是韩国课表时间：09:03 就是首尔的 09:03（UTC 00:03），不是北京的 09:03
        let want = ISO8601DateFormatter().date(from: "2026-11-25T00:03:00Z")
        XCTAssertEqual(CourseLook.parseDate("2026-11-25 09:03:00"), want)
        XCTAssertEqual(CourseLook.parseDate("2026-11-25T09:03:00"), want)
        // 写了时区的照时区
        XCTAssertEqual(CourseLook.parseDate("2026-11-25T09:03:00+09:00"), want)
    }
}
