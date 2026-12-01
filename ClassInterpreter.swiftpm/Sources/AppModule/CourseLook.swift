import Foundation

/// 课程的颜色、小图和封面上的两个字。和电脑版小霸王（khu/design.py、live/ui.js）同一套规则，
/// 所以同一门课在 iPad 和电脑上颜色一样。这里只放纯逻辑（不依赖界面），方便自动测试。
enum CourseLook {
    enum Icon: String { case plane, chart, note, column, bubble, book }

    /// 每组三个颜色：左上柔光、右下柔光、底色
    static let arts: [[String]] = [
        ["#7ec8ff", "#3b5bfd", "#2b3fd6"],   // 0 蓝：观光、旅游
        ["#ffcf8a", "#ff5e3a", "#f2762e"],   // 1 橙：经营、经济、管理
        ["#a6f0c6", "#12a37a", "#1c8f6a"],   // 2 绿：文化、娱乐、音乐
        ["#f7b0e0", "#a64dff", "#7b3fe4"],   // 3 紫：历史、韩国
        ["#ffe08a", "#f2a20c", "#d98a00"],   // 4 黄
        ["#9ff3f0", "#0aa5b8", "#0b7f99"],   // 5 青：语言
        ["#ffb3b8", "#ff375f", "#d92b52"]    // 6 粉红
    ]
    static let grey = ["#d9d9de", "#8e8e93", "#a1a1a6"]

    /// 顺序和电脑版 khu/design.py 的 topic_icon 一样（2026-11-24 起“历史”排在“文化”前面：
    /// “韩国的历史与文化”是紫色柱子，不是绿色音符）
    private static let keywords: [([String], Icon)] = [
        (["观光", "旅游", "관광", "여행"], .plane),
        (["经营", "经济", "管理", "会计", "营销", "경영", "경제"], .chart),
        (["历史", "역사", "한국사"], .column),
        (["文化", "文娱", "娱乐", "音乐", "艺术", "电影", "문화", "엔터"], .note),
        (["韩国"], .column),
        (["语", "韩语", "어학", "언어"], .bubble)
    ]

    /// 没有课程名、或电脑上的“未归类”
    static func isUnfiled(_ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty || n == "未归类" || n == "未分类"
    }

    static func icon(_ name: String) -> Icon {
        if isUnfiled(name) { return .book }
        for (keys, kind) in keywords where keys.contains(where: { name.contains($0) }) { return kind }
        return .book
    }

    /// 和网页版 `(h * 31 + ch.charCodeAt(0)) | 0` 完全一样的散列
    static func hash(_ name: String) -> Int {
        var h: Int32 = 0
        for scalar in name.unicodeScalars {
            let unit = Int32(String(scalar).utf16.first ?? 0)
            h = h &* 31 &+ unit
        }
        return Int(Int64(h).magnitude % UInt64(arts.count))
    }

    static func art(_ name: String) -> [String] {
        if isUnfiled(name) { return grey }
        switch icon(name) {
        case .plane: return arts[0]
        case .chart: return arts[1]
        case .note: return arts[2]
        case .column: return arts[3]
        case .bubble: return arts[5]
        case .book: return arts[hash(name)]
        }
    }

    /// 封面左下角的两个字：韩文课名取前两个韩文字，否则取前两个字；未归类写“기타”
    static func glyph(_ name: String) -> String {
        if isUnfiled(name) { return "기타" }
        let hangul = name.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) }
        if hangul.count >= 2 { return String(String.UnicodeScalarView(hangul.prefix(2))) }
        let compact = name.filter { !$0.isWhitespace }
        return compact.isEmpty ? "课堂" : String(compact.prefix(2))
    }

    /// 电脑给的时间：可能是 ISO 时间、"2026-11-30 12:01:02" 或只有日期。
    /// 没写时区的按韩国时间算：电脑上的小霸王从 11-25 起把上课时间都存成韩国的课表时间（semester.SCHOOL_TZ），
    /// 以前按北京时间读会晚一个小时，iPad 上的录音也因此对不上电脑上的那节课。
    static func parseDate(_ text: String) -> Date? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: t) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: t) { return d }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Seoul")
        let cleaned = String(t.replacingOccurrences(of: "T", with: " ").prefix(19))
        for f in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "yyyy/MM/dd HH:mm", "yyyy/MM/dd"] {
            df.dateFormat = f
            if let d = df.date(from: cleaned) { return d }
        }
        return nil
    }
}
