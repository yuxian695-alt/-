import SwiftUI
import UIKit

@main
struct ClassInterpreterApp: App {
    @StateObject private var store: Store
    @StateObject private var translator: TranslationService
    @StateObject private var live: LiveController
    @StateObject private var library = LibraryStore()

    init() {
        let store = Store()
        let translator = TranslationService()
        _store = StateObject(wrappedValue: store)
        _translator = StateObject(wrappedValue: translator)
        _live = StateObject(wrappedValue: LiveController(store: store, translator: translator))
        if Demo.screen != nil { Demo.seed(store) }
        RecordingUploader.shared.onFinish = { [weak store] id, ok, message, lesson in
            MainActor.assumeIsolated { store?.uploadFinished(id, ok: ok, message: message, lesson: lesson) }
        }
        RecordingUploader.shared.wake()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(translator)
                .environmentObject(live)
                .environmentObject(library)
                .preferredColorScheme(.light)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var translator: TranslationService
    @EnvironmentObject var live: LiveController
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        HomeView()
            .fullScreenCover(isPresented: $live.presented) {
                LiveView()
                    .environmentObject(store)
                    .environmentObject(translator)
                    .environmentObject(live)
                    .environmentObject(library)
                    .preferredColorScheme(.dark)
                    .interactiveDismissDisabled()
            }
            // 整个 App 只有这一个翻译会话；第一次用某对语言时，系统会在这里弹出下载提示
            .translationTask(translator.config) { session in
                await translator.serve(session)
            }
            .task {
                if Demo.screen != nil { Demo.seedLibrary(library) }
                if Demo.screen == "live" {
                    live.showDemo(Demo.liveSession(), source: "다음 주까지 교재 3장을 읽어 오시고",
                                  target: "下周之前请读完教材第三章，", elapsed: 754)
                    return
                }
                if Demo.screen == nil {
                    await store.repairAudio()
                    // 上次没传成的录音：打开 App 时自动再传一次
                    for s in store.sessions where (s.needsUpload && s.pcState == "pending") || s.needsCaptions { store.sendToPC(s.id) }
                }
            }
    }
}

/// 系统的“分享”面板：存到“文件”、AirDrop 到电脑、发微信都从这里走。
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// 让一组文件地址可以用 .sheet(item:) 弹出分享
struct ShareItems: Identifiable {
    let id = UUID()
    let urls: [URL]
}

extension View {
    func panel() -> some View {
        self.roomGlass(16)
    }
}
