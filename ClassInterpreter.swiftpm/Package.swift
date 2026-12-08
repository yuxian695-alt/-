// swift-tools-version: 5.9

// 小霸王学习机 · 课堂同传（iPad 本机版）
// 用 iPad 上的 Swift Playgrounds 打开这个文件夹，点“运行”即可安装到 iPad。
// 听写和翻译都用 iPad 自带的离线引擎，不需要服务器、密钥或电脑。

import PackageDescription
import AppleProductTypes

let package = Package(
    name: "ClassInterpreter",
    platforms: [
        .iOS("18.0")
    ],
    products: [
        .iOSApplication(
            name: "课堂同传",
            targets: ["AppModule"],
            bundleIdentifier: "com.xiaobawang.ClassInterpreter",
            displayVersion: "1.4.2",
            bundleVersion: "6",
            appIcon: .placeholder(icon: .mic),
            accentColor: .presetColor(.orange),
            supportedDeviceFamilies: [
                .pad,
                .phone
            ],
            supportedInterfaceOrientations: [
                .portrait,
                .landscapeRight,
                .landscapeLeft,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ],
            capabilities: [
                .microphone(purposeString: "上课时听老师讲话并保存课堂录音，交给你选的识别方式（云端、你自己的电脑或本机）实时识别翻译。"),
                .speechRecognition(purposeString: "在 iPad 本机把老师说的话变成文字。识别在本机完成，不会上传。")
            ],
            appCategory: .education
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: "Sources/AppModule"
        )
    ]
)
