import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.fontSize) private var fontSize = 26.0
    @AppStorage(Prefs.showSource) private var showSource = true
    @AppStorage(Prefs.liveTranslate) private var liveTranslate = true
    @AppStorage(Prefs.autoGain) private var autoGain = true
    @AppStorage(Prefs.startGain) private var startGain = 12.0
    @AppStorage(Prefs.record) private var record = true
    @AppStorage(Prefs.legacyEngine) private var legacyEngine = false
    @AppStorage(Prefs.pcURL) private var pcURL = ""
    @AppStorage(Prefs.pcKey) private var pcKey = ""
    @AppStorage(Prefs.engine) private var engine = "cloud"
    @AppStorage(Prefs.llmBase) private var llmBase = ""
    @AppStorage(Prefs.llmModels) private var llmModels = ""
    @State private var dgKey = Keychain.get(CloudConfig.deepgramKeyName)
    @State private var llmKey = Keychain.get(CloudConfig.llmKeyName)
    @State private var cloudTesting = false
    @State private var cloudResult: [(ok: Bool, message: String)] = []
    @State private var testing = false
    @State private var testResult: (ok: Bool, message: String)?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("识别方式", selection: $engine) {
                        Text("云端（推荐）").tag("cloud")
                        Text("家里的电脑").tag("pc")
                        Text("iPad 本机").tag("local")
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("上课时谁来听写和翻译")
                } footer: {
                    Text(engine == "cloud"
                         ? "声音直接发给 Deepgram 听写、翻译模型翻译，不用电脑，熄屏也继续。按用量计费（Deepgram 新账号有赠送额度）。"
                         : engine == "pc"
                         ? "声音传回家里的电脑识别翻译，免费；电脑要开着、连得上。"
                         : "只用苹果系统自带的离线识别和翻译，免费、不联网，但不够准。")
                }
                if engine == "cloud" {
                    Section {
                        SecureField("Deepgram 密钥", text: $dgKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: dgKey) { _, v in Keychain.set(CloudConfig.deepgramKeyName, v) }
                        SecureField("翻译密钥（Groq 等，sk-/gsk_ 开头）", text: $llmKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: llmKey) { _, v in Keychain.set(CloudConfig.llmKeyName, v) }
                        HStack {
                            Button(cloudTesting ? "正在测试…" : "测试云端") {
                                cloudTesting = true
                                Task {
                                    let a = await CloudCheck.deepgram(dgKey.trimmingCharacters(in: .whitespacesAndNewlines))
                                    let b = await CloudCheck.translator()
                                    cloudResult = [a, b]
                                    cloudTesting = false
                                }
                            }
                            .disabled(cloudTesting || dgKey.isEmpty)
                        }
                        ForEach(Array(cloudResult.enumerated()), id: \.offset) { _, r in
                            HStack(alignment: .top) {
                                Image(systemName: r.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(r.ok ? Theme.ok : Theme.warn)
                                Text(r.message).font(.callout)
                            }
                        }
                        DisclosureGroup("翻译服务（一般不用改）") {
                            TextField("接口地址，默认 \(CloudConfig.defaultBase)", text: $llmBase)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                            TextField("模型名，逗号隔开，前一个用完换下一个", text: $llmModels, axis: .vertical)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Text("默认：\(CloudConfig.defaultModels)").font(.caption).foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("云端识别")
                    } footer: {
                        Text("密钥存在这台设备的钥匙串里，只发给 Deepgram 和翻译服务本身，不发给电脑、不进导出。别把密钥发给别人。")
                    }
                }
                Section {
                    TextField("电脑地址，例如 https://xxx.ts.net", text: $pcURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("配对码（12 位）", text: $pcKey)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    HStack {
                        Button(testing ? "正在测试…" : "测试连接") {
                            testing = true
                            Task {
                                testResult = await pcPing()
                                testing = false
                            }
                        }
                        .disabled(testing || pcURL.isEmpty || pcKey.isEmpty)
                        if let r = testResult {
                            Image(systemName: r.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(r.ok ? Theme.ok : Theme.warn)
                            Text(r.message).font(.callout)
                        }
                    }
                } header: {
                    Text("连接电脑（后台）")
                } footer: {
                    Text("地址和配对码在电脑上：小霸王 → 设置 → 自动整理 → 平板上课。配对后，下课的课堂会存到电脑上整理；电脑没开时先存在这里，连上后自动补传。选“家里的电脑”时，上课那天电脑要插电、别合盖、小霸王开着。")
                }
                Section("字幕") {
                    VStack(alignment: .leading) {
                        Text("字号 \(Int(fontSize))")
                        Slider(value: $fontSize, in: 16...48, step: 1)
                    }
                    Toggle("同时显示原文", isOn: $showSource)
                    Toggle("老师没说完就先翻（边说边译）", isOn: $liveTranslate)
                }
                Section {
                    Toggle("自动增益（离老师远时自动放大）", isOn: $autoGain)
                    if autoGain {
                        VStack(alignment: .leading) {
                            Text("起始放大 \(Int(startGain)) dB")
                            Slider(value: $startGain, in: 0...36, step: 1)
                        }
                    }
                    Toggle("上课同时录音（课后点句子回听）", isOn: $record)
                } header: {
                    Text("声音")
                } footer: {
                    Text("录音只存在这台 iPad 上，每 5 分钟存一段，App 万一被关掉也最多丢几分钟。")
                }
                Section {
                    Toggle("使用旧版识别引擎", isOn: $legacyEngine)
                } header: {
                    Text("识别引擎")
                } footer: {
                    Text("默认用 iPadOS 26 起的新版离线识别（为讲座这类长语音设计，更准）。只有新版出问题时才需要打开这个开关。")
                }
                Section("隐私") {
                    Text(engine == "cloud"
                         ? "选“云端”时，上课的声音会发给 Deepgram 听写，文字发给翻译服务翻译，费用和隐私规则由这两家决定。录音和字幕存在这台设备上，配对后再存到你自己的电脑。"
                         : "选“电脑”或“本机”时，声音只传给你自己的电脑或留在本机，不经过别的服务器，也不收费。")
                        .font(.callout)
                    Text("课后“整理这节课”“解释这句”“问 AI”：有 Apple 智能时在本机做；没有的话，如果填了翻译密钥，会把这节课的字幕发给同一个翻译服务来整理。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Section {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text(AppInfo.version).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }
}

/// 课程和术语表：术语原文会提示给识别引擎，翻译前也会换成你指定的中文。
struct CoursesView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("新课程名，例如 宏观经济学", text: $newName)
                        Button("添加") { add() }.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section {
                    ForEach(store.courses) { c in
                        NavigationLink(c.name) { CourseEditor(id: c.id) }
                    }
                    .onDelete { idx in
                        store.courses.remove(atOffsets: idx)
                        store.saveCourses()
                    }
                } footer: {
                    Text("每门课一张术语表。上课前选好课程，专业词更容易识别对、翻译对。")
                }
            }
            .navigationTitle("课程和术语")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !store.courses.contains(where: { $0.name == name }) else { return }
        store.courses.append(Course(name: name))
        store.saveCourses()
        newName = ""
    }
}

struct CourseEditor: View {
    let id: UUID
    @EnvironmentObject var store: Store

    private var index: Int? { store.courses.firstIndex { $0.id == id } }

    var body: some View {
        Form {
            if let i = index {
                Section("术语表（一行一个：原文=中文）") {
                    TextEditor(text: Binding(
                        get: { store.courses[i].terms },
                        set: { store.courses[i].terms = $0; store.saveCourses() }))
                        .font(.body.monospaced())
                        .frame(minHeight: 260)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                Section("示例") {
                    Text("수요=需求\n공급=供给\n한계효용=边际效用\nGDP=国内生产总值")
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Section("已识别 \(TextTools.parseTerms(store.courses[i].terms).count) 条") {
                    ForEach(Array(TextTools.parseTerms(store.courses[i].terms).prefix(50).enumerated()), id: \.offset) { _, t in
                        HStack {
                            Text(t.source)
                            Spacer()
                            Text(t.target.isEmpty ? "（只提示识别）" : t.target).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(index.map { store.courses[$0].name } ?? "")
    }
}
