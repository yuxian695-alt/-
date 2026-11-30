import SwiftUI
import UIKit

/// 电脑上的一节课：双语字幕（韩语小字在上、中文粗体在下）、重点、概括、思维导图、课堂记录、问 AI、笔记。
/// 整页铺这门课的颜色。电脑没开时显示上次存在 iPad 上的那份。
struct RemoteDetailView: View {
    let id: Int
    @State var tab: RemoteTab
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var store: Store
    @StateObject private var player = Player()
    @AppStorage(Prefs.fontSize) private var fontSize = 26.0
    @State private var detail: RemoteLessonDetail?
    @State private var loading = true
    @State private var problem: String?
    @State private var jump: Int?
    @State private var query = ""
    @State private var isWide = false

    init(id: Int, tab: RemoteTab) {
        self.id = id
        _tab = State(initialValue: tab)
    }

    private var lesson: RemoteLesson? { library.lessons.first { $0.id == id } }
    private var courseName: String { detail?.lookName ?? lesson?.lookName ?? "" }
    private var local: ClassSession? { lesson.flatMap { store.local(forLesson: $0) } }

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width >= 900
            VStack(alignment: .leading, spacing: 14) {
                header
                if let problem, detail == nil {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "wifi.slash").font(.largeTitle)
                        Text(problem).multilineTextAlignment(.center)
                        Button("再试一次") { Task { await load() } }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    Spacer()
                } else if detail == nil {
                    Spacer()
                    ProgressView("正在从电脑读这节课…").tint(.white).foregroundStyle(.white).frame(maxWidth: .infinity)
                    Spacer()
                } else if wide {
                    HStack(alignment: .top, spacing: 16) {
                        captions.frame(maxWidth: .infinity)
                        VStack(spacing: 10) {
                            tabs(RemoteTab.allCases.filter { $0 != .captions })
                            side.frame(maxHeight: .infinity, alignment: .top)
                        }
                        .frame(width: min(420, g.size.width * 0.36))
                    }
                } else {
                    tabs(RemoteTab.allCases)
                    if tab == .captions { captions } else { side }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .onAppear {
                isWide = wide
                if wide && tab == .captions { tab = .points }
            }
            .onChange(of: wide) { _, w in
                isWide = w
                if w && tab == .captions { tab = .points }
            }
        }
        .background(RoomBackground(course: courseName))
        .environment(\.colorScheme, .dark)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if library.syncing || loading { ProgressView().tint(.white) }
                if let s = local {
                    NavigationLink(value: Route.local(s.id)) {
                        Label("iPad 上的记录", systemImage: "ipad")
                    }
                }
            }
        }
        .task { await load() }
        .task(id: local?.id) {
            if let s = local, s.hasAudio { player.load(store.audioFiles(s.id)) }
        }
        .onDisappear { player.stop() }
    }

    private func load() async {
        problem = nil
        loading = true
        defer { loading = false }
        if detail == nil { detail = library.cachedDetail(id) }
        do {
            detail = try await library.fetchDetail(id)
        } catch {
            if detail == nil { problem = "电脑没开，这节课还没在 iPad 上存过。\n回家开着电脑再点开就有了。" }
        }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            CourseCover(name: courseName, size: 72)
                .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(detail?.courseName ?? lesson?.courseName ?? "").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                Text(detail?.title ?? lesson?.title ?? "").font(.system(size: 26, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                Text(meta).font(.footnote).foregroundStyle(.white.opacity(0.7))
            }
            Spacer()
            if !player.isEmpty { playerControls }
        }
        .padding(.top, 4)
    }

    private var meta: String {
        var parts: [String] = []
        if let d = detail?.date ?? lesson?.date {
            let df = DateFormatter(); df.locale = Locale(identifier: "zh_CN"); df.dateFormat = "yyyy年M月d日 EEE HH:mm"
            parts.append(df.string(from: d))
        }
        let dur = detail?.duration ?? lesson?.duration ?? 0
        if dur > 0 { parts.append("时长 " + TextTools.clock(dur)) }
        if let d = detail { parts.append("字幕 \(d.captions.count) 句") }
        if let st = detail?.summaryStatus ?? lesson?.summaryStatus, !st.isEmpty { parts.append("概括：" + st) }
        if case .offline = library.link { parts.append("电脑没开，这是上次同步的") }
        return parts.joined(separator: " · ")
    }

    private var playerControls: some View {
        HStack(spacing: 10) {
            Button { player.toggle() } label: {
                Image(systemName: player.playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 36))
            }
            Text("\(TextTools.clock(player.position)) / \(TextTools.clock(player.duration))")
                .font(.callout.monospacedDigit()).foregroundStyle(.white)
            Menu {
                ForEach([Float(0.75), 1, 1.25, 1.5], id: \.self) { r in
                    Button(String(format: "%g×", r)) { player.rate = r }
                }
            } label: {
                Text(String(format: "%g×", player.rate)).font(.callout.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.white.opacity(0.18), in: Capsule())
            }
        }
        .foregroundStyle(.white)
        .roomGlass(18, padding: 8)
    }

    private func tabs(_ list: [RemoteTab]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(list, id: \.self) { t in
                    Button { withAnimation(.snappy) { tab = t } } label: {
                        Text(t.rawValue)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(tab == t ? .black : .white)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(tab == t ? Color.white : Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 双语字幕

    private var shownCaptions: [RemoteCaption] {
        let all = detail?.captions ?? []
        guard !query.isEmpty else { return all }
        return all.filter { $0.ko.localizedCaseInsensitiveContains(query) || $0.zh.localizedCaseInsensitiveContains(query) }
    }

    private var playingIndex: Int? {
        guard player.playing, let caps = detail?.captions else { return nil }
        let t = player.position + 0.3
        return caps.last { $0.start <= t }?.i
    }

    private var captions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
                TextField("搜索字幕（韩语或中文）", text: $query).foregroundStyle(.white)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.foregroundStyle(.white.opacity(0.6)) }
            }
            .padding(10)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        let list = shownCaptions
                        if list.isEmpty {
                            Text(query.isEmpty ? "电脑上这节课还没有字幕（可能还在转写）。" : "没有找到“\(query)”。")
                                .foregroundStyle(.white.opacity(0.75)).padding(.top, 20)
                        }
                        ForEach(list) { c in
                            CaptionRow(caption: c, fontSize: fontSize * 0.78, current: c.i == playingIndex || c.i == jump,
                                       canPlay: !player.isEmpty) {
                                player.play(from: max(0, c.start - 0.5))
                            }
                            .id(c.i)
                        }
                    }
                    .padding(16)
                }
                .onChange(of: jump) { _, j in
                    if let j { withAnimation { proxy.scrollTo(j, anchor: .center) } }
                }
                .onChange(of: playingIndex) { _, i in
                    if let i { withAnimation { proxy.scrollTo(i, anchor: .center) } }
                }
            }
            .roomGlass(18, padding: 0)
        }
    }

    /// 从“重点”“思维导图”点时间：跳到那一句（有录音就从那里放）
    private func go(_ at: Double) {
        guard let caps = detail?.captions, let c = caps.last(where: { $0.start <= at + 0.5 }) ?? caps.first else { return }
        query = ""
        jump = c.i
        if !player.isEmpty { player.play(from: max(0, c.start - 0.5)) }
        if tab != .captions && !isWide { tab = .captions }
    }

    // MARK: 右侧（窄屏是下面的标签页）

    @ViewBuilder private var side: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                switch tab {
                case .captions, .points: pointsView
                case .summary: textBlock(detail?.summary ?? "", empty: "电脑还没给这节课写概括。")
                case .mindmap: mindmapView
                case .record: textBlock(detail?.record ?? "", empty: "电脑还没整理这节课的课堂记录。")
                case .ai: AskAIView(detail: detail)
                case .notes: NotesView(id: id)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .roomGlass(18)
        }
    }

    @ViewBuilder private var pointsView: some View {
        if let topic = detail?.topic, !topic.isEmpty {
            Text(topic).font(.title3.weight(.bold)).foregroundStyle(.white)
        }
        let pts = detail?.points ?? []
        if pts.isEmpty {
            let fallback = detail?.headlinePoints ?? []
            if fallback.isEmpty {
                Text("电脑还没整理这节课的重点。").foregroundStyle(.white.opacity(0.75))
            } else {
                ForEach(fallback, id: \.self) { p in bullet(p, at: nil) }
            }
        } else {
            ForEach(pts) { p in bullet(p.text, at: p.at) }
        }
        let kw = detail?.keywords ?? []
        if !kw.isEmpty {
            Text("关键词").font(.headline).foregroundStyle(.white).padding(.top, 6)
            WrapChips(items: kw)
        }
    }

    private func bullet(_ text: String, at: Double?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let at {
                Button(TextTools.clock(at)) { go(at) }
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Look.yellow, in: Capsule())
                    .buttonStyle(.plain)
            } else {
                Circle().fill(Look.yellow).frame(width: 7, height: 7)
            }
            Text(text).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func textBlock(_ text: String, empty: String) -> some View {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(empty).foregroundStyle(.white.opacity(0.75))
        } else {
            MarkdownText(text: text)
        }
    }

    @ViewBuilder private var mindmapView: some View {
        let groups = detail?.groups ?? []
        if groups.isEmpty {
            Text("电脑还没画这节课的思维导图。").foregroundStyle(.white.opacity(0.75))
        } else {
            Text(detail?.mindmap?["title"]?.text ?? detail?.topic ?? detail?.title ?? "")
                .font(.title3.weight(.bold)).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(CourseArt(courseName).c2, in: Capsule())
            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                HStack(alignment: .top, spacing: 0) {
                    Rectangle().fill(.white.opacity(0.35)).frame(width: 2).padding(.leading, 18)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(g.name).font(.headline).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        ForEach(g.points) { p in bullet(p.text, at: p.at).padding(.leading, 8) }
                    }
                    .padding(.leading, 12)
                    .padding(.vertical, 6)
                }
            }
        }
    }
}

/// 一句双语字幕：韩语小字在上、中文粗体在下；正在播的那句左边有黄色竖条、字更大
struct CaptionRow: View {
    let caption: RemoteCaption
    let fontSize: Double
    let current: Bool
    let canPlay: Bool
    let play: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if canPlay {
                    Button(TextTools.clock(caption.start), action: play).buttonStyle(.plain)
                        .foregroundStyle(.white)
                } else {
                    Text(TextTools.clock(caption.start)).foregroundStyle(.white.opacity(0.55))
                }
            }
            .font(.caption.monospacedDigit().weight(.semibold))
            .frame(width: 52, alignment: .leading)
            .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                if !caption.ko.isEmpty {
                    Text(caption.ko)
                        .font(.system(size: max(13, fontSize * (current ? 0.7 : 0.6))))
                        .foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(caption.zh.isEmpty ? "（还没翻译）" : caption.zh)
                    .font(.system(size: current ? fontSize * 1.12 : fontSize, weight: .bold))
                    .foregroundStyle(caption.zh.isEmpty ? .white.opacity(0.5) : .white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .textSelection(.enabled)
        }
        .padding(.leading, current ? 12 : 0)
        .overlay(alignment: .leading) {
            if current { RoundedRectangle(cornerRadius: 2).fill(Look.yellow).frame(width: 4) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: current)
    }
}

struct WrapChips: View {
    let items: [String]
    var body: some View {
        // 简单的换行排列
        let rows = stride(from: 0, to: items.count, by: 3).map { Array(items[$0..<min($0 + 3, items.count)]) }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    ForEach(row, id: \.self) { t in
                        Text(t).font(.callout.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.white.opacity(0.16), in: Capsule())
                    }
                }
            }
        }
    }
}

/// 问 AI：用 iPad 本机的 Apple 智能，根据这节课的概括和字幕回答
private struct AskAIView: View {
    let detail: RemoteLessonDetail?
    @State private var question = ""
    @State private var answers: [(q: String, a: String)] = []
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("问 AI").font(.headline).foregroundStyle(.white)
            if let why = LocalAI.unavailableReason {
                Text(why + " 问 AI 用的是 iPad 本机的 Apple 智能，不联网、不花钱。").foregroundStyle(.white.opacity(0.75))
            } else {
                HStack {
                    TextField("例如：这节课考试会考什么？", text: $question, axis: .vertical)
                        .foregroundStyle(.white)
                        .padding(10)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Button { Task { await ask() } } label: {
                        if working { ProgressView().tint(.black) } else { Image(systemName: "arrow.up").font(.headline) }
                    }
                    .frame(width: 40, height: 40)
                    .background(Color.white, in: Circle())
                    .foregroundStyle(.black)
                    .disabled(working || question.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(Array(answers.enumerated().reversed()), id: \.offset) { _, qa in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(qa.q).font(.callout.weight(.semibold)).foregroundStyle(Look.yellow)
                        Text(qa.a).foregroundStyle(.white).textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func ask() async {
        let q = question.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let d = detail else { return }
        working = true
        defer { working = false }
        let lines = d.captions.map { $0.zh.isEmpty ? $0.ko : $0.zh }
        do {
            let a = try await LocalAI.answer(q, summary: d.summary, lines: lines)
            answers.append((q, a))
            question = ""
        } catch {
            answers.append((q, error.localizedDescription))
        }
    }
}

/// 我的笔记（只存在 iPad 上）
private struct NotesView: View {
    let id: Int
    @EnvironmentObject var library: LibraryStore
    @State private var text = ""
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("我的笔记").font(.headline).foregroundStyle(.white)
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .foregroundStyle(.white)
                .frame(minHeight: 220)
                .padding(8)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("笔记只存在这台 iPad 上。").font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .onAppear { if !loaded { text = library.notes(id); loaded = true } }
        .onChange(of: text) { _, v in if loaded { library.setNotes(id, v) } }
    }
}
