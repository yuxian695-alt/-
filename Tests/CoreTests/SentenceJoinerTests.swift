import XCTest
@testable import Core

/// 1.4.2：云端识别的小块拼成完整的句子（12 月 9 日实际上课反馈：字幕常从一句话的中间断开）
final class SentenceJoinerTests: XCTestCase {

    func testKoreanSentenceEnds() {
        XCTAssertTrue(TextTools.endsKoreanSentence("거예요"))
        XCTAssertTrue(TextTools.endsKoreanSentence("그렇죠"))
        XCTAssertTrue(TextTools.endsKoreanSentence("배웁니다"))
        XCTAssertTrue(TextTools.endsKoreanSentence("할까"))
        // “…니까”是“因为…”，半句话；“합니까、입니까”是敬语问句，算一句
        XCTAssertFalse(TextTools.endsKoreanSentence("쪼개보니까"))
        XCTAssertFalse(TextTools.endsKoreanSentence("그러니까"))
        XCTAssertFalse(TextTools.endsKoreanSentence("나니까"))
        XCTAssertTrue(TextTools.endsKoreanSentence("합니까"))
        XCTAssertTrue(TextTools.endsKoreanSentence("무엇입니까"))
        // 名词和助词：수요（需求）、…보다（比）、…마다（每）
        XCTAssertFalse(TextTools.endsKoreanSentence("수요"))
        XCTAssertFalse(TextTools.endsKoreanSentence("필요"))
        XCTAssertFalse(TextTools.endsKoreanSentence("이것보다"))
        XCTAssertFalse(TextTools.endsKoreanSentence("때마다"))
        XCTAssertFalse(TextTools.endsKoreanSentence("다"))
        XCTAssertTrue(TextTools.looksComplete("이런 생각을 좀 하게 됐어요."))
        XCTAssertTrue(TextTools.looksComplete("오늘은 수요와 공급을 배웁니다"))
        XCTAssertFalse(TextTools.looksComplete("그래서 삼성전자가"))
        XCTAssertFalse(TextTools.looksComplete("공급과 수요"))
        XCTAssertFalse(TextTools.looksComplete(""))
    }

    func testDemandIsNotCutAsASentence() {
        // “수요 곡선”里的 수요 不是句尾：1.4 会在这里切
        XCTAssertNil(TextTools.lastSentenceEnd("그래서 이 수요 곡선이 오른쪽으로", minLetters: 8))
    }

    /// 第 87 课 17 分钟处的真实字幕：1.4 切成了 6 行（“아예 그냥 가능성”→“完全就是可能性。”），现在是一整句
    func testJoinsFragmentsOfOneSentence() {
        var j = SentenceJoiner()
        XCTAssertEqual(j.add("아예 그냥 가능성", start: 0, end: 1, pause: true, at: 0), [])
        XCTAssertEqual(j.add("없어지는 그런 위기 상황까지 경험하고 나니까", start: 1, end: 3, pause: true, at: 1), [])
        XCTAssertEqual(j.add("이거", start: 3, end: 3.4, pause: true, at: 1.5), [])
        XCTAssertEqual(j.add("남을 따라가고 트렌드를 따라가고 이럴 게 아니라,", start: 3.4, end: 6, pause: true, at: 2), [])
        XCTAssertEqual(j.pending, "아예 그냥 가능성 없어지는 그런 위기 상황까지 경험하고 나니까 이거 남을 따라가고 트렌드를 따라가고 이럴 게 아니라,")
        let out = j.add("한 단계 앞을 내보고 그거를 준비해야 되지 않을까?", start: 6, end: 9, pause: true, at: 3)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out.first?.text, "아예 그냥 가능성 없어지는 그런 위기 상황까지 경험하고 나니까 이거 남을 따라가고 트렌드를 따라가고 이럴 게 아니라, 한 단계 앞을 내보고 그거를 준비해야 되지 않을까?")
        XCTAssertEqual(out.first?.start, 0)
        XCTAssertEqual(out.first?.end, 9)
        XCTAssertEqual(j.pending, "")
    }

    func testCutsAtSentenceEndAndKeepsTheRest() {
        var j = SentenceJoiner()
        let out = j.add("가격이 오르면 수요는 줄어듭니다. 그리고 공급은", start: 0, end: 4, pause: false, at: 0)
        XCTAssertEqual(out.map(\.text), ["가격이 오르면 수요는 줄어듭니다."])
        XCTAssertEqual(out.first?.start, 0)
        XCTAssertEqual(out.first?.end ?? 0, 2.8, accuracy: 0.001)      // 20 个字里的前 14 个
        XCTAssertEqual(j.pending, "그리고 공급은")
        XCTAssertEqual(j.start ?? 0, 2.8, accuracy: 0.001)
        // 后半句接着拼
        let next = j.add("늘어납니다.", start: 4, end: 5, pause: true, at: 1)
        XCTAssertEqual(next.map(\.text), ["그리고 공급은 늘어납니다."])
        XCTAssertEqual(next.first?.start ?? 0, 2.8, accuracy: 0.001)
        XCTAssertEqual(next.first?.end, 5)
    }

    func testPauseReleasesOnlyAFinishedSentence() {
        var j = SentenceJoiner()
        XCTAssertEqual(j.add("오늘은 수요와 공급을 배웁니다", start: 0, end: 2, pause: false, at: 0), [])
        // 老师停了一下（UtteranceEnd）：这段已经像一句说完的话，交出去
        XCTAssertEqual(j.add("", start: nil, end: nil, pause: true, at: 1.2).map(\.text), ["오늘은 수요와 공급을 배웁니다"])
        // 半句话停顿：先拿着
        XCTAssertEqual(j.add("그래서 삼성전자가", start: 3, end: 4, pause: true, at: 2), [])
        XCTAssertEqual(j.add("", start: nil, end: nil, pause: true, at: 3.3), [])
        XCTAssertEqual(j.pending, "그래서 삼성전자가")
    }

    func testIdleReleasesAfterThreeQuietSeconds() {
        var j = SentenceJoiner()
        _ = j.add("그래서 삼성전자가", start: 10, end: 11, pause: true, at: 0)
        XCTAssertEqual(j.idle(at: 2.9), [])
        // 临时结果里还有字：老师还在说，不算停
        j.heard(at: 2.5)
        XCTAssertEqual(j.idle(at: 3.1), [])
        let out = j.idle(at: 5.6)
        XCTAssertEqual(out, [SentenceJoiner.Piece(text: "그래서 삼성전자가", start: 10, end: 11)])
        XCTAssertEqual(j.pending, "")
        XCTAssertNil(j.start)
        XCTAssertEqual(j.idle(at: 20), [])
    }

    func testVeryLongTalkIsCutAtASpace() {
        var j = SentenceJoiner()
        let words = Array(repeating: "학생들이", count: 40)       // 160 个字，没有句尾
        let out = j.add(words.joined(separator: " "), start: 0, end: 40, pause: false, at: 0)
        XCTAssertEqual(out.count, 1)
        let n = TextTools.letterCount(out[0].text)
        XCTAssertGreaterThanOrEqual(n, 70)
        XCTAssertLessThan(n, 160)
        XCTAssertFalse(j.pending.isEmpty)
        XCTAssertFalse(out[0].text.hasSuffix(" "))
    }

    func testFlushAndFillerOnly() {
        var j = SentenceJoiner()
        XCTAssertEqual(j.flush(), [])
        _ = j.add("음", start: 0, end: 0.3, pause: false, at: 0)
        XCTAssertEqual(j.flush().map(\.text), ["음"])
        XCTAssertEqual(j.add("   ", start: 1, end: 2, pause: true, at: 1), [])
        XCTAssertEqual(j.pending, "")
    }
}

/// 1.4.2：暂停十分钟后点“继续”录不到声音
final class MicWatchdogTests: XCTestCase {

    func testRestartsWhenMicGoesQuiet() {
        var w = MicWatchdog(quietFor: 3, retryEvery: 5)
        XCTAssertFalse(w.check(quiet: 0.2, running: true, at: 0))
        XCTAssertFalse(w.check(quiet: 2.9, running: true, at: 1))
        XCTAssertTrue(w.check(quiet: 3.1, running: true, at: 10))
        // 刚试过：5 秒内不再试
        XCTAssertFalse(w.check(quiet: 4, running: true, at: 12))
        XCTAssertTrue(w.check(quiet: 9, running: true, at: 15.1))
    }

    func testRestartsAtOnceWhenEngineStopped() {
        var w = MicWatchdog()
        XCTAssertTrue(w.check(quiet: 0, running: false, at: 100))
        XCTAssertFalse(w.check(quiet: 0, running: false, at: 101))
        XCTAssertTrue(w.check(quiet: 0, running: false, at: 105))
    }

    func testResumeChecksTheMic() {
        // 暂停时麦克风一直在送声音块：直接接着录
        XCTAssertFalse(MicWatchdog.needsRestartOnResume(sinceLastBuffer: 0.1, running: true))
        // 休息时被别的 App 占用：引擎没停、但 10 分钟没有声音块进来
        XCTAssertTrue(MicWatchdog.needsRestartOnResume(sinceLastBuffer: 600, running: true))
        // 引擎停了
        XCTAssertTrue(MicWatchdog.needsRestartOnResume(sinceLastBuffer: 0.1, running: false))
    }
}
