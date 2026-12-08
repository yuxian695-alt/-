import SwiftUI
import UniformTypeIdentifiers

/// 首页里点进去的地方
enum Route: Hashable {
    case local(UUID)                 // iPad 上的课堂记录（还没传到电脑、或想看星标和自己的录音）
    case remote(Int, RemoteTab)      // 电脑上的课堂记录
    case course(Int)                 // 一门课（电脑上的课程编号，0 = 未归类）
}

enum RemoteTab: String, Hashable, CaseIterable {
    case captions = "字幕", points = "要点", summary = "概括", mindmap = "导图", record = "记录", ai = "问 AI", notes = "笔记"
}

/// 首页（1.4 重新设计）：大标题 → “接着听”大横幅 → 本周圆环和这学期的数字 → 这学期的课（封面一排）→ 还没传到电脑 → 全部记录（按时间分组）。
/// 不再用一格一格的方框：数据直接画在页面上，列表行之间用细线隔开。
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

    private var pair: LanguagePair { LanguagePair.find(pairID) }

    /// 首页顶上晕染用哪门课的颜色：最近一节课
    private var heroCourse: String {
        if let l = library.lessons.first { return l.lookName }
        if let s = store.sessions.first { return s.course }
        return Look.brandCourse
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 38) {
                    header
                    banners
                    Hero(path: $path) { showStart = true }
                    week
                    coursesShelf
                    if !store.localOnly.isEmpty { localSection }
                    allRecords
                    footer
                }
                .padding(.horizontal, 28)
                .padding(.top, 10)
                .padding(.bottom, 40)
                .frame(maxWidth: 1180)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await library.refresh() }
            .background(HomeBackdrop(course: heroCourse))
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { r in
                switch r {
                case .local(let id): DetailView(id: id)
                case .remote(let id, let tab): RemoteDetailView(id: id, tab: tab)
                case .course(let id): CourseView(id: id)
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
        .demoRotation(statusBar: true)
        .task { await library.refresh() }
        .task(id: pairID) { await readiness.refresh(pair, translator: translator) }
        .onAppear {
            if Demo.screen != nil { course = "经营学原理" }
            switch Demo.screen ?? "" {
            case "detail": path = [.local(Demo.sessionID)]
            case "remote": path = [.remote(120, .captions)]
            case "course": path = [.course(3)]
            case "start": showStart = true
            case "settings": showSettings = true
            default: break
            }
            // 第一次打开：还没填云端密钥，直接打开设置（填密钥、连电脑）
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
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 16) {
                titleBlock
                Spacer(minLength: 16)
                actions
            }
            VStack(alignment: .leading, spacing: 16) {
                titleBlock
                actions
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(dateLine)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Look.sub)
            Text("课堂同传")
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(Look.ink)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
            }
            .buttonStyle(GlassCircle(size: 44))
            .accessibilityLabel("设置")
            if PCConfig.paired {
                Button { pickFile = true } label: {
                    Label("上传录音", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(GlassCapsule())
            }
            Button { showStart = true } label: {
                Label("开始上课", systemImage: "mic.fill")
            }
            .buttonStyle(SolidCapsule())
            .disabled(live.phase != .idle)
        }
        .foregroundStyle(Look.ink)
    }

    private var dateLine: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 EEEE"
        let listened = weekSeconds
        return df.string(from: Date()) + (listened >= 60 ? " · 本周听了 " + Self.hoursText(listened) : "")
    }

    static func hoursText(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        return m >= 60 ? "\(m / 60) 小时 \(m % 60) 分钟" : "\(m) 分钟"
    }

    @ViewBuilder private var banners: some View {
        switch library.link {
        case .offline(let why):
            Notice(icon: "wifi.slash", tint: Look.warnInk,
                   title: library.hasData ? "电脑没开，显示的是上次同步的记录" : "连不上电脑",
                   detail: why + (library.lastSync.map { "，上次同步 " + Self.ago($0) } ?? ""),
                   action: "重试") { Task { await library.refresh() } }
        case .notSet:
            if !store.sessions.isEmpty {
                Notice(icon: "desktopcomputer", tint: .blue, title: "连上电脑，就能看到电脑上的全部课",
                       detail: "在设置里填电脑地址和配对码；电脑会把每节课精翻、写好概括和思维导图", action: "去设置") { showSettings = true }
            }
        case .fresh:
            if library.syncing && !library.hasData {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在从电脑读课程…").foregroundStyle(Look.sub)
                }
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

    // MARK: 本周 / 这学期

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

    private var week: some View {
        let w = weekLessons
        let total = max(1, w.count + weekLocal.count)
        let summed = Double(w.filter(\.summaryReady).count + weekLocal.filter { $0.summary != nil }.count) / Double(total)
        let caps = w.reduce(0) { $0 + $1.captions } + weekLocal.reduce(0) { $0 + $1.lines.count }
        let done = w.reduce(0) { $0 + $1.translated } + weekLocal.reduce(0) { $0 + $1.lines.filter { !$0.target.isEmpty }.count }
        let count = library.lessons.count + store.localOnly.count
        let secs = library.lessons.reduce(0) { $0 + $1.duration } + store.localOnly.reduce(0) { $0 + $1.duration }
        let courses = Set(library.courses.filter { $0.id != 0 }.map(\.name) + store.localOnly.map(\.course).filter { !$0.isEmpty }).count
        return WeekStrip(listen: weekSeconds / (8 * 3600),
                         summary: w.isEmpty && weekLocal.isEmpty ? 0 : summed,
                         translated: caps == 0 ? 0 : Double(done) / Double(caps),
                         listenText: String(format: "%.1f / 8 小时", weekSeconds / 3600),
                         lessons: count, hours: secs / 3600, courses: courses,
                         synced: library.lastSync.map { "和电脑同步于 " + Self.ago($0) })
    }

    // MARK: 这学期的课

    private var courseNames: [String] {
        var seen = Set<String>(), out: [String] = []
        for n in library.courses.filter({ $0.id != 0 }).map(\.name) + store.courses.map(\.name) where !n.isEmpty && seen.insert(n).inserted {
            out.append(n)
        }
        return out
    }

    @ViewBuilder private var coursesShelf: some View {
        if !library.courses.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle(text: "这学期的课", detail: "\(library.courses.filter { $0.id != 0 }.count) 门")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 20) {
                        ForEach(library.courses) { c in
                            NavigationLink(value: Route.course(c.id)) {
                                VStack(alignment: .leading, spacing: 8) {
                                    CourseCover(name: c.lookName, size: 156)
                                        .shadow(color: .black.opacity(0.14), radius: 14, y: 8)
                                    Text(c.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Look.ink)
                                        .lineLimit(1)
                                    Text("\(c.lessons) 节课")
                                        .font(.caption)
                                        .foregroundStyle(Look.sub)
                                }
                                .frame(width: 156, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 6)
                }
                .scrollClipDisabled()
                .padding(.horizontal, -28)
            }
        }
    }

    // MARK: 还没传到电脑

    private var localSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(text: PCConfig.paired ? "还没传到电脑" : "这台 iPad 上的课", detail: "\(store.localOnly.count) 节")
                Spacer()
                if PCConfig.paired, store.localOnly.contains(where: { store.canSend($0) }) {
                    Button("全部传到电脑") {
                        for s in store.localOnly where store.canSend(s) { store.sendToPC(s.id) }
                    }
                    .buttonStyle(GlassCapsule(height: 36))
                    .foregroundStyle(Look.ink)
                }
            }
            RowStack(store.localOnly) { s in
                NavigationLink(value: Route.local(s.id)) {
                    LessonRow(course: s.course, title: s.title, subtitle: Self.localSubtitle(s),
                              note: s.pcNote, noteWarn: s.pcState == "failed", busy: s.pcState == "uploading")
                }
                .buttonStyle(.plain)
            }
        }
    }

    static func localSubtitle(_ s: ClassSession) -> String {
        var parts = [CourseLook.isUnfiled(s.course) ? "未归类" : s.course, TextTools.clock(s.duration), "\(s.lines.count) 句"]
        if s.summary != nil { parts.append("已概括") }
        return parts.joined(separator: " · ")
    }

    // MARK: 全部记录

    private struct RecordGroup: Identifiable {
        let id: String
        var lessons: [RemoteLesson]
    }

    private var recordGroups: [RecordGroup] {
        var out: [RecordGroup] = []
        for l in library.lessons {
            let k = Self.groupName(l.date)
            if out.last?.id == k { out[out.count - 1].lessons.append(l) } else { out.append(RecordGroup(id: k, lessons: [l])) }
        }
        return out
    }

    static func groupName(_ d: Date?) -> String {
        guard let d else { return "更早" }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "今天" }
        if cal.isDateInYesterday(d) { return "昨天" }
        if d >= weekStart { return "本周" }
        if d >= weekStart.addingTimeInterval(-7 * 86400) { return "上周" }
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = cal.isDate(d, equalTo: Date(), toGranularity: .year) ? "M月" : "yyyy年M月"
        return df.string(from: d)
    }

    @ViewBuilder private var allRecords: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(text: "全部记录", detail: library.lessons.isEmpty ? nil : "\(library.lessons.count) 节")
                Spacer()
                if library.syncing { ProgressView().controlSize(.small) }
            }
            if library.lessons.isEmpty {
                let synced = store.sessions.filter(\.onPC)
                if synced.isEmpty {
                    Text(store.localOnly.isEmpty
                         ? "还没有课堂记录。点右上角「开始上课」，下课后记录会出现在这里。"
                         : (PCConfig.paired ? "电脑上的课同步过来以后会显示在这里。" : "在设置里连上电脑后，电脑上的全部课都会显示在这里。"))
                        .font(.callout)
                        .foregroundStyle(Look.sub)
                        .padding(.top, 4)
                } else {
                    // 电脑从没同步成功过：先显示 iPad 上已经传过电脑的课
                    RowStack(synced) { s in
                        NavigationLink(value: Route.local(s.id)) {
                            LessonRow(course: s.course, title: s.title, subtitle: Self.localSubtitle(s))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                ForEach(recordGroups) { g in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(g.id)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Look.sub)
                            .padding(.top, 14)
                            .padding(.bottom, 2)
                        RowStack(g.lessons) { l in
                            NavigationLink(value: Route.remote(l.id, .captions)) {
                                LessonRow(course: l.lookName, title: l.title.isEmpty ? "课堂记录" : l.title,
                                          subtitle: Self.remoteSubtitle(l),
                                          status: l.summaryReady ? "已概括" : (l.summaryStatus.isEmpty ? nil : l.summaryStatus),
                                          statusColor: l.summaryReady ? Look.ringGreen : nil)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    static func remoteSubtitle(_ l: RemoteLesson) -> String {
        var parts = [l.courseName]
        if let d = l.date {
            let df = DateFormatter(); df.locale = Locale(identifier: "zh_CN"); df.dateFormat = "M月d日 EEE HH:mm"
            parts.append(df.string(from: d))
        }
        if l.duration > 0 { parts.append(TextTools.clock(l.duration)) }
        parts.append("\(l.captions) 句")
        return parts.joined(separator: " · ")
    }

    private var footer: some View {
        Text(footerText)
            .font(.caption)
            .foregroundStyle(Look.faint)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
    }

    private var footerText: String {
        var parts = ["课堂同传 " + AppInfo.version]
        if let s = library.lastSync { parts.append("和电脑同步于 " + Self.ago(s)) }
        return parts.joined(separator: " · ")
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

/// App 的版本号（设置页、首页底部显示）
enum AppInfo {
    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return v.isEmpty ? "1.4.2" : (b.isEmpty ? v : "\(v)（\(b)）")
    }
}

// MARK: - 首页的零件

private struct Notice: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String?
    let action: String
    let run: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold)).foregroundStyle(Look.ink)
                if let detail { Text(detail).font(.caption).foregroundStyle(Look.sub) }
            }
            Spacer()
            Button(action, action: run)
                .buttonStyle(GlassCapsule(height: 34))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassBackground(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// “接着听”：最新一节课，铺这门课的颜色。还没有课时是“第一节课从这里开始”。
private struct Hero: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var store: Store
    @Binding var path: [Route]
    let start: () -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        if let l = library.lessons.first {
            let d = library.latest?.id == l.id ? library.latest : nil
            let timed = (d?.points ?? []).prefix(3).map { ($0.text, $0.at) }
            let plain = (d?.headlinePoints ?? []).prefix(3).map { ($0, Optional<Double>.none) }
            card(course: l.lookName, eyebrow: "接着听 · " + l.courseName,
                 title: l.title.isEmpty ? "课堂记录" : l.title,
                 meta: Self.meta(l.date, l.duration, extra: d.map { "\($0.captions.count) 句字幕" }),
                 topic: d?.topic,
                 points: timed.isEmpty ? Array(plain) : Array(timed),
                 keywords: Array((d?.keywords ?? []).prefix(4)),
                 open: { path.append(.remote(l.id, .captions)) },
                 ask: { path.append(.remote(l.id, .ai)) })
        } else if let s = store.sessions.first {
            let pts = (s.summary ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("- ") }.map { (String($0.dropFirst(2)), Optional<Double>.none) }
            card(course: s.course, eyebrow: "接着听 · " + (CourseLook.isUnfiled(s.course) ? "未归类" : s.course),
                 title: s.title, meta: Self.meta(s.started, s.duration, extra: "\(s.lines.count) 句字幕"),
                 topic: nil, points: Array(pts.prefix(3)), keywords: [],
                 open: { path.append(.local(s.id)) }, ask: nil)
        } else {
            welcome
        }
    }

    static func meta(_ when: Date?, _ duration: Double, extra: String?) -> String {
        var parts: [String] = []
        if let when {
            let df = DateFormatter()
            df.locale = Locale(identifier: "zh_CN")
            df.dateFormat = "M月d日 EEE HH:mm"
            parts.append(df.string(from: when))
        }
        if duration > 0 { parts.append(HomeView.hoursText(duration)) }
        if let extra { parts.append(extra) }
        return parts.joined(separator: " · ")
    }

    private func card(course: String, eyebrow: String, title: String, meta: String, topic: String?,
                      points: [(String, Double?)], keywords: [String],
                      open: @escaping () -> Void, ask: (() -> Void)?) -> some View {
        HStack(alignment: .center, spacing: 30) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(eyebrow)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                    Text(title)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Text(meta)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                }
                if let topic, !topic.isEmpty {
                    Text(topic)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(2)
                }
                if points.isEmpty {
                    Text("电脑整理好以后，这里会显示这节课的要点")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                            PointRow(text: p.0, at: p.1)
                                .lineLimit(2)
                        }
                    }
                }
                if !keywords.isEmpty {
                    Chips(items: keywords)
                }
                HStack(spacing: 10) {
                    Button(action: open) {
                        Label("看双语字幕", systemImage: "captions.bubble.fill")
                    }
                    .buttonStyle(SolidCapsule(fill: .white, foreground: .black))
                    if let ask {
                        Button(action: ask) {
                            Label("问 AI", systemImage: "sparkles")
                        }
                        .buttonStyle(SolidCapsule(fill: Color.white.opacity(0.18), foreground: .white))
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            if sizeClass != .compact {
                CourseCover(name: course, size: 188)
                    .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
            }
        }
        .padding(30)
        .background(CourseMesh(course: course))
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 24, y: 12)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("第一节课，从这里开始")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 12) {
                step(1, "点「开始上课」，选这节是什么课")
                step(2, "把 iPad 放在离老师近一点的地方；锁屏、切到别的 App 都会继续录")
                step(3, "下课点「结束」，整节课的双语字幕、录音和星标都存在这里")
            }
            Button(action: start) {
                Label("开始上课", systemImage: "mic.fill")
            }
            .buttonStyle(SolidCapsule(fill: .white, foreground: .black))
            .padding(.top, 4)
        }
        .padding(30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CourseMesh(course: Look.brandCourse))
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 24, y: 12)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(.black)
                .frame(width: 26, height: 26)
                .background(Look.yellow, in: Circle())
            Text(text).font(.body.weight(.medium)).foregroundStyle(.white)
        }
    }
}

/// 本周三个圆环（红 听课时间 / 8 小时，绿 已概括，蓝 字幕已翻译）+ 这学期的数字。直接画在页面上。
private struct WeekStrip: View {
    let listen: Double
    let summary: Double
    let translated: Double
    let listenText: String
    let lessons: Int
    let hours: Double
    let courses: Int
    let synced: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionTitle(text: "本周")
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 34) {
                    rings
                    legends
                    Rectangle().fill(Color.black.opacity(0.08)).frame(width: 1, height: 112)
                    semester
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 26) {
                    HStack(alignment: .center, spacing: 28) {
                        rings
                        legends
                    }
                    semester
                }
            }
        }
    }

    private var rings: some View {
        ZStack {
            ring(listen, Look.ringRed, 128)
            ring(summary, Look.ringGreen, 94)
            ring(translated, Look.ringBlue, 60)
        }
        .frame(width: 136, height: 136)
        .accessibilityElement()
        .accessibilityLabel("本周：听课 \(listenText)，已概括 \(Self.percent(summary))，已翻译 \(Self.percent(translated))")
    }

    private func ring(_ value: Double, _ color: Color, _ d: CGFloat) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.16), lineWidth: 13)
            Circle()
                .trim(from: 0, to: min(1, max(0.001, value)))
                .stroke(color, style: StrokeStyle(lineWidth: 13, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: d, height: d)
    }

    private var legends: some View {
        VStack(alignment: .leading, spacing: 12) {
            legend(Look.ringRed, "听课", listenText)
            legend(Look.ringGreen, "已概括", Self.percent(summary))
            legend(Look.ringBlue, "已翻译", Self.percent(translated))
        }
    }

    private func legend(_ color: Color, _ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 54, alignment: .leading)
            Text(value)
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .foregroundStyle(Look.ink)
        }
    }

    private var semester: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("这学期")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Look.sub)
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                stat("\(lessons)", "节课")
                stat(String(format: "%.0f", hours), "小时")
                stat("\(courses)", "门课")
            }
            if let synced {
                Text(synced).font(.caption).foregroundStyle(Look.faint)
            }
        }
    }

    private func stat(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(.system(size: 42, weight: .bold, design: .rounded))
                .foregroundStyle(Look.ink)
            Text(unit)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Look.sub)
        }
    }

    static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}

/// 点“开始上课”弹出来：点封面选课、选语言、上课前检查、开始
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
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("这节是什么课？").font(.title3.weight(.bold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 18) {
                                ForEach(names + [""], id: \.self) { name in choice(name) }
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                        }
                        .scrollClipDisabled()
                        .padding(.horizontal, -24)
                        Button { showCourses = true } label: {
                            Label("课程和术语表", systemImage: "character.book.closed")
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    HStack {
                        Text("语言").font(.title3.weight(.bold))
                        Spacer()
                        Picker("语言", selection: $pairID) {
                            ForEach(LanguagePair.all) { p in Text(p.label).tag(p.id) }
                        }
                        .pickerStyle(.menu)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("上课前检查").font(.title3.weight(.bold))
                        VStack(spacing: 0) { checks }
                            .padding(.horizontal, 16)
                            .background(Color(uiColor: .secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
                .padding(24)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            // “开始上课”钉在最下面：每节课都要点，不用往下滑找
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    Button { go() } label: {
                        Label("开始上课", systemImage: "mic.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SolidCapsule(height: 56))
                    Text("把 iPad 放在离老师近一点的地方。可以切到别的 App 或锁屏，录音不会停；点字幕加星标，下课点「结束」自动保存。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .padding(.bottom, 10)
                .background(.bar)
            }
            .navigationTitle("开始上课")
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

    private func go() {
        let appleTranslates = !PCConfig.enabled && !(CloudConfig.enabled && CloudConfig.canTranslate)
        if readiness.translationNeedsDownload && appleTranslates { askDownload = true } else { start() }
    }

    private func choice(_ name: String) -> some View {
        let chosen = name == course
        return Button {
            withAnimation(.snappy(duration: 0.25)) { course = name }
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                CourseCover(name: name, size: 100)
                    .padding(4)
                    .overlay(
                        RoundedRectangle(cornerRadius: 100 * 0.22 + 4, style: .continuous)
                            .stroke(chosen ? Look.ink : Color.clear, lineWidth: 3)
                    )
                    .overlay(alignment: .topTrailing) {
                        if chosen {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title2)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Color.white, Look.ink)
                                .offset(x: 6, y: -6)
                        }
                    }
                Text(name.isEmpty ? "未归类" : name)
                    .font(.subheadline.weight(chosen ? .bold : .medium))
                    .foregroundStyle(Look.ink)
                    .lineLimit(1)
                    .frame(width: 108, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name.isEmpty ? "未归类" : name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder private var checks: some View {
        if CloudConfig.enabled {
            CheckRow(title: "云端识别", item: .ready("Deepgram 听写，不用电脑，熄屏也继续"), action: nil)
            Divider()
            CheckRow(title: "翻译", item: CloudConfig.canTranslate ? .ready("云端翻译模型") : .unavailable("没填翻译密钥，改用苹果翻译"), action: nil)
            Divider()
            CheckRow(title: "电脑", item: PCConfig.paired ? .ready("下课后整节课交给电脑存档整理") : .unavailable("没配对电脑，课只存在这台设备上"), action: nil)
        } else {
            if CloudConfig.engine == "cloud" {
                CheckRow(title: "云端识别", item: .unavailable("还没填 Deepgram 密钥，这节课用下面的方式识别（在设置里填）"), action: nil)
                Divider()
            }
            CheckRow(title: "电脑", item: PCConfig.enabled ? .ready("声音传回电脑识别翻译") : .unavailable("没连电脑，只用 iPad 本机识别翻译"), action: nil)
            Divider()
            CheckRow(title: "语音识别", item: readiness.speech) { Task { await readiness.downloadSpeech(pair) } }
            Divider()
            CheckRow(title: "翻译", item: readiness.translation) { readiness.downloadTranslation(pair, translator: translator) }
        }
        Divider()
        CheckRow(title: "课后 AI", item: readiness.ai, action: nil)
    }
}

struct CheckRow: View {
    let title: String
    let item: Readiness.Item
    let action: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            icon.frame(width: 22)
            Text(title).font(.body.weight(.medium)).frame(width: 84, alignment: .leading)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if case .action(_, let label) = item, let action {
                Button(label, action: action).buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 13)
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
