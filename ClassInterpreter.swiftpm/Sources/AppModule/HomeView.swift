import SwiftUI
import UniformTypeIdentifiers

/// 首页里点进去的地方
enum Route: Hashable {
    case local(UUID)                 // iPad 上的课堂记录（还没传到电脑、或想看星标和自己的录音）
    case remote(Int, RemoteTab)      // 电脑上的课堂记录
}

enum RemoteTab: String, Hashable, CaseIterable {
    case captions = "字幕", points = "重点", summary = "概括", mindmap = "思维导图", record = "课堂记录", ai = "问 AI", notes = "笔记"
}

struct HomeView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var translator: TranslationService
    @EnvironmentObject var live: LiveController
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var readiness = Readiness()
    @AppStorage(Prefs.pair) private var pairID = LanguagePair.all[0].id
    @AppStorage(Prefs.course) private var course = ""
    @State private var path: [Route] = []
    @State private var showSettings = false
    @State private var showStart = false
    @State private var pickFile = false
    @State private var picked: URL?
    @State private var filter: Int?

    private var pair: LanguagePair { LanguagePair.find(pairID) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    banners
                    ContinueCard(path: $path)
                    widgets
                    coursesRow
                    if !store.localOnly.isEmpty { localSection }
                    allRecords
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await library.refresh() }
            .background(Wallpaper())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { r in
                switch r {
                case .local(let id): DetailView(id: id)
                case .remote(let id, let tab): RemoteDetailView(id: id, tab: tab)
                }
            }
            .sheet(isPresented: $showSettings, onDismiss: { Task { await library.refresh() } }) { SettingsView() }
            .sheet(isPresented: $showStart) {
                StartSheet(readiness: readiness, pairID: $pairID, course: $course) {
                    showStart = false
                    begin()
                }
            }
            .fileImporter(isPresented: $pickFile, allowedContentTypes: [.audio, .movie, .mpeg4Movie]) { result in
                if case .success(let url) = result { picked = url }
            }
            .confirmationDialog("这段录音是哪门课的？", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }),
                                titleVisibility: .visible) {
                ForEach(courseNames.prefix(8), id: \.self) { name in
                    Button(name) { upload(name) }
                }
                Button("未归类") { upload("") }
                Button("取消", role: .cancel) { picked = nil }
            }
        }
        .task { await library.refresh() }
        .task(id: pairID) { await readiness.refresh(pair, translator: translator) }
        .onAppear {
            if Demo.screen != nil { course = "经营学原理" }
            if Demo.screen == "detail" { path = [.local(Demo.sessionID)] }
            if Demo.screen == "remote" { path = [.remote(120, .captions)] }
            // 1.3 第一次打开：还没填云端密钥，直接打开设置（填密钥、连电脑）
            if Demo.screen == nil, !UserDefaults.standard.bool(forKey: "onboarded13"), CloudConfig.deepgramKey.isEmpty {
                UserDefaults.standard.set(true, forKey: "onboarded13")
                showSettings = true
            }
        }
        .onChange(of: path) { _, p in
            if p.isEmpty { Task { await library.refresh() } }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await library.refresh() } }
        }
        .onChange(of: translator.state) { _, _ in
            Task { await readiness.refresh(pair, translator: translator) }
        }
        .onChange(of: live.finishedID) { _, id in
            guard let id else { return }
            path = [.local(id)]
            live.finishedID = nil
            // 电脑整理好这节课要一点时间，过一会儿再拉一次
            Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                await library.refresh()
            }
        }
        .alert("没能开始", isPresented: Binding(get: { live.startError != nil }, set: { if !$0 { live.startError = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(live.startError ?? "")
        }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("现在")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Look.ink)
                Text(dateLine)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Look.sub)
            }
            Spacer(minLength: 8)
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Look.ink)
                    .frame(width: 42, height: 42)
                    .background(.white.opacity(0.85), in: Circle())
            }
            .accessibilityLabel("设置")
            Button { pickFile = true } label: {
                Label("上传录音", systemImage: "square.and.arrow.up")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Look.ink)
                    .padding(.horizontal, 16).frame(height: 42)
                    .background(.white.opacity(0.9), in: Capsule())
            }
            Button { showStart = true } label: {
                Label("开始实时翻译", systemImage: "mic.fill")
                    .font(.callout.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).frame(height: 42)
                    .background(Look.red, in: Capsule())
                    .shadow(color: Look.red.opacity(0.35), radius: 10, y: 4)
            }
            .disabled(live.phase != .idle)
        }
        .buttonStyle(.plain)
    }

    private var dateLine: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M 月 d 日 · EEE"
        return df.string(from: Date()) + " · 本周录了 " + Self.hoursText(weekSeconds)
    }

    static func hoursText(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        return m >= 60 ? "\(m / 60) 小时 \(m % 60) 分钟" : "\(m) 分钟"
    }

    @ViewBuilder private var banners: some View {
        switch library.link {
        case .offline(let why):
            Notice(icon: "wifi.slash", tint: .orange,
                   title: library.hasData ? "电脑没开，显示的是上次同步的记录" : "连不上电脑",
                   detail: why + (library.lastSync.map { "，上次同步 " + Self.ago($0) } ?? ""),
                   action: "重试") { Task { await library.refresh() } }
        case .notSet:
            Notice(icon: "desktopcomputer", tint: .blue, title: "连上电脑，就能看到电脑上的全部课",
                   detail: "在设置里填电脑地址和配对码（和上课传声音用的是同一个）", action: "去设置") { showSettings = true }
        case .fresh:
            if library.syncing && !library.hasData {
                HStack { ProgressView(); Text("正在从电脑读课程…").foregroundStyle(Look.sub) }
            }
        }
        if let note = library.uploadNote {
            Notice(icon: "arrow.up.circle.fill", tint: .blue, title: note, detail: nil, action: "知道了") { library.uploadNote = nil }
        }
    }

    private static func ago(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_CN")
        return f.localizedString(for: d, relativeTo: Date())
    }

    // MARK: 三个小组件

    private var weekLessons: [RemoteLesson] {
        let start = Self.weekStart
        return library.lessons.filter { ($0.date ?? .distantPast) >= start }
    }
    private var weekLocal: [ClassSession] { store.localOnly.filter { $0.started >= Self.weekStart } }
    private var weekSeconds: Double { weekLessons.reduce(0) { $0 + $1.duration } + weekLocal.reduce(0) { $0 + $1.duration } }

    static var weekStart: Date {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        cal.timeZone = .current
        return cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
    }

    private var widgets: some View {
        let w = weekLessons
        let total = max(1, w.count + weekLocal.count)
        let summed = Double(w.filter(\.summaryReady).count + weekLocal.filter { $0.summary != nil }.count) / Double(total)
        let caps = w.reduce(0) { $0 + $1.captions } + weekLocal.reduce(0) { $0 + $1.lines.count }
        let done = w.reduce(0) { $0 + $1.translated } + weekLocal.reduce(0) { $0 + $1.lines.filter { !$0.target.isEmpty }.count }
        let translated = caps == 0 ? 0 : Double(done) / Double(caps)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                WeekRings(listen: weekSeconds / (8 * 3600), summary: w.isEmpty && weekLocal.isEmpty ? 0 : summed,
                          translated: translated, listenText: String(format: "%.1f / 8 小时", weekSeconds / 3600))
                    .frame(maxWidth: .infinity)
                semester.frame(maxWidth: .infinity)
                WordsCard(words: words).frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 720)
            VStack(spacing: 14) {
                WeekRings(listen: weekSeconds / (8 * 3600), summary: summed, translated: translated, listenText: String(format: "%.1f / 8 小时", weekSeconds / 3600))
                semester
                WordsCard(words: words)
            }
        }
    }

    private var semester: some View {
        let count = library.lessons.count + store.localOnly.count
        let secs = library.lessons.reduce(0) { $0 + $1.duration } + store.localOnly.reduce(0) { $0 + $1.duration }
        let courses = Set(library.courses.filter { $0.id != 0 }.map(\.name) + store.localOnly.map(\.course).filter { !$0.isEmpty }).count
        return VStack(alignment: .leading, spacing: 10) {
            Text("这学期").font(.headline).foregroundStyle(Look.ink)
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                stat("\(count)", "节课")
                stat(String(format: "%.0f", secs / 3600), "小时")
                stat("\(courses)", "门课")
            }
            Spacer(minLength: 0)
            Text(library.lastSync.map { "和电脑同步于 " + Self.ago($0) } ?? "还没和电脑同步过")
                .font(.caption).foregroundStyle(Look.sub)
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .glass()
    }

    private func stat(_ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(Look.ink)
            Text(unit).font(.footnote.weight(.medium)).foregroundStyle(Look.sub)
        }
    }

    /// “课上出现的词”：最新一节课的关键词，没有就用课程术语表
    private var words: [(String, String)] {
        let kw = library.latest?.keywords ?? []
        if !kw.isEmpty { return kw.prefix(6).map { ($0, "") } }
        let name = library.lessons.first?.courseName ?? store.sessions.first?.course ?? course
        return store.terms(for: name).prefix(6).map { ($0.source, $0.target) }
    }

    // MARK: 这学期的课

    private var courseNames: [String] {
        var seen = Set<String>(), out: [String] = []
        for n in library.courses.filter({ $0.id != 0 }).map(\.name) + store.courses.map(\.name) where !n.isEmpty && seen.insert(n).inserted {
            out.append(n)
        }
        return out
    }

    @ViewBuilder private var coursesRow: some View {
        if !library.courses.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("这学期的课").font(.title2.weight(.bold)).foregroundStyle(Look.ink)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(library.courses) { c in
                            Button {
                                withAnimation(.snappy) { filter = filter == c.id ? nil : c.id }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    CourseCover(name: c.lookName, size: 132)
                                        .overlay(RoundedRectangle(cornerRadius: 132 * 0.22, style: .continuous)
                                            .stroke(Look.ink, lineWidth: filter == c.id ? 3 : 0))
                                        .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
                                    Text(c.name).font(.subheadline.weight(.semibold)).foregroundStyle(Look.ink).lineLimit(1)
                                    Text("\(c.lessons) 节课").font(.caption).foregroundStyle(Look.sub)
                                }
                                .frame(width: 132, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: 还没传到电脑

    private var localSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("还没传到电脑").font(.title2.weight(.bold)).foregroundStyle(Look.ink)
                Spacer()
                if store.localOnly.contains(where: { $0.needsUpload || $0.needsCaptions }) {
                    Button("全部传到电脑") {
                        for s in store.localOnly where s.needsUpload || s.needsCaptions { store.sendToPC(s.id) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                }
            }
            ForEach(store.localOnly) { s in
                NavigationLink(value: Route.local(s.id)) { LocalRow(session: s) }.buttonStyle(.plain)
            }
        }
    }

    // MARK: 全部记录

    @ViewBuilder private var allRecords: some View {
        let shown = library.lessons.filter { filter == nil || $0.course == filter }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("全部记录").font(.title2.weight(.bold)).foregroundStyle(Look.ink)
                if let f = filter, let c = library.courses.first(where: { $0.id == f }) {
                    Button { filter = nil } label: {
                        Label(c.name, systemImage: "xmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.white.opacity(0.8), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if library.syncing { ProgressView().controlSize(.small) }
                Text("\(shown.count) 节").font(.subheadline).foregroundStyle(Look.sub)
            }
            if library.lessons.isEmpty {
                if store.sessions.filter(\.onPC).isEmpty && store.localOnly.isEmpty {
                    Text("还没有课堂记录。点右上角“开始实时翻译”，下课后记录会出现在这里。")
                        .foregroundStyle(Look.sub).glass()
                } else {
                    // 电脑从没同步成功过：先显示 iPad 上已经传过电脑的课
                    ForEach(store.sessions.filter(\.onPC)) { s in
                        NavigationLink(value: Route.local(s.id)) { LocalRow(session: s) }.buttonStyle(.plain)
                    }
                }
            }
            LazyVStack(spacing: 8) {
                ForEach(shown) { l in
                    NavigationLink(value: Route.remote(l.id, .captions)) { RemoteRow(lesson: l) }.buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 动作

    private func begin() {
        let p = pair, c = course
        Task { await live.start(pair: p, course: c) }
    }

    private func upload(_ courseName: String) {
        guard let url = picked else { return }
        picked = nil
        Task { await library.uploadPicked(url, course: courseName) }
    }
}

// MARK: - 首页的小部件

private struct Notice: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String?
    let action: String
    let run: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold)).foregroundStyle(Look.ink)
                if let detail { Text(detail).font(.caption).foregroundStyle(Look.sub) }
            }
            Spacer()
            Button(action, action: run).buttonStyle(.bordered).tint(tint)
        }
        .glass(16, padding: 12)
    }
}

/// “接着听”：最新一节课，铺这门课的颜色
private struct ContinueCard: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var store: Store
    @Binding var path: [Route]

    var body: some View {
        if let l = library.lessons.first {
            let d = library.latest?.id == l.id ? library.latest : nil
            card(course: l.lookName, courseLabel: l.courseName, title: l.title.isEmpty ? "课堂记录" : l.title,
                 when: l.date, duration: l.duration,
                 topic: d?.topic, points: Array((d?.headlinePoints ?? []).prefix(3)), keywords: Array((d?.keywords ?? []).prefix(5)),
                 open: { path.append(.remote(l.id, .captions)) }, ask: { path.append(.remote(l.id, .ai)) })
        } else if let s = store.sessions.first {
            let pts = (s.summary ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2)) }
            card(course: s.course, courseLabel: s.course.isEmpty ? "未归类" : s.course, title: s.title, when: s.started, duration: s.duration,
                 topic: nil, points: Array(pts.prefix(3)), keywords: [],
                 open: { path.append(.local(s.id)) }, ask: nil)
        }
    }

    private func card(course: String, courseLabel: String, title: String, when: Date?, duration: Double,
                      topic: String?, points: [String], keywords: [String], open: @escaping () -> Void, ask: (() -> Void)?) -> some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Text("接着听 · " + courseLabel).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                Text(title).font(.system(size: 28, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                Text([when.map(Self.day) ?? "", HomeView.hoursText(duration)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.white.opacity(0.75))
                if let topic, !topic.isEmpty {
                    Text(topic).font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.95)).lineLimit(2)
                }
                if !points.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(points, id: \.self) { p in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(Look.yellow).frame(width: 6, height: 6)
                                Text(p).font(.callout).foregroundStyle(.white).lineLimit(2)
                            }
                        }
                    }
                } else {
                    Text("电脑整理好以后，这里会显示这节课的要点").font(.callout).foregroundStyle(.white.opacity(0.75))
                }
                if !keywords.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(keywords, id: \.self) { k in
                            Text(k).font(.caption.weight(.semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(.white.opacity(0.18), in: Capsule())
                        }
                    }
                }
                HStack(spacing: 10) {
                    Button(action: open) {
                        Label("看双语字幕", systemImage: "captions.bubble.fill")
                            .font(.callout.weight(.semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 16).frame(height: 38)
                            .background(.white, in: Capsule())
                    }
                    if let ask {
                        Button(action: ask) {
                            Label("问 AI", systemImage: "sparkles")
                                .font(.callout.weight(.semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 16).frame(height: 38)
                                .background(.white.opacity(0.2), in: Capsule())
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
            CourseCover(name: course, size: 168)
                .shadow(color: .black.opacity(0.25), radius: 18, y: 10)
        }
        .padding(24)
        .background(RoomBackground(course: course).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous)))
        .shadow(color: CourseArt(course).c3.opacity(0.35), radius: 20, y: 10)
    }

    static func day(_ d: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 EEE HH:mm"
        return df.string(from: d)
    }
}

/// 本周：三个圆环（红 听课时间 / 8 小时，绿 已概括，蓝 字幕已翻译）
private struct WeekRings: View {
    let listen: Double, summary: Double, translated: Double
    let listenText: String

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                ring(listen, Look.ringRed, 112)
                ring(summary, Look.ringGreen, 82)
                ring(translated, Look.ringBlue, 52)
            }
            .frame(width: 124, height: 124)
            VStack(alignment: .leading, spacing: 8) {
                Text("本周").font(.headline).foregroundStyle(.white)
                legend(Look.ringRed, "听课", listenText)
                legend(Look.ringGreen, "已概括", "\(Int((summary * 100).rounded()))%")
                legend(Look.ringBlue, "已翻译", "\(Int((translated * 100).rounded()))%")
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func ring(_ value: Double, _ color: Color, _ d: CGFloat) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.22), lineWidth: 12)
            Circle().trim(from: 0, to: min(1, max(0.001, value)))
                .stroke(color, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: d, height: d)
    }

    private func legend(_ color: Color, _ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.caption.weight(.semibold)).foregroundStyle(color)
            Text(value).font(.footnote.weight(.semibold)).foregroundStyle(.white)
        }
    }
}

/// 课上出现的词（黄色卡片）
private struct WordsCard: View {
    let words: [(String, String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("课上出现的词").font(.headline).foregroundStyle(Look.ink)
            if words.isEmpty {
                Text("电脑整理好课以后，这里会出现这节课的关键词").font(.callout).foregroundStyle(Look.ink.opacity(0.7))
            } else {
                Text(words[0].0).font(.system(size: 28, weight: .heavy)).foregroundStyle(Look.ink).lineLimit(1).minimumScaleFactor(0.6)
                if !words[0].1.isEmpty { Text(words[0].1).font(.callout.weight(.medium)).foregroundStyle(Look.ink.opacity(0.75)) }
                FlowChips(items: words.dropFirst().map { $0.1.isEmpty ? $0.0 : "\($0.0) \($0.1)" })
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(LinearGradient(colors: [Color(hex: "#ffe58a"), Color(hex: "#ffd23f")], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct FlowChips: View {
    let items: [String]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(items.prefix(3), id: \.self) { t in
                Text(t).font(.caption.weight(.semibold)).foregroundStyle(Look.ink).lineLimit(1)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.white.opacity(0.55), in: Capsule())
            }
        }
    }
}

struct RemoteRow: View {
    let lesson: RemoteLesson

    var body: some View {
        HStack(spacing: 14) {
            CourseCover(name: lesson.lookName, size: 48, showIcon: false)
            VStack(alignment: .leading, spacing: 3) {
                Text(lesson.title.isEmpty ? "课堂记录" : lesson.title).font(.body.weight(.semibold)).foregroundStyle(Look.ink).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(Look.sub).lineLimit(1)
            }
            Spacer()
            if lesson.summaryReady {
                Text("已概括").font(.caption.weight(.semibold)).foregroundStyle(.green)
            } else if !lesson.summaryStatus.isEmpty {
                Text(lesson.summaryStatus).font(.caption).foregroundStyle(Look.sub).lineLimit(1)
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Look.sub)
        }
        .glass(16, padding: 12)
    }

    private var subtitle: String {
        var parts = [lesson.courseName]
        if let d = lesson.date {
            let df = DateFormatter(); df.locale = Locale(identifier: "zh_CN"); df.dateFormat = "M月d日 EEE"
            parts.append(df.string(from: d))
        }
        if lesson.duration > 0 { parts.append(TextTools.clock(lesson.duration)) }
        parts.append("字幕 \(lesson.captions) 句")
        return parts.joined(separator: " · ")
    }
}

struct LocalRow: View {
    let session: ClassSession

    var body: some View {
        HStack(spacing: 14) {
            CourseCover(name: session.course, size: 48, showIcon: false)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.title).font(.body.weight(.semibold)).foregroundStyle(Look.ink).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(Look.sub).lineLimit(1)
                if let note = session.pcNote, !session.onPC {
                    Text(note).font(.caption).foregroundStyle(session.pcState == "failed" ? .orange : Look.sub).lineLimit(1)
                }
            }
            Spacer()
            if session.pcState == "uploading" { ProgressView().controlSize(.small) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Look.sub)
        }
        .glass(16, padding: 12)
    }

    private var subtitle: String {
        var parts = [session.course.isEmpty ? "未归类" : session.course, TextTools.clock(session.duration), "\(session.lines.count) 句"]
        if session.summary != nil { parts.append("已概括") }
        if session.pcState == nil { parts.append("只在 iPad 上") }
        return parts.joined(separator: " · ")
    }
}

/// 点“开始实时翻译”弹出来：选语言和课程、上课前检查、开始
struct StartSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var translator: TranslationService
    @ObservedObject var readiness: Readiness
    @Binding var pairID: String
    @Binding var course: String
    let start: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showCourses = false
    @State private var askDownload = false

    private var pair: LanguagePair { LanguagePair.find(pairID) }

    private var names: [String] {
        var seen = Set<String>(), out: [String] = []
        for n in store.courses.map(\.name) + library.courses.filter({ $0.id != 0 }).map(\.name) where !n.isEmpty && seen.insert(n).inserted {
            out.append(n)
        }
        if !course.isEmpty && !seen.contains(course) { out.insert(course, at: 0) }
        return out
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        CourseCover(name: course, size: 64)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(course.isEmpty ? "未归类" : course).font(.title3.weight(.bold))
                            Text(pair.label).foregroundStyle(.secondary)
                        }
                    }
                    Picker("课程", selection: $course) {
                        Text("未归类").tag("")
                        ForEach(names, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("语言", selection: $pairID) {
                        ForEach(LanguagePair.all) { p in Text(p.label).tag(p.id) }
                    }
                    Button("课程和术语表…") { showCourses = true }
                }
                Section("上课前检查") {
                    if CloudConfig.enabled {
                        CheckRow(title: "云端识别", item: .ready("Deepgram 听写，不用电脑，熄屏也继续"), action: nil)
                        CheckRow(title: "翻译", item: CloudConfig.canTranslate ? .ready("云端翻译模型") : .unavailable("没填翻译密钥，改用苹果翻译"), action: nil)
                        CheckRow(title: "电脑", item: PCConfig.paired ? .ready("下课后整节课交给电脑存档整理") : .unavailable("没配对电脑，课只存在这台设备上"), action: nil)
                    } else {
                        CheckRow(title: "电脑", item: PCConfig.enabled ? .ready("声音传回电脑识别翻译") : .unavailable("没连电脑，只用 iPad 本机识别翻译"), action: nil)
                        CheckRow(title: "语音识别", item: readiness.speech) { Task { await readiness.downloadSpeech(pair) } }
                        CheckRow(title: "翻译", item: readiness.translation) { readiness.downloadTranslation(pair, translator: translator) }
                    }
                    CheckRow(title: "课后 AI 概括", item: readiness.ai, action: nil)
                }
                Section {
                    Button {
                        let appleTranslates = !PCConfig.enabled && !(CloudConfig.enabled && CloudConfig.canTranslate)
                        if readiness.translationNeedsDownload && appleTranslates { askDownload = true } else { start() }
                    } label: {
                        Label("开始实时翻译", systemImage: "mic.fill")
                            .font(.title3.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Look.red)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text("把 iPad 放在离老师近一点的地方。上课时可以切到别的 App 或锁屏，录音不会停；点字幕可以加星标，下课点“结束”自动保存。")
                }
            }
            .navigationTitle("开始实时翻译")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .sheet(isPresented: $showCourses) { CoursesView() }
            .confirmationDialog("翻译语言包还没下载", isPresented: $askDownload, titleVisibility: .visible) {
                Button("先下载翻译包（需 Wi-Fi，只要一次）") { readiness.downloadTranslation(pair, translator: translator) }
                Button("先开始，只出原文") { start() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("下载好以后，上课完全不用联网。")
            }
        }
        .task(id: pairID) { await readiness.refresh(pair, translator: translator) }
    }
}

struct CheckRow: View {
    let title: String
    let item: Readiness.Item
    let action: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 22)
            Text(title).frame(width: 96, alignment: .leading)
            Text(detail).font(.callout).foregroundStyle(.secondary)
            Spacer()
            if case .action(_, let label) = item, let action {
                Button(label, action: action).buttonStyle(.borderedProminent)
            }
        }
    }

    private var detail: String {
        switch item {
        case .checking: return "检查中…"
        case .ready(let s), .working(let s), .unavailable(let s): return s
        case .action(let s, _): return s
        }
    }

    @ViewBuilder private var icon: some View {
        switch item {
        case .checking, .working: ProgressView().controlSize(.small)
        case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .action: Image(systemName: "arrow.down.circle.fill").foregroundStyle(.orange)
        case .unavailable: Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }
}
