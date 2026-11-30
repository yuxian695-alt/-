import SwiftUI

/// 上课全屏界面：上面是状态条，中间是一句一句的双语字幕，下面大字显示老师正在说的话。
struct LiveView: View {
    @EnvironmentObject var live: LiveController
    @AppStorage(Prefs.fontSize) private var fontSize = 26.0
    @AppStorage(Prefs.showSource) private var showSource = true
    @State private var confirmStop = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar(now: live.now, confirmStop: $confirmStop, fontSize: $fontSize)
            if !live.pcStatus.isEmpty && live.isLive {
                HStack(spacing: 8) {
                    Image(systemName: live.pcGood ? (live.usingCloud ? "cloud.fill" : "desktopcomputer") : "exclamationmark.icloud")
                        .foregroundStyle(live.pcGood ? Theme.ok : Theme.warn)
                    Text(live.pcStatus).font(.callout).foregroundStyle(Theme.ink)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .background((live.pcGood ? Theme.ok : Theme.warn).opacity(0.12))
            }
            if let notice = live.notice {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
                    Text(notice).font(.callout).foregroundStyle(Theme.ink)
                    Spacer()
                    Button { live.notice = nil } label: { Image(systemName: "xmark") }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Theme.warn.opacity(0.15))
            }
            switch live.phase {
            case .starting:
                Spacer()
                ProgressView(live.status.isEmpty ? "正在准备…" : live.status)
                    .foregroundStyle(Theme.ink)
                Spacer()
            case .stopping:
                Spacer()
                ProgressView("正在保存最后几句…").foregroundStyle(Theme.ink)
                Spacer()
            default:
                GeometryReader { g in
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 0) {
                            LinesView(lines: live.current?.lines ?? [], fontSize: fontSize, showSource: showSource) { id in
                                live.toggleStar(id)
                            }
                            NowPanel(now: live.now, fontSize: fontSize, showSource: showSource, paused: live.phase == .paused)
                        }
                        .roomGlass(20, padding: 0)
                        if g.size.width >= 1000 {
                            LiveSide().frame(width: 340)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
            }
        }
        .background(RoomBackground(course: live.current?.course ?? ""))
        .confirmationDialog("下课了吗？", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("结束并保存", role: .destructive) { Task { await live.stop() } }
            Button("继续上课", role: .cancel) {}
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }
}

private struct TopBar: View {
    @EnvironmentObject var live: LiveController
    @ObservedObject var now: LiveNow
    @Binding var confirmStop: Bool
    @Binding var fontSize: Double

    var body: some View {
        HStack(spacing: 14) {
            CourseCover(name: live.current?.course ?? "", size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(live.current?.course.isEmpty == false ? live.current!.course : "未归类")
                    .font(.title3.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                Text(engineLine).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(minWidth: 96, alignment: .leading)
            .layoutPriority(-1)
            HStack(spacing: 6) {
                Circle()
                    .fill(live.phase == .paused ? Look.yellow : Look.red)
                    .frame(width: 10, height: 10)
                Text(TextTools.clock(now.elapsed))
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.white.opacity(0.14), in: Capsule())
            .fixedSize()
            Spacer()
            if CaptionPiP.supported {
                PiPButton(pip: live.pip)
            }
            LevelMeter(level: now.level)
                .frame(width: 64, height: 8)
                .accessibilityLabel("音量")
            Menu {
                Button("字大一点", systemImage: "textformat.size.larger") { fontSize = min(48, fontSize + 2) }
                Button("字小一点", systemImage: "textformat.size.smaller") { fontSize = max(16, fontSize - 2) }
                Text(String(format: "自动音量 +%.0f dB", now.gainDb))
            } label: {
                Image(systemName: "textformat.size").font(.title3)
            }
            .accessibilityLabel("字号")
            Button { live.togglePause() } label: {
                Label(live.phase == .paused ? "继续" : "暂停", systemImage: live.phase == .paused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(.bordered)
            .fixedSize()
            .disabled(!live.isLive)
            Button { confirmStop = true } label: { Label("结束", systemImage: "stop.fill") }
                .buttonStyle(.borderedProminent)
                .tint(Look.red)
                .fixedSize()
                .disabled(!live.isLive)
        }
        .tint(.white)
        .roomGlass(20, padding: 10)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var engineLine: String {
        var parts: [String] = []
        if let s = live.current {
            parts.append(LanguagePair.all.first { $0.source == s.sourceLang && $0.target == s.targetLang }?.label ?? s.sourceLang)
            parts.append(s.engine)
            if let lag = s.medianLag { parts.append(String(format: "延迟 %.1f 秒", lag)) }
        }
        return parts.joined(separator: " · ")
    }
}

private struct LevelMeter: View {
    let level: Float
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule()
                    .fill(level > 0.9 ? Theme.warn : Theme.ok)
                    .frame(width: g.size.width * CGFloat(min(1, max(0.02, sqrt(Double(level))))))
            }
        }
        .animation(.linear(duration: 0.15), value: level)
    }
}

private struct LinesView: View {
    let lines: [Line]
    let fontSize: Double
    let showSource: Bool
    let onTap: (UUID) -> Void
    @State private var follow = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if lines.isEmpty {
                        Text("在听了。老师开口后，字幕会出现在这里。")
                            .font(.title3).foregroundStyle(Theme.muted)
                            .padding(.top, 40)
                    }
                    ForEach(lines) { line in
                        LineRow(line: line, fontSize: fontSize, showSource: showSource)
                            .id(line.id)
                            .contentShape(Rectangle())
                            .onTapGesture { onTap(line.id) }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { follow = false }
            }
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.containerSize.height >= geo.contentSize.height - 60
            } action: { _, atBottom in
                if atBottom { follow = true }
            }
            .onChange(of: lines.count) { _, _ in
                if follow { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
            .onChange(of: lines.last?.target) { _, _ in
                if follow { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !follow {
                    Button {
                        follow = true
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    } label: {
                        Label("回到最新", systemImage: "arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(16)
                }
            }
        }
    }
}

struct LineRow: View {
    let line: Line
    let fontSize: Double
    let showSource: Bool
    var highlighted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(TextTools.clock(line.start)).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                if line.starred { Image(systemName: "star.fill").font(.caption).foregroundStyle(Theme.accent) }
            }
            if showSource {
                Text(line.source)
                    .font(.system(size: max(13, fontSize * (highlighted ? 0.68 : 0.6))))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(line.target.isEmpty ? "…" : line.target)
                .font(.system(size: highlighted ? fontSize * 1.12 : fontSize, weight: .bold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, highlighted ? 12 : 0)
        .overlay(alignment: .leading) {
            if highlighted { RoundedRectangle(cornerRadius: 2).fill(Look.yellow).frame(width: 4) }
        }
    }
}

private struct NowPanel: View {
    @ObservedObject var now: LiveNow
    let fontSize: Double
    let showSource: Bool
    let paused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(paused ? Theme.muted : Look.yellow).frame(width: 8, height: 8)
                Text(paused ? "已暂停" : "正在说").font(.caption.weight(.semibold)).foregroundStyle(Look.yellow)
            }
            VStack(alignment: .leading, spacing: 4) {
                if showSource {
                    Text(now.source.isEmpty ? " " : now.source)
                        .font(.system(size: max(14, fontSize * 0.68)))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(2)
                        .truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(now.target.isEmpty ? (now.source.isEmpty ? " " : "…") : now.target)
                    .font(.system(size: fontSize * 1.15, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 14)
            .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 2).fill(Look.yellow).frame(width: 4) }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .frame(minHeight: fontSize * 3.6, alignment: .top)
        .background(Color.black.opacity(0.18))
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}


/// 上课界面右上角：字幕小窗的预览框和开关。切到别的 App 时小窗会自动弹出。
private struct PiPButton: View {
    @ObservedObject var pip: CaptionPiP

    var body: some View {
        HStack(spacing: 6) {
            PiPPreview(pip: pip)
                .frame(width: 96, height: 30)
                .accessibilityHidden(true)
            Button {
                pip.toggle()
            } label: {
                Label(pip.active ? "收起小窗" : "小窗", systemImage: pip.active ? "pip.exit" : "pip.enter")
            }
            .buttonStyle(.bordered)
            .fixedSize()
            .disabled(!pip.possible && !pip.active)
        }
    }
}


/// 上课页右侧（iPad 横屏）：重点（加了星标的句子）、概括、笔记
private struct LiveSide: View {
    @EnvironmentObject var live: LiveController
    @State private var tab = "重点"
    @State private var notes = ""
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(["重点", "概括", "笔记"], id: \.self) { t in
                    Button { tab = t } label: {
                        Text(t).font(.callout.weight(.semibold))
                            .foregroundStyle(tab == t ? .black : .white)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(tab == t ? Color.white : Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch tab {
                    case "重点":
                        let starred = (live.current?.lines ?? []).filter(\.starred)
                        if starred.isEmpty {
                            Text("点一下左边的字幕就能加星标，老师强调的、要考的句子会收在这里。")
                                .foregroundStyle(Theme.muted)
                        }
                        ForEach(starred) { l in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(TextTools.clock(l.start)).font(.caption.monospacedDigit()).foregroundStyle(Look.yellow)
                                Text(l.target.isEmpty ? l.source : l.target).font(.callout.weight(.semibold)).foregroundStyle(.white)
                            }
                        }
                    case "概括":
                        Text(PCConfig.enabled || (CloudConfig.enabled && PCConfig.paired)
                             ? "下课点“结束”后，电脑会用整节录音精翻，并写好概括、重点和思维导图，回首页下拉就能看到。"
                             : "下课后在记录页点“用本机 AI 概括”。")
                            .foregroundStyle(Theme.muted)
                    default:
                        TextEditor(text: $notes)
                            .scrollContentBackground(.hidden)
                            .foregroundStyle(.white)
                            .frame(minHeight: 300)
                            .padding(8)
                            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .roomGlass(20)
        .onAppear { if !loaded { notes = live.current?.notes ?? ""; loaded = true } }
        .onChange(of: notes) { _, v in if loaded { live.setNotes(v) } }
    }
}
