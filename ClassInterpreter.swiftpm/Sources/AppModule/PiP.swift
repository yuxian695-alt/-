import SwiftUI
import UIKit
import AVKit
import AVFoundation
import CoreMedia

/// 字幕小窗：用 iPad 的“画中画”把最新的字幕浮在别的 App 上面（看 PPT、记笔记时也能看到翻译）。
///
/// 画中画本来是给视频用的：这里把字幕画成一张图，当作视频的一帧送进去，字幕变了就换一帧。
/// 回到主屏幕或切到别的 App 时会自动弹出；也可以点上课界面右上角的“小窗”。
@MainActor
final class CaptionPiP: NSObject, ObservableObject {
    static let size = CGSize(width: 960, height: 300)

    @Published private(set) var possible = false
    @Published private(set) var active = false

    let displayLayer = AVSampleBufferDisplayLayer()
    private var controller: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?
    private var lastKey = ""
    private var formatDescription: CMVideoFormatDescription?

    static var supported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// 小窗的颜色跟着这门课走（压得够深，浮在别的 App 上白字也看得清）
    private var theme: (top: UIColor, bottom: UIColor, accent: UIColor) = (
        UIColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1),
        UIColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1),
        UIColor(red: 1, green: 0.62, blue: 0.25, alpha: 1))

    func setUp(course: String = "") {
        let art = CourseArt(course)
        theme = (art.deep.shade(0.55).ui, art.base.shade(0.8).ui, art.light.mix(art.deep, 0.2).tint(0.25).ui)
        lastKey = ""
        guard controller == nil, Self.supported else { return }
        displayLayer.videoGravity = .resizeAspect
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: displayLayer, playbackDelegate: self)
        let c = AVPictureInPictureController(contentSource: source)
        c.delegate = self
        c.canStartPictureInPictureAutomaticallyFromInline = true
        c.requiresLinearPlayback = true
        possibleObservation = c.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] c, _ in
            let value = c.isPictureInPicturePossible
            Task { @MainActor in self?.possible = value }
        }
        controller = c
        show(target: "等老师开口…", source: "", status: "课堂同传", force: true)
    }

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive { controller.stopPictureInPicture() } else { controller.startPictureInPicture() }
    }

    func tearDown() {
        controller?.stopPictureInPicture()
        possibleObservation = nil
        controller = nil
        displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        active = false
        possible = false
        lastKey = ""
    }

    /// 字幕变了就画新的一帧（没变不画）
    func show(target: String, source: String, status: String, force: Bool = false) {
        guard controller != nil else { return }
        let key = target + "\u{1}" + source + "\u{1}" + status
        guard force || key != lastKey else { return }
        lastKey = key
        guard let image = Self.render(target: target, source: source, status: status, theme: theme),
              let buffer = makeSampleBuffer(image) else { return }
        let renderer = displayLayer.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(buffer)
    }

    private static func render(target: String, source: String, status: String,
                               theme: (top: UIColor, bottom: UIColor, accent: UIColor)) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            // 背景：这门课的颜色，左上亮一点、右下深一点（和上课页同一个色系）
            let colors = [theme.top.cgColor, theme.bottom.cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            } else {
                theme.bottom.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }
            let left: CGFloat = 32, width = size.width - 64
            let status = NSAttributedString(string: status, attributes: [
                .font: UIFont.systemFont(ofSize: 24, weight: .semibold),
                .foregroundColor: theme.accent])
            status.draw(in: CGRect(x: left, y: 18, width: width, height: 32))

            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byTruncatingHead
            para.lineSpacing = 4
            // 译文：大字，最多两行，太长时保留最后的部分（最新说的话）
            let main = NSAttributedString(string: target.isEmpty ? "…" : target, attributes: [
                .font: UIFont.systemFont(ofSize: 50, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: para])
            main.draw(with: CGRect(x: left, y: 60, width: width, height: 136),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            if !source.isEmpty {
                let small = NSAttributedString(string: source, attributes: [
                    .font: UIFont.systemFont(ofSize: 30, weight: .regular),
                    .foregroundColor: UIColor(white: 1, alpha: 0.68),
                    .paragraphStyle: para])
                small.draw(with: CGRect(x: left, y: 210, width: width, height: 76),
                           options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            }
        }
        return image.cgImage
    }

    private func makeSampleBuffer(_ image: CGImage) -> CMSampleBuffer? {
        let w = image.width, h = image.height
        var pixel: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferCGImageCompatibilityKey: true,
                                      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
                                      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pixel) == kCVReturnSuccess,
              let pixel else { return nil }
        CVPixelBufferLockBaseAddress(pixel, [])
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        var desc: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixel, formatDescriptionOut: &desc)
        guard let desc else { return nil }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 1), presentationTimeStamp: now, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixel, formatDescription: desc,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}

extension CaptionPiP: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {}
    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)     // 直播：没有进度条
    }
    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { false }
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                                completion completionHandler: @escaping () -> Void) { completionHandler() }
}

extension CaptionPiP: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in self.active = true }
    }
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in self.active = false }
    }
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in self.active = false }
    }
}

/// 上课界面里的小预览框：画中画必须从界面上一个看得见的画面“弹出去”，就是这个框。
struct PiPPreview: UIViewRepresentable {
    let pip: CaptionPiP

    final class Host: UIView {
        var hosted: CALayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            hosted?.frame = bounds
        }
    }

    func makeUIView(context: Context) -> Host {
        let v = Host()
        v.backgroundColor = .black
        v.layer.cornerRadius = 8
        v.clipsToBounds = true
        pip.displayLayer.removeFromSuperlayer()
        v.layer.addSublayer(pip.displayLayer)
        v.hosted = pip.displayLayer
        return v
    }

    func updateUIView(_ view: Host, context: Context) {
        view.setNeedsLayout()
    }
}
