import SwiftUI

/// 截图用的示例模式：只有带启动参数 `-demo home|live|detail|remote|course|start|settings` 时才会出现
/// （平时在 iPad 上运行永远不会触发）。
///
/// 再加 `-landscape YES`：界面按横屏的尺寸排好、整个转 90° 画出来，截图脚本再把图片转回来。
/// 模拟器没有命令可以转屏，这样也能自动截到横屏的样子。
///
/// 示例内容只放在内存里，不写进记录、不录音、不识别、不联网；里面的中文是手写的示例译文，不是翻译引擎的输出。
enum Demo {
    static var screen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demo"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static var landscape: Bool { screen != nil && ProcessInfo.processInfo.arguments.contains("-landscape") }

    static let sessionID = UUID(uuidString: "6F1C2A8E-0D3B-4C55-9E21-5B7A9C0D1E2F")!

    /// 韩语原文、示例中文、示例延迟、有没有星标
    static let lines: [(String, String, Double, Bool)] = [
        ("자, 출석 다 불렀으니까 시작하겠습니다.", "好，点完名了，我们开始上课。", 1.1, false),
        ("오늘은 교재 2장 마지막 부분부터 할게요.", "今天从教材第二章的最后一部分讲起。", 1.3, false),
        ("안녕하세요 여러분, 오늘은 수요와 공급에 대해서 배워 보겠습니다.", "大家好，今天我们来学习需求和供给。", 1.2, false),
        ("지난 시간에 기회비용을 배웠는데, 다들 기억나시죠?", "上节课我们学了机会成本，大家都还记得吧？", 1.4, false),
        ("수요 곡선은 가격과 수요량의 관계를 나타냅니다.", "需求曲线表示价格和需求量之间的关系。", 1.3, false),
        ("일반적으로 가격이 오르면 수요량은 줄어들고, 가격이 내리면 수요량은 늘어납니다.", "一般来说，价格上涨时需求量减少，价格下降时需求量增加。", 1.5, false),
        ("이것을 수요의 법칙이라고 합니다.", "这就叫需求法则。", 1.1, true),
        ("반대로 공급 곡선은 오른쪽 위로 올라가는 모양입니다.", "相反，供给曲线是向右上方倾斜的。", 1.4, false),
        ("두 곡선이 만나는 점에서 시장의 균형 가격이 결정됩니다.", "两条曲线的交点决定了市场的均衡价格。", 1.3, false),
        ("이 부분은 중간고사에 꼭 나오니까 잘 정리해 두세요.", "这部分期中考试一定会考，请好好整理。", 1.2, true)
    ]

    static let engine = "云端识别（Deepgram） + 云端翻译"

    static func session(id: UUID = sessionID, title: String, course: String, started: Date, offset: Double, count: Int) -> ClassSession {
        var s = ClassSession(id: id, title: title, course: course, started: started, sourceLang: "ko-KR", targetLang: "zh-Hans")
        s.engine = engine
        var t = offset
        for (src, dst, lag, star) in lines.prefix(count) {
            let len = Double(TextTools.letterCount(src)) * 0.16
            s.lines.append(Line(start: t, end: t + len, source: src, target: dst, starred: star, lag: lag))
            t += len + 0.8
        }
        s.duration = t + 30
        return s
    }

    /// 今天往前数 daysAgo 天的某个钟点（截图里的时间看起来像真的上课时间）
    static func day(_ daysAgo: Int, _ hour: Int, _ minute: Int) -> Date {
        let cal = Calendar.current
        let base = cal.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
    }

    @MainActor
    static func seed(_ store: Store) {
        store.courses = [
            Course(name: "经营学原理", terms: "수요=需求\n공급=供给\n균형 가격=均衡价格\n기회비용=机会成本"),
            Course(name: "宏观经济学", terms: "")
        ]
        var main = session(title: "经营学原理 12月1日 09:00", course: "经营学原理",
                           started: day(0, 9, 0), offset: 3912, count: lines.count)
        main.duration = 4380
        main.summary = """
        这节课讲需求和供给的基本关系（示例）。
        - 需求曲线：价格上涨，需求量减少（需求法则）
        - 供给曲线向右上方倾斜
        - 两条曲线的交点决定市场均衡价格
        作业和考试：这部分期中考试一定会考；下周前读完教材第三章
        """
        main.notes = "均衡价格那张图要自己再画一遍。"
        main.hasAudio = true
        main.pcLesson = 120
        main.pcState = "uploaded"
        main.captionsSent = true
        main.pcNote = "录音和 iPad 上的字幕、星标、笔记都已存到电脑，电脑会再精翻整理"
        var macro = session(id: UUID(), title: "宏观经济学 11月26日 14:00", course: "宏观经济学",
                            started: day(5, 14, 0), offset: 60, count: 4)
        macro.duration = 5340
        var tour = session(id: UUID(), title: "观光学原理 11月28日 10:30", course: "观光学原理",
                           started: day(3, 10, 30), offset: 120, count: 3)
        tour.duration = 4610
        tour.hasAudio = true
        tour.pcState = "failed"
        tour.captionsSent = false
        tour.pcNote = "没传完：网络连接已中断。回到有网的地方点“传到电脑”"
        store.sessions = [main, tour, macro]
    }

    /// 首页、课程页和电脑记录页的示例：和电脑上同名的几门课（数字是示例）
    @MainActor
    static func seedLibrary(_ library: LibraryStore) {
        let courses = [
            RemoteCourse(id: 3, name: "经营学原理", ko: "경영학원론", lessons: 11),
            RemoteCourse(id: 4, name: "韩国的历史与文化", ko: "한국의역사와문화", lessons: 15),
            RemoteCourse(id: 1, name: "观光学原理", ko: "관광학원론", lessons: 9),
            RemoteCourse(id: 2, name: "文化娱乐理解", ko: "문화엔터테인먼트의이해", lessons: 10),
            RemoteCourse(id: 0, name: "未归类", lessons: 1)
        ]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Seoul")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func at(_ daysAgo: Int, _ hour: Int, _ minute: Int) -> String { df.string(from: day(daysAgo, hour, minute)) }
        let lessons = [
            RemoteLesson(id: 120, title: "경영학원론 第13周 · 需求与供给", course: 3, courseName: "经营学原理", at: at(0, 9, 0), duration: 4380,
                         summaryStatus: "完成", captions: 642, translated: 642, summaryReady: true),
            RemoteLesson(id: 119, title: "관광학원론 第13周 · 旅游动机", course: 1, courseName: "观光学原理", at: at(1, 10, 30), duration: 4820,
                         summaryStatus: "完成", captions: 701, translated: 698, summaryReady: true),
            RemoteLesson(id: 118, title: "한국의 역사와 문화 第13周 · 朝鲜后期", course: 4, courseName: "韩国的历史与文化", at: at(2, 13, 0), duration: 5040,
                         summaryStatus: "完成", captions: 733, translated: 733, summaryReady: true),
            RemoteLesson(id: 117, title: "문화엔터테인먼트의 이해 第12周", course: 2, courseName: "文化娱乐理解", at: at(4, 15, 0), duration: 4510,
                         summaryStatus: "整理中", captions: 655, translated: 610, summaryReady: false),
            RemoteLesson(id: 116, title: "경영학원론 第12周 · 机会成本", course: 3, courseName: "经营学原理", at: at(7, 9, 0), duration: 4460,
                         summaryStatus: "完成", captions: 618, translated: 618, summaryReady: true),
            RemoteLesson(id: 115, title: "관광학원론 第12周", course: 1, courseName: "观光学原理", at: at(8, 10, 30), duration: 4700,
                         summaryStatus: "完成", captions: 688, translated: 688, summaryReady: true),
            RemoteLesson(id: 114, title: "한국의 역사와 문화 第12周", course: 4, courseName: "韩国的历史与文化", at: at(9, 13, 0), duration: 4980,
                         summaryStatus: "完成", captions: 702, translated: 702, summaryReady: true)
        ]
        let caps = lines.enumerated().map { n, l in
            ["i": n, "start": 3912.0 + Double(n) * 6, "end": 3912.0 + Double(n) * 6 + 5, "ko": l.0, "zh": l.1] as [String: Any]
        }
        let json: [String: Any] = [
            "id": 120, "title": "경영학원론 第13周 · 需求与供给", "course": 3, "course_name": "经营学原理", "at": at(0, 9, 0), "duration": 4380,
            "status": "完成", "summary_status": "完成", "captions": caps,
            "summary": "# 这节课讲了什么\n这节课讲需求和供给怎么决定价格（示例）。\n## 要点\n- 需求法则：价格上涨，需求量减少\n- 供给曲线向右上方倾斜\n- 两条曲线的交点是均衡价格\n## 作业和考试\n- 这部分期中考试一定会考\n- 下周前读完教材第三章",
            "record": "## 课堂记录\n老师先复习了机会成本，然后讲需求曲线和供给曲线（示例）。\n- 先举了买咖啡的例子说明需求法则\n- 再画了供给曲线，让大家找两条线的交点",
            "brief": ["topic": "需求和供给怎么决定市场价格", "points": [
                ["text": "需求法则：价格上涨，需求量减少", "at": 3942], ["text": "供给曲线向右上方倾斜", "at": 3954],
                ["text": "两条曲线的交点决定均衡价格（期中必考）", "at": 3960]],
                "keywords": ["需求法则", "供给曲线", "均衡价格", "机会成本"]],
            "mindmap": ["title": "需求与供给", "groups": [
                ["name": "需求", "points": [["text": "需求曲线向右下方倾斜", "at": 3936], ["text": "需求法则", "at": 3948]]],
                ["name": "供给", "points": [["text": "供给曲线向右上方倾斜", "at": 3954]]],
                ["name": "均衡价格", "points": [["text": "两条曲线的交点", "at": 3960], ["text": "期中必考", "at": 3966]]]]]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let detail = try? JSONDecoder().decode(RemoteLessonDetail.self, from: data) else { return }
        library.showDemo(courses: courses, lessons: lessons, detail: detail)
    }

    /// 上课界面的示例：老师正在讲下一句（云端模式：这句没说完时只有韩语，说完一句才出中文）
    static func liveSession() -> ClassSession {
        var s = session(id: UUID(), title: "经营学原理 示例", course: "经营学原理", started: Date(), offset: 690, count: lines.count)
        s.duration = 0
        return s
    }
}

extension View {
    /// 截横屏用（见 Demo）：平时什么都不做。statusBar = 这一页平时有没有状态栏（上课页没有）
    @ViewBuilder func demoRotation(statusBar: Bool = false) -> some View {
        if Demo.landscape {
            GeometryReader { g in
                self
                    .safeAreaPadding(.top, statusBar ? 24 : 0)
                    .frame(width: g.size.height, height: g.size.width)
                    .rotationEffect(.degrees(90))
                    .frame(width: g.size.width, height: g.size.height)
            }
            .ignoresSafeArea()
            .statusBarHidden(true)
        } else {
            self
        }
    }
}
