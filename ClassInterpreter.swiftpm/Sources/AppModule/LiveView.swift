import SwiftUI

/// 上课页（1.4 重新设计）
///
/// 字幕像歌词一样排：最新的话永远出现在屏幕下方同一个位置，旧的往上一句比一句淡，眼睛不用到处找。
/// - 竖屏：顶上一条玻璃控制条，下面全是字幕；“星标和笔记”按需从右边拉出来。
/// - 横屏：左边一栏是这门课（封面、计时、暂停/结束、星标和笔记），右边是字幕。
/// 背景是这门课的颜色，静止不动；屏幕上会动的只有字幕、音量条和计时。
struct LiveView: View {
    @EnvironmentObject var live: LiveController
    @AppStorage(Prefs.fontSize) private var fontSize = 30.0
    @AppStorage(Prefs.showSource) private var showSource = true
    @AppStorage("livePanel") private var showPanel = false
    @State private var confirmStop = false

    var body: some View {
        GeometryReader { g in
            let landscape = g.size.width > g.size.height && g.size.width >= 900
            ZStack {
                RoomBackground(course: live.courseName)
                if landscape {
                    HStack(spacing: 0) {
                        LiveRail(confirmStop: $confirmStop, fontSize: $fontSize, showSource: $showSource)
                            .frame(width: min(370, g.size.width * 0.31))
                        stage
                    }
                } else {
                    VStack(spacing: 0) {
                        LiveTopBar(confirmStop: $confirmStop, fontSize: $fontSize, showSource: $showSource, showPanel: $showPanel)
                        HStack(spacing: 0) {
                            stage
                            if showPanel {
                                LivePanel()
                                    .frame(width: min(340, g.size.width * 0.42))
                                    .transition(.move(edge: .trailing).combined(with: .opacity))
                            }
                        }
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .confirmationDialog("下课了吗？", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("结束并保存", role: .destructive) { Task { await live.stop() } }
            Button("继续上课", role: .cancel) {}
        } message: {
            Text("录音、字幕、星标和笔记都会存好。")
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .demoRotation()
    }

    @ViewBuilder private var stage: some View {
        VStack(spacing: 0) {
            LiveBanners()
            switch live.phase {
            case .starting:
                Waiting(course: live.courseName, text: live.status.isEmpty ? "正在准备…" : live.status)
            case .stopping:
                Waiting(course: live.courseName, text: live.status.isEmpty ? "正在保存最后几句…" : live.status)
            default:
                CaptionStream(lines: live.current?.lines ?? [], fontSize: fontSize, showSource: showSource) { id in
                    live.toggleStar(id)
                }
                NowZone(now: live.now, fontSize: fontSize, showSource: showSource,
                        paused: live.phase == .paused, accent: CourseArt(live.courseName).glow)
            }
        }
    }
}

// MARK: - 竖屏顶栏

private struct LiveTopBar: View {
    @EnvironmentObject var live: LiveController
    @Binding var confirmStop: Bool
    @Binding var fontSize: Double
    @Binding var showSource: Bool
    @Binding var showPanel: Bool

    var body: some View {
        HStack(spacing: 10) {
            CourseCover(name: live.courseName, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(live.courseTitle).font(.headline).foregroundStyle(.white).lineLimit(1)
                LiveStatusLine()
            }
            .layoutPriority(1)
            Spacer(minLength: 6)
            LiveClock(now: live.now, paused: live.phase == .paused)
            if CaptionPiP.supported { PiPButton(pip: live.pip) }
            LiveTextMenu(fontSize: $fontSize, showSource: $showSource)
            Button {
                withAnimation(.snappy(duration: 0.3)) { showPanel.toggle() }
            } label: {
                Image(systemName: "list.star")
            }
            .buttonStyle(RoomButton(size: 42, on: showPanel))
            .accessibilityLabel(showPanel ? "收起星标和笔记" : "星标和笔记")
            PauseButton(size: 42)
            EndButton(confirmStop: $confirmStop, height: 42)
        }
        .padding(7)
        .glassBackground(Capsule(), dark: true)
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}

// MARK: - 横屏左栏

private struct LiveRail: View {
    @EnvironmentObject var live: LiveController
    @Binding var confirmStop: Bool
    @Binding var fontSize: Double
    @Binding var showSource: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 16) {
                CourseCover(name: live.courseName, size: 104)
                    .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
                VStack(alignment: .leading, spacing: 5) {
                    Text(live.courseTitle)
                        .font(.title2.weight(.bold)).foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.8)
                    Text(live.pairLabel).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.65))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                LiveClock(now: live.now, paused: live.phase == .paused, big: true)
                LiveStatusLine()
            }
            HStack(spacing: 10) {
                PauseButton(size: 48)
                EndButton(confirmStop: $confirmStop, height: 48, wide: true)
            }
            HStack(spacing: 10) {
                if CaptionPiP.supported { PiPButton(pip: live.pip) }
                LiveTextMenu(fontSize: $fontSize, showSource: $showSource)
                Spacer(minLength: 0)
            }
            LivePanelContent()
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 26)
        .padding(.top, 28)
        .padding(.bottom, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.black.opacity(0.10).ignoresSafeArea())
        .overlay(alignment: .trailing) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1).ignoresSafeArea()
        }
    }
}

/// 竖屏时从右边拉出来的“星标 / 笔记”
private struct LivePanel: View {
    var body: some View {
        LivePanelContent()
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Color.black.opacity(0.12).ignoresSafeArea())
            .overlay(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1).ignoresSafeArea()
            }
    }
}

/// 星标（点过的句子）和上课笔记。笔记和下课后记录页里的“我的笔记”是同一份。
private struct LivePanelContent: View {
    @EnvironmentObject var live: LiveController
    @State private var tab = 0
    @State private var notes = ""
    @State private var loaded = false

    var body: some View {
        let starred = (live.current?.lines ?? []).filter(\.starred)
        VStack(alignment: .leading, spacing: 14) {
            PillPicker(items: [0, 1], selection: $tab, dark: true) { t in
                t == 0 ? (starred.isEmpty ? "星标" : "星标 \(starred.count)") : "笔记"
            }
            if tab == 0 {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if starred.isEmpty {
                            Text("点一下字幕就能加星标。老师强调的、要考的句子会收在这里，下课后也能一眼找到。")
                                .font(.callout).foregroundStyle(.white.opacity(0.6))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(starred) { l in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(TextTools.clock(l.start))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(Look.yellow)
                                Text(l.target.isEmpty ? l.source : l.target)
                                    .font(.callout.weight(.semibold)).foregroundStyle(.white)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
            } else {
                TextEditor(text: $notes)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(.white)
                    .padding(10)
                    .frame(maxHeight: .infinity)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if notes.isEmpty {
                            Text("上课时随手记…")
                                .font(.body).foregroundStyle(.white.opacity(0.35))
                                .padding(.horizontal, 15).padding(.vertical, 18)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .onAppear {
            if !loaded { notes = live.current?.notes ?? ""; loaded = true }
        }
        .onChange(of: notes) { _, v in
            if loaded { live.setNotes(v) }
        }
    }
}

// MARK: - 状态、计时、按钮

/// 课程下面那一行：云端/电脑/本机 · 延迟。连接不好时变橙色（详细原因在字幕上方的提示条里）。
private struct LiveStatusLine: View {
    @EnvironmentObject var live: LiveController

    var body: some View {
        let s = live.statusSummary
        HStack(spacing: 5) {
            Image(systemName: s.icon).font(.caption2.weight(.bold))
            Text(s.text).font(.caption.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(s.good ? Color.white.opacity(0.7) : Theme.warn)
    }
}

private struct LiveClock: View {
    @ObservedObject var now: LiveNow
    let paused: Bool
    var big = false

    var body: some View {
        HStack(spacing: big ? 10 : 7) {
            Circle()
                .fill(paused ? Look.yellow : Look.red)
                .frame(width: big ? 11 : 9, height: big ? 11 : 9)
            Text(TextTools.clock(now.elapsed))
                .font(.system(size: big ? 46 : 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
        .padding(.horizontal, big ? 0 : 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(paused ? "已暂停" : "正在录")
        .accessibilityValue(TextTools.clock(now.elapsed))
    }
}

/// 课程色页面上的圆形按钮：半透明白底；on = 打开着（白底黑字）
private struct RoomButton: ButtonStyle {
    var size: CGFloat = 42
    var on = false

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, size: size, on: on)
    }

    private struct Styled: View {
        let configuration: ButtonStyleConfiguration
        let size: CGFloat
        let on: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(on ? Color.black : Color.white)
                .frame(width: size, height: size)
                .background(on ? Color.white : Color.white.opacity(configuration.isPressed ? 0.26 : 0.14), in: Circle())
                .opacity(enabled ? 1 : 0.4)
        }
    }
}

private struct PauseButton: View {
    @EnvironmentObject var live: LiveController
    var size: CGFloat = 42

    var body: some View {
        Button { live.togglePause() } label: {
            Image(systemName: live.phase == .paused ? "play.fill" : "pause.fill")
        }
        .buttonStyle(RoomButton(size: size, on: live.phase == .paused))
        .disabled(!live.isLive)
        .accessibilityLabel(live.phase == .paused ? "继续" : "暂停")
    }
}

private struct EndButton: View {
    @EnvironmentObject var live: LiveController
    @Binding var confirmStop: Bool
    var height: CGFloat = 42
    var wide = false

    var body: some View {
        Button { confirmStop = true } label: {
            Label("结束", systemImage: "stop.fill")
                .frame(maxWidth: wide ? .infinity : nil)
        }
        .buttonStyle(SolidCapsule(fill: Look.red, height: height))
        .disabled(!live.isLive)
    }
}

/// 字号、显示原文
private struct LiveTextMenu: View {
    @EnvironmentObject var live: LiveController
    @Binding var fontSize: Double
    @Binding var showSource: Bool
    var size: CGFloat = 42

    var body: some View {
        Menu {
            Button { fontSize = min(48, fontSize + 2) } label: { Label("字大一点", systemImage: "textformat.size.larger") }
            Button { fontSize = max(18, fontSize - 2) } label: { Label("字小一点", systemImage: "textformat.size.smaller") }
            Toggle(isOn: $showSource) { Label("同时显示原文", systemImage: "character.bubble") }
            Divider()
            Text("字号 \(Int(fontSize)) · 自动音量 +\(Int(live.now.gainDb.rounded())) dB")
        } label: {
            Image(systemName: "textformat.size")
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Color.white.opacity(0.14), in: Circle())
        }
        .accessibilityLabel("字号和原文")
    }
}

/// 字幕小窗按钮：里面的小预览就是画中画的画面（画中画必须从屏幕上看得见的画面“弹出去”）
private struct PiPButton: View {
    @ObservedObject var pip: CaptionPiP

    var body: some View {
        let usable = pip.possible || pip.active
        Button { pip.toggle() } label: {
            HStack(spacing: 7) {
                PiPPreview(pip: pip)
                    .frame(width: 58, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .allowsHitTesting(false)
                Text(pip.active ? "收起" : "小窗").font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.leading, 9)
            .padding(.trailing, 13)
            .frame(height: 42)
            .background(Color.white.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .opacity(usable ? 1 : 0.55)
        .accessibilityLabel(pip.active ? "收起字幕小窗" : "字幕小窗")
    }
}

// MARK: - 提示条

private struct LiveBanners: View {
    @EnvironmentObject var live: LiveController

    var body: some View {
        VStack(spacing: 8) {
            if live.isLive, !live.pcStatus.isEmpty, !live.pcGood {
                LiveBanner(icon: live.usingCloud ? "icloud.slash" : "desktopcomputer", text: live.pcStatus, onClose: nil)
            }
            if let n = live.notice {
                LiveBanner(icon: "exclamationmark.triangle.fill", text: n) { live.notice = nil }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .animation(.snappy(duration: 0.3), value: live.notice)
        .animation(.snappy(duration: 0.3), value: live.pcGood)
    }
}

private struct LiveBanner: View {
    let icon: String
    let text: String
    var onClose: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.callout.weight(.semibold)).foregroundStyle(Theme.warn)
            Text(text).font(.callout).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.caption.weight(.bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.7))
                .accessibilityLabel("关掉提示")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .glassBackground(RoundedRectangle(cornerRadius: 18, style: .continuous), dark: true)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - 字幕

/// 已经说完的句子：从下往上排，最新一句在最下面最亮，往上一句比一句淡；最上面淡出。
private struct CaptionStream: View {
    let lines: [Line]
    let fontSize: Double
    let showSource: Bool
    let onTap: (UUID) -> Void
    @State private var follow = true

    var body: some View {
        GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Spacer(minLength: 0)
                        LazyVStack(alignment: .leading, spacing: fontSize * 0.85) {
                            if lines.isEmpty { emptyHint }
                            let recent = Array(lines.suffix(3).map(\.id).reversed())
                            ForEach(lines) { line in
                                LiveLine(line: line, rank: recent.firstIndex(of: line.id) ?? 3,
                                         fontSize: fontSize, showSource: showSource)
                                    .id(line.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { onTap(line.id) }
                            }
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 32)
                    .padding(.top, g.size.height * 0.22)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, minHeight: g.size.height, alignment: .bottomLeading)
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.bottom)
                .mask(
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.2),
                        .init(color: .black, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                )
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { follow = false }
                }
                .onScrollGeometryChange(for: Bool.self) { geo in
                    geo.contentOffset.y + geo.containerSize.height >= geo.contentSize.height - 60
                } action: { _, atBottom in
                    if atBottom { follow = true }
                }
                .onChange(of: lines.count) { _, _ in
                    if follow { withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("bottom", anchor: .bottom) } }
                }
                .onChange(of: lines.last?.target) { _, _ in
                    if follow { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) } }
                }
                .onChange(of: fontSize) { _, _ in
                    if follow { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !follow {
                        Button {
                            follow = true
                            withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("bottom", anchor: .bottom) }
                        } label: {
                            Label("回到最新", systemImage: "arrow.down")
                        }
                        .buttonStyle(GlassCapsule(dark: true, height: 42))
                        .foregroundStyle(.white)
                        .padding(18)
                        .transition(.opacity)
                    }
                }
            }
        }
    }

    private var emptyHint: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("在听了").font(.system(size: fontSize, weight: .bold)).foregroundStyle(.white.opacity(0.92))
            Text("老师开口后，字幕会从下面一句一句出现。点一句就能加星标。")
                .font(.title3).foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 一句说完的字幕。rank：0 = 最新一句，1 = 上一句……
private struct LiveLine: View {
    let line: Line
    let rank: Int
    let fontSize: Double
    let showSource: Bool

    var body: some View {
        let strength: Double = rank == 0 ? 1 : (rank == 1 ? 0.74 : (rank == 2 ? 0.6 : 0.48))
        VStack(alignment: .leading, spacing: fontSize * 0.2) {
            if showSource {
                Text(line.source)
                    .font(.system(size: max(14, fontSize * 0.56), weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.1 + 0.58 * strength))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(line.target.isEmpty ? "…" : line.target)
                .font(.system(size: fontSize, weight: .bold))
                .foregroundStyle(Color.white.opacity(line.target.isEmpty ? 0.35 : strength))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topLeading) {
            if line.starred {
                Image(systemName: "star.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Look.yellow)
                    .offset(x: -21, y: 4)
                    .accessibilityLabel("星标")
            }
        }
        .animation(.easeOut(duration: 0.35), value: rank)
    }
}

/// 老师正在说的这句：固定在最下面，高度不跟着字数跳。
private struct NowZone: View {
    @ObservedObject var now: LiveNow
    let fontSize: Double
    let showSource: Bool
    let paused: Bool
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                LevelBars(level: now.level, color: accent, active: !paused)
                Text(paused ? "已暂停" : "正在说")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            content
        }
        .padding(.horizontal, 32)
        .padding(.top, 16)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, minHeight: fontSize * 3.3 + 40, alignment: .topLeading)
        .background(alignment: .top) {
            LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.16)], startPoint: .top, endPoint: .bottom)
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 32)
                }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    @ViewBuilder private var content: some View {
        if paused {
            Text("点「继续」接着听")
                .font(.system(size: fontSize * 0.82, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4))
        } else if now.source.isEmpty && now.target.isEmpty {
            Text("在听…")
                .font(.system(size: fontSize * 0.82, weight: .semibold))
                .foregroundStyle(.white.opacity(0.32))
        } else if now.target.isEmpty {
            // 云端：这句还没说完时只有原文（一句说完才去翻，省翻译次数）
            Text(now.source)
                .font(.system(size: fontSize * 0.86, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(3)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            if showSource && !now.source.isEmpty {
                Text(now.source)
                    .font(.system(size: max(15, fontSize * 0.6)))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(2)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(now.target)
                .font(.system(size: fontSize * 1.08, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(3)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 开始前、结束时：这门课的封面 + 进度
private struct Waiting: View {
    let course: String
    let text: String

    var body: some View {
        VStack(spacing: 26) {
            CourseCover(name: course, size: 128)
                .shadow(color: .black.opacity(0.3), radius: 18, y: 10)
            VStack(spacing: 14) {
                ProgressView().controlSize(.large).tint(.white)
                Text(text)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
