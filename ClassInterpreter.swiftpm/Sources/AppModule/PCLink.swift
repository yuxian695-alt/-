import Foundation
import AVFoundation

// 上课时把声音传回家里的电脑（小霸王），由电脑上的 Whisper 识别、本地模型翻译。
//
// 设计原则：声音一点都不能丢。
// - 声音先进 iPad 内存里的队列（最多 40 分钟），电脑确认收到了才删；
//   断网、学校网络掐断、电脑卡住时都只是排队，连上后从断开的地方接着补发。
// - 整节课同时录成 m4a 存在 iPad 上（AudioCapture 负责）。下课时如果电脑没收全，
//   就把整节录音传过去，电脑会用它替换这节课不完整的那份。
// 协议见电脑端 khu/remote_live.py。

enum PCConfig {
    static var url: String { (UserDefaults.standard.string(forKey: Prefs.pcURL) ?? "").trimmingCharacters(in: .whitespaces) }
    static var key: String {
        (UserDefaults.standard.string(forKey: Prefs.pcKey) ?? "").uppercased().filter { $0.isLetter || $0.isNumber }
    }
    /// 上课时把声音实时传回电脑识别（选了云端并填了密钥时不传，下课后再把整节课交给电脑）
    static var enabled: Bool {
        guard !url.isEmpty, !key.isEmpty else { return false }
        switch CloudConfig.engine {
        case "pc": return true
        case "local": return false
        default: return !CloudConfig.enabled && Prefs.bool(Prefs.usePC, default: true)
        }
    }
    /// 填了电脑地址和配对码（下课后可以把课交给电脑）
    static var paired: Bool { !url.isEmpty && !key.isEmpty }

    static func endpoint(_ path: String, _ query: [String: String] = [:]) -> URL? {
        var base = url
        if !base.lowercased().hasPrefix("http") { base = "https://" + base }
        while base.hasSuffix("/") { base.removeLast() }
        guard var c = URLComponents(string: base + path) else { return nil }
        if !query.isEmpty { c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return c.url
    }

    static func request(_ path: String, _ query: [String: String] = [:], method: String = "POST", timeout: Double = 15) -> URLRequest? {
        guard let u = endpoint(path, query) else { return nil }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.httpMethod = method
        r.setValue(key, forHTTPHeaderField: "X-Class-Key")
        return r
    }
}

enum PCError: LocalizedError {
    case badAddress, http(Int, String), badReply
    var errorDescription: String? {
        switch self {
        case .badAddress: return "电脑地址不对"
        case .http(401, _): return "配对码不对（在电脑上 设置 → 自动整理 → 平板上课 下面）"
        case .http(410, let m): return m.isEmpty ? "电脑那边这节课已经结束" : m
        case .http(let c, let m): return m.isEmpty ? "电脑回了错误 \(c)" : m
        case .badReply: return "电脑的回复看不懂"
        }
    }
}

/// 发一个请求，返回 JSON 字典。
func pcCall(_ request: URLRequest, body: Data? = nil, session: URLSession = .shared) async throws -> [String: Any] {
    var r = request
    if let body { r.httpBody = body }
    let (data, response) = try await session.data(for: r)
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    guard code == 200 else { throw PCError.http(code, (json?["error"] as? String) ?? "") }
    guard let json else { throw PCError.badReply }
    return json
}

/// 测试连接（设置页用）
func pcPing() async -> (ok: Bool, message: String) {
    guard !PCConfig.url.isEmpty, !PCConfig.key.isEmpty else { return (false, "先填电脑地址和配对码") }
    guard let req = PCConfig.request("/class/ping", method: "GET", timeout: 8) else { return (false, PCError.badAddress.localizedDescription) }
    do {
        let r = try await pcCall(req)
        if (r["app"] as? String) != "xiaobawang" { return (false, "这个地址不是小霸王") }
        var notes: [String] = []
        if r["models"] as? Bool == false { notes.append("电脑上的模型还没装好") }
        if r["battery"] as? Bool == true { notes.append("电脑没插电，上课时可能会睡着") }
        if r["recording_here"] as? Bool == true { notes.append("电脑自己正在录音") }
        return (true, notes.isEmpty ? "连接成功，电脑准备好了" : "连上了，但：" + notes.joined(separator: "；"))
    } catch {
        return (false, "连不上：" + error.localizedDescription)
    }
}

/// 音频线程写、网络任务读的声音队列（16 kHz 单声道 16 位）。
final class PCAudioSpool: @unchecked Sendable {
    static let rate = 16000
    static let capacity = rate * 60 * 40          // 40 分钟

    private let lock = NSLock()
    private var data = Data()                     // 从 base 开始的声音
    private(set) var base = 0                     // data 第一个样本在整节课里的位置
    private var total = 0                         // 一共收到多少样本
    private var droppedAny = false
    private let converter = BufferConverter()
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!

    /// 在音频线程上调用
    func append(_ buffer: AVAudioPCMBuffer) {
        guard let out = try? converter.convert(buffer, to: format), let p = out.int16ChannelData else { return }
        let n = Int(out.frameLength)
        guard n > 0 else { return }
        let bytes = Data(bytes: p[0], count: n * 2)
        lock.lock()
        data.append(bytes)
        total += n
        let extra = data.count / 2 - Self.capacity
        if extra > 0 {                            // 断网太久：丢最早的，下课后整节录音会补上
            data.removeFirst(extra * 2)
            base += extra
            droppedAny = true
        }
        lock.unlock()
    }

    var samples: Int { lock.lock(); defer { lock.unlock() }; return total }
    var dropped: Bool { lock.lock(); defer { lock.unlock() }; return droppedAny }

    /// 从 `from` 开始取最多 `max` 个样本。返回实际起点（如果 from 之前的已经丢了，起点会更晚）。
    func take(from: Int, max: Int) -> (at: Int, data: Data) {
        lock.lock(); defer { lock.unlock() }
        let start = Swift.max(from, base)
        let available = total - start
        guard available > 0 else { return (start, Data()) }
        let n = Swift.min(available, max)
        let offset = (start - base) * 2
        return (start, data.subdata(in: offset..<(offset + n * 2)))
    }

    /// 电脑确认收到 upTo 之前的了
    func release(upTo: Int) {
        lock.lock(); defer { lock.unlock() }
        let n = Swift.min(upTo, total) - base
        guard n > 0 else { return }
        data.removeFirst(n * 2)
        base += n
    }
}

/// 一节课和电脑之间的连接。
@MainActor
final class PCLink: ObservableObject {
    enum State: Equatable {
        case connecting
        case preparing(String)     // 连上了，电脑在加载模型
        case live
        case behind(Double)        // 电脑在追赶（秒）
        case offline(String)       // 连不上，声音在排队
        case ended(String)         // 电脑那边这节课结束了，以后只靠 iPad 本机
    }

    @Published private(set) var state: State = .connecting
    @Published private(set) var partialSource = ""
    @Published private(set) var partialTarget = ""
    @Published private(set) var queuedSeconds: Double = 0
    private(set) var session: String?
    private(set) var lesson: Int?
    /// 电脑完整收到了整节课的声音（下课后不用再传录音）
    private(set) var complete = false

    let spool = PCAudioSpool()
    var onSource: ((Int, Double, Double, String) -> Void)?     // 序号、开始秒、结束秒、原文
    var onTarget: ((Int, String) -> Void)?                     // 序号、译文

    private var cursor = 0
    private var want = 0
    private var lastOK = Date.distantPast
    private var task: Task<Void, Never>?
    private var stopping = false
    private var gapSent = false
    private let course: String
    private let terms: String
    private let net: URLSession

    init(course: String, terms: String) {
        self.course = course
        self.terms = terms
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.waitsForConnectivity = false
        c.httpMaximumConnectionsPerHost = 2
        net = URLSession(configuration: c)
    }

    /// 电脑正在实时出字幕（这时不用 iPad 本机识别的结果）
    var healthy: Bool {
        guard Date().timeIntervalSince(lastOK) < 8 else { return false }
        switch state {
        case .live: return true
        case .behind(let s): return s < 25
        default: return false
        }
    }

    var statusText: String {
        switch state {
        case .connecting: return "正在连电脑…（声音在排队，不会丢）"
        case .preparing(let m): return "电脑：\(m)（声音在排队，不会丢）"
        case .live: return "电脑识别中"
        case .behind(let s): return String(format: "电脑在追赶，落后 %.0f 秒", s)
        case .offline(let m): return "电脑连不上：\(m)。声音已存 \(Int(queuedSeconds / 60)) 分钟，连上后补发"
        case .ended(let m): return "电脑那边已结束（\(m)），现在用 iPad 本机识别；下课后整节录音会传给电脑"
        }
    }

    func start() {
        task = Task { [weak self] in await self?.run() }
    }

    private func run() async {
        var failures = 0
        while !Task.isCancelled {
            if case .ended = state { return }
            do {
                if session == nil {
                    try await open()
                }
                let more = try await pump()
                failures = 0
                if stopping && !more { return }
                if !more { try? await Task.sleep(nanoseconds: 700_000_000) }
            } catch PCError.http(410, let m) {
                state = .ended(m.isEmpty ? "很久没收到声音" : m)
                complete = false
                return
            } catch {
                failures += 1
                queuedSeconds = Double(spool.samples - want) / Double(PCAudioSpool.rate)
                state = .offline(Self.reason(error))
                if stopping && failures >= 3 { return }
                let wait = min(8.0, 1.0 + Double(failures))
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    private static func reason(_ error: Error) -> String {
        if let u = error as? URLError {
            switch u.code {
            case .notConnectedToInternet: return "iPad 没联网"
            case .timedOut: return "网络太慢或电脑没回应"
            case .cannotFindHost, .dnsLookupFailed: return "找不到电脑地址"
            case .cannotConnectToHost: return "电脑上的小霸王没开，或电脑睡着了"
            case .networkConnectionLost: return "网络断了一下"
            default: return u.localizedDescription
            }
        }
        return error.localizedDescription
    }

    private func open() async throws {
        guard let req = PCConfig.request("/class/start", timeout: 12) else { throw PCError.badAddress }
        var r = req
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = try JSONSerialization.data(withJSONObject: ["course": course, "terms": String(terms.prefix(4000)),
                                                               "client": "iPad App"])
        let reply = try await pcCall(r, body: body, session: net)
        guard let id = reply["session"] as? String, !id.isEmpty else { throw PCError.badReply }
        session = id
        cursor = 0
        want = 0
        handle(reply)
    }

    /// 发一份声音（或空包取字幕）。返回 true 表示还有积压的声音要马上接着发。
    private func pump() async throws -> Bool {
        guard let session else { return false }
        // 一次最多 20 秒声音；电脑说想要从 want 开始
        let chunk = spool.take(from: want, max: PCAudioSpool.rate * 20)
        var query = ["session": session, "at": String(chunk.at), "cursor": String(cursor)]
        if chunk.at > want && !chunk.data.isEmpty {
            query["gap"] = "1"            // 中间那段在 iPad 内存里已经丢了：电脑先补静音，下课后整节录音会替换
            gapSent = true
        }
        let timeout = 12 + Double(chunk.data.count) / 16000.0
        guard var r = PCConfig.request("/class/audio", query, timeout: timeout) else { throw PCError.badAddress }
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let reply = try await pcCall(r, body: chunk.data, session: net)
        lastOK = Date()
        handle(reply)
        spool.release(upTo: want)
        let left = spool.samples - want
        queuedSeconds = Double(left) / Double(PCAudioSpool.rate)
        if reply["ended"] as? Bool == true {
            if stopping { return false }
            throw PCError.http(410, (reply["reason"] as? String) ?? "")
        }
        return left > PCAudioSpool.rate / 2
    }

    private func handle(_ reply: [String: Any]) {
        if let w = reply["want"] as? Int { want = w }
        if let c = reply["cursor"] as? Int { cursor = c }
        for ev in (reply["events"] as? [[String: Any]]) ?? [] {
            guard let t = ev["t"] as? String, let i = ev["i"] as? Int else { continue }
            let x = (ev["x"] as? String) ?? ""
            if t == "ko" {
                let s = (ev["s"] as? Double) ?? Double((ev["s"] as? Int) ?? 0)
                let e = (ev["e"] as? Double) ?? Double((ev["e"] as? Int) ?? 0)
                onSource?(i, s, e, x)
            } else if t == "zh" {
                onTarget?(i, x)
            }
        }
        partialSource = (reply["ko"] as? String) ?? ""
        partialTarget = (reply["zh"] as? String) ?? ""
        let behind = (reply["behind"] as? Double) ?? Double((reply["behind"] as? Int) ?? 0)
        let ready = reply["ready"] as? Bool ?? false
        if !ready {
            let s = (reply["state"] as? String) ?? ""
            state = .preparing(s.isEmpty ? "正在准备" : s)
        } else {
            state = behind > 6 ? .behind(behind) : .live
        }
    }

    /// 下课：把剩下的声音发完，告诉电脑结束，再等最后几句翻译。返回电脑是否收全了整节课。
    func finish() async -> Bool {
        stopping = true
        let total = spool.samples
        let deadline = Date().addingTimeInterval(25)
        while want < total, Date() < deadline, session != nil {
            if case .ended = state { break }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        task?.cancel()
        task = nil
        guard let session else { complete = false; return false }
        let gotAll = want >= total && !gapSent && !spool.dropped
        if let req = PCConfig.request("/class/stop", timeout: 10) {
            var r = req
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let body = try? JSONSerialization.data(withJSONObject: ["session": session]),
               let reply = try? await pcCall(r, body: body, session: net) {
                lesson = reply["lesson"] as? Int
            }
        }
        // 最后几句还在翻：空包轮询，最多 15 秒
        let last = Date().addingTimeInterval(15)
        while Date() < last {
            guard let req = PCConfig.request("/class/audio", ["session": session, "at": String(want), "cursor": String(cursor)], timeout: 8),
                  let reply = try? await pcCall(req, body: Data(), session: net) else { break }
            handle(reply)
            if reply["done"] as? Bool == true { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        partialSource = ""
        partialTarget = ""
        complete = gotAll
        return gotAll
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

/// 下课后把整节录音传给电脑。用系统的后台上传：切到别的 App、锁屏也会继续传。
final class RecordingUploader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = RecordingUploader()
    /// 主线程上调用：(课堂 id, 成功?, 说明, 电脑上的记录编号)
    var onFinish: ((UUID, Bool, String, Int?) -> Void)?
    private var replies: [Int: Data] = [:]
    private let lock = NSLock()

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: "app.xiaobawang.classinterpreter.upload")
        c.isDiscretionary = false
        c.sessionSendsLaunchEvents = true
        c.timeoutIntervalForResource = 6 * 3600
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// 系统在后台把 App 叫醒交上传结果时给的回调：结果都处理完以后要调用它（主线程上读写）
    var backgroundCompletion: (() -> Void)?

    /// 打开 App 时调一次：接上次没传完的后台任务的结果
    func wake() { _ = session }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            let done = self.backgroundCompletion
            self.backgroundCompletion = nil
            done?()
        }
    }

    func upload(id: UUID, file: URL, course: String, ended: Date, replaces: String?) -> String? {
        guard var r = PCConfig.request("/class/upload", ["name": "ipad.m4a", "course": course,
                                                          "ended": String(Int(ended.timeIntervalSince1970 * 1000)),
                                                          "replaces": replaces ?? ""], timeout: 600) else {
            return PCError.badAddress.localizedDescription
        }
        r.setValue("audio/mp4", forHTTPHeaderField: "Content-Type")
        // 后台上传只能从文件传：先复制一份，免得上传途中录音被合并/删除
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(id.uuidString).m4a")
        try? FileManager.default.removeItem(at: copy)
        do { try FileManager.default.copyItem(at: file, to: copy) } catch { return "找不到这节课的录音" }
        let task = session.uploadTask(with: r, fromFile: copy)
        task.taskDescription = id.uuidString
        task.resume()
        return nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock(); replies[dataTask.taskIdentifier, default: Data()].append(data); lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let reply = replies.removeValue(forKey: task.taskIdentifier); lock.unlock()
        guard let s = task.taskDescription, let id = UUID(uuidString: s) else { return }
        let json = reply.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        let lesson = (json?["lesson"] as? Int) ?? (json?["lesson"] as? NSNumber)?.intValue
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(s).m4a"))
        let code = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        let ok = error == nil && code == 200
        let message: String
        if ok { message = "已传到电脑" }
        else if let error { message = "没传完：\(error.localizedDescription)" }
        else { message = PCError.http(code, "").localizedDescription }
        DispatchQueue.main.async { self.onFinish?(id, ok, message, lesson) }
    }
}
