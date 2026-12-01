import Foundation
import SwiftUI
import AVFoundation

struct Line: Identifiable, Codable, Equatable {
    var id = UUID()
    var start: Double            // 这节课开始后的秒数
    var end: Double
    var source: String
    var target: String = ""
    var starred = false
    /// 老师说完这句到中文出现用了多少秒（实测）
    var lag: Double? = nil
    /// true = 电脑识别翻译的；nil/false = iPad 本机
    var pc: Bool? = nil
}

struct Course: Identifiable, Codable, Equatable, Hashable {
    var id = UUID()
    var name: String
    var terms: String = ""
}

struct ClassSession: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var course: String
    var started: Date
    var duration: Double = 0
    var sourceLang: String
    var targetLang: String
    var engine: String = ""
    var lines: [Line] = []
    var hasAudio = false
    var summary: String? = nil
    var notes: String = ""
    /// 电脑那边这节课的编号（连上过电脑才有）
    var pcSession: String? = nil
    /// 录音在电脑上的状态：received 电脑实时收全了 / pending 等着传 / uploading 正在传 / uploaded 已传 / failed 传失败
    var pcState: String? = nil
    var pcNote: String? = nil
    /// 电脑上这节课的记录编号（下课时电脑回的，或录音传上去后电脑回的）
    var pcLesson: Int? = nil
    /// 云端上的课：iPad 上的字幕、星标、笔记交给电脑了没有（nil = 不用交）
    var captionsSent: Bool? = nil

    var needsUpload: Bool { pcState == "pending" || pcState == "failed" }
    /// 录音已经到电脑，iPad 上翻好的字幕还没交
    var needsCaptions: Bool { captionsSent == false && pcLesson != nil && pcState == "uploaded" }
    /// 电脑上已经有这节课了：首页就从电脑的列表里显示它，不再单独列
    var onPC: Bool { pcLesson != nil || pcState == "received" || pcState == "uploaded" }

    var medianLag: Double? { TextTools.median(lines.compactMap { $0.lag }) }
}

struct LanguagePair: Hashable, Identifiable {
    let source: String      // 识别用的地区代码，例如 ko-KR
    let target: String      // 翻译目标，例如 zh-Hans
    let label: String
    var id: String { source + ">" + target }
    var sourceLanguage: String { String(source.split(separator: "-").first ?? Substring(source)) }

    static let all: [LanguagePair] = [
        LanguagePair(source: "ko-KR", target: "zh-Hans", label: "韩语 → 中文"),
        LanguagePair(source: "en-US", target: "zh-Hans", label: "英语 → 中文"),
        LanguagePair(source: "ja-JP", target: "zh-Hans", label: "日语 → 中文"),
        LanguagePair(source: "zh-CN", target: "ko", label: "中文 → 韩语")
    ]
    static func find(_ id: String) -> LanguagePair { all.first { $0.id == id } ?? all[0] }
}

/// 课堂记录、录音和课程都只存在 iPad 本机，不上传。需要带走时用记录页的“导出”。
@MainActor
final class Store: ObservableObject {
    @Published var sessions: [ClassSession] = []
    @Published var courses: [Course] = []
    /// 录音合并完成时加一，回听界面据此重新载入
    @Published private(set) var audioRevision = 0

    let root: URL
    var sessionsDir: URL { root.appendingPathComponent("课堂记录", isDirectory: true) }
    var audioDir: URL { root.appendingPathComponent("录音", isDirectory: true) }
    var exportDir: URL { root.appendingPathComponent("导出", isDirectory: true) }
    private var coursesURL: URL { root.appendingPathComponent("courses.json") }

    init() {
        // 不放 Documents：Swift Playgrounds 运行 App 前要往 Documents 里写自己的文件，两边别抢同一个文件夹
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("课堂同传", isDirectory: true)
        for d in [sessionsDir, audioDir, exportDir] {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        load()
    }

    /// 下课后合并好的整节录音
    func audioURL(_ id: UUID) -> URL { audioDir.appendingPathComponent(id.uuidString + ".m4a") }
    /// 上课时每 5 分钟一段的录音放在这里
    func segmentFolder(_ id: UUID) -> URL { audioDir.appendingPathComponent(id.uuidString, isDirectory: true) }

    private func segments(_ id: UUID) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: segmentFolder(id), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "m4a" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// 回听和导出用：有合并好的就用整段，没有就用分段。
    func audioFiles(_ id: UUID) -> [URL] {
        let whole = audioURL(id)
        if FileManager.default.fileExists(atPath: whole.path) { return [whole] }
        return segments(id)
    }

    /// 把分段录音合并成一个 m4a；合并成功并核对时长后才删掉分段。
    func mergeAudio(_ id: UUID) async {
        let parts = segments(id)
        guard !parts.isEmpty else { return }
        let out = audioURL(id)
        let tmp = audioDir.appendingPathComponent(id.uuidString + ".merging.m4a")
        do {
            let expected = try await Self.merge(parts, to: tmp)
            let got = try await AVURLAsset(url: tmp).load(.duration).seconds
            guard got > 0, got >= expected * 0.97 else { try? FileManager.default.removeItem(at: tmp); return }
            try? FileManager.default.removeItem(at: out)
            try FileManager.default.moveItem(at: tmp, to: out)
            try? FileManager.default.removeItem(at: segmentFolder(id))
            audioRevision += 1
        } catch {
            try? FileManager.default.removeItem(at: tmp)
        }
    }

    // MARK: 传到电脑

    /// 还没到电脑上的课（首页“还没传到电脑”）
    var localOnly: [ClassSession] { sessions.filter { !$0.onPC } }

    /// 电脑上第 lesson 节课对应的 iPad 记录（有录音可以回听、有星标和笔记）
    func local(forLesson lesson: RemoteLesson) -> ClassSession? {
        if let s = sessions.first(where: { $0.pcLesson == lesson.id }) { return s }
        guard let at = lesson.date else { return nil }
        return sessions.first { $0.pcLesson == nil && $0.onPC && abs($0.started.timeIntervalSince(at)) < 240 }
    }

    /// 录音还没到电脑上的课
    var pendingPC: [ClassSession] { sessions.filter { $0.needsUpload || $0.needsCaptions || $0.pcState == "uploading" } }

    /// 这节课可以（再）传到电脑：配对了电脑，而且录音还没到、或字幕还没交。
    /// 1.4 起“只在 iPad 上”的课也能手动传：本机识别上的课、上课时 App 被关掉没走完“结束”的课。
    func canSend(_ s: ClassSession) -> Bool {
        guard PCConfig.paired, s.pcState != "uploading" else { return false }
        return s.needsUpload || s.needsCaptions || (s.pcState == nil && s.hasAudio)
    }

    /// 把整节录音传给电脑（电脑上课时没收全、或那天电脑没开）。后台上传，切走 App 也会继续。
    func sendToPC(_ id: UUID) {
        if let s = sessions.first(where: { $0.id == id }), s.needsCaptions { sendCaptions(id); return }
        // 只在 iPad 上的课：先记成“等着传”；录音传完以后，再把 iPad 上的字幕、星标、笔记交给电脑
        if var s = sessions.first(where: { $0.id == id }), s.pcState == nil, s.hasAudio, PCConfig.paired {
            s.pcState = "pending"
            s.captionsSent = false
            save(s)
        }
        guard var s = sessions.first(where: { $0.id == id }), s.needsUpload || s.pcState == "uploading" else { return }
        guard !PCConfig.url.isEmpty, !PCConfig.key.isEmpty else {
            s.pcNote = "还没设置电脑地址，回家在设置里填好后点“传到电脑”"
            save(s); return
        }
        let file = audioURL(id)
        guard FileManager.default.fileExists(atPath: file.path) else {
            s.pcState = "failed"
            s.pcNote = segments(id).isEmpty ? "这节课没有录音" : "录音还在合并，稍后再点“传到电脑”"
            save(s); return
        }
        if let error = RecordingUploader.shared.upload(id: id, file: file, course: s.course,
                                                       ended: s.started.addingTimeInterval(s.duration), replaces: s.pcSession) {
            s.pcState = "failed"
            s.pcNote = error
        } else {
            s.pcState = "uploading"
            s.pcNote = "正在把录音传到电脑…（可以切到别的 App）"
        }
        save(s)
    }

    func uploadFinished(_ id: UUID, ok: Bool, message: String, lesson: Int? = nil) {
        guard var s = sessions.first(where: { $0.id == id }) else { return }
        s.pcState = ok ? "uploaded" : "failed"
        if let lesson { s.pcLesson = lesson }
        s.pcNote = ok ? "录音已传到电脑，电脑会自动精翻和整理" : message
        save(s)
        if ok, s.needsCaptions { sendCaptions(id) }
    }

    /// 云端上的课：录音到电脑以后，再把 iPad 上翻好的字幕、星标和笔记交给电脑存着
    func sendCaptions(_ id: UUID) {
        guard let s = sessions.first(where: { $0.id == id }), let lesson = s.pcLesson,
              var req = PCConfig.request("/class/captions", ["lesson": String(lesson)], timeout: 60) else { return }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "captions": s.lines.map { ["start": $0.start, "end": $0.end, "ko": $0.source, "zh": $0.target, "star": $0.starred] as [String: Any] },
            "notes": s.notes,
            "engine": s.engine
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        Task { [weak self] in
            var problem = ""
            do { _ = try await pcCall(req, body: data) } catch { problem = error.localizedDescription }
            guard let self, var cur = self.sessions.first(where: { $0.id == id }) else { return }
            cur.captionsSent = problem.isEmpty
            cur.pcNote = problem.isEmpty ? "录音和 iPad 上的字幕、星标、笔记都已存到电脑，电脑会再精翻整理"
                                         : "录音已到电脑，字幕还没交上（\(problem)），下次打开 App 自动再交"
            self.save(cur)
        }
    }

    /// 上次没来得及合并的录音（例如上课时 App 被关掉）：打开 App 时补上。
    func repairAudio() async {
        for s in sessions where s.hasAudio && !FileManager.default.fileExists(atPath: audioURL(s.id).path) {
            await mergeAudio(s.id)
        }
    }

    nonisolated private static func merge(_ parts: [URL], to out: URL) async throws -> Double {
        let comp = AVMutableComposition()
        guard let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CaptureError.converter
        }
        var cursor = CMTime.zero
        for url in parts {
            let asset = AVURLAsset(url: url)
            // 最后一段如果没写完整（App 被关掉）就读不出来，跳过它
            guard let src = try? await asset.loadTracks(withMediaType: .audio).first,
                  let duration = try? await asset.load(.duration), duration.seconds > 0 else { continue }
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: src, at: cursor)
            cursor = cursor + duration
        }
        guard cursor.seconds > 0, let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else {
            throw CaptureError.converter
        }
        try? FileManager.default.removeItem(at: out)
        try await export.export(to: out, as: .m4a)
        return cursor.seconds
    }
    private func url(_ id: UUID) -> URL { sessionsDir.appendingPathComponent(id.uuidString + ".json") }

    func load() {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil)) ?? []
        sessions = files.filter { $0.pathExtension == "json" }
            .compactMap { try? dec.decode(ClassSession.self, from: Data(contentsOf: $0)) }
            .sorted { $0.started > $1.started }
        if let data = try? Data(contentsOf: coursesURL), let list = try? JSONDecoder().decode([Course].self, from: data) { courses = list }
    }

    func save(_ s: ClassSession) {
        if let i = sessions.firstIndex(where: { $0.id == s.id }) { sessions[i] = s } else { sessions.insert(s, at: 0) }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(s) { try? data.write(to: url(s.id), options: .atomic) }
    }

    func delete(_ s: ClassSession) {
        sessions.removeAll { $0.id == s.id }
        try? FileManager.default.removeItem(at: url(s.id))
        try? FileManager.default.removeItem(at: audioURL(s.id))
        try? FileManager.default.removeItem(at: segmentFolder(s.id))
    }

    func saveCourses() {
        if let data = try? JSONEncoder().encode(courses) { try? data.write(to: coursesURL, options: .atomic) }
    }

    func terms(for course: String) -> [Term] {
        TextTools.parseTerms(courses.first { $0.name == course }?.terms ?? "")
    }

    /// 导出成 Markdown 文件（双语字幕 + 概括），返回文件地址，给“分享”用。
    func exportMarkdown(_ s: ClassSession) -> URL {
        var out = ["# \(s.title)", ""]
        let df = DateFormatter(); df.locale = Locale(identifier: "zh_CN"); df.dateFormat = "yyyy年M月d日 HH:mm"
        out.append("\(df.string(from: s.started)) · 时长 \(TextTools.clock(s.duration)) · \(s.course.isEmpty ? "未分类" : s.course)")
        out.append("")
        if let sum = s.summary, !sum.isEmpty { out += ["## 课堂概括", "", sum, ""] }
        if !s.notes.isEmpty { out += ["## 我的笔记", "", s.notes, ""] }
        out += ["## 双语字幕", ""]
        for l in s.lines {
            out.append("**[\(TextTools.clock(l.start))]\(l.starred ? " ★" : "")** \(l.target.isEmpty ? "（未翻译）" : l.target)")
            out.append("> \(l.source)")
            out.append("")
        }
        let safe = s.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let file = exportDir.appendingPathComponent(safe + ".md")
        try? out.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        return file
    }
}

/// 设置项（@AppStorage 和 UserDefaults 共用这些名字）
enum Prefs {
    static let pair = "pair"
    static let course = "course"
    static let fontSize = "fontSize"
    static let showSource = "showSource"
    static let autoGain = "autoGain"
    static let startGain = "startGain"
    static let record = "record"
    static let legacyEngine = "legacyEngine"
    static let liveTranslate = "liveTranslate"
    static let pcURL = "pcURL"
    static let pcKey = "pcKey"
    static let usePC = "usePC"
    /// 识别方式：cloud 云端（Deepgram + 翻译模型）/ pc 家里的电脑 / local iPad 本机
    static let engine = "engine"
    static let llmBase = "llmBase"
    static let llmModels = "llmModels"

    static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.bool(forKey: key)
    }
    static func double(_ key: String, default value: Double) -> Double {
        UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.double(forKey: key)
    }
}

enum Theme {
    static let bg = Color(red: 0.055, green: 0.055, blue: 0.06)
    // 1.2 起上课页和记录页铺课程色，面板是半透明白玻璃
    static let panel = Color.white.opacity(0.12)
    static let line = Color.white.opacity(0.18)
    static let accent = Color(red: 1.0, green: 0.824, blue: 0.247)          // #FFD23F 黄（当前句、星标）
    static let accentSoft = Color(red: 1.0, green: 0.898, blue: 0.541)      // #FFE58A
    static let ink = Color.white
    static let muted = Color.white.opacity(0.68)
    static let ok = Color(red: 0.608, green: 0.890, blue: 0.541)            // #9BE38A
    static let warn = Color(red: 1.0, green: 0.541, blue: 0.361)            // #FF8A5C
    static let rec = Color(red: 1.0, green: 0.357, blue: 0.29)              // #FF5B4A
}
