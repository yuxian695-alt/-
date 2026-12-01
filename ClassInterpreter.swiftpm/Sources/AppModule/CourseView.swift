import SwiftUI

/// 一门课（1.4 新增）：从首页“这学期的课”点封面进来，像音乐 App 里的一张专辑。
/// 整页铺这门课的颜色：大封面 + 课名 + 这门课的数字 + 每节课的时长条，下面是这门课的每一节。
struct CourseView: View {
    let id: Int
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var store: Store

    private var course: RemoteCourse? { library.courses.first { $0.id == id } }
    private var lessons: [RemoteLesson] { library.lessons.filter { $0.course == id } }
    private var lookName: String { course?.lookName ?? "" }

    /// 这门课还在 iPad 上、没到电脑的课（按课名对）
    private var localOnly: [ClassSession] {
        guard id != 0, let name = course?.name else { return store.localOnly.filter { CourseLook.isUnfiled($0.course) } }
        return store.localOnly.filter { $0.course == name }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                header
                if lessons.count >= 2 { rhythm }
                if !localOnly.isEmpty { localSection }
                list
            }
            .padding(.horizontal, 28)
            .padding(.top, 8)
            .padding(.bottom, 40)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background(RoomBackground(course: lookName))
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private var header: some View {
        let ko = course?.ko ?? ""
        let secs = lessons.reduce(0) { $0 + $1.duration }
        let summed = lessons.filter(\.summaryReady).count
        var meta = ["\(lessons.count) 节课", HomeView.hoursText(secs)]
        if !lessons.isEmpty { meta.append("已概括 \(summed) 节") }
        return LessonHeader(course: lookName, eyebrow: ko.isEmpty ? "课程" : ko, title: course?.name ?? "课程",
                            meta: meta.joined(separator: " · "), coverSize: 176) {
            if let first = lessons.first {
                NavigationLink(value: Route.remote(first.id, .captions)) {
                    Label("最新一节", systemImage: "play.fill")
                }
                .buttonStyle(SolidCapsule(fill: .white, foreground: .black))
                NavigationLink(value: Route.remote(first.id, .ai)) {
                    Label("问 AI", systemImage: "sparkles")
                }
                .buttonStyle(SolidCapsule(fill: Color.white.opacity(0.18), foreground: .white))
            }
        }
    }

    /// 这门课每节课的时长：一根一根竖条，从早到晚；电脑写好概括的那几节是实心的
    private var rhythm: some View {
        let recent = Array(lessons.prefix(24).reversed())
        let longest = max(1, recent.map(\.duration).max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(text: "每节课", detail: "高度是时长，实心的已经概括好", dark: true)
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(recent) { l in
                    NavigationLink(value: Route.remote(l.id, .captions)) {
                        Capsule()
                            .fill(Color.white.opacity(l.summaryReady ? 0.9 : 0.3))
                            .frame(width: 14, height: max(10, 72 * CGFloat(l.duration / longest)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l.title.isEmpty ? "一节课" : l.title)
                }
            }
            .frame(height: 76, alignment: .bottom)
            if let first = recent.first?.date, let last = recent.last?.date {
                Text(Self.day(first) + " – " + Self.day(last))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    private var localSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "还在 iPad 上", detail: "\(localOnly.count) 节", dark: true)
            RowStack(localOnly, dark: true) { s in
                NavigationLink(value: Route.local(s.id)) {
                    LessonRow(course: s.course, title: s.title, subtitle: HomeView.localSubtitle(s),
                              note: s.pcNote, noteWarn: s.pcState == "failed", busy: s.pcState == "uploading", dark: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "全部", detail: lessons.isEmpty ? nil : "\(lessons.count) 节", dark: true)
            if lessons.isEmpty {
                Text("电脑上这门课还没有记录。")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.65))
            } else {
                RowStack(lessons, dark: true) { l in
                    NavigationLink(value: Route.remote(l.id, .captions)) {
                        LessonRow(course: l.lookName, title: l.title.isEmpty ? "课堂记录" : l.title,
                                  subtitle: Self.subtitle(l),
                                  status: l.summaryReady ? "已概括" : (l.summaryStatus.isEmpty ? nil : l.summaryStatus),
                                  statusColor: l.summaryReady ? Color.white : nil,
                                  dark: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    static func subtitle(_ l: RemoteLesson) -> String {
        var parts: [String] = []
        if let d = l.date {
            let df = DateFormatter(); df.locale = Locale(identifier: "zh_CN"); df.dateFormat = "M月d日 EEE HH:mm"
            parts.append(df.string(from: d))
        }
        if l.duration > 0 { parts.append(TextTools.clock(l.duration)) }
        parts.append("\(l.captions) 句")
        return parts.joined(separator: " · ")
    }

    static func day(_ d: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日"
        return df.string(from: d)
    }
}
