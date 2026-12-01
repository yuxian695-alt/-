import SwiftUI

// 课后页面（iPad 上的课、电脑上的课、课程页、首页列表）共用的零件：
// 页头、双语字幕行、底部浮着的播放器（进度条上钉着星标和要点）、列表行、标签。

// MARK: - 播放器

/// 时间线上的一个记号：星标（黄，在进度条上方）或电脑整理的要点（白，在进度条下方）
struct TimelineMark: Identifiable, Hashable {
    let id: String
    let at: Double
    let star: Bool
}

/// 回听进度条：整节课一条线，星标和要点钉在上面，点哪儿、拖到哪儿就从哪儿放
struct TimelineBar: View {
    let position: Double
    let duration: Double
    let marks: [TimelineMark]
    let seek: (Double) -> Void
    @State private var dragging: Double?

    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width)
            let total = max(duration, 1)
            let shown = dragging ?? position
            let x = CGFloat(min(1, max(0, shown / total))) * w
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2)).frame(height: 5)
                Capsule().fill(Color.white.opacity(0.88)).frame(width: max(5, x), height: 5)
                ForEach(marks) { m in
                    let mx = CGFloat(min(1, max(0, m.at / total))) * w
                    Circle()
                        .fill(m.star ? Look.yellow : Color.white.opacity(0.85))
                        .frame(width: m.star ? 7 : 5, height: m.star ? 7 : 5)
                        .offset(x: mx - (m.star ? 3.5 : 2.5), y: m.star ? -9 : 9)
                }
                Circle()
                    .fill(Color.white)
                    .frame(width: dragging == nil ? 13 : 17, height: dragging == nil ? 13 : 17)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .offset(x: x - (dragging == nil ? 6.5 : 8.5))
            }
            .frame(width: w, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in dragging = Double(min(1, max(0, v.location.x / w))) * total }
                    .onEnded { v in
                        let t = Double(min(1, max(0, v.location.x / w))) * total
                        dragging = nil
                        seek(t)
                    }
            )
        }
        .frame(height: 34)
        .accessibilityElement()
        .accessibilityLabel("播放进度")
        .accessibilityValue(TextTools.clock(position))
    }
}

/// 底部浮着的播放器：播放/暂停、时间线、倍速
struct MiniPlayer: View {
    @ObservedObject var player: Player
    var marks: [TimelineMark] = []

    var body: some View {
        HStack(spacing: 12) {
            Button { player.toggle() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 44, height: 44)
                    .background(Color.white, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.playing ? "暂停" : "播放")
            Text(TextTools.clock(player.position))
                .font(.footnote.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .frame(minWidth: 54, alignment: .trailing)
            TimelineBar(position: player.position, duration: player.duration, marks: marks) { t in player.seek(t) }
            Text(TextTools.clock(player.duration))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
                .frame(minWidth: 54, alignment: .leading)
            Menu {
                ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { r in
                    Button(String(format: "%g×", r)) { player.rate = r }
                }
            } label: {
                Text(String(format: "%g×", player.rate))
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 32)
                    .background(Color.white.opacity(0.16), in: Capsule())
            }
            .accessibilityLabel("播放速度")
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .glassBackground(Capsule(), dark: true)
        .frame(maxWidth: 820)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}

// MARK: - 页头

/// 一节课（或一门课）的页头：大封面 + 课程 + 大标题 + 一行信息 + 按钮
struct LessonHeader<Actions: View>: View {
    let course: String
    let eyebrow: String
    let title: String
    let meta: String
    let note: String?
    let coverSize: CGFloat
    let actions: Actions

    init(course: String, eyebrow: String, title: String, meta: String, note: String? = nil, coverSize: CGFloat = 132,
         @ViewBuilder actions: () -> Actions) {
        self.course = course
        self.eyebrow = eyebrow
        self.title = title
        self.meta = meta
        self.note = note
        self.coverSize = coverSize
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            CourseCover(name: course, size: coverSize)
                .shadow(color: .black.opacity(0.32), radius: 18, y: 10)
            VStack(alignment: .leading, spacing: 6) {
                Text(eyebrow)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                Text(title)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                Text(meta)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(2)
                if let note, !note.isEmpty {
                    Label(note, systemImage: "desktopcomputer")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(2)
                }
                HStack(spacing: 10) { actions }
                    .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 字幕行

/// 一句双语字幕（课后看）：左边时间（点了从这句放），中文粗体，韩语小字在上；正在放的那句有底色
struct TranscriptRow: View {
    let time: Double
    let source: String
    let target: String
    var starred = false
    var current = false
    let fontSize: Double
    var showSource = true
    var canPlay = false
    var play: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Button(action: play) {
                Text(TextTools.clock(time))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(current ? Look.yellow : Color.white.opacity(canPlay ? 0.72 : 0.42))
                    .frame(width: 60, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(!canPlay)
            .accessibilityLabel(canPlay ? "从 \(TextTools.clock(time)) 开始放" : TextTools.clock(time))
            VStack(alignment: .leading, spacing: 5) {
                if showSource && !source.isEmpty {
                    Text(source)
                        .font(.system(size: max(13, fontSize * 0.56)))
                        .foregroundStyle(Color.white.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(target.isEmpty ? "（还没翻译）" : target)
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(target.isEmpty ? Color.white.opacity(0.45) : Color.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if starred {
                Image(systemName: "star.fill")
                    .font(.footnote)
                    .foregroundStyle(Look.yellow)
                    .accessibilityLabel("星标")
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background {
            if current {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.11))
            }
        }
        .animation(.easeOut(duration: 0.2), value: current)
    }
}

/// 一条要点：左边是时间（点了跳到那句），没有时间就是一个黄点
struct PointRow: View {
    let text: String
    let at: Double?
    var go: ((Double) -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let at {
                let chip = Text(TextTools.clock(at))
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Look.yellow, in: Capsule())
                if let go {
                    Button { go(at) } label: { chip }
                        .buttonStyle(.plain)
                        .accessibilityLabel("跳到 \(TextTools.clock(at))")
                } else {
                    chip
                }
            } else {
                Circle().fill(Look.yellow).frame(width: 7, height: 7)
            }
            Text(text)
                .font(.body)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 列表

/// 列表里的一节课：小封面 + 标题 + 一行信息 + 右边的状态。各行之间是细线，不再一行一个方框。
struct LessonRow: View {
    let course: String
    let title: String
    let subtitle: String
    var status: String? = nil
    var statusColor: Color? = nil
    var note: String? = nil
    var noteWarn = false
    var busy = false
    var dark = false

    var body: some View {
        HStack(spacing: 16) {
            CourseCover(name: course, size: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(dark ? Color.white : Look.ink)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(dark ? Color.white.opacity(0.62) : Look.sub)
                    .lineLimit(1)
                if let note, !note.isEmpty {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(noteWarn ? (dark ? Theme.warn : Look.warnInk) : (dark ? Color.white.opacity(0.62) : Look.sub))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if busy { ProgressView().controlSize(.small) }
            if let status {
                Text(status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusColor ?? (dark ? Color.white.opacity(0.62) : Look.sub))
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(dark ? Color.white.opacity(0.4) : Look.faint)
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

/// 把一组行用细线隔开
struct RowStack<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let dark: Bool
    let inset: CGFloat
    let row: (Item) -> Row

    init(_ items: [Item], dark: Bool = false, inset: CGFloat = 70, @ViewBuilder row: @escaping (Item) -> Row) {
        self.items = items
        self.dark = dark
        self.inset = inset
        self.row = row
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                row(item)
                if i < items.count - 1 {
                    Rectangle()
                        .fill(dark ? Color.white.opacity(0.1) : Color.black.opacity(0.08))
                        .frame(height: 0.5)
                        .padding(.leading, inset)
                }
            }
        }
    }
}

// MARK: - 标签

/// 一串标签（关键词），自动换行
struct Chips: View {
    let items: [String]
    var dark = true

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { t in
                Text(t)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(dark ? Color.white : Look.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(dark ? Color.white.opacity(0.14) : Color.black.opacity(0.06), in: Capsule())
            }
        }
    }
}

/// 从左到右排，排不下就换行
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
