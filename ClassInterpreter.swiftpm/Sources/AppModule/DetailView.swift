import SwiftUI
import UIKit

/// iPad 上录的一节课（1.4 重新设计）
/// 页头是大封面 + 标题 + 播放/星标按钮；下面是双语字幕（点一句从那里放），底部浮着播放器，
/// 进度条上钉着星标（黄点），拖到哪儿放到哪儿。
/// 横屏：左边字幕、右边“概括 / 星标 / 笔记”；竖屏：用上面一排按钮切换。
struct DetailView: View {
    let id: UUID
    @EnvironmentObject var store: Store
    @EnvironmentObject var translator: TranslationService
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = Player()
    @AppStorage(Prefs.fontSize) private var fontSize = 30.0
    @AppStorage(Prefs.showSource) private var showSource = true
    @State private var query = ""
    @State private var starredOnly = false
    @State private var tab: Tab = .captions
    @State private var side: Tab = .summary
    @State private var share: ShareItems?
    @State private var working: String?
    @State private var error: String?
    @State private var explanation: Explanation?
    @State private var confirmDelete = false
    @State private var confirmRetranslate = false
    @State private var editingTitle = false
    @State private var newTitle = ""
    @State private var jump: UUID?
    @State private var follow = true

    enum Tab: String, CaseIterable {
        case captions = "字幕", summary = "概括", stars = "星标", notes = "笔记"
    }

    struct Explanation: Identifiable {
        let id = UUID()
        let line: Line
        let text: String
    }

    private var session: ClassSession? { store.sessions.first { $0.id == id } }

    var body: some View {
        // 修饰链拆成几段写：一口气写太长，编译器会推断不过来
        confirmations(sheets(page))
            .task(id: audioKey) { loadAudio() }
            .onChange(of: query) { _, q in
                if !q.isEmpty && tab != .captions { tab = .captions }
            }
            .onDisappear { player.stop() }
    }

    private var audioKey: String { "\(session?.hasAudio == true)-\(store.audioRevision)" }

    /// 页面本身：课程色背景、右上角菜单、搜索、底部播放器
    private var page: some View {
        GeometryReader { g in
            let wide = g.size.width >= 1000
            Group {
                if let s = session {
                    if wide { wideLayout(s) } else { narrowLayout(s) }
                } else {
                    Text("这节课的记录已经删除。")
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(RoomBackground(course: session?.course ?? ""))
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .searchable(text: $query, prompt: "搜索原文或译文")
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { bottomPlayer }
    }

    @ViewBuilder private var bottomPlayer: some View {
        if !player.isEmpty, let s = session {
            MiniPlayer(player: player, marks: marks(s))
        }
    }

    /// 分享、解释、出错、改标题
    private func sheets<V: View>(_ content: V) -> some View {
        content
            .sheet(item: $share) { ShareSheet(items: $0.urls) }
            .sheet(item: $explanation) { e in ExplainSheet(line: e.line, text: e.text) }
            .alert("出错了", isPresented: errorShown) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
            .alert("改标题", isPresented: $editingTitle) {
                TextField("标题", text: $newTitle)
                Button("保存") { saveTitle() }
                Button("取消", role: .cancel) {}
            }
    }

    /// 删除、全部重译 两个确认
    private func confirmations<V: View>(_ content: V) -> some View {
        content
            .confirmationDialog("删除这节课的字幕和录音？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) { deleteLesson() }
            } message: {
                Text("删除后找不回来。已经传到电脑的那份不受影响。")
            }
            .confirmationDialog("全部重译？", isPresented: $confirmRetranslate, titleVisibility: .visible) {
                Button(retranslateLabel) { Task { await retranslate(all: true) } }
                Button("取消", role: .cancel) {}
            } message: {
                Text(retranslateNote)
            }
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    }

    private var retranslateLabel: String { "重译全部 \(session?.lines.count ?? 0) 句" }

    private var retranslateNote: String {
        CloudConfig.canTranslate
            ? "用云端翻译模型和最新的术语表一句一句重译。句子多的课要几分钟，会用掉一些翻译额度。"
            : "用苹果翻译和最新的术语表重译（需要已经下载好翻译语言包）。"
    }

    private func saveTitle() {
        let t = newTitle.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        update { $0.title = t }
    }

    private func deleteLesson() {
        player.stop()
        if let s = session { store.delete(s) }
        dismiss()
    }

    // MARK: 排版

    private func wideLayout(_ s: ClassSession) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            header(s)
            HStack(alignment: .top, spacing: 28) {
                ScrollViewReader { proxy in
                    ScrollView {
                        transcriptRows(s)
                            .padding(.bottom, 24)
                    }
                    .scrollIndicators(.hidden)
                    .modifier(FollowPlayback(playing: playingID(s), jump: $jump, follow: $follow, proxy: proxy))
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 16) {
                    PillPicker(items: [Tab.summary, .stars, .notes], selection: $side, dark: true) { $0.rawValue }
                    ScrollView {
                        sideContent(s, side)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.bottom, 24)
                    }
                    .scrollIndicators(.hidden)
                }
                .frame(width: 380)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 6)
    }

    private func narrowLayout(_ s: ClassSession) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header(s)
                    PillPicker(items: Tab.allCases, selection: $tab, dark: true) { $0.rawValue }
                    if tab == .captions {
                        transcriptRows(s)
                    } else {
                        sideContent(s, tab)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .modifier(FollowPlayback(playing: tab == .captions ? playingID(s) : nil, jump: $jump, follow: $follow, proxy: proxy))
        }
    }

    private func header(_ s: ClassSession) -> some View {
        let stars = s.lines.filter(\.starred).count
        return LessonHeader(course: s.course, eyebrow: CourseLook.isUnfiled(s.course) ? "未归类" : s.course,
                            title: s.title, meta: meta(s), note: s.pcNote, coverSize: 124) {
            if !player.isEmpty {
                Button { follow = true; player.toggle() } label: {
                    Label(player.playing ? "暂停" : "播放", systemImage: player.playing ? "pause.fill" : "play.fill")
                }
                .buttonStyle(SolidCapsule(fill: .white, foreground: .black))
            }
            Button {
                withAnimation(.snappy(duration: 0.25)) {
                    starredOnly.toggle()
                    if starredOnly { tab = .captions }
                }
            } label: {
                Label(stars == 0 ? "只看星标" : "星标 \(stars)", systemImage: starredOnly ? "star.fill" : "star")
            }
            .buttonStyle(SolidCapsule(fill: starredOnly ? Look.yellow : Color.white.opacity(0.18),
                                      foreground: starredOnly ? .black : .white))
            if store.canSend(s) {
                Button { store.sendToPC(s.id) } label: {
                    Label("传到电脑", systemImage: "desktopcomputer")
                }
                .buttonStyle(SolidCapsule(fill: Color.white.opacity(0.18), foreground: .white))
            }
        }
    }

    private func meta(_ s: ClassSession) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy年M月d日 EEE HH:mm"
        var parts = [df.string(from: s.started), "时长 " + TextTools.clock(s.duration), "\(s.lines.count) 句"]
        if !s.engine.isEmpty { parts.append(s.engine) }
        if let lag = s.medianLag { parts.append(String(format: "说完到出中文 %.1f 秒", lag)) }
        return parts.joined(separator: " · ")
    }

    // MARK: 字幕

    @ViewBuilder private func transcriptRows(_ s: ClassSession) -> some View {
        let shown = filtered(s)
        let playing = playingID(s)
        LazyVStack(alignment: .leading, spacing: 2) {
            if shown.isEmpty {
                Text(query.isEmpty ? (starredOnly ? "这节课还没有星标的句子。长按一句字幕就能加星标。" : "没有字幕。") : "没有找到“\(query)”。")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 20)
            }
            ForEach(shown) { line in
                TranscriptRow(time: line.start, source: line.source, target: line.target, starred: line.starred,
                              current: line.id == playing, fontSize: fontSize * 0.8, showSource: showSource,
                              canPlay: !player.isEmpty) { play(line) }
                    .id(line.id)
                    .contentShape(Rectangle())
                    .onTapGesture { play(line) }
                    .contextMenu { menu(for: line) }
            }
        }
    }

    @ViewBuilder private func menu(for line: Line) -> some View {
        Button(line.starred ? "取消星标" : "加星标", systemImage: line.starred ? "star.slash" : "star") {
            update { s in
                if let i = s.lines.firstIndex(where: { $0.id == line.id }) { s.lines[i].starred.toggle() }
            }
        }
        Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = "\(line.target)\n\(line.source)" }
        if AIService.isAvailable {
            Button("解释这句", systemImage: "sparkles") { Task { await explainLine(line) } }
        }
        if !player.isEmpty {
            Button("从这句开始听", systemImage: "play") { play(line) }
        }
    }

    private func filtered(_ s: ClassSession) -> [Line] {
        s.lines.filter { l in
            (!starredOnly || l.starred) &&
            (query.isEmpty || l.source.localizedCaseInsensitiveContains(query) || l.target.localizedCaseInsensitiveContains(query))
        }
    }

    /// 正在放（或停在）哪一句
    private func playingID(_ s: ClassSession) -> UUID? {
        guard !player.isEmpty, player.playing || player.position > 0 else { return nil }
        let t = player.position + 0.3
        return s.lines.last(where: { $0.start <= t })?.id
    }

    private func marks(_ s: ClassSession) -> [TimelineMark] {
        s.lines.filter(\.starred).map { TimelineMark(id: $0.id.uuidString, at: $0.start, star: true) }
    }

    private func play(_ line: Line) {
        guard !player.isEmpty else { return }
        follow = true
        player.play(from: max(0, line.start - 0.5))
    }

    /// 从星标列表点一句：回到字幕、滚到那句，有录音就从那里放
    private func jumpTo(_ line: Line) {
        query = ""
        starredOnly = false
        tab = .captions
        jump = line.id
        play(line)
    }

    // MARK: 概括 / 星标 / 笔记

    @ViewBuilder private func sideContent(_ s: ClassSession, _ t: Tab) -> some View {
        switch t {
        case .captions: EmptyView()
        case .summary: summarySection(s)
        case .stars: starsSection(s)
        case .notes: notesSection(s)
        }
    }

    private func summarySection(_ s: ClassSession) -> some View {
        let missing = s.lines.filter { $0.target.isEmpty }.count
        return VStack(alignment: .leading, spacing: 18) {
            if let w = working {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text(w).font(.callout).foregroundStyle(.white.opacity(0.8))
                }
            }
            if missing > 0 {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
                    Text("有 \(missing) 句没翻译出来").font(.callout).foregroundStyle(.white)
                    Spacer(minLength: 0)
                    Button("补翻这些") { Task { await retranslate(all: false) } }
                        .buttonStyle(GlassCapsule(dark: true, height: 34))
                        .foregroundStyle(.white)
                        .disabled(working != nil)
                }
            }
            if let sum = s.summary {
                MarkdownText(text: sum)
            } else if let why = AIService.unavailableReason {
                Text(why).font(.callout).foregroundStyle(.white.opacity(0.7))
            } else {
                Text("还没有概括。点下面的按钮，用\(AIService.engineLabel)整理这节课的要点、作业和考试。")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.7))
            }
            if AIService.isAvailable {
                Button { Task { await summarize(s) } } label: {
                    Label(s.summary == nil ? "整理这节课" : "重新概括", systemImage: "sparkles")
                }
                .buttonStyle(SolidCapsule(fill: .white, foreground: .black))
                .disabled(working != nil || s.lines.isEmpty)
            }
        }
    }

    private func starsSection(_ s: ClassSession) -> some View {
        let starred = s.lines.filter(\.starred)
        return VStack(alignment: .leading, spacing: 18) {
            if starred.isEmpty {
                Text("这节课没有星标。上课时点一下字幕，或者在这里长按一句字幕，就能加星标。")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.7))
            }
            ForEach(starred) { l in
                Button { jumpTo(l) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(TextTools.clock(l.start))
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(Look.yellow)
                        Text(l.target.isEmpty ? l.source : l.target)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.leading)
                        if !l.target.isEmpty {
                            Text(l.source)
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.6))
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func notesSection(_ s: ClassSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: Binding(get: { session?.notes ?? "" }, set: { v in update { $0.notes = v } }))
                .font(.body)
                .scrollContentBackground(.hidden)
                .foregroundStyle(.white)
                .frame(minHeight: 280)
                .padding(10)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text("笔记存在这台 iPad 上；配对了电脑的话，会和字幕、星标一起交给电脑。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
        }
    }

    // MARK: 右上角

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("导出字幕（Markdown）", systemImage: "doc.text") { exportText() }
                Button("导出录音", systemImage: "waveform") { exportAudio() }
                    .disabled(player.isEmpty)
                Button("改标题", systemImage: "pencil") {
                    newTitle = session?.title ?? ""
                    editingTitle = true
                }
                if let s = session, store.canSend(s) {
                    Button("传到电脑", systemImage: "desktopcomputer") { store.sendToPC(s.id) }
                }
                Toggle(isOn: $showSource) { Label("显示原文", systemImage: "character.bubble") }
                Button("用最新术语表全部重译", systemImage: "arrow.triangle.2.circlepath") { confirmRetranslate = true }
                Button("删除这节课", systemImage: "trash", role: .destructive) { confirmDelete = true }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("更多")
        }
    }

    // MARK: 动作

    private func loadAudio() {
        guard let s = session, s.hasAudio else { return }
        if Demo.screen != nil {
            player.showDemo(duration: s.duration, position: (s.lines.dropFirst(6).first?.start ?? 0) + 0.5)
            return
        }
        player.load(store.audioFiles(s.id))
    }

    private func update(_ change: (inout ClassSession) -> Void) {
        guard var s = session else { return }
        change(&s)
        store.save(s)
    }

    private func exportText() {
        guard let s = session else { return }
        share = ShareItems(urls: [store.exportMarkdown(s)])
    }

    private func exportAudio() {
        guard let s = session else { return }
        let files = store.audioFiles(s.id)
        if !files.isEmpty { share = ShareItems(urls: files) }
    }

    private func summarize(_ s: ClassSession) async {
        working = "\(AIService.engineLabel)正在整理（长课要一两分钟）…"
        defer { working = nil }
        let chineseSide = s.targetLang.hasPrefix("zh")
        let lines = s.lines.map { chineseSide ? ($0.target.isEmpty ? $0.source : $0.target) : $0.source }
        do {
            let text = try await AIService.summarize(lines)
            update { $0.summary = text }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func explainLine(_ line: Line) async {
        working = "正在解释这句…"
        defer { working = nil }
        do {
            let text = try await AIService.explain(source: line.source, translation: line.target)
            explanation = Explanation(line: line, text: text)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// 重译：填了云端翻译密钥就用云端模型（带上前两句当上下文），否则用苹果翻译
    private func retranslate(all: Bool) async {
        guard let s = session else { return }
        let todo = s.lines.filter { all || $0.target.isEmpty }
        guard !todo.isEmpty else { return }
        let terms = store.terms(for: s.course)
        let useCloud = CloudConfig.canTranslate
        let cloud = CloudTranslator()
        let system = cloud.system(source: s.sourceLang, target: s.targetLang, course: s.course, terms: terms)
        if !useCloud { translator.configure(source: s.sourceLang, target: s.targetLang) }
        var failed = 0
        for (n, line) in todo.enumerated() {
            working = "正在重译 \(n + 1)/\(todo.count)…"
            var out: String?
            if useCloud {
                let lines = session?.lines ?? []
                let idx = lines.firstIndex { $0.id == line.id } ?? 0
                let previous = lines[..<idx].filter { !$0.target.isEmpty }.suffix(2).map { ($0.source, $0.target) }
                out = try? await cloud.translate(line.source, previous: Array(previous), system: system)
            } else {
                out = await translator.translate(TextTools.applyGlossary(line.source, terms: terms))
            }
            if let out, !out.isEmpty {
                update { s in
                    if let i = s.lines.firstIndex(where: { $0.id == line.id }) { s.lines[i].target = out }
                }
            } else {
                failed += 1
            }
        }
        working = nil
        if failed > 0 {
            error = useCloud ? "有 \(failed) 句还是没翻译出来（可能是网络或翻译额度），过一会儿再点“补翻这些”。"
                             : "有 \(failed) 句还是没翻译出来。请在“开始上课”的检查里下载翻译语言包。"
        }
    }
}

/// 播放时字幕跟着走（用户自己滑动后就不跟了，点一句或点播放再跟）；从星标/要点点过来时滚到那一句
struct FollowPlayback<ID: Hashable>: ViewModifier {
    let playing: ID?
    @Binding var jump: ID?
    @Binding var follow: Bool
    let proxy: ScrollViewProxy

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { follow = false }
            }
            .onChange(of: playing) { _, id in
                guard follow, let id else { return }
                withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: jump) { _, j in
                guard let j else { return }
                Task { @MainActor in
                    // 切到“字幕”那一页要先排好版，再滚过去
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo(j, anchor: .center) }
                    jump = nil
                }
            }
    }
}

/// “解释这句”的结果
private struct ExplainSheet: View {
    let line: Line
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(line.source).font(.title3.weight(.semibold))
                    if !line.target.isEmpty {
                        Text(line.target).font(.body).foregroundStyle(.secondary)
                    }
                    Divider()
                    Text(text).font(.body).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .navigationTitle("解释这句")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }
}
