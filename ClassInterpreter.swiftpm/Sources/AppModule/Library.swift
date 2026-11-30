import Foundation
import SwiftUI

// 和电脑上的小霸王同步课程和课堂记录（只读）。
// 用设置里同一个电脑地址和配对码，读电脑的 /library/courses、/library/lessons、/library/lesson。
// 每次读到都存一份在 iPad 上；电脑没开时就显示上次存的，不清空。

/// 随便什么样的 JSON（电脑存的“重点”“思维导图”结构可能会加字段，这里都能装下）
enum JSONValue: Codable, Equatable {
    case string(String), number(Double), bool(Bool), array([JSONValue]), object([String: JSONValue]), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else { self = .null }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        case .null: try c.encodeNil()
        }
    }

    subscript(_ key: String) -> JSONValue? { if case .object(let o) = self { return o[key] }; return nil }
    var array: [JSONValue] { if case .array(let a) = self { return a }; return [] }
    var text: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n)
        default: return nil
        }
    }
    /// 时间点：可能是秒数，也可能是 "12:30" 这样的文字
    var seconds: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s):
            let parts = s.split(separator: ":").compactMap { Double($0) }
            guard !parts.isEmpty else { return nil }
            return parts.reduce(0) { $0 * 60 + $1 }
        default: return nil
        }
    }
}

/// 读电脑回复时宽松一点：数字可能是字符串，字段可能缺
private extension KeyedDecodingContainer {
    func int(_ k: Key) -> Int {
        if let v = try? decode(Int.self, forKey: k) { return v }
        if let v = try? decode(Double.self, forKey: k) { return Int(v) }
        if let v = try? decode(String.self, forKey: k), let n = Int(v) { return n }
        return 0
    }
    func double(_ k: Key) -> Double {
        if let v = try? decode(Double.self, forKey: k) { return v }
        if let v = try? decode(String.self, forKey: k), let n = Double(v) { return n }
        return 0
    }
    func string(_ k: Key) -> String {
        if let v = try? decode(String.self, forKey: k) { return v }
        if let v = try? decode(Int.self, forKey: k) { return String(v) }
        return ""
    }
    func bool(_ k: Key) -> Bool { (try? decode(Bool.self, forKey: k)) ?? false }
}

struct RemoteCourse: Codable, Identifiable, Equatable, Hashable {
    var id: Int
    var name: String
    var ko: String = ""
    var lessons: Int = 0
    var last: String = ""

    enum CodingKeys: String, CodingKey { case id, name, ko, lessons, last }
    init(id: Int, name: String, ko: String = "", lessons: Int = 0, last: String = "") {
        self.id = id; self.name = name; self.ko = ko; self.lessons = lessons; self.last = last
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.int(.id); name = c.string(.name); ko = c.string(.ko); lessons = c.int(.lessons); last = c.string(.last)
    }
    /// 封面和颜色按哪个名字算：未归类用空名字（灰色）
    var lookName: String { id == 0 ? "" : name }
}

struct RemoteLesson: Codable, Identifiable, Equatable, Hashable {
    var id: Int
    var title: String
    var course: Int
    var courseName: String
    var at: String
    var duration: Double
    var status: String
    var summaryStatus: String
    var captions: Int
    var translated: Int
    var summaryReady: Bool

    enum CodingKeys: String, CodingKey {
        case id, title, course, at, duration, status, captions, translated
        case courseName = "course_name", summaryStatus = "summary_status", summaryReady = "summary_ready"
    }
    init(id: Int, title: String, course: Int, courseName: String, at: String, duration: Double, status: String = "",
         summaryStatus: String = "", captions: Int = 0, translated: Int = 0, summaryReady: Bool = false) {
        self.id = id; self.title = title; self.course = course; self.courseName = courseName; self.at = at
        self.duration = duration; self.status = status; self.summaryStatus = summaryStatus
        self.captions = captions; self.translated = translated; self.summaryReady = summaryReady
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.int(.id); title = c.string(.title); course = c.int(.course); courseName = c.string(.courseName)
        at = c.string(.at); duration = c.double(.duration); status = c.string(.status)
        summaryStatus = c.string(.summaryStatus); captions = c.int(.captions); translated = c.int(.translated)
        summaryReady = c.bool(.summaryReady)
    }
    var date: Date? { CourseLook.parseDate(at) }
    var lookName: String { course == 0 ? "" : courseName }
}

struct RemoteCaption: Codable, Identifiable, Equatable {
    var i: Int
    var start: Double
    var end: Double
    var ko: String
    var zh: String
    var id: Int { i }

    enum CodingKeys: String, CodingKey { case i, start, end, ko, zh }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        i = c.int(.i); start = c.double(.start); end = c.double(.end); ko = c.string(.ko); zh = c.string(.zh)
    }
}

/// 一个带时间的要点（“重点”和“思维导图”里的每一条）
struct TimedPoint: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var at: Double?
}

struct RemoteLessonDetail: Codable, Equatable {
    var id: Int
    var title: String
    var course: Int
    var courseName: String
    var at: String
    var duration: Double
    var status: String
    var summaryStatus: String
    var captions: [RemoteCaption]
    var summary: String
    var record: String
    var brief: JSONValue?
    var mindmap: JSONValue?

    enum CodingKeys: String, CodingKey {
        case id, title, course, at, duration, status, captions, summary, record, brief, mindmap
        case courseName = "course_name", summaryStatus = "summary_status"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.int(.id); title = c.string(.title); course = c.int(.course); courseName = c.string(.courseName)
        at = c.string(.at); duration = c.double(.duration); status = c.string(.status)
        summaryStatus = c.string(.summaryStatus)
        captions = (try? c.decode([RemoteCaption].self, forKey: .captions)) ?? []
        summary = c.string(.summary); record = c.string(.record)
        brief = try? c.decode(JSONValue.self, forKey: .brief)
        mindmap = try? c.decode(JSONValue.self, forKey: .mindmap)
        if brief == .null { brief = nil }
        if mindmap == .null { mindmap = nil }
    }

    var date: Date? { CourseLook.parseDate(at) }
    var lookName: String { course == 0 ? "" : courseName }

    /// 一句话：这节课讲什么
    var topic: String? { brief?["topic"]?.text ?? brief?["title"]?.text }

    var points: [TimedPoint] {
        guard let b = brief else { return [] }
        let list = b["points"]?.array ?? b.array
        return list.compactMap(Self.point)
    }

    var groups: [(name: String, points: [TimedPoint])] {
        (mindmap?["groups"]?.array ?? []).map { g in
            (g["name"]?.text ?? g["title"]?.text ?? "", (g["points"]?.array ?? g["children"]?.array ?? []).compactMap(Self.point))
        }
    }

    /// 关键词：电脑给了就用，没给就用思维导图的分组名
    var keywords: [String] {
        let given = (brief?["keywords"]?.array ?? mindmap?["keywords"]?.array ?? []).compactMap { $0.text ?? $0["text"]?.text }
        if !given.isEmpty { return given }
        return groups.map(\.name).filter { !$0.isEmpty }
    }

    /// 没有“重点”时，从概括里挑几条“- ”开头的
    var headlinePoints: [String] {
        let p = points.map(\.text)
        if !p.isEmpty { return p }
        return summary.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") || $0.hasPrefix("• ") }
            .map { String($0.dropFirst(2)) }
    }

    private static func point(_ v: JSONValue) -> TimedPoint? {
        if let t = v.text { return TimedPoint(text: t, at: nil) }
        guard let t = v["text"]?.text, !t.isEmpty else { return nil }
        return TimedPoint(text: t, at: v["at"]?.seconds)
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    enum Link: Equatable { case notSet, fresh, offline(String) }

    @Published private(set) var courses: [RemoteCourse] = []
    @Published private(set) var lessons: [RemoteLesson] = []
    @Published private(set) var link: Link = .notSet
    @Published private(set) var syncing = false
    @Published private(set) var lastSync: Date?
    /// 最新一节课的详情（首页“接着听”用）
    @Published private(set) var latest: RemoteLessonDetail?
    @Published var uploadNote: String?

    private let dir: URL
    private var listURL: URL { dir.appendingPathComponent("library.json") }

    private struct Snapshot: Codable {
        var courses: [RemoteCourse]
        var lessons: [RemoteLesson]
        var synced: Date
    }

    init() {
        dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("课堂同传", isDirectory: true)
            .appendingPathComponent("电脑记录", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: listURL), let snap = try? JSONDecoder().decode(Snapshot.self, from: data) {
            courses = snap.courses
            lessons = snap.lessons
            lastSync = snap.synced
        }
        if let first = lessons.first { latest = cachedDetail(first.id) }
        link = PCConfig.url.isEmpty || PCConfig.key.isEmpty ? .notSet : .fresh
    }

    var hasData: Bool { !lessons.isEmpty || !courses.isEmpty }

    /// 打开 App、回到首页、下拉时调用
    func refresh() async {
        guard !syncing, Demo.screen == nil else { return }
        guard !PCConfig.url.isEmpty, !PCConfig.key.isEmpty else { link = .notSet; return }
        guard let rc = PCConfig.request("/library/courses", method: "GET", timeout: 10),
              let rl = PCConfig.request("/library/lessons", method: "GET", timeout: 15) else {
            link = .offline(PCError.badAddress.localizedDescription); return
        }
        syncing = true
        defer { syncing = false }
        do {
            async let a = Self.fetch(rc)
            async let b = Self.fetch(rl)
            let (cd, ld) = try await (a, b)
            let c = try JSONDecoder().decode([String: [RemoteCourse]].self, from: cd)["courses"] ?? []
            let l = try JSONDecoder().decode([String: [RemoteLesson]].self, from: ld)["lessons"] ?? []
            courses = c
            lessons = l
            lastSync = Date()
            link = .fresh
            if let data = try? JSONEncoder().encode(Snapshot(courses: c, lessons: l, synced: Date())) {
                try? data.write(to: listURL, options: .atomic)
            }
            if let first = l.first {
                latest = cachedDetail(first.id) ?? latest
                if let d = try? await fetchDetail(first.id) { latest = d }
            } else {
                latest = nil
            }
        } catch {
            link = .offline(Self.describe(error))
        }
    }

    /// 打开一节课：先给存着的，再去电脑拿最新的
    func cachedDetail(_ id: Int) -> RemoteLessonDetail? {
        if let d = demo[id] { return d }
        guard let data = try? Data(contentsOf: detailURL(id)) else { return nil }
        return try? JSONDecoder().decode(RemoteLessonDetail.self, from: data)
    }

    func fetchDetail(_ id: Int) async throws -> RemoteLessonDetail {
        if let d = demo[id] { return d }
        guard let r = PCConfig.request("/library/lesson", ["id": String(id)], method: "GET", timeout: 20) else { throw PCError.badAddress }
        let data = try await Self.fetch(r)
        let d = try JSONDecoder().decode(RemoteLessonDetail.self, from: data)
        try? data.write(to: detailURL(id), options: .atomic)
        if lessons.first?.id == id { latest = d }
        return d
    }

    // MARK: 我的笔记（电脑上的课也能记，只存在 iPad 上）

    func notes(_ id: Int) -> String { (try? String(contentsOf: notesURL(id), encoding: .utf8)) ?? "" }
    func setNotes(_ id: Int, _ text: String) { try? text.write(to: notesURL(id), atomically: true, encoding: .utf8) }

    // MARK: 上传录音（从“文件”里挑一段课堂录音，让电脑转写翻译）

    func uploadPicked(_ picked: URL, course: String) async {
        guard !PCConfig.url.isEmpty, !PCConfig.key.isEmpty else {
            uploadNote = "先在设置里填好电脑地址和配对码"; return
        }
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("pick-" + picked.lastPathComponent)
        try? FileManager.default.removeItem(at: copy)
        do { try FileManager.default.copyItem(at: picked, to: copy) } catch { uploadNote = "读不到这个文件"; return }
        defer { try? FileManager.default.removeItem(at: copy) }
        let ended = (try? picked.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        guard var r = PCConfig.request("/class/upload", ["name": String(picked.lastPathComponent.prefix(120)), "course": course,
                                                          "ended": String(Int(ended.timeIntervalSince1970 * 1000))], timeout: 900) else {
            uploadNote = PCError.badAddress.localizedDescription; return
        }
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        uploadNote = "正在把“\(picked.lastPathComponent)”传到电脑…（别关 App）"
        do {
            let (data, response) = try await URLSession.shared.upload(for: r, fromFile: copy)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            guard code == 200 else { throw PCError.http(code, (json?["error"] as? String) ?? "") }
            uploadNote = "已传到电脑，电脑转写翻译好以后会出现在“全部记录”里"
            await refresh()
        } catch {
            uploadNote = "没传成：" + Self.describe(error)
        }
    }

    // MARK: 截图用的示例数据（只有带 -demo 启动参数时）

    private var demo: [Int: RemoteLessonDetail] = [:]

    func showDemo(courses: [RemoteCourse], lessons: [RemoteLesson], detail: RemoteLessonDetail) {
        self.courses = courses
        self.lessons = lessons
        demo[detail.id] = detail
        latest = detail
        lastSync = Date().addingTimeInterval(-600)
        link = .fresh
    }

    // MARK: 内部

    private func detailURL(_ id: Int) -> URL { dir.appendingPathComponent("lesson-\(id).json") }
    private func notesURL(_ id: Int) -> URL { dir.appendingPathComponent("notes-\(id).txt") }

    nonisolated private static func fetch(_ r: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw PCError.http(code, (json?["error"] as? String) ?? "")
        }
        return data
    }

    private static func describe(_ error: Error) -> String {
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet: return "iPad 没联网"
            case .timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .dnsLookupFailed: return "连不上电脑"
            default: break
            }
        }
        if error is DecodingError { return "电脑的回复看不懂（电脑上的小霸王可能要更新）" }
        return error.localizedDescription
    }
}
