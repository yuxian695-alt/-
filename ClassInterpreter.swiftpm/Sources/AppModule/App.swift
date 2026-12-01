import SwiftUI
import UIKit

@main
struct ClassInterpreterApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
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

/// 下课后录音在后台传电脑：传完时 App 可能已经被系统收起来了，系统会把 App 叫醒交结果。
/// 要把系统给的“完成回调”交还回去（1.3 没有这一步，系统会认为 App 没处理完）。
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        RecordingUploader.shared.backgroundCompletion = completionHandler
        RecordingUploader.shared.wake()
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
                    // 云端模式的样子：老师这句还没说完，只有韩语；说完一句才出中文
                    live.showDemo(Demo.liveSession(), source: "다음 주까지 교재 3장을 읽어 오시고", target: "", elapsed: 754)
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
