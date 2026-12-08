import Foundation
import AVFoundation
import Security

// 云端实时识别和翻译：iPad 直接把声音发给 Deepgram 听写，一句说完交给翻译模型（默认 Groq）。
// 不经过电脑，电脑关着也能用；熄屏时 App 靠后台录音权限继续跑，声音照样发出去。
// 断网时声音先在内存里排队（最多 3 分钟），连上后接着发；整节录音另外存在 iPad 上，不会丢。
// 做法和网页版 live/route.js、live/core.js 一样，方便两边对照。

// MARK: - 密钥（存在 iPad 的钥匙串里，不进备份、不导出）

enum Keychain {
    private static let service = "app.xiaobawang.classinterpreter"

    static func get(_ name: String) -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: name,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }

    static func set(_ name: String, _ value: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: name]
        SecItemDelete(q as CFDictionary)
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(v.utf8)
        // 锁屏后也要能读到：上课时 iPad 熄屏，App 还要接着用密钥
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

enum CloudConfig {
    static let deepgramKeyName = "deepgram"
    static let llmKeyName = "llm"
    static let defaultBase = "https://api.groq.com/openai/v1"
    static let defaultModels = "openai/gpt-oss-120b, qwen/qwen3.8-27b, openai/gpt-oss-20b"

    /// 识别方式：cloud 云端 / pc 家里的电脑 / local iPad 本机
    static var engine: String { UserDefaults.standard.string(forKey: Prefs.engine) ?? "cloud" }
    static var deepgramKey: String { Keychain.get(deepgramKeyName) }
    static var llmKey: String { Keychain.get(llmKeyName) }
    static var llmBase: String {
        let s = (UserDefaults.standard.string(forKey: Prefs.llmBase) ?? "").trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? defaultBase : s
    }
    static var llmModels: [String] {
        let s = (UserDefaults.standard.string(forKey: Prefs.llmModels) ?? "").trimmingCharacters(in: .whitespaces)
        return (s.isEmpty ? defaultModels : s)
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " || $0 == "\n" })
            .map(String.init).filter { !$0.isEmpty }
    }
    /// 选了云端、而且填了 Deepgram 密钥
    static var enabled: Bool { engine == "cloud" && !deepgramKey.isEmpty }
    static var canTranslate: Bool { !llmKey.isEmpty }

    static func languageName(_ code: String) -> String {
        switch String(code.prefix(2)) {
        case "ko": return "韩语"
        case "zh": return "中文"
        case "en": return "英语"
        case "ja": return "日语"
        default: return code
        }
    }
}

enum CloudError: LocalizedError {
    case badKey, badRequest, noKey, http(Int, String), quota
    var errorDescription: String? {
        switch self {
        case .badKey: return "Deepgram 密钥不对，或者额度用完了（到 设置 里检查）"
        case .badRequest: return "Deepgram 不接受这次的识别设置（错误 400），可能是这个语言暂时不支持"
        case .noKey: return "还没有填翻译用的密钥（设置 → 云端识别）"
        case .quota: return "翻译服务的免费额度暂时用完了"
        case .http(let c, let m): return m.isEmpty ? "云端返回错误 \(c)" : m
        }
    }
}

// MARK: - Deepgram 实时识别

final class DeepgramRecognizer: NSObject, LiveRecognizer, URLSessionWebSocketDelegate, @unchecked Sendable {
    let name = "云端识别（Deepgram）"
    var onUpdate: ((RecognitionUpdate) -> Void)?
    var onError: ((Error) -> Void)?

    private static let rate = 16000.0
    private static let maxQueueSeconds = 180.0

    private let key: String
    private let language: String
    private let keyterms: [String]
    private let lock = NSLock()
    private let converter = BufferConverter()
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.waitsForConnectivity = false
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    // 下面这些都在 lock 里改
    private var socket: URLSessionWebSocketTask?
    private var isOpen = false
    private var running = false
    private var queue: [Data] = []
    private var queuedBytes = 0
    private var consumed = 0              // 已经发出去或丢掉的样本数（整节课）
    private var connBase = 0.0            // 这次连接开始时已经过去的秒数
    private var lastSend = Date()
    private var failures = 0
    private var everOpened = false
    private var rejected = false          // 密钥不对 / 没额度 / 设置不被接受：不再重连
    private var badRequest = false        // 被拒的原因是 400（参数、语言），不是密钥
    private var model = "nova-3"          // 400 时退回上一代 nova-2 再试一次
    private var useKeyterms = true        // 术语提示只有 nova-3 支持
    private var closeWaiter: CheckedContinuation<Void, Never>?

    // 只在主线程用：把 Deepgram 一小块一小块的定稿拼成完整的句子（见 TextTools.swift）
    private var joiner = SentenceJoiner()
    private static func clock() -> Double { Date().timeIntervalSinceReferenceDate }

    /// 上课页顶上显示的状态
    private var status = "正在连接云端…"
    var statusText: String { lock.withLock { status } }
    private func setStatus(_ s: String) { lock.withLock { status = s } }
    var healthy: Bool { lock.withLock { isOpen } }

    init(key: String, language: String, keyterms: [String]) {
        self.key = key
        self.language = language
        self.keyterms = Array(keyterms.filter { !$0.isEmpty }.prefix(40))
    }

    private func url() -> URL {
        let (m, withTerms) = lock.withLock { (model, useKeyterms) }
        var c = URLComponents(string: "wss://api.deepgram.com/v1/listen")!
        var q: [URLQueryItem] = [
            .init(name: "model", value: m),
            .init(name: "language", value: language),
            .init(name: "encoding", value: "linear16"),
            .init(name: "sample_rate", value: "16000"),
            .init(name: "channels", value: "1"),
            .init(name: "interim_results", value: "true"),
            .init(name: "smart_format", value: "true"),
            .init(name: "punctuate", value: "true"),
            .init(name: "endpointing", value: "400"),
            .init(name: "utterance_end_ms", value: "1200"),
            .init(name: "mip_opt_out", value: "true")
        ]
        if withTerms {
            for t in keyterms { q.append(.init(name: "keyterm", value: t)) }
        }
        c.queryItems = q
        return c.url!
    }

    // MARK: 开始 / 结束

    func start() async throws {
        lock.withLock { running = true }
        connect()
        startKeepAlive()
        // 等最多 8 秒看能不能连上：密钥不对就直接报错；只是没网就照常上课（声音排队，连上后补发）
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            let (open, bad, badReq) = lock.withLock { (isOpen, rejected, badRequest) }
            if open { return }
            if bad {
                lock.withLock { running = false }
                session.finishTasksAndInvalidate()
                throw badReq ? CloudError.badRequest : CloudError.badKey
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        setStatus("云端暂时连不上，声音在排队（不会丢），连上后自动补发")
    }

    func finish() async {
        await MainActor.run { self.flushAll() }
        let ws: URLSessionWebSocketTask? = lock.withLock {
            running = false
            return isOpen ? socket : nil
        }
        if let ws {
            ws.send(.string("{\"type\":\"CloseStream\"}")) { _ in }
            // 等 Deepgram 把最后几句发完再关（最多 4 秒）
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                lock.withLock { closeWaiter = c }
                DispatchQueue.global().asyncAfter(deadline: .now() + 4) { [weak self] in self?.resumeCloseWaiter() }
            }
            ws.cancel(with: .normalClosure, reason: nil)
        } else {
            lock.withLock { socket?.cancel(with: .goingAway, reason: nil) }
        }
        await MainActor.run { self.flushAll() }
        lock.withLock { socket = nil; isOpen = false; queue = []; queuedBytes = 0 }
        // URLSession 会一直抓着它的 delegate（就是这个识别器）不放：下课后明确放掉，不然每节课漏一个
        session.finishTasksAndInvalidate()
    }

    private func resumeCloseWaiter() {
        let c: CheckedContinuation<Void, Never>? = lock.withLock { defer { closeWaiter = nil }; return closeWaiter }
        c?.resume()
    }

    // MARK: 连接

    private func connect() {
        var req = URLRequest(url: url())
        req.setValue("Token \(key)", forHTTPHeaderField: "Authorization")
        let ws = session.webSocketTask(with: req)
        lock.withLock {
            socket = ws
            isOpen = false
            connBase = Double(consumed) / Self.rate
        }
        ws.resume()
        receive(ws)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        let pending: [Data] = lock.withLock {
            guard webSocketTask === socket else { return [] }
            isOpen = true
            everOpened = true
            failures = 0
            // 这次连接的第 0 秒 = 排队的第一块声音
            connBase = Double(consumed) / Self.rate
            consumed += queuedBytes / 2
            status = "云端识别中"
            let p = queue
            queue = []
            queuedBytes = 0
            return p
        }
        for d in pending { send(d, on: webSocketTask) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let ws = task as? URLSessionWebSocketTask else { return }
        let code = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        dropped(ws, code: code, error: error)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        dropped(webSocketTask, code: 0, error: nil)
    }

    /// 连接断了：密钥不对就停；否则排队、过一会儿重连
    private func dropped(_ ws: URLSessionWebSocketTask, code: Int, error: Error?) {
        let (current, shouldRetry, wait): (Bool, Bool, Double) = lock.withLock {
            guard ws === socket else { return (false, false, 0) }
            isOpen = false
            socket = nil
            if code == 401 || code == 402 || code == 403 { rejected = true }
            var quick = false
            if code == 400 && !everOpened {
                // 1.3 把 400 当成“网络断了一下”无限重连，上课页一直显示重连、看不出真正原因。
                // 现在：先退回 nova-2、去掉术语提示再试一次；还不行就停下并说清楚原因。
                if model != "nova-2" {
                    model = "nova-2"
                    useKeyterms = false
                    quick = true
                } else {
                    rejected = true
                    badRequest = true
                }
            }
            failures += 1
            let delay = quick ? 0.2 : min(8.0, 0.5 * pow(2.0, Double(min(failures, 4))))
            return (true, running && !rejected, delay)
        }
        guard current else { return }
        resumeCloseWaiter()
        let (bad, opened, badReq) = lock.withLock { (rejected, everOpened, badRequest) }
        if bad {
            setStatus(badReq ? "Deepgram 不接受这次的识别设置（400）。录音照常保存。"
                             : "Deepgram 拒绝连接：密钥不对或额度用完了。录音照常保存。")
            if opened { DispatchQueue.main.async { self.onError?(badReq ? CloudError.badRequest : CloudError.badKey) } }
            return
        }
        guard shouldRetry else { return }
        let why = (error as? URLError).map { e -> String in
            switch e.code {
            case .notConnectedToInternet: return "iPad 没联网"
            case .timedOut: return "网络太慢"
            default: return "网络断了一下"
            }
        } ?? "网络断了一下"
        // 手上没拼完的半句不急着交：断一两秒就连上的话，下一块接着拼；断得久，3 秒后 idleCheck 会交出去
        setStatus("\(why)，正在重连（声音在排队，不会丢）")
        DispatchQueue.global().asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.lock.withLock({ self.running && self.socket == nil }) else { return }
            self.connect()
        }
    }

    private func receive(_ ws: URLSessionWebSocketTask) {
        ws.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                var data: Data?
                switch message {
                case .string(let s): data = Data(s.utf8)
                case .data(let d): data = d
                @unknown default: break
                }
                if let data, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    self.handle(json, ws: ws)
                }
                self.receive(ws)
            case .failure:
                break        // 断线由 didCompleteWithError 处理
            }
        }
    }

    private func handle(_ m: [String: Any], ws: URLSessionWebSocketTask) {
        let type = m["type"] as? String ?? ""
        if type == "Metadata" { resumeCloseWaiter(); return }
        // 老师停了 1.2 秒：手上这段像一句说完的话就交出去；还是半句就再等等（老师常常想一下接着说）
        if type == "UtteranceEnd" { DispatchQueue.main.async { self.utteranceEnded() }; return }
        if type == "Error" {
            setStatus("云端识别出错：" + ((m["description"] as? String) ?? (m["variant"] as? String) ?? ""))
            return
        }
        guard type == "Results" else { return }
        let alt = ((m["channel"] as? [String: Any])?["alternatives"] as? [[String: Any]])?.first
        let text = ((alt?["transcript"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        let base = lock.withLock { ws === socket ? connBase : -1 }
        guard base >= 0 else { return }
        let s = base + ((m["start"] as? NSNumber)?.doubleValue ?? 0)
        let e = s + ((m["duration"] as? NSNumber)?.doubleValue ?? 0)
        let isFinal = m["is_final"] as? Bool ?? false
        let speechFinal = m["speech_final"] as? Bool ?? false
        DispatchQueue.main.async { self.result(text, s, e, isFinal: isFinal, speechFinal: speechFinal) }
    }

    /// 主线程：Deepgram 老师一停顿（0.4 秒）就给一块定稿，常常是半句话。
    /// 1.4 一停顿就把手上的当成一句交出去，字幕会从一句话的中间断开；现在交给 SentenceJoiner 拼成整句。
    private func result(_ text: String, _ s: Double, _ e: Double, isFinal: Bool, speechFinal: Bool) {
        if !isFinal {
            guard !text.isEmpty || !joiner.pending.isEmpty else { return }
            if !text.isEmpty { joiner.heard(at: Self.clock()) }
            let held = joiner.pending
            let shown = held.isEmpty ? text : (text.isEmpty ? held : held + " " + text)
            onUpdate?(RecognitionUpdate(text: shown, isFinal: false, start: joiner.start ?? s, end: e))
            return
        }
        let pieces = joiner.add(text, start: s, end: e, pause: speechFinal, at: Self.clock())
        emit(pieces, showRest: true)
    }

    private func utteranceEnded() {
        emit(joiner.add("", start: nil, end: nil, pause: true, at: Self.clock()), showRest: false)
    }

    /// 主线程，每 0.2 秒（上课页的计时器）：老师 3 秒没再出声，还没凑成整句的那段也交出去
    func idleCheck() {
        emit(joiner.idle(at: Self.clock()), showRest: false)
    }

    private func flushAll() {
        emit(joiner.flush(), showRest: false)
    }

    /// 点暂停时：让 Deepgram 马上把已经收到的声音全部定稿（不然最后几个字要等继续后才出来）
    func finalizeNow() {
        let ws: URLSessionWebSocketTask? = lock.withLock { isOpen ? socket : nil }
        ws?.send(.string("{\"type\":\"Finalize\"}")) { _ in }
    }

    /// 交出凑好的整句；还剩没说完的半句，接着灰字显示
    private func emit(_ pieces: [SentenceJoiner.Piece], showRest: Bool) {
        for p in pieces {
            onUpdate?(RecognitionUpdate(text: p.text, isFinal: true, start: p.start, end: p.end))
        }
        if (showRest || !pieces.isEmpty) && !joiner.pending.isEmpty {
            onUpdate?(RecognitionUpdate(text: joiner.pending, isFinal: false, start: joiner.start, end: joiner.end))
        }
    }

    // MARK: 声音

    /// 音频线程上调用
    func append(_ buffer: AVAudioPCMBuffer) {
        guard let out = try? converter.convert(buffer, to: format), let p = out.int16ChannelData else { return }
        let n = Int(out.frameLength)
        guard n > 0 else { return }
        let bytes = Data(bytes: p[0], count: n * 2)
        let ws: URLSessionWebSocketTask? = lock.withLock {
            guard running else { return nil }
            if isOpen, let socket {
                consumed += n
                return socket
            }
            queue.append(bytes)
            queuedBytes += bytes.count
            // 断网太久：丢最早的（整节录音另外存着，下课后电脑可以用它补）
            let limit = Int(Self.maxQueueSeconds * Self.rate) * 2
            while queuedBytes > limit, let first = queue.first {
                queue.removeFirst()
                queuedBytes -= first.count
                consumed += first.count / 2
            }
            return nil
        }
        if let ws { send(bytes, on: ws) }
    }

    private func send(_ d: Data, on ws: URLSessionWebSocketTask) {
        lock.withLock { lastSend = Date() }
        ws.send(.data(d)) { _ in }
    }

    /// 暂停时没有声音：每 5 秒告诉 Deepgram 还在，免得它 10 秒后断开
    private func startKeepAlive() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            let (go, ws, idle): (Bool, URLSessionWebSocketTask?, Bool) = self.lock.withLock {
                (self.running, self.isOpen ? self.socket : nil, Date().timeIntervalSince(self.lastSend) > 4)
            }
            guard go else { return }
            if let ws, idle { ws.send(.string("{\"type\":\"KeepAlive\"}")) { _ in } }
            self.startKeepAlive()
        }
    }
}

// MARK: - 云端翻译（OpenAI 兼容接口，默认 Groq）

final class CloudTranslator: @unchecked Sendable {
    private let lock = NSLock()
    private var resting: [String: Date] = [:]
    private let net: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    func system(source: String, target: String, course: String, terms: [Term]) -> String {
        var s = """
        你是大学课堂的同声传译员，把老师讲的\(CloudConfig.languageName(source))翻译成\(CloudConfig.languageName(target))给留学生看。
        要求：忠实原意，不增不减；不添加原文没有的主语、事实、数字或结论；准确保留否定、比较、数字、时间、因果和条件；
        结合前文判断代词指的是什么、专业词取哪个义项；
        语音识别可能有错字、没有标点或只有半句，半句就译半句，不要替老师补完；口头禅可省略；专有名词和人名保留原文。
        只输出译文，不要解释。
        """
        if !course.isEmpty { s += "\n课程：\(course)" }
        let g = terms.filter { !$0.target.isEmpty }.prefix(60).map { "\($0.source)=\($0.target)" }
        if !g.isEmpty { s += "\n术语表（必须照此翻译）：" + g.joined(separator: "；") }
        return s
    }

    /// 翻一句；previous 是前面两三句（原文, 译文），帮模型理解上下文
    func translate(_ text: String, previous: [(String, String)], system: String) async throws -> String {
        let key = CloudConfig.llmKey
        guard !key.isEmpty else { throw CloudError.noKey }
        var user = ""
        if !previous.isEmpty {
            user += "上文：\n" + previous.map { "\($0.0) → \($0.1)" }.joined(separator: "\n") + "\n\n"
        }
        user += "翻译这句：\n" + text
        let out = try await chat([["role": "system", "content": system], ["role": "user", "content": user]],
                                 key: key, maxTokens: min(700, text.count * 3 + 80))
        var t = out
        for p in ["译文：", "译文:", "中文：", "中文:", "→"] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count < text.count * 6 + 60 else { throw CloudError.http(0, "翻译结果异常") }
        return t
    }

    /// 课后整理（概括、解释、问 AI）：同一个接口、同一组模型，问一次答一次
    func complete(system: String, user: String, maxTokens: Int) async throws -> String {
        let key = CloudConfig.llmKey
        guard !key.isEmpty else { throw CloudError.noKey }
        let out = try await chat([["role": "system", "content": system], ["role": "user", "content": user]],
                                 key: key, maxTokens: maxTokens)
        let t = out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw CloudError.http(0, "云端模型这次没有回答，请再试一次") }
        return t
    }

    private func chat(_ messages: [[String: String]], key: String, maxTokens: Int) async throws -> String {
        var base = CloudConfig.llmBase
        while base.hasSuffix("/") { base.removeLast() }
        let url = URL(string: base.hasSuffix("/chat/completions") ? base : base + "/chat/completions")
        guard let url else { throw CloudError.http(0, "翻译接口地址不对") }
        let models = CloudConfig.llmModels
        let now = Date()
        let open = lock.withLock { models.filter { (resting[$0] ?? .distantPast) < now } }
        var lastError: Error = CloudError.http(0, "没有可用的翻译模型")
        for model in (open.isEmpty ? Array(models.prefix(1)) : open) {
            var body: [String: Any] = ["model": model, "messages": messages, "temperature": 0.1,
                                       "max_tokens": maxTokens, "stream": false]
            if model.contains("gpt-oss") { body["reasoning_effort"] = "low"; body["max_tokens"] = maxTokens + 400 }
            else if base.contains("groq"), model.contains("qwen") { body["reasoning_effort"] = "none" }
            var (code, json) = try await post(url, body, key: key)
            if code == 400, body["reasoning_effort"] != nil {
                body.removeValue(forKey: "reasoning_effort")
                (code, json) = try await post(url, body, key: key)
            }
            if code == 200 {
                let msg = ((json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String ?? ""
                return Self.stripThinking(msg)
            }
            let why = ((json?["error"] as? [String: Any])?["message"] as? String) ?? ""
            lastError = code == 429 ? CloudError.quota : CloudError.http(code, why)
            // 模型下线了 / 名字不对（404，或 400 里说的是模型的问题）：1.3 遇到 400 直接放弃，不会换下一个模型
            let modelGone = code == 404 || (code == 400 && why.range(of: "model", options: .caseInsensitive) != nil)
            guard code == 429 || modelGone || code >= 500 else { break }
            // 这个模型今天的免费额度用完了 / 下线了：歇一会儿，换下一个
            let rest: Double = modelGone ? 3600 : (why.range(of: "day|TPD|RPD", options: .regularExpression) != nil ? 1800 : 20)
            lock.withLock { resting[model] = Date().addingTimeInterval(rest) }
        }
        throw lastError
    }

    private func post(_ url: URL, _ body: [String: Any], key: String) async throws -> (Int, [String: Any]?) {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await net.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return (code, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
    }

    static func stripThinking(_ s: String) -> String {
        var t = s
        while let a = t.range(of: "<think>"), let b = t.range(of: "</think>", range: a.upperBound..<t.endIndex) {
            t.removeSubrange(a.lowerBound..<b.upperBound)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 设置页“测试”按钮

enum CloudCheck {
    /// 用密钥查一下 Deepgram 的项目列表：200 = 密钥能用
    static func deepgram(_ key: String) async -> (ok: Bool, message: String) {
        guard !key.isEmpty else { return (false, "先填 Deepgram 密钥") }
        var r = URLRequest(url: URL(string: "https://api.deepgram.com/v1/projects")!, timeoutInterval: 10)
        r.setValue("Token \(key)", forHTTPHeaderField: "Authorization")
        do {
            let (_, resp) = try await URLSession.shared.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return code == 200 ? (true, "Deepgram 密钥能用") : (false, "Deepgram 不认这个密钥（\(code)）")
        } catch {
            return (false, "连不上 Deepgram：\(error.localizedDescription)")
        }
    }

    /// 真翻一句短话，确认翻译能用
    static func translator() async -> (ok: Bool, message: String) {
        do {
            let t = CloudTranslator()
            let out = try await t.translate("안녕하세요, 오늘 수업을 시작하겠습니다.", previous: [],
                                            system: t.system(source: "ko", target: "zh", course: "", terms: []))
            return (true, "翻译能用：\(out)")
        } catch {
            return (false, "翻译不能用：\(error.localizedDescription)")
        }
    }
}
