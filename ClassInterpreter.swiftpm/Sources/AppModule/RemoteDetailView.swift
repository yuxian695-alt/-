import SwiftUI
import UIKit

/// 电脑上的一节课（1.4 重新设计）：和 iPad 上的课同一套样子——大封面页头、双语字幕、底部浮着的播放器。
/// 横屏：左边字幕、右边“要点 / 概括 / 导图 / 记录 / 问 AI / 笔记”；竖屏：上面一排切换。
/// 上课时在 iPad 上点的星标也会标在这里的字幕上和进度条上。电脑没开时显示上次存在 iPad 上的那份。
struct RemoteDetailView: View {
    let id: Int
    @State var tab: RemoteTab
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var store: Store
    @StateObject private var player = Player()
    @AppStorage(Prefs.fontSize) private var fontSize = 30.0
    @AppStorage(Prefs.showSource) private var showSource = true
    @State private var detail: RemoteLessonDetail?
    @State private var loading = true
    @State private var problem: String?
    @State private var jump: Int?
    @State private var flash: Int?
    @State private var follow = true
    @State private var query = ""
    @State private var side: RemoteTab

    init(id: Int, tab: RemoteTab) {
        self.id = id
        _tab = State(initialValue: tab)
        _side = State(initialValue: tab == .captions ? .points : tab)
    }

    private var lesson: RemoteLesson? { library.lessons.first { $0.id == id } }
    private var courseName: String { detail?.lookName ?? lesson?.lookName ?? "" }
    private var local: ClassSession? { lesson.flatMap { store.local(forLesson: $0) } }
    /// 上课时在 iPad 上点过星标的时间
    private var starTimes: [Double] { (local?.lines ?? []).filter(\.starred).map(\.start) }

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width >= 1000
            Group {
                if let problem, detail == nil {
                    failed(problem)
                } else if detail == nil {
                    ProgressView("正在从电脑读这节课…")
                        .tint(.white)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if wide {
                    wideLayout
                } else {
                    narrowLayout
                }
            }
        }
        .background(RoomBackground(course: courseName))
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .searchable(text: $query, prompt: "搜索字幕（韩语或中文）")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if library.syncing || loading { ProgressView().tint(.white) }
                if let s = local {
                    NavigationLink(value: Route.local(s.id)) {
                        Label("iPad 上的记录", systemImage: "ipad")
                            .labelStyle(.titleAndIcon)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !player.isEmpty { MiniPlayer(player: player, marks: marks) }
        }
        .task { await load() }
        .task(id: local?.id) { loadAudio() }
        .onChange(of: query) { _, q in
            if !q.isEmpty { tab = .captions }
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

    private func loadAudio() {
        if Demo.screen != nil, let d = detail ?? library.cachedDetail(id) {
            player.showDemo(duration: d.duration, position: (d.captions.dropFirst(6).first?.start ?? 0) + 0.5)
            return
        }
        if let s = local, s.hasAudio { player.load(store.audioFiles(s.id)) }
    }

    private func failed(_ text: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "wifi.slash").font(.system(size: 40, weight: .semibold))
            Text(text).multilineTextAlignment(.center)
            Button("再试一次") { Task { await load() } }
                .buttonStyle(SolidCapsule(fill: .white, foreground: .black))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 排版

    private var wideLayout: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            HStack(alignment: .top, spacing: 28) {
                ScrollViewReader { proxy in
                    ScrollView {
                        captionRows
                            .padding(.bottom, 24)
                    }
                    .scrollIndicators(.hidden)
                    .modifier(FollowPlayback(playing: playingIndex, jump: $jump, follow: $follow, proxy: proxy))
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 16) {
                    PillPicker(items: RemoteTab.allCases.filter { $0 != .captions }, selection: $side, dark: true) { $0.rawValue }
                    ScrollView {
                        sideContent(side)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.bottom, 24)
                    }
                    .scrollIndicators(.hidden)
                }
                .frame(width: 400)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 6)
    }

    private var narrowLayout: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    ScrollView(.horizontal, showsIndicators: false) {
                        PillPicker(items: RemoteTab.allCases, selection: $tab, dark: true) { $0.rawValue }
                    }
                    if tab == .captions {
                        captionRows
                    } else {
                        sideContent(tab)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .modifier(FollowPlayback(playing: tab == .captions ? playingIndex : nil, jump: $jump, follow: $follow, proxy: proxy))
        }
    }

    private var header: some View {
        let title = detail?.title ?? lesson?.title ?? ""
        return LessonHeader(course: courseName, eyebrow: detail?.courseName ?? lesson?.courseName ?? "",
                            title: title.isEmpty ? "课堂记录" : title, meta: meta, coverSize: 124) {
            if !player.isEmpty {
                Button { follow = true; player.toggle() } label: {
                    Label(player.playing ? "暂停" : "播放", systemImage: player.playing ? "pause.fill" : "play.fill")
                }
                .buttonStyle(SolidCapsule(fill: .white, foreground: .black))
            }
            Button {
                withAnimation(.snappy(duration: 0.25)) { side = .ai; tab = .ai }
            } label: {
                Label("问 AI", systemImage: "sparkles")
            }
            .buttonStyle(SolidCapsule(fill: Color.white.opacity(0.18), foreground: .white))
        }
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

    // MARK: 双语字幕

    private var shownCaptions: [RemoteCaption] {
        let all = detail?.captions ?? []
        guard !query.isEmpty else { return all }
        return all.filter { $0.ko.localizedCaseInsensitiveContains(query) || $0.zh.localizedCaseInsensitiveContains(query) }
    }

    private var playingIndex: Int? {
        guard !player.isEmpty, player.playing || player.position > 0, let caps = detail?.captions else { return nil }
        let t = player.position + 0.3
        return caps.last { $0.start <= t }?.i
    }

    @ViewBuilder private var captionRows: some View {
        let list = shownCaptions
        let current = playingIndex ?? flash
        let stars = starTimes
        LazyVStack(alignment: .leading, spacing: 2) {
            if list.isEmpty {
                Text(query.isEmpty ? "电脑上这节课还没有字幕（可能还在转写）。" : "没有找到“\(query)”。")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.top, 20)
            }
            ForEach(list) { c in
                TranscriptRow(time: c.start, source: c.ko, target: c.zh,
                              starred: stars.contains { $0 >= c.start - 1 && $0 <= c.end + 1 },
                              current: c.i == current, fontSize: fontSize * 0.8, showSource: showSource,
                              canPlay: !player.isEmpty) { play(c) }
                    .id(c.i)
                    .contentShape(Rectangle())
                    .onTapGesture { play(c) }
                    .contextMenu {
                        Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = "\(c.zh)\n\(c.ko)" }
                        if !player.isEmpty {
                            Button("从这句开始听", systemImage: "play") { play(c) }
                        }
                    }
            }
        }
    }

    private func play(_ c: RemoteCaption) {
        flash = c.i
        guard !player.isEmpty else { return }
        follow = true
        player.play(from: max(0, c.start - 0.5))
    }

    /// 从“要点”“导图”“星标”点时间：回到字幕、滚到那一句，有录音就从那里放
    private func go(_ at: Double) {
        guard let caps = detail?.captions, let c = caps.last(where: { $0.start <= at + 0.5 }) ?? caps.first else { return }
        query = ""
        tab = .captions
        jump = c.i
        play(c)
    }

    private var marks: [TimelineMark] {
        var out = starTimes.enumerated().map { TimelineMark(id: "s\($0.offset)", at: $0.element, star: true) }
        for (n, p) in (detail?.points ?? []).enumerated() {
            if let at = p.at { out.append(TimelineMark(id: "p\(n)", at: at, star: false)) }
        }
        return out
    }

    // MARK: 右边（竖屏是上面一排切换）

    @ViewBuilder private func sideContent(_ t: RemoteTab) -> some View {
        switch t {
        case .captions, .points: pointsView
        case .summary: textBlock(detail?.summary ?? "", empty: "电脑还没给这节课写概括。")
        case .mindmap: mindmapView
        case .record: textBlock(detail?.record ?? "", empty: "电脑还没整理这节课的课堂记录。")
        case .ai: AskAIView(detail: detail)
        case .notes: NotesView(id: id)
        }
    }

    private var pointsView: some View {
        let pts = detail?.points ?? []
        let fallback = detail?.headlinePoints ?? []
        let kw = detail?.keywords ?? []
        let mine = (local?.lines ?? []).filter(\.starred)
        return VStack(alignment: .leading, spacing: 16) {
            if let topic = detail?.topic, !topic.isEmpty {
                Text(topic)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if pts.isEmpty && fallback.isEmpty {
                Text("电脑还没整理这节课的要点。").font(.callout).foregroundStyle(.white.opacity(0.75))
            } else if pts.isEmpty {
                ForEach(Array(fallback.enumerated()), id: \.offset) { _, p in PointRow(text: p, at: nil) }
            } else {
                ForEach(Array(pts.enumerated()), id: \.offset) { _, p in PointRow(text: p.text, at: p.at, go: { go($0) }) }
            }
            if !kw.isEmpty {
                Text("关键词").font(.headline).foregroundStyle(.white.opacity(0.85)).padding(.top, 8)
                Chips(items: kw)
            }
            if !mine.isEmpty {
                Text("我上课时点的星标").font(.headline).foregroundStyle(.white.opacity(0.85)).padding(.top, 8)
                ForEach(mine) { l in
                    Button { go(l.start) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(TextTools.clock(l.start))
                                .font(.caption.monospacedDigit().weight(.bold))
                                .foregroundStyle(Look.yellow)
                            Text(l.target.isEmpty ? l.source : l.target)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private func textBlock(_ text: String, empty: String) -> some View {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(empty).font(.callout).foregroundStyle(.white.opacity(0.75))
        } else {
            MarkdownText(text: text)
        }
    }

    @ViewBuilder private var mindmapView: some View {
        let groups = detail?.groups ?? []
        if groups.isEmpty {
            Text("电脑还没画这节课的思维导图。").font(.callout).foregroundStyle(.white.opacity(0.75))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(detail?.mindmap?["title"]?.text ?? detail?.topic ?? detail?.title ?? "")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(CourseArt(courseName).c2, in: Capsule())
                ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                    HStack(alignment: .top, spacing: 0) {
                        Rectangle().fill(Color.white.opacity(0.28)).frame(width: 2).padding(.leading, 22)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 0) {
                                Rectangle().fill(Color.white.opacity(0.28)).frame(width: 16, height: 2)
                                Text(g.name)
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.white.opacity(0.16), in: Capsule())
                            }
                            ForEach(Array(g.points.enumerated()), id: \.offset) { _, p in
                                PointRow(text: p.text, at: p.at, go: { go($0) })
                                    .padding(.leading, 26)
                            }
                        }
                        .padding(.vertical, 12)
                    }
                }
            }
        }
    }
}

/// 问 AI：根据这节课的概括和字幕回答。有 Apple 智能用本机，没有就用设置里的云端模型。
private struct AskAIView: View {
    let detail: RemoteLessonDetail?
    @State private var question = ""
    @State private var answers: [QA] = []
    @State private var working = false

    struct QA: Identifiable {
        let id = UUID()
        let q: String
        let a: String
    }

    private static let suggestions = ["这节课主要讲了什么？", "考试可能会考什么？", "老师布置作业了吗？"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let why = AIService.unavailableReason {
                Text(why).font(.callout).foregroundStyle(.white.opacity(0.75))
            } else {
                Text("根据这节课的概括和字幕回答（\(AIService.engineLabel)）。")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
                HStack(alignment: .bottom, spacing: 10) {
                    TextField("例如：这节课考试会考什么？", text: $question, axis: .vertical)
                        .lineLimit(1...4)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .onSubmit { Task { await ask() } }
                    Button { Task { await ask() } } label: {
                        Group {
                            if working { ProgressView().tint(.black) } else { Image(systemName: "arrow.up").font(.headline) }
                        }
                        .frame(width: 42, height: 42)
                        .background(Color.white, in: Circle())
                        .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                    .disabled(working || question.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("提问")
                }
                if answers.isEmpty && !working {
                    FlowLayout(spacing: 8) {
                        ForEach(Self.suggestions, id: \.self) { s in
                            Button {
                                question = s
                                Task { await ask() }
                            } label: {
                                Text(s)
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Color.white.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                ForEach(answers.reversed()) { qa in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(qa.q).font(.callout.weight(.semibold)).foregroundStyle(Look.yellow)
                        Text(qa.a).font(.body).foregroundStyle(.white).textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func ask() async {
        let q = question.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let d = detail, !working else { return }
        working = true
        defer { working = false }
        let lines = d.captions.map { $0.zh.isEmpty ? $0.ko : $0.zh }
        do {
            let a = try await AIService.answer(q, summary: d.summary, lines: lines)
            answers.append(QA(q: q, a: a))
            question = ""
        } catch {
            answers.append(QA(q: q, a: error.localizedDescription))
        }
    }
}

/// 我的笔记（电脑上的课也能记，只存在 iPad 上）
private struct NotesView: View {
    let id: Int
    @EnvironmentObject var library: LibraryStore
    @State private var text = ""
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .foregroundStyle(.white)
                .frame(minHeight: 280)
                .padding(10)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text("笔记只存在这台 iPad 上。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
        }
        .onAppear { if !loaded { text = library.notes(id); loaded = true } }
        .onChange(of: text) { _, v in if loaded { library.setNotes(id, v) } }
    }
}
