import Foundation

// 纯文本工具：只依赖 Foundation，可以在任何平台上单独测试（见仓库根目录的 Package.swift）。

public struct Term: Equatable {
    public var source: String
    public var target: String
    public init(source: String, target: String) { self.source = source; self.target = target }
}

public enum TextTools {

    /// "수요=需求" 一行一个；也接受 → -> 和制表符，分号也能分行。
    public static func parseTerms(_ text: String) -> [Term] {
        var out: [Term] = []
        let rows = text.components(separatedBy: CharacterSet(charactersIn: "\n;；"))
        for raw in rows {
            var row = raw.trimmingCharacters(in: .whitespaces)
            if row.isEmpty { continue }
            row = row.replacingOccurrences(of: "->", with: "=").replacingOccurrences(of: "→", with: "=").replacingOccurrences(of: "\t", with: "=")
            let parts = row.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = parts.first, !first.isEmpty else { continue }
            out.append(Term(source: first, target: parts.count > 1 ? parts[1] : ""))
        }
        return out
    }

    /// 翻译前把术语原文换成指定译名（长的先换），系统翻译会原样保留这些中文词。
    public static func applyGlossary(_ text: String, terms: [Term]) -> String {
        var result = text
        let usable = terms.filter { !$0.source.isEmpty && !$0.target.isEmpty }.sorted { $0.source.count > $1.source.count }
        for t in usable {
            result = result.replacingOccurrences(of: t.source, with: t.target, options: [.caseInsensitive])
        }
        return result
    }

    /// 识别结果里最多保留两次连着的重复（“네 네 네 네” → “네 네”）。
    public static func collapseRepeats(_ text: String) -> String {
        let words = text.split(whereSeparator: { $0 == " " }).map(String.init)
        guard words.count > 2 else { return text }
        var out: [String] = []
        var i = 0
        while i < words.count {
            var matched = false
            for n in 1...3 where i + n * 3 <= words.count {
                let unit = Array(words[i..<(i + n)])
                var reps = 1
                while i + (reps + 1) * n <= words.count && Array(words[(i + reps * n)..<(i + (reps + 1) * n)]) == unit { reps += 1 }
                if reps >= 3 {
                    out += unit; out += unit
                    i += reps * n
                    matched = true
                    break
                }
            }
            if !matched { out.append(words[i]); i += 1 }
        }
        return out.joined(separator: " ")
    }

    private static let fillers: Set<String> = ["음", "어", "그", "아", "에", "네", "예", "음음", "어어", "uh", "um"]

    /// 只有语气词、标点，或者空白：不值得单独成一句。
    public static func isFiller(_ text: String) -> Bool {
        let compact = text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
        if compact.isEmpty { return true }
        return fillers.contains(compact.lowercased())
    }

    public static func clean(_ text: String) -> String {
        let spaced = text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "  ", with: " ")
        return collapseRepeats(spaced.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static let enders: Set<Character> = [".", "?", "!", "。", "？", "！", "…"]

    /// 一次定稿的话可能有好几句：按句号切开，太短的并到后一句，方便一句一句看。
    public static func splitSentences(_ text: String, minLength: Int = 8) -> [String] {
        var pieces: [String] = []
        var current = ""
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            current.append(ch)
            let nextIsSpaceOrEnd = i + 1 >= chars.count || chars[i + 1] == " "
            if enders.contains(ch) && nextIsSpaceOrEnd {
                let piece = current.trimmingCharacters(in: .whitespaces)
                if !piece.isEmpty { pieces.append(piece) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { pieces.append(rest) }
        var merged: [String] = []
        var carry = ""
        for p in pieces {
            let joined = carry.isEmpty ? p : carry + " " + p
            if letterCount(joined) < minLength { carry = joined } else { merged.append(joined); carry = "" }
        }
        if !carry.isEmpty {
            if let last = merged.popLast() { merged.append(last + " " + carry) } else { merged.append(carry) }
        }
        return merged
    }

    public static func letterCount(_ text: String) -> Int {
        text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
    }

    /// 临时结果里，已经稳定的开头部分不必重复翻译：只在新增了足够多字的时候才再翻。
    public static func worthRetranslating(old: String, new: String, minNewLetters: Int = 3) -> Bool {
        if new == old { return false }
        if !new.hasPrefix(old) { return true }
        return letterCount(String(new.dropFirst(old.count))) >= minNewLetters
    }

    // MARK: 老师一直讲不停时，自己先按句子切

    private static func isLetter(_ ch: Character) -> Bool {
        ch.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    private static let koreanEnds: [String] = ["다", "요", "죠", "까"]
    /// 以 다/요 结尾、但不是句尾的常见词：名词（수요 需求、필요、중요、주요、개요…）和助词（…보다 比、…마다 每）
    private static let notKoreanEnds: [String] = ["수요", "필요", "중요", "주요", "개요", "소요", "강요", "바다", "보다", "마다"]

    /// 这个词是不是韩语的一句话结尾：…다 / …요 / …죠 / …까。
    /// “…니까”（보니까、하니까、그러니까 = 因为…所以）多半是半句话，不算；
    /// 只有 합니까、입니까 这种（“니”前面的字带 ㅂ 收音）是敬语问句，算。
    public static func endsKoreanSentence(_ word: String) -> Bool {
        guard word.count >= 2, koreanEnds.contains(where: { word.hasSuffix($0) }) else { return false }
        if notKoreanEnds.contains(where: { word.hasSuffix($0) }) { return false }
        if word.hasSuffix("니까") {
            let chars = Array(word)
            guard chars.count >= 3, let v = chars[chars.count - 3].unicodeScalars.first?.value,
                  (0xAC00...0xD7A3).contains(v) else { return false }
            return (v - 0xAC00) % 28 == 17      // 收音是 ㅂ
        }
        return true
    }

    /// 这段话看起来已经说完一句了：以句号问号结尾，或者最后一个词是韩语句尾。
    public static func looksComplete(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let last = t.last else { return false }
        if enders.contains(last) { return true }
        let word = t.split(separator: " ").last.map(String.init) ?? t
        return endsKoreanSentence(word)
    }

    /// 一段还在说的话里，最后一个“这句话说完了”的位置（第几个字符之后）。前面那段至少 minLetters 个字。
    /// 看句号问号，也看韩语句尾（…다 / …요 / …죠 / …까 后面已经接着说下一个词）。
    /// limit：只在前 limit 个字符里找（后面的字用来判断句尾那个词是不是已经说完了）。
    public static func lastSentenceEnd(_ text: String, minLetters: Int = 10, limit: Int? = nil) -> Int? {
        let chars = Array(text)
        let limit = limit ?? chars.count
        var best: Int?
        var letters = 0
        var wordStart = 0
        for (i, ch) in chars.enumerated() {
            if isLetter(ch) { letters += 1 }
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            var boundary = false
            if enders.contains(ch) {
                // “3.5” 这种数字里的点不算；后面是空格、结尾或中日韩文字才算
                if let n = next { boundary = n == " " || (!n.isASCII && isLetter(n)) } else { boundary = true }
            } else if next == " ", i - wordStart >= 1 {
                boundary = endsKoreanSentence(String(chars[wordStart...i]))
            }
            if boundary && letters >= minLetters && i + 1 <= limit { best = i + 1 }
            if ch == " " { wordStart = i + 1 }
        }
        return best
    }

    /// 实在找不到句尾时，在最后一个空格处切（前面至少 minLetters 个字）。
    public static func lastWordBreak(_ text: String, minLetters: Int) -> Int? {
        let chars = Array(text)
        var best: Int?
        var letters = 0
        for (i, ch) in chars.enumerated() {
            if isLetter(ch) { letters += 1 }
            if ch == " " && letters >= minLetters { best = i }
        }
        return best
    }

    public static func commonPrefix(_ a: String, _ b: String) -> String {
        var out = ""
        for (x, y) in zip(a, b) {
            guard x == y else { break }
            out.append(x)
        }
        return out
    }

    /// 去掉开头已经处理过的那部分（按字数对齐，不怕标点和空格变了），返回剩下的。
    public static func dropAligned(_ text: String, prefix: String) -> String {
        if prefix.isEmpty { return text }
        let need = letterCount(prefix)
        let chars = Array(text)
        var seen = 0
        var i = 0
        while i < chars.count && seen < need {
            if isLetter(chars[i]) { seen += 1 }
            i += 1
        }
        // 切在一个词中间时，丢掉这个词剩下的半截（宁可少半个词，也不重复）
        if i > 0 && i < chars.count && isLetter(chars[i - 1]) && isLetter(chars[i]) {
            while i < chars.count && chars[i] != " " { i += 1 }
        }
        while i < chars.count && !isLetter(chars[i]) { i += 1 }
        return String(chars[i...])
    }

    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }

    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    /// 把一节课的字幕切成本机 AI 一次读得完的几段（按字数）。
    public static func chunks(_ lines: [String], maxChars: Int) -> [String] {
        var out: [String] = []
        var cur = ""
        for l in lines {
            if !cur.isEmpty && cur.count + l.count + 1 > maxChars { out.append(cur); cur = "" }
            cur += (cur.isEmpty ? "" : "\n") + l
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}

/// 云端识别（Deepgram）老师一停顿（0.4 秒）就交一小块定稿，常常是半句话；1.4 直接把小块当一句，
/// 字幕就会从一句话的中间断开。这里把小块拼起来，按完整的句子交出去：
/// - 看到句号问号、韩语句尾（…다 / …요 / …죠 / …까，后面又接着说了），就在那里切；
/// - 老师停顿时，手上这段如果已经像一句说完的话，也交出去；
/// - 老师 idleSeconds 秒没再出声，手上的全部交出去（不让一句话一直挂着）；
/// - 一直讲到 maxLetters 个字还没句尾，就在一个空格处切（每段至少一半）。
/// 时间按字数比例分给切出来的每一段。
public struct SentenceJoiner {
    public struct Piece: Equatable {
        public let text: String
        public let start: Double?
        public let end: Double?
    }

    /// 已经听写好、还没凑成整句的部分（上课页灰字显示）
    public private(set) var pending = ""
    public private(set) var start: Double?
    public private(set) var end: Double?
    private var lastHeard: Double = 0
    public var maxLetters: Int
    public var idleSeconds: Double
    public var minLetters: Int

    public init(maxLetters: Int = 140, idleSeconds: Double = 3.0, minLetters: Int = 8) {
        self.maxLetters = maxLetters
        self.idleSeconds = idleSeconds
        self.minLetters = minLetters
    }

    /// 引擎的临时结果里有字：老师还在说，不算停下来
    public mutating func heard(at now: Double) { lastHeard = now }

    /// 收到一小块定稿（pause = 引擎说老师停顿了）。返回凑成的整句（可能没有，也可能好几段）。
    public mutating func add(_ chunk: String, start s: Double?, end e: Double?, pause: Bool, at now: Double) -> [Piece] {
        let c = chunk.trimmingCharacters(in: .whitespaces)
        var out: [Piece] = []
        if !c.isEmpty {
            if pending.isEmpty { start = s }
            end = e ?? end
            pending = pending.isEmpty ? c : pending + " " + c
            lastHeard = now
        }
        if let cut = TextTools.lastSentenceEnd(pending, minLetters: minLetters) { out += take(cut) }
        if pause, !pending.isEmpty, TextTools.looksComplete(pending) { out += take(pending.count) }
        if TextTools.letterCount(pending) > maxLetters {
            out += take(TextTools.lastWordBreak(pending, minLetters: maxLetters / 2) ?? pending.count)
        }
        return out
    }

    /// 定时调用：老师 idleSeconds 秒没再出声，手上的话全部交出去
    public mutating func idle(at now: Double) -> [Piece] {
        guard !pending.isEmpty, now - lastHeard >= idleSeconds else { return [] }
        return take(pending.count)
    }

    /// 下课：全部交出去
    public mutating func flush() -> [Piece] {
        pending.isEmpty ? [] : take(pending.count)
    }

    private mutating func take(_ n: Int) -> [Piece] {
        let chars = Array(pending)
        let piece = String(chars.prefix(n)).trimmingCharacters(in: .whitespaces)
        let rest = String(chars.dropFirst(n)).trimmingCharacters(in: .whitespaces)
        var cut: Double?
        if let s = start, let e = end {
            let total = max(1, TextTools.letterCount(pending))
            cut = s + (e - s) * Double(TextTools.letterCount(piece)) / Double(total)
        }
        let out = Piece(text: piece, start: start, end: rest.isEmpty ? end : cut)
        pending = rest
        if rest.isEmpty { start = nil; end = nil } else { start = cut }
        return TextTools.letterCount(piece) > 0 ? [out] : []
    }
}

/// 识别引擎有时要等老师停很久才“定稿”。这里看“正在说”的文字：开头那部分已经 1 秒没变、
/// 而且到了句尾，就先把它当成一句定下来去翻译，不用干等。引擎真正定稿时，再把已经切走的部分去掉。
public struct SoftCommitter {
    public private(set) var committed = ""
    private var history: [(at: Double, text: String)] = []
    private var lastRest = ""
    private var lastChange: Double = 0
    public var stableFor: Double
    public var pauseFor: Double
    /// 停下来时手上还是半句话（没有句号、不是韩语句尾）：多等一会儿，老师常常想一下接着说
    public var halfPauseFor: Double

    public init(stableFor: Double = 1.0, pauseFor: Double = 1.3, halfPauseFor: Double = 3.0) {
        self.stableFor = stableFor
        self.pauseFor = pauseFor
        self.halfPauseFor = halfPauseFor
    }

    /// 收到一版临时结果（t 是秒）。返回这次要先定下来的一句（可能没有）和剩下还在说的部分。
    public mutating func volatile(_ text: String, at t: Double) -> (commit: String?, rest: String) {
        var rest = TextTools.dropAligned(text, prefix: committed)
        if rest != lastRest { lastChange = t }
        lastRest = rest
        history.append((t, rest))
        history.removeAll { t - $0.at > 5 }
        guard let old = history.last(where: { t - $0.at >= stableFor }) else { return (nil, rest) }
        let stable = TextTools.commonPrefix(rest, old.text).count
        var cut = TextTools.lastSentenceEnd(rest, minLetters: 10, limit: stable)
        if cut == nil && TextTools.letterCount(rest) >= 70 { cut = TextTools.lastWordBreak(String(rest.prefix(stable)), minLetters: 40) }
        guard let n = cut else { return (nil, rest) }
        let piece = String(rest.prefix(n)).trimmingCharacters(in: .whitespaces)
        guard TextTools.letterCount(piece) > 0 else { return (nil, rest) }
        committed = committed.isEmpty ? piece : committed + " " + piece
        rest = TextTools.dropAligned(rest, prefix: piece)
        lastRest = rest
        history = history.map { (at: $0.at, text: TextTools.dropAligned($0.text, prefix: piece)) }
        return (piece, rest)
    }

    /// 定时调用：老师停下来超过 pauseFor 秒（还是半句话就等 halfPauseFor 秒），引擎却还没定稿，
    /// 就把还在显示的那段整个定下来。
    public mutating func idle(at t: Double) -> String? {
        let wait = TextTools.looksComplete(lastRest) ? pauseFor : halfPauseFor
        guard TextTools.letterCount(lastRest) >= 2, t - lastChange >= wait else { return nil }
        let piece = lastRest
        committed = committed.isEmpty ? piece : committed + " " + piece
        lastRest = ""
        history = []
        return piece
    }

    /// 收到定稿：去掉已经先切走的部分，返回剩下的，然后从头开始。
    public mutating func final(_ text: String) -> String {
        let rest = TextTools.dropAligned(text, prefix: committed)
        committed = ""
        history = []
        lastRest = ""
        return rest
    }
}
