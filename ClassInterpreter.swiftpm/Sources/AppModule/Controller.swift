import Foundation
import SwiftUI
import UIKit
import Speech

/// 音频线程和主线程之间传东西用的小盒子
final class SharedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ newValue: T) { lock.lock(); value = newValue; lock.unlock() }
}

/// 上课时变得很快的东西（计时、音量、正在说的话）单独放，免得整张字幕表跟着一起刷新。
@MainActor
final class LiveNow: ObservableObject {
    @Published var elapsed: Double = 0
    @Published var level: Float = 0
    @Published var gainDb: Float = 0
    @Published var source = ""
    @Published var target = ""
}

/// 一节课从开始到结束：麦克风 → 识别 → 切句 → 术语替换 → 翻译 → 保存。
@MainActor
final class LiveController: ObservableObject {
    enum Phase: Equatable { case idle, starting, running, paused, stopping }

    @Published private(set) var phase: Phase = .idle
    @Published var presented = false
    @Published private(set) var current: ClassSession?
    @Published private(set) var status = ""
    @Published var notice: String?
    @Published var startError: String?
    @Published var finishedID: UUID?
    /// 和电脑的连接状态（没设置电脑时是空的）
    @Published private(set) var pcStatus = ""
    @Published private(set) var pcGood = false
    /// 这节课走的是云端（上课页顶栏显示云朵图标）
    @Published private(set) var usingCloud = false
    /// 正在上（或刚上完）的是哪门课：上课页的颜色和封面。下课后不清空，免得页面收起时闪成灰色。
    @Published private(set) var courseName = ""
    @Published private(set) var pairLabel = ""
    let now = LiveNow()
    let pip = CaptionPiP()
    private(set) var pc: PCLink?
    private var pcLines: [Int: UUID] = [:]

    private let store: Store
    private let translator: TranslationService
    private var capture: AudioCapture?
    private let recognizer = SharedBox<LiveRecognizer?>(nil)
    private let levelBox = SharedBox<Float>(0)
    private var offset: Double = 0
    private var soft = SoftCommitter()
    private var volatileRange: (Double?, Double?) = (nil, nil)
    private var terms: [Term] = []
    private var liveTranslate = true
    private var volatileGen = 0
    private var lastVolatileSent = ""
    private var lastVolatileAt = Date.distantPast
    private var ticker: Task<Void, Never>?
    private var dirty = false
    private var lastSave = Date()
    private var inFlight = 0
    private var fellBack = false
    // 云端：Deepgram 听写 + 翻译模型（见 Cloud.swift）
    private var cloud: DeepgramRecognizer?
    private let cloudTranslator = CloudTranslator()
    private var cloudSystem = ""
    private var cloudWarned = false
    /// 这节课的定稿句子交给云端翻译模型（填了翻译密钥的云端模式；云端识别起不来、改用本机识别时也照样用它翻）
    private var cloudTranslating = false
    /// 开始时选的是云端模式（下课后整节课交给电脑存档；云端识别中途换成本机识别也算）
    private var cloudMode = false
    /// 云端翻译没成功的句子：网络回来后自动补翻（每句最多再试 6 次）
    private var retryQueue: [UUID] = []
    private var retryCount: [UUID: Int] = [:]
    private var nextRetry = Date.distantFuture
    /// 麦克风看门狗（见 GainControl.swift）：上课中麦克风停了就自动重接
    private var micDog = MicWatchdog()
    private var micTold = false
    private var micTrouble = false

    init(store: Store, translator: TranslationService) {
        self.store = store
        self.translator = translator
    }

    var isLive: Bool { phase == .running || phase == .paused }

    /// 上课页显示的课程名
    var courseTitle: String { CourseLook.isUnfiled(courseName) ? "未归类" : courseName }

    struct StatusSummary {
        let icon: String
        let text: String
        let good: Bool
    }

    /// 上课页课程名下面那一行：谁在识别、延迟多少；连接不好时 good = false
    var statusSummary: StatusSummary {
        if phase == .paused { return StatusSummary(icon: "pause.fill", text: "已暂停，录音也暂停了", good: true) }
        var icon = "ipad"
        var text = "iPad 本机识别"
        var good = true
        if !pcStatus.isEmpty {
            good = pcGood
            if usingCloud {
                icon = good ? "cloud.fill" : "exclamationmark.icloud.fill"
                text = good ? "云端识别中" : "云端在重连，录音照常"
            } else {
                icon = good ? "desktopcomputer" : "exclamationmark.triangle.fill"
                text = good ? "电脑识别中" : "电脑没跟上，录音照常"
            }
        }
        if good, let lag = current?.medianLag { text += String(format: " · 延迟 %.1f 秒", lag) }
        return StatusSummary(icon: icon, text: text, good: good)
    }

    // MARK: 开始

    func start(pair: LanguagePair, course: String) async {
        guard phase == .idle else { return }
        courseName = course
        pairLabel = pair.label
        phase = .starting
        presented = true
        notice = nil
        startError = nil
        fellBack = false
        retryQueue = []
        retryCount = [:]
        nextRetry = .distantFuture
        micDog = MicWatchdog()
        micTold = false
        micTrouble = false
        status = "正在打开麦克风…"
        do {
            guard try await AudioCapture.requestPermission() else { throw CaptureError.noPermission }
            status = "正在准备语音识别…"
            let speechOK = await SpeechPermission.request()
            terms = store.terms(for: course)
            liveTranslate = Prefs.bool(Prefs.liveTranslate, default: true)
            let useCloud = CloudConfig.enabled
            cloudMode = useCloud
            cloudTranslating = useCloud && CloudConfig.canTranslate
            cloudSystem = cloudTranslator.system(source: pair.source, target: pair.target, course: course, terms: terms)
            // 云端翻译填了密钥就不用苹果翻译（免得弹下载语言包的窗口）
            if !cloudTranslating {
                translator.configure(source: pair.source, target: pair.target)
            }

            offset = 0
            soft = SoftCommitter()
            cloudWarned = false
            let usePC = !useCloud && PCConfig.enabled && pair.source.hasPrefix("ko")
            var engineName = ""
            do {
                let rec = useCloud ? try await makeCloud(pair, course: course)
                                   : try await makeRecognizer(pair, speechAuthorized: speechOK)
                engineName = rec.name
                if useCloud { engineName += CloudConfig.canTranslate ? " + 云端翻译" : " + 苹果翻译" }
            } catch {
                if useCloud {
                    // 1.3：云端起不来（密钥不对、额度用完、设置不被接受）就整节课开不了。
                    // 现在：这节课先用 iPad 本机识别接着上，录音照常；填了翻译密钥的话仍用云端翻译。
                    let why = error.localizedDescription
                    if let old = recognizer.get() { old.onUpdate = nil; old.onError = nil }
                    recognizer.set(nil)
                    if !cloudTranslating { translator.configure(source: pair.source, target: pair.target) }
                    let rec = try await makeRecognizer(pair, speechAuthorized: speechOK)
                    engineName = rec.name + (cloudTranslating ? " + 云端翻译" : "")
                    notice = "云端识别没能启动（\(why)），这节课先用 iPad 本机识别。录音照常保存。"
                } else {
                    // 有电脑时，本机识别只是断网时的备用：它起不来也照样上课
                    guard usePC else { throw error }
                    if let r = recognizer.get() { r.onUpdate = nil; r.onError = nil }
                    recognizer.set(nil)
                    notice = "iPad 本机识别没能启动（\(error.localizedDescription)）。现在全靠电脑识别，断网时只录音。"
                }
            }
            // 电脑识别 / 云端：iPad 一直开着录音，也一直留一份课堂录音在本机（下课后交给电脑）
            let record = usePC || useCloud ? true : Prefs.bool(Prefs.record, default: true)
            var s = ClassSession(title: Self.title(course), course: course, started: Date(),
                                 sourceLang: pair.source, targetLang: pair.target)
            s.engine = usePC ? "电脑识别" + (engineName.isEmpty ? "" : "（备用：\(engineName)）") : engineName
            s.hasAudio = record
            current = s
            pcLines = [:]
            if usePC {
                let link = PCLink(course: course, terms: store.courses.first { $0.name == course }?.terms ?? "")
                link.onSource = { [weak self] i, a, b, text in self?.pcSource(i, start: a, end: b, text: text) }
                link.onTarget = { [weak self] i, text in self?.pcTarget(i, text: text) }
                pc = link
                pcStatus = link.statusText
            }

            status = "正在开始录音…"
            let cap = AudioCapture(startGainDb: Float(Prefs.double(Prefs.startGain, default: 12)),
                                   autoGain: Prefs.bool(Prefs.autoGain, default: true))
            Self.wire(cap, recognizer, levelBox, pc?.spool)
            cap.onInterrupted = { [weak self] message in self?.notice = message }
            try cap.start(recordTo: record ? store.segmentFolder(s.id) : nil)
            capture = cap
            pc?.start()
            pip.setUp(course: course)
            store.save(s)
            lastSave = Date()
            UIApplication.shared.isIdleTimerDisabled = true
            phase = .running
            status = ""
            startTicker()
        } catch {
            await teardown()
            phase = .idle
            presented = false
            // 等全屏界面收起来再弹提示，不然提示框可能弹不出来
            try? await Task.sleep(nanoseconds: 700_000_000)
            startError = error.localizedDescription
        }
    }

    /// 音频线程上直接把声音交给当前的识别引擎（不经过主线程，延迟最低）。
    nonisolated private static func wire(_ cap: AudioCapture, _ box: SharedBox<LiveRecognizer?>, _ level: SharedBox<Float>,
                                         _ spool: PCAudioSpool?) {
        cap.onBuffer = { buffer in
            box.get()?.append(buffer)
            spool?.append(buffer)
        }
        cap.onLevel = { peak in level.set(peak) }
    }

    /// 云端：声音直接发给 Deepgram（不经过电脑）
    private func makeCloud(_ pair: LanguagePair, course: String) async throws -> LiveRecognizer {
        let lang = pair.sourceLanguage == "zh" ? "zh-CN" : pair.sourceLanguage
        let r = DeepgramRecognizer(key: CloudConfig.deepgramKey, language: lang, keyterms: terms.map(\.source))
        attach(r)
        status = "正在连接云端识别…"
        try await r.start()
        cloud = r
        usingCloud = true
        return r
    }

    private func makeRecognizer(_ pair: LanguagePair, speechAuthorized: Bool) async throws -> LiveRecognizer {
        let locale = Locale(identifier: pair.source)
        let hints = terms.map(\.source)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !Prefs.bool(Prefs.legacyEngine, default: false) {
            if await AnalyzerRecognizer.resolve(locale) != nil {
                let r = AnalyzerRecognizer(locale: locale, contextual: hints)
                attach(r)
                do {
                    status = "正在准备离线识别（第一次用要下载，需 Wi-Fi）…"
                    try await r.start()
                    return r
                } catch {
                    r.onUpdate = nil
                    r.onError = nil
                    notice = "新版识别没能启动（\(error.localizedDescription)），已改用旧版识别。"
                }
            }
        }
        #endif
        guard speechAuthorized else { throw RecognizerError.notAuthorized }
        guard let r = LegacyRecognizer(locale: locale, contextual: hints) else { throw RecognizerError.unsupported(pair.label) }
        attach(r)
        try await r.start()
        return r
    }

    private func attach(_ r: LiveRecognizer) {
        r.onUpdate = { [weak self] update in self?.handle(update) }
        r.onError = { [weak self] error in self?.recognizerFailed(error) }
        recognizer.set(r)
    }

    /// 新版识别中途出错：自动换旧版接着听，不用老师停下来。
    private func recognizerFailed(_ error: Error) {
        guard isLive, !fellBack, let s = current else {
            notice = "识别出错：\(error.localizedDescription)"
            return
        }
        fellBack = true
        notice = "识别引擎出错，已自动换成旧版识别继续听。"
        if cloud != nil {
            // 云端中途被拒（密钥失效、额度用完）：换 iPad 本机识别和苹果翻译接着上课
            notice = "云端识别停了（\(error.localizedDescription)），已换成 iPad 本机识别继续听。录音照常保存。"
            cloud = nil
            usingCloud = false
            pcStatus = ""
            translator.configure(source: s.sourceLang, target: s.targetLang)
        }
        Task { [weak self] in
            guard let self else { return }
            let old = self.recognizer.get()
            old?.onUpdate = nil
            old?.onError = nil
            self.recognizer.set(nil)
            await old?.finish()
            guard self.isLive,
                  let r = LegacyRecognizer(locale: Locale(identifier: s.sourceLang), contextual: self.terms.map(\.source)) else { return }
            self.offset = self.capture?.elapsed ?? 0
            self.soft = SoftCommitter()
            self.attach(r)
            do {
                try await r.start()
                self.current?.engine = r.name + (self.cloudTranslating ? " + 云端翻译" : "")
            } catch {
                self.notice = "识别停了：\(error.localizedDescription)。请结束后重新开始。"
            }
        }
    }

    // MARK: 识别结果

    /// 电脑正在实时出字幕：这时 iPad 本机识别的结果不显示（只在电脑断开时顶上）
    private var pcCaptioning: Bool { pc?.healthy ?? false }

    private func handle(_ u: RecognitionUpdate) {
        guard current != nil, phase != .idle else { return }
        let showLocal = !pcCaptioning
        let text = TextTools.clean(u.text)
        let heard = capture?.elapsed ?? now.elapsed
        let rangeStart = u.start.map { $0 + offset }
        let rangeEnd = u.end.map { $0 + offset }

        // 云端识别自己把小块拼成了整句（Cloud.swift 里的 SentenceJoiner）：
        // 临时结果只显示，不再按“1 秒没变”“停了 1.3 秒”另外切（1.4 就是这样把一句话切成好几截）
        if cloud != nil {
            if !u.isFinal {
                if showLocal {
                    now.source = text
                    if text.isEmpty { now.target = "" }
                    sendVolatile(force: false)
                }
                return
            }
            volatileGen += 1
            if showLocal {
                now.source = ""
                now.target = ""
            }
            lastVolatileSent = ""
            translator.dropVolatile()
            guard !TextTools.isFiller(text) else { return }
            let all = TextTools.letterCount(text)
            let (s, e) = Self.span(rangeStart, rangeEnd, from: 0, to: all, of: all, heard: heard)
            addLines(text, start: s, end: e, heard: heard)
            return
        }

        if !u.isFinal {
            volatileRange = (rangeStart, rangeEnd)
            // 老师一直讲不停、引擎迟迟不定稿时：讲到句尾、而且 1 秒没变的那部分先定下来去翻译
            let (piece, rest) = soft.volatile(text, at: Date().timeIntervalSinceReferenceDate)
            if let piece {
                let all = TextTools.letterCount(soft.committed) + TextTools.letterCount(rest)
                let before = TextTools.letterCount(soft.committed) - TextTools.letterCount(piece)
                let (s, e) = Self.span(rangeStart, rangeEnd, from: before, to: before + TextTools.letterCount(piece),
                                       of: all, heard: heard)
                if !TextTools.isFiller(piece) { addLines(piece, start: s, end: e, heard: heard) }
                volatileGen += 1
                lastVolatileSent = ""
                now.target = ""
                translator.dropVolatile()
            }
            if showLocal {
                now.source = rest
                if rest.isEmpty { now.target = "" }
                sendVolatile(force: piece != nil)
            }
            return
        }

        let all = TextTools.letterCount(text)
        let remainder = soft.final(text)
        volatileGen += 1
        if showLocal {
            now.source = ""
            now.target = ""
        }
        lastVolatileSent = ""
        translator.dropVolatile()
        guard !TextTools.isFiller(remainder) else { return }
        let (s, e) = Self.span(rangeStart, rangeEnd, from: all - TextTools.letterCount(remainder), to: all, of: all, heard: heard)
        addLines(remainder, start: s, end: e, heard: heard)
    }

    /// 按字数比例估计一段话在录音里的起止时间
    static func span(_ start: Double?, _ end: Double?, from a: Int, to b: Int, of total: Int, heard: Double) -> (Double, Double) {
        guard let start, let end, end >= start, total > 0 else {
            let e = heard
            return (max(0, e - Double(b - a) * 0.12), e)
        }
        let d = end - start
        return (start + d * Double(a) / Double(total), start + d * Double(b) / Double(total))
    }

    /// 切成句子、加进字幕、去翻译。延迟 = 这句说完 → 中文出现。
    private func addLines(_ text: String, start: Double, end: Double, heard: Double) {
        if pcCaptioning { return }            // 电脑会给出这段（更准）
        let arrived = Date()
        let pieces = TextTools.splitSentences(text)
        let total = max(1, pieces.reduce(0) { $0 + TextTools.letterCount($1) })
        var t = start
        for p in pieces {
            let share = max(0, end - start) * Double(TextTools.letterCount(p)) / Double(total)
            let line = Line(start: t, end: t + share, source: p)
            t += share
            current?.lines.append(line)
            translate(line, extraLag: heard - line.end, arrived: arrived)
        }
        dirty = true
    }

    private func translate(_ line: Line, extraLag: Double, arrived: Date) {
        if cloudTranslating {
            cloudTranslate(line, extraLag: extraLag, arrived: arrived)
            return
        }
        let input = TextTools.applyGlossary(line.source, terms: terms)
        inFlight += 1
        Task { [weak self] in
            guard let self else { return }
            let out = await self.translator.translate(input)
            self.inFlight -= 1
            guard let out, !out.isEmpty,
                  let i = self.current?.lines.firstIndex(where: { $0.id == line.id }) else { return }
            self.current?.lines[i].target = out
            self.current?.lines[i].lag = max(0, extraLag) + Date().timeIntervalSince(arrived)
            self.dirty = true
        }
    }

    /// 云端翻译：带上前两句当上下文；失败重试一次，还不行先只留原文，排进补翻队列，
    /// 网络或额度回来后自动补上（每句最多补 6 次）。录音照常保存。
    /// retry = true 是补翻：不记延迟，免得“说完到出中文”的中位数被拉大。
    private func cloudTranslate(_ line: Line, extraLag: Double, arrived: Date, retry: Bool = false) {
        let lines = current?.lines ?? []
        let idx = lines.firstIndex { $0.id == line.id } ?? lines.count
        let previous = lines[..<idx].filter { !$0.target.isEmpty }.suffix(2).map { ($0.source, $0.target) }
        let system = cloudSystem
        let t = cloudTranslator
        inFlight += 1
        Task { [weak self] in
            var out: String?
            var failure: Error?
            for attempt in 0..<2 {
                do {
                    out = try await t.translate(line.source, previous: Array(previous), system: system)
                    break
                } catch {
                    failure = error
                    if attempt == 0 { try? await Task.sleep(nanoseconds: 800_000_000) }
                }
            }
            guard let self else { return }
            self.inFlight -= 1
            guard let out else {
                let tries = (self.retryCount[line.id] ?? 0) + 1
                self.retryCount[line.id] = tries
                if tries <= 6, self.cloudTranslating, self.current != nil {
                    self.retryQueue.append(line.id)
                }
                // 失败了就先歇 20 秒再补，免得断网时一直白试
                self.nextRetry = self.retryQueue.isEmpty ? .distantFuture : Date().addingTimeInterval(20)
                if !self.cloudWarned, let failure {
                    self.cloudWarned = true
                    self.notice = "翻译暂时出错（\(failure.localizedDescription)）。原文和录音照常保存，网络好了会自动补翻。"
                }
                return
            }
            guard let i = self.current?.lines.firstIndex(where: { $0.id == line.id }) else { return }
            self.current?.lines[i].target = out
            if !retry { self.current?.lines[i].lag = max(0, extraLag) + Date().timeIntervalSince(arrived) }
            self.dirty = true
            // 刚翻成功：网络和额度回来了，排着的马上开始补
            if !self.retryQueue.isEmpty { self.nextRetry = min(self.nextRetry, Date().addingTimeInterval(1)) }
        }
    }

    /// 每次只补一句，补完一句隔 2 秒再补下一句
    private func retryFailedTranslations() {
        guard cloudTranslating, !retryQueue.isEmpty, Date() >= nextRetry, inFlight < 3 else { return }
        let id = retryQueue.removeFirst()
        nextRetry = retryQueue.isEmpty ? .distantFuture : Date().addingTimeInterval(2)
        guard let line = current?.lines.first(where: { $0.id == id }), line.target.isEmpty else { return }
        cloudTranslate(line, extraLag: 0, arrived: Date(), retry: true)
    }

    /// 只在真的变了时才赋值：@Published 每赋一次值，整个上课页就重画一遍（1.3 每秒白白重画 5 次，费电）
    private func setLink(_ text: String, _ good: Bool) {
        if pcStatus != text { pcStatus = text }
        if pcGood != good { pcGood = good }
    }

    /// 老师还没说完就先翻：最多每 0.45 秒一次，而且要多出几个字才再翻。
    /// 云端模式不做（免费额度按次数算，边说边译太费），只显示正在说的原文。
    private func sendVolatile(force: Bool) {
        guard liveTranslate, !cloudTranslating, translator.state == .ready, !pcCaptioning else { return }
        let text = now.source
        guard TextTools.letterCount(text) >= 2, text != lastVolatileSent else { return }
        let at = Date()
        if !force {
            guard at.timeIntervalSince(lastVolatileAt) >= 0.45,
                  TextTools.worthRetranslating(old: lastVolatileSent, new: text) else { return }
        }
        lastVolatileAt = at
        lastVolatileSent = text
        let gen = volatileGen
        translator.translateVolatile(TextTools.applyGlossary(text, terms: terms)) { [weak self] out in
            guard let self, self.volatileGen == gen, !self.now.source.isEmpty else { return }
            self.now.target = out
        }
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                self?.tick()
            }
        }
    }

    private func tick() {
        guard let capture else { return }
        now.elapsed = capture.elapsed
        now.level = levelBox.get()
        let gain = capture.gainDb
        if now.gainDb != gain { now.gainDb = gain }
        if let cloud { setLink(cloud.statusText, cloud.healthy) }
        if let pc {
            setLink(pc.statusText, pc.healthy)
            if pc.healthy {
                if now.source != pc.partialSource { now.source = pc.partialSource }
                if now.target != pc.partialTarget { now.target = pc.partialTarget }
            }
        }
        watchMic(capture)
        // 云端：老师 3 秒没再出声，还没凑成整句的那段也交出去翻译
        cloud?.idleCheck()
        retryFailedTranslations()
        updatePiP()
        if !pcCaptioning, !now.source.isEmpty, now.source != lastVolatileSent, Date().timeIntervalSince(lastVolatileAt) >= 0.45 {
            sendVolatile(force: true)
        }
        // 老师停下来了、引擎还没定稿：把正在显示的这段先定下来（云端自己拼整句，不走这里）
        if phase == .running, !pcCaptioning, cloud == nil, let piece = soft.idle(at: Date().timeIntervalSinceReferenceDate) {
            let all = TextTools.letterCount(soft.committed)
            let before = all - TextTools.letterCount(piece)
            let heard = capture.elapsed
            let (s, e) = Self.span(volatileRange.0, volatileRange.1, from: before, to: all, of: all, heard: heard)
            volatileGen += 1
            now.source = ""
            now.target = ""
            lastVolatileSent = ""
            translator.dropVolatile()
            if !TextTools.isFiller(piece) { addLines(piece, start: s, end: e, heard: heard) }
        }
        // 每 10 秒自动存一次，App 万一被关掉也不丢字幕
        if dirty, Date().timeIntervalSince(lastSave) > 10, var s = current {
            s.duration = now.elapsed
            store.save(s)
            dirty = false
            lastSave = Date()
        }
    }

    /// 上课中（没暂停）麦克风 3 秒没送来声音：自动重新接上；接不上就每 5 秒再试，并在上课页说一声
    private func watchMic(_ capture: AudioCapture) {
        guard phase == .running,
              micDog.check(quiet: capture.quietFor, running: capture.engineRunning, at: Date().timeIntervalSinceReferenceDate)
        else { return }
        let ok = capture.restart(report: false)
        if ok, micTrouble || !micTold {
            notice = "麦克风刚才断了，已自动重新接上，录音接着录。"
            micTold = true
        } else if !ok, !micTrouble {
            notice = "麦克风被别的 App 占着（比如正在放视频、音乐或语音），正在自动重试。关掉那个声音就能接着录。"
            micTold = true
        }
        micTrouble = !ok
    }

    // MARK: 电脑识别的结果

    private func pcSource(_ i: Int, start: Double, end: Double, text: String) {
        guard current != nil else { return }
        let clean = TextTools.clean(text)
        guard !clean.isEmpty else { return }
        if let id = pcLines[i], let k = current?.lines.firstIndex(where: { $0.id == id }) {
            current?.lines[k].source = clean
            dirty = true
            return
        }
        // 电脑断开时 iPad 本机先顶上的那几句：电脑补上同一段后换成电脑的（更准）
        current?.lines.removeAll { $0.pc != true && $0.end > start - 0.8 && $0.start < end + 0.8 }
        var line = Line(start: start, end: end, source: clean)
        line.pc = true
        pcLines[i] = line.id
        let at = current?.lines.firstIndex { $0.start > start } ?? current?.lines.count ?? 0
        current?.lines.insert(line, at: at)
        dirty = true
    }

    private func pcTarget(_ i: Int, text: String) {
        guard let id = pcLines[i], let k = current?.lines.firstIndex(where: { $0.id == id }) else { return }
        current?.lines[k].target = text
        if current?.lines[k].lag == nil, let heard = capture?.elapsed, let end = current?.lines[k].end {
            current?.lines[k].lag = max(0, heard - end)
        }
        dirty = true
    }

    /// 小窗里显示：正在说的那句（没有就显示最后一句）
    private func updatePiP() {
        guard phase == .running || phase == .paused else { return }
        let last = current?.lines.last
        let target = !now.target.isEmpty ? now.target : (last?.target ?? "")
        let source = !now.source.isEmpty ? now.source : (last?.source ?? "")
        let status: String
        if phase == .paused { status = "已暂停" }
        else if let pc { status = pc.healthy ? "电脑识别 · \(TextTools.clock(now.elapsed))" : "电脑断开 · 录音照常 · \(TextTools.clock(now.elapsed))" }
        else if let cloud { status = cloud.healthy ? "云端识别 · \(TextTools.clock(now.elapsed))" : "云端重连中 · 录音照常 · \(TextTools.clock(now.elapsed))" }
        else { status = "本机识别 · \(TextTools.clock(now.elapsed))" }
        pip.show(target: target.isEmpty ? (source.isEmpty ? "在听…" : "…") : target, source: source, status: status)
    }

    /// 截图用的示例模式（见 Demo.swift）：不开麦克风，只把示例字幕摆出来
    func showDemo(_ s: ClassSession, source: String, target: String, elapsed: Double) {
        courseName = s.course
        pairLabel = LanguagePair.all[0].label
        current = s
        phase = .running
        presented = true
        usingCloud = true
        pcStatus = "云端识别中"
        pcGood = true
        now.source = source
        now.target = target
        now.elapsed = elapsed
        now.level = 0.35
        now.gainDb = 18
        pip.setUp(course: s.course)
        pip.show(target: s.lines.last?.target ?? "", source: source, status: "云端识别 · \(TextTools.clock(elapsed))", force: true)
    }

    // MARK: 上课中的操作

    func togglePause() {
        guard let capture else { return }
        if phase == .running {
            capture.paused = true
            phase = .paused
            volatileGen += 1
            now.source = ""
            now.target = ""
            // 让云端马上把暂停前最后几个字定稿（不然要等继续后才出来）
            cloud?.finalizeNow()
        } else if phase == .paused {
            // 休息时麦克风可能被别的 App 占用后停了：先确认还在录，停了就重新接上（1.4 继续后录不到声音就是这里）
            let ok = capture.ensureRunning()
            capture.paused = false
            phase = .running
            micTrouble = !ok
            if !ok {
                notice = "麦克风被别的 App 占着（比如正在放视频、音乐或语音），正在自动重试。关掉那个声音就能接着录。"
                micTold = true
            }
        }
    }

    /// 上课时记的笔记（和课后记录页的“我的笔记”是同一份）
    func setNotes(_ text: String) {
        current?.notes = text
        dirty = true
    }

    func toggleStar(_ id: UUID) {
        guard let i = current?.lines.firstIndex(where: { $0.id == id }) else { return }
        current?.lines[i].starred.toggle()
        dirty = true
    }

    func stop() async {
        guard isLive else { return }
        phase = .stopping
        ticker?.cancel()
        let cap = capture
        cap?.stop()
        let rec = recognizer.get()
        await rec?.finish()          // 最后几句定稿
        recognizer.set(nil)
        var pcGotAll: Bool? = nil
        if let pc {
            status = "正在把最后的声音传给电脑…"
            pcGotAll = await pc.finish()
            current?.pcSession = pc.session
            if let lesson = pc.lesson { current?.pcLesson = lesson }
        }
        let deadline = Date().addingTimeInterval(8)
        while inFlight > 0 && Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if var s = current {
            s.duration = cap?.elapsed ?? now.elapsed
            if let pcGotAll {
                s.pcState = pcGotAll ? "received" : "pending"
                s.pcNote = pcGotAll ? "电脑已实时收到整节课，正在精翻和整理" : "电脑没收全，录音合并好后自动传过去"
            } else if cloudMode, PCConfig.paired {
                // 云端上的课（中途换成本机识别的也算）：录音合并好后交给电脑存档、精翻、写概括；电脑没开就等下次连上
                s.pcState = "pending"
                s.captionsSent = false
                s.pcNote = "字幕已在 iPad 上翻好；录音合并后会传到电脑存档整理"
            }
            store.save(s)
            finishedID = s.id
            if s.hasAudio {
                let id = s.id
                let store = self.store
                Task {
                    await store.mergeAudio(id)
                    store.sendToPC(id)
                }
            }
        }
        await teardown()
        phase = .idle
        presented = false
    }

    private func teardown() async {
        ticker?.cancel()
        ticker = nil
        pc?.cancel()
        pc = nil
        pcLines = [:]
        pcStatus = ""
        pcGood = false
        cloud = nil
        usingCloud = false
        cloudTranslating = false
        cloudMode = false
        retryQueue = []
        pip.tearDown()
        capture?.stop()
        capture = nil
        if let rec = recognizer.get() {
            rec.onUpdate = nil
            rec.onError = nil
            recognizer.set(nil)
            await rec.finish()
        }
        current = nil
        now.source = ""
        now.target = ""
        now.level = 0
        now.elapsed = 0
        inFlight = 0
        UIApplication.shared.isIdleTimerDisabled = false
    }

    static func title(_ course: String) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 HH:mm"
        let when = df.string(from: Date())
        return course.isEmpty ? "课堂 \(when)" : "\(course) \(when)"
    }
}

/// 首页“上课前检查”：识别包、翻译包、本机 AI 是否就绪。
@MainActor
final class Readiness: ObservableObject {
    enum Item: Equatable {
        case checking
        case ready(String)
        case action(String, String)      // 说明，按钮
        case working(String)
        case unavailable(String)
    }

    @Published var speech: Item = .checking
    @Published var translation: Item = .checking
    @Published var ai: Item = .checking
    private var downloading = false

    var translationNeedsDownload: Bool {
        if case .action = translation { return true }
        return false
    }

    func refresh(_ pair: LanguagePair, translator: TranslationService) async {
        if let why = AIService.unavailableReason {
            ai = .unavailable(why)
        } else {
            ai = .ready("课后概括、解释句子、问 AI 可用（\(AIService.engineLabel)）")
        }
        if !downloading { speech = await Self.speechState(pair) }
        translation = await Self.translationState(pair, translator)
    }

    static func speechState(_ pair: LanguagePair) async -> Item {
        let locale = Locale(identifier: pair.source)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !Prefs.bool(Prefs.legacyEngine, default: false) {
            if let resolved = await AnalyzerRecognizer.resolve(locale) {
                if await AnalyzerRecognizer.isInstalled(resolved) { return .ready("新版离线识别已就绪") }
                return .action("新版离线识别要先下载一次（需 Wi-Fi）", "下载")
            }
        }
        #endif
        guard let r = SFSpeechRecognizer(locale: locale) else { return .unavailable("这台 iPad 不支持识别这种语言") }
        return r.supportsOnDeviceRecognition ? .ready("旧版离线识别可用") : .ready("旧版识别可用（需要联网）")
    }

    static func translationState(_ pair: LanguagePair, _ t: TranslationService) async -> Item {
        if let p = t.pair, p.source == pair.source, p.target == pair.target {
            switch t.state {
            case .preparing: return .working("正在准备翻译…第一次会弹出下载提示")
            case .failed(let m): return .action(m, "重试")
            default: break
            }
        }
        switch await TranslationService.availability(source: pair.source, target: pair.target) {
        case .installed: return .ready("离线翻译已就绪")
        case .supported: return .action("离线翻译语言包要先下载一次（需 Wi-Fi）", "下载")
        case .unsupported: return .unavailable("系统翻译不支持这对语言")
        @unknown default: return .unavailable("系统翻译暂时不可用")
        }
    }

    func downloadSpeech(_ pair: LanguagePair) async {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            downloading = true
            speech = .working("正在下载 0%")
            do {
                try await AnalyzerRecognizer.download(Locale(identifier: pair.source)) { [weak self] p in
                    self?.speech = .working("正在下载 \(Int(p * 100))%")
                }
                speech = .ready("新版离线识别已就绪")
            } catch {
                speech = .action(error.localizedDescription, "重试")
            }
            downloading = false
        }
        #endif
    }

    func downloadTranslation(_ pair: LanguagePair, translator: TranslationService) {
        translation = .working("正在准备翻译…请在弹出的窗口里点“下载”")
        if let p = translator.pair, p.source == pair.source, p.target == pair.target {
            translator.retry()
        } else {
            translator.configure(source: pair.source, target: pair.target)
        }
    }
}
