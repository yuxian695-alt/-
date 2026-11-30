import SwiftUI

// 苹果风的外观：彩色壁纸、毛玻璃、课程颜色和课程封面。和电脑版小霸王同一套颜色。

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

/// 一门课的三种颜色：c1 左上柔光、c2 右下柔光、c3 底色
struct CourseArt {
    let c1: Color, c2: Color, c3: Color
    init(_ name: String) {
        let a = CourseLook.art(name)
        c1 = Color(hex: a[0]); c2 = Color(hex: a[1]); c3 = Color(hex: a[2])
    }
}

enum Look {
    static let base = Color(hex: "#eef0f6")
    static let red = Color(hex: "#ff3b30")
    static let yellow = Color(hex: "#ffd23f")
    static let ink = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let sub = Color(red: 0.43, green: 0.43, blue: 0.45)
    static let ringRed = Color(hex: "#fa114f")
    static let ringGreen = Color(hex: "#a6ff00")
    static let ringBlue = Color(hex: "#00d8fe")
}

/// 首页的浅色彩色壁纸：四团柔光
struct Wallpaper: View {
    var body: some View {
        GeometryReader { g in
            let m = max(g.size.width, g.size.height)
            ZStack {
                Look.base
                blob("#9fd0ff", at: UnitPoint(x: 0.10, y: 0.15), r: m * 0.42)
                blob("#ffc6a8", at: UnitPoint(x: 0.90, y: 0.10), r: m * 0.40)
                blob("#c9b8ff", at: UnitPoint(x: 0.72, y: 0.95), r: m * 0.46)
                blob("#b7f0d4", at: UnitPoint(x: 0.18, y: 0.98), r: m * 0.40)
            }
        }
        .ignoresSafeArea()
    }

    private func blob(_ hex: String, at p: UnitPoint, r: CGFloat) -> some View {
        RadialGradient(colors: [Color(hex: hex), Color(hex: hex).opacity(0)], center: p, startRadius: 0, endRadius: r)
    }
}

/// 上课页、课堂详情页铺满的课程色：深色渐变 + 两团课程色柔光
struct RoomBackground: View {
    let course: String
    var body: some View {
        let art = CourseArt(course)
        GeometryReader { g in
            let m = max(g.size.width, g.size.height)
            ZStack {
                LinearGradient(colors: [art.c3, Color(hex: "#141b6b")], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [art.c2, art.c2.opacity(0)], center: UnitPoint(x: 0.12, y: 0.10), startRadius: 0, endRadius: m * 0.55)
                RadialGradient(colors: [art.c1.opacity(0.85), art.c1.opacity(0)], center: UnitPoint(x: 0.92, y: 0.92), startRadius: 0, endRadius: m * 0.5)
                Color.black.opacity(0.12)
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// 首页的白色毛玻璃面板
    func glass(_ radius: CGFloat = 20, padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .background(Color.white.opacity(0.45), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.white.opacity(0.7), lineWidth: 1))
    }

    /// 课程色页面上的半透明白玻璃
    func roomGlass(_ radius: CGFloat = 18, padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .background(Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
    }
}

/// 课程小图（白色）。坐标照电脑版的 SVG 画。
struct TopicShape: Shape {
    let kind: CourseLook.Icon

    func path(in rect: CGRect) -> Path {
        // SVG 的 viewBox 是 -2 -2 106 104
        let s = min(rect.width / 106, rect.height / 104)
        let ox = rect.minX + (rect.width - 106 * s) / 2 + 2 * s
        let oy = rect.minY + (rect.height - 104 * s) / 2 + 2 * s
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: ox + x * s, y: oy + y * s, width: w * s, height: h * s) }
        var p = Path()
        func poly(_ xs: [CGFloat]) {
            p.move(to: pt(xs[0], xs[1]))
            stride(from: 2, to: xs.count, by: 2).forEach { p.addLine(to: pt(xs[$0], xs[$0 + 1])) }
            p.closeSubpath()
        }
        func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 0) {
            p.addRoundedRect(in: box(x, y, w, h), cornerSize: CGSize(width: r * s, height: r * s))
        }
        func oval(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) { p.addEllipse(in: box(cx - rx, cy - ry, rx * 2, ry * 2)) }
        switch kind {
        case .plane: poly([5, 62, 92, 12, 100, 20, 50, 58, 66, 92, 56, 96, 36, 66, 16, 76, 10, 72, 26, 60])
        case .chart: rr(8, 60, 16, 35, 4); rr(32, 35, 16, 60, 4); rr(56, 50, 16, 45, 4); rr(80, 10, 16, 85, 4)
        case .note:
            oval(30, 82, 14, 11); oval(82, 70, 14, 11); rr(40, 12, 6, 70); rr(92, 2, 6, 68)
            poly([40, 12, 98, 2, 98, 18, 40, 28])
        case .column: poly([5, 30, 50, 4, 95, 30]); rr(16, 38, 12, 44); rr(43, 38, 12, 44); rr(70, 38, 12, 44); rr(5, 86, 90, 10)
        case .bubble: rr(0, 5, 90, 62, 18); poly([20, 60, 14, 92, 46, 64])
        case .book: rr(10, 8, 36, 84, 5); rr(54, 8, 36, 84, 5)
        }
        return p
    }
}

/// 飞机图标右上角的小太阳
private struct SunShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width / 106, rect.height / 104)
        let ox = rect.minX + (rect.width - 106 * s) / 2 + 2 * s
        let oy = rect.minY + (rect.height - 104 * s) / 2 + 2 * s
        return Path(ellipseIn: CGRect(x: ox + 93 * s, y: oy + 9 * s, width: 10 * s, height: 10 * s))
    }
}

struct TopicIcon: View {
    let kind: CourseLook.Icon
    var body: some View {
        ZStack {
            TopicShape(kind: kind).fill(Color.white.opacity(0.93), style: FillStyle(eoFill: false))
            if kind == .plane { SunShape().fill(Look.yellow) }
        }
    }
}

/// 课程封面：底色 + 左上、右下两团柔光 + 右上白色小图 + 左下两个字
struct CourseCover: View {
    let name: String
    var size: CGFloat = 120
    var showIcon = true
    var showGlyph = true
    var corner: CGFloat? = nil

    var body: some View {
        let art = CourseArt(name)
        ZStack {
            art.c3
            RadialGradient(colors: [art.c1, art.c1.opacity(0)], center: UnitPoint(x: 0.22, y: 0.16), startRadius: 0, endRadius: size * 0.62)
            RadialGradient(colors: [art.c2, art.c2.opacity(0)], center: UnitPoint(x: 0.86, y: 0.84), startRadius: 0, endRadius: size * 0.70)
            if showIcon {
                TopicIcon(kind: CourseLook.icon(name))
                    .frame(width: size * 0.42, height: size * 0.42)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(size * 0.10)
            }
            if showGlyph {
                Text(CourseLook.glyph(name))
                    .font(.system(size: size * 0.2, weight: .black))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.leading, size * 0.09)
                    .padding(.bottom, size * 0.07)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner ?? size * 0.22, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// 简单的 Markdown 显示：标题、列表、段落（电脑上的概括和课堂记录是 Markdown）
struct MarkdownText: View {
    let text: String
    var color: Color = .white
    var sub: Color = .white.opacity(0.7)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                switch b.kind {
                case 1:
                    Text(inline(b.text)).font(.title3.weight(.bold)).foregroundStyle(color).padding(.top, 6)
                case 2:
                    Text(inline(b.text)).font(.headline).foregroundStyle(color).padding(.top, 4)
                case 3:
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(sub)
                        Text(inline(b.text)).foregroundStyle(color)
                    }
                    .padding(.leading, CGFloat(b.indent) * 14)
                case 4:
                    Text(inline(b.text)).foregroundStyle(sub).padding(.leading, 10)
                        .overlay(alignment: .leading) { Rectangle().fill(sub).frame(width: 2) }
                default:
                    Text(inline(b.text)).foregroundStyle(color)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private struct Block { var kind: Int; var text: String; var indent = 0 }

    private var blocks: [Block] {
        text.replacingOccurrences(of: "\r", with: "").split(separator: "\n", omittingEmptySubsequences: true).compactMap { raw in
            let line = String(raw)
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t == "---" { return nil }
            let indent = (line.prefix { $0 == " " }.count) / 2
            if t.hasPrefix("# ") { return Block(kind: 1, text: String(t.dropFirst(2))) }
            if t.hasPrefix("### ") { return Block(kind: 2, text: String(t.dropFirst(4))) }
            if t.hasPrefix("## ") { return Block(kind: 2, text: String(t.dropFirst(3))) }
            if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("• ") { return Block(kind: 3, text: String(t.dropFirst(2)), indent: indent) }
            if let r = t.range(of: #"^\d+[\.\)、] "#, options: .regularExpression) { return Block(kind: 3, text: String(t[r.upperBound...]), indent: indent) }
            if t.hasPrefix("> ") { return Block(kind: 4, text: String(t.dropFirst(2))) }
            return Block(kind: 0, text: t)
        }
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
