import SwiftUI
import UIKit

// 外观（1.4）：
// - 首页：浅色纸面 + 顶上一层“最近这门课”的颜色晕染，大字标题，课程封面和数据图形直接摆在页面上，不再一格一格的方框。
// - 上课页、一节课的页面、课程页：铺满这门课自己的颜色（同一色系由亮到深，不再混进固定的深蓝），白字。
// - 浮在内容上的按钮和控制条用玻璃：iPadOS 26 用系统的 Liquid Glass，更早的系统用毛玻璃。
// 每门课的颜色、小图和封面上的两个字和电脑版小霸王同一套规则（见 CourseLook.swift）。

extension Color {
    init(hex: String) {
        let c = RGB(hex: hex)
        self.init(red: c.r, green: c.g, blue: c.b)
    }
}

/// 0...1 的 RGB：用来从课程的三种颜色调出深浅
struct RGB: Equatable {
    var r: Double, g: Double, b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0
        r = Double((v >> 16) & 0xff) / 255
        g = Double((v >> 8) & 0xff) / 255
        b = Double(v & 0xff) / 255
    }

    func mix(_ o: RGB, _ t: Double) -> RGB { RGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
    /// 加黑：0 不变，1 全黑
    func shade(_ t: Double) -> RGB { mix(RGB(0, 0, 0), t) }
    /// 加白：0 不变，1 全白
    func tint(_ t: Double) -> RGB { mix(RGB(1, 1, 1), t) }
    var color: Color { Color(red: r, green: g, blue: b) }
    var ui: UIColor { UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1) }
}

/// 一门课的颜色：light 左上柔光、deep 右下柔光、base 底色（和电脑版同一组），其余都从这三种调出来
struct CourseArt {
    let light: RGB, deep: RGB, base: RGB

    init(_ name: String) {
        let a = CourseLook.art(name)
        light = RGB(hex: a[0]); deep = RGB(hex: a[1]); base = RGB(hex: a[2])
    }

    var c1: Color { light.color }
    var c2: Color { deep.color }
    var c3: Color { base.color }

    /// 课程色“房间”的 3×3 网格渐变：左上最亮，越往下越深（字幕在下半部分，白字始终看得清），
    /// 但最深也只压到六七成，不发黑
    var room: [Color] {
        let glow = light.mix(deep, 0.55)
        return [
            glow.shade(0.20).color, deep.shade(0.30).color, base.shade(0.42).color,
            deep.shade(0.46).color, base.shade(0.52).color, deep.shade(0.56).color,
            base.shade(0.62).color, deep.shade(0.66).color, base.shade(0.70).color
        ]
    }
    /// 浅色页面上用这门课的颜色写字（标签、小图标）
    var ink: Color { base.shade(0.22).color }
    /// 深色页面上的点缀（音量条、标签）
    var glow: Color { light.mix(deep, 0.2).tint(0.2).color }
}

enum Look {
    /// 首页纸面：苹果系统的浅灰白
    static let paper = Color(hex: "#f5f5f7")
    static let red = Color(hex: "#ff3b30")
    static let yellow = Color(hex: "#ffd23f")
    static let ink = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let sub = Color(red: 0.43, green: 0.43, blue: 0.45)
    static let faint = Color(red: 0.62, green: 0.62, blue: 0.65)
    /// 浅色页面上的提醒色（橙，比 Theme.warn 深，白底上看得清）
    static let warnInk = Color(hex: "#d4561c")
    /// 浅色页面上的三个圆环（苹果系统色，浅底上也看得清）
    static let ringRed = Color(hex: "#ff2d55")
    static let ringGreen = Color(hex: "#30c159")
    static let ringBlue = Color(hex: "#24a6e0")
    /// 还没有课的时候借用这个名字的颜色（橙色，和 App 图标一个色系）
    static let brandCourse = "经营"
}

// MARK: - 背景

/// 这门课的网格渐变（不铺满安全区，用在卡片里）
struct CourseMesh: View {
    let course: String
    var body: some View {
        MeshGradient(width: 3, height: 3, points: Self.points, colors: CourseArt(course).room)
    }

    static let points: [SIMD2<Float>] = [
        [0, 0], [0.55, 0], [1, 0],
        [0, 0.42], [0.62, 0.5], [1, 0.38],
        [0, 1], [0.4, 1], [1, 1]
    ]
}

/// 上课页、一节课的页面、课程页铺满的课程色。静止不动（上课一开一个多小时，不做动画省电）。
struct RoomBackground: View {
    let course: String
    var body: some View {
        CourseMesh(course: course).ignoresSafeArea()
    }
}

/// 首页背景：浅色纸面，顶上一层最近这门课的颜色
struct HomeBackdrop: View {
    let course: String
    var body: some View {
        let a = CourseArt(course)
        ZStack(alignment: .top) {
            Look.paper
            LinearGradient(stops: [
                .init(color: a.light.tint(0.28).color.opacity(0.95), location: 0),
                .init(color: a.light.tint(0.55).color.opacity(0.55), location: 0.45),
                .init(color: Look.paper.opacity(0), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: 620)
            RadialGradient(colors: [a.deep.tint(0.25).color.opacity(0.30), a.deep.color.opacity(0)],
                           center: .topTrailing, startRadius: 0, endRadius: 560)
                .frame(height: 620)
        }
        .ignoresSafeArea()
    }
}

// MARK: - 玻璃

extension View {
    /// 浮在内容上的玻璃。iPadOS 26 起用系统的 Liquid Glass；更早的系统用毛玻璃加一圈细边。
    @ViewBuilder
    func glassBackground<S: Shape>(_ shape: S, dark: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(dark ? 0.16 : 0.65), lineWidth: 1))
        }
        #else
        self.background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(Color.white.opacity(dark ? 0.16 : 0.65), lineWidth: 1))
        #endif
    }

    /// 课程色页面上的一块半透明面（不是浮层，只是把一组东西轻轻托起来）
    func roomPlate(_ radius: CGFloat = 20) -> some View {
        self.background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

// MARK: - 按钮

/// 实心胶囊按钮：开始上课（红）、结束（红）、白底黑字的主要按钮
struct SolidCapsule: ButtonStyle {
    var fill: Color = Look.red
    var foreground: Color = .white
    var height: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, fill: fill, foreground: foreground, height: height)
    }

    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        let fill: Color
        let foreground: Color
        let height: CGFloat
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: height >= 50 ? 19 : 16, weight: .semibold))
                .foregroundStyle(foreground)
                .padding(.horizontal, height >= 50 ? 24 : 18)
                .frame(height: height)
                .background(fill, in: Capsule())
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.snappy(duration: 0.2), value: configuration.isPressed)
        }
    }
}

/// 玻璃胶囊按钮
struct GlassCapsule: ButtonStyle {
    var dark = false
    var height: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, dark: dark, height: height)
    }

    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        let dark: Bool
        let height: CGFloat
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 16, weight: .semibold))
                .padding(.horizontal, 16)
                .frame(height: height)
                .glassBackground(Capsule(), dark: dark)
                .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
                .animation(.snappy(duration: 0.2), value: configuration.isPressed)
        }
    }
}

/// 圆形玻璃图标按钮；on = 这个开关现在是打开的（实心底）
struct GlassCircle: ButtonStyle {
    var size: CGFloat = 44
    var dark = false
    var on = false

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, size: size, dark: dark, on: on)
    }

    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        let size: CGFloat
        let dark: Bool
        let on: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            Group {
                if on {
                    configuration.label
                        .foregroundStyle(dark ? Color.black : Color.white)
                        .frame(width: size, height: size)
                        .background(dark ? Color.white : Look.ink, in: Circle())
                } else {
                    configuration.label
                        .frame(width: size, height: size)
                        .glassBackground(Circle(), dark: dark)
                }
            }
            .font(.system(size: size * 0.38, weight: .semibold))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
        }
    }
}

/// 一排胶囊分段按钮（选中的那个是实心底，切换时滑过去）
struct PillPicker<T: Hashable>: View {
    let items: [T]
    @Binding var selection: T
    var dark = true
    let title: (T) -> String
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let chosen = item == selection
                Button {
                    withAnimation(.snappy(duration: 0.28)) { selection = item }
                } label: {
                    Text(title(item))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(chosen ? (dark ? Color.black : Color.white) : (dark ? Color.white.opacity(0.85) : Look.ink))
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background {
                            if chosen {
                                Capsule().fill(dark ? Color.white : Look.ink)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassBackground(Capsule(), dark: dark)
    }
}

/// 页面上的小节标题
struct SectionTitle: View {
    let text: String
    var detail: String? = nil
    var dark = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(text).font(.title2.weight(.bold)).foregroundStyle(dark ? Color.white : Look.ink)
            if let detail {
                Text(detail).font(.subheadline.weight(.medium)).foregroundStyle(dark ? Color.white.opacity(0.6) : Look.sub)
            }
        }
    }
}

/// “正在说”旁边的音量条：老师说话时跳动，没声音时贴着底
struct LevelBars: View {
    let level: Float
    var color: Color = .white
    var active = true
    var height: CGFloat = 16
    private static let shape: [CGFloat] = [0.55, 0.85, 1.0, 0.75, 0.5]

    var body: some View {
        let v = active ? CGFloat(min(1, max(0, Double(level).squareRoot()))) : 0
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<5, id: \.self) { i in
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: max(3, height * (0.18 + 0.82 * v * Self.shape[i])))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.18), value: v)
        .accessibilityHidden(true)
    }
}

// MARK: - 课程小图和封面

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
            TopicShape(kind: kind).fill(Color.white.opacity(0.94), style: FillStyle(eoFill: false))
            if kind == .plane { SunShape().fill(Look.yellow) }
        }
    }
}

/// 课程封面：底色 + 左上、右下两团柔光 + 右上白色小图 + 左下两个字。
/// 小于 80 点时和电脑版一样：不画小图，两个字放大居中。
struct CourseCover: View {
    let name: String
    var size: CGFloat = 120
    var showIcon = true
    var showGlyph = true
    var corner: CGFloat? = nil

    var body: some View {
        let art = CourseArt(name)
        let small = size < 80
        let radius = corner ?? size * 0.22
        ZStack {
            art.c3
            RadialGradient(colors: [art.c1, art.c1.opacity(0)], center: UnitPoint(x: 0.22, y: 0.16), startRadius: 0, endRadius: size * 0.62)
            RadialGradient(colors: [art.c2, art.c2.opacity(0)], center: UnitPoint(x: 0.86, y: 0.84), startRadius: 0, endRadius: size * 0.70)
            if showIcon && !small {
                TopicIcon(kind: CourseLook.icon(name))
                    .frame(width: size * 0.42, height: size * 0.42)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(size * 0.10)
            }
            if showGlyph {
                Text(CourseLook.glyph(name))
                    .font(.system(size: size * (small ? 0.3 : 0.2), weight: .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, size * 0.08)
                    .padding(.bottom, small ? 0 : size * 0.07)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: small ? .center : .bottomLeading)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Color.white.opacity(0.16), lineWidth: max(0.5, size / 160)))
        .accessibilityHidden(true)
    }
}

// MARK: - 文字

/// 简单的 Markdown 显示：标题、列表、段落（电脑上的概括和课堂记录是 Markdown）
struct MarkdownText: View {
    let text: String
    var color: Color = .white
    var sub: Color = .white.opacity(0.7)
    var size: CGFloat = 17

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                switch b.kind {
                case 1:
                    Text(inline(b.text)).font(.system(size: size + 4, weight: .bold)).foregroundStyle(color).padding(.top, 8)
                case 2:
                    Text(inline(b.text)).font(.system(size: size, weight: .semibold)).foregroundStyle(color).padding(.top, 6)
                case 3:
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Circle().fill(sub).frame(width: 5, height: 5)
                            .alignmentGuide(.firstTextBaseline) { d in d[.bottom] + size * 0.22 }
                        Text(inline(b.text)).font(.system(size: size)).foregroundStyle(color)
                    }
                    .padding(.leading, CGFloat(b.indent) * 16)
                case 4:
                    Text(inline(b.text)).font(.system(size: size)).foregroundStyle(sub).padding(.leading, 12)
                        .overlay(alignment: .leading) { Capsule().fill(sub).frame(width: 3) }
                default:
                    Text(inline(b.text)).font(.system(size: size)).foregroundStyle(color)
                }
            }
        }
        .lineSpacing(3)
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
