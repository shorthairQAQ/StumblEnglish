import AVFoundation
import AVKit
import SwiftUI
import UIKit

/// Permanent floating Picture-in-Picture subtitle window that stays visible on top of WeChat or any other app.
@MainActor
final class FloatingSubtitlePiPManager: NSObject, ObservableObject {
    static let shared = FloatingSubtitlePiPManager()

    @Published private(set) var isPiPActive = false
    @Published private(set) var isSupported = AVPictureInPictureController.isPictureInPictureSupported()

    let displayLayer = AVSampleBufferDisplayLayer()
    private var pipController: AVPictureInPictureController?
    private var keepAliveTimer: Timer?

    private override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        setupPiP()
    }

    private func setupPiP() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pipController = controller
    }

    func togglePiP() {
        guard let pipController else { return }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else {
            renderCurrentSubtitle(force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                pipController.startPictureInPicture()
            }
        }
    }

    func renderCurrentSubtitle(force: Bool = false) {
        guard force || isPiPActive else { return }
        let player = AudioPlayerManager.shared
        guard let ep = player.currentEpisode, !ep.segments.isEmpty else { return }
        let idx = max(0, min(player.currentSegmentIndex, ep.segments.count - 1))
        let seg = ep.segments[idx]
        let sp = ep.speakerInfo(for: seg.speaker)
        let mode = AppSettings.shared.subtitleMode

        if let sampleBuffer = Self.makeSubtitleSampleBuffer(
            speaker: sp.name,
            speakerColorHex: sp.color ?? "#4F8EF7",
            en: seg.en,
            zh: seg.zh ?? "",
            mode: mode,
            progress: "\(idx + 1)/\(ep.segments.count)"
        ) {
            if displayLayer.status == .failed {
                displayLayer.flush()
            }
            displayLayer.enqueue(sampleBuffer)
        }
    }

    private func startKeepAlive() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.renderCurrentSubtitle()
            }
        }
    }

    private func stopKeepAlive() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
    }

    // MARK: - CoreGraphics -> CVPixelBuffer -> CMSampleBuffer

    private static func makeSubtitleSampleBuffer(
        speaker: String,
        speakerColorHex: String,
        en: String,
        zh: String,
        mode: SubtitleDisplayMode,
        progress: String
    ) -> CMSampleBuffer? {
        let width = 840
        let height = 240

        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        ) == kCVReturnSuccess, let pb = pixelBuffer else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        guard let baseAddr = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: baseAddr,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return nil
        }

        // Flip to UIKit top-left coordinates
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        // Background
        UIColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1.0).setFill()
        UIRectFill(CGRect(x: 0, y: 0, width: width, height: height))

        // Top meta row: Speaker badge + progress
        let badgeColor = uiColor(hex: speakerColorHex)
        let badgeRect = CGRect(x: 28, y: 18, width: 112, height: 30)
        badgeColor.setFill()
        UIBezierPath(roundedRect: badgeRect, cornerRadius: 15).fill()

        let badgePara = NSMutableParagraphStyle()
        badgePara.alignment = .center
        (speaker as NSString).draw(
            in: CGRect(x: 28, y: 21, width: 112, height: 26),
            withAttributes: [
                .font: UIFont.systemFont(ofSize: 19, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: badgePara
            ]
        )

        let progPara = NSMutableParagraphStyle()
        progPara.alignment = .right
        (progress as NSString).draw(
            in: CGRect(x: width - 170, y: 21, width: 140, height: 26),
            withAttributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 18, weight: .medium),
                .foregroundColor: UIColor(white: 0.65, alpha: 1.0),
                .paragraphStyle: progPara
            ]
        )

        let textRectWidth = CGFloat(width - 56)
        if mode == .blind {
            let blindStr = "盲听模式中 · 第 \(progress) 句" as NSString
            blindStr.draw(
                in: CGRect(x: 28, y: 95, width: textRectWidth, height: 50),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 28, weight: .semibold),
                    .foregroundColor: UIColor(white: 0.8, alpha: 1.0)
                ]
            )
        } else if mode == .englishOnly {
            (en as NSString).draw(
                in: CGRect(x: 28, y: 62, width: textRectWidth, height: 162),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 30, weight: .semibold),
                    .foregroundColor: UIColor.white
                ]
            )
        } else {
            // Bilingual
            (en as NSString).draw(
                in: CGRect(x: 28, y: 58, width: textRectWidth, height: 96),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 27, weight: .semibold),
                    .foregroundColor: UIColor.white
                ]
            )
            (zh as NSString).draw(
                in: CGRect(x: 28, y: 158, width: textRectWidth, height: 68),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 23, weight: .regular),
                    .foregroundColor: UIColor(white: 0.78, alpha: 1.0)
                ]
            )
        }

        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pb,
            formatDescriptionOut: &formatDesc
        ) == noErr, let desc = formatDesc else {
            return nil
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: .zero,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pb,
            formatDescription: desc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sb = sampleBuffer else {
            return nil
        }

        // CRITICAL: Tell AVSampleBufferDisplayLayer to render immediately instead of waiting on a timebase
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sb
    }

    private static func uiColor(hex: String) -> UIColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        if cleaned.count == 6 {
            return UIColor(
                red: CGFloat((int >> 16) & 0xFF) / 255.0,
                green: CGFloat((int >> 8) & 0xFF) / 255.0,
                blue: CGFloat(int & 0xFF) / 255.0,
                alpha: 0.95
            )
        }
        return .systemBlue
    }
}

extension FloatingSubtitlePiPManager: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = true
            self.renderCurrentSubtitle(force: true)
            self.startKeepAlive()
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.isPiPActive = false
            self.stopKeepAlive()
        }
    }
}

extension FloatingSubtitlePiPManager: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        Task { @MainActor in
            if playing {
                AudioPlayerManager.shared.play()
            } else {
                AudioPlayerManager.shared.pause()
            }
            pictureInPictureController.invalidatePlaybackState()
        }
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: CMTime(seconds: 3600, preferredTimescale: 600))
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        MainActor.assumeIsolated { !AudioPlayerManager.shared.isPlaying }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        Task { @MainActor in
            self.renderCurrentSubtitle()
        }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            if skipInterval.seconds < 0 {
                AudioPlayerManager.shared.previousSentence()
            } else {
                AudioPlayerManager.shared.nextSentence()
            }
            self.renderCurrentSubtitle()
            completionHandler()
        }
    }
}

/// Tiny invisible host view required by iOS so AVSampleBufferDisplayLayer is in the active window hierarchy.
struct PiPHostView: UIViewRepresentable {
    func makeUIView(context: Context) -> PiPLayerContainerView {
        PiPLayerContainerView(layer: FloatingSubtitlePiPManager.shared.displayLayer)
    }

    func updateUIView(_ uiView: PiPLayerContainerView, context: Context) {}
}

final class PiPLayerContainerView: UIView {
    private let sampleLayer: AVSampleBufferDisplayLayer

    init(layer: AVSampleBufferDisplayLayer) {
        self.sampleLayer = layer
        super.init(frame: CGRect(x: 0, y: 0, width: 210, height: 60))
        self.layer.addSublayer(sampleLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        sampleLayer.frame = bounds
    }
}
