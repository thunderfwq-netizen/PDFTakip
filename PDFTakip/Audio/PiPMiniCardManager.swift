import Foundation
import SwiftUI
import UIKit
import AVKit
import AVFoundation
import CoreMedia
import CoreVideo

/// Tek target'lı (Sideloadly / ücretsiz Apple ID uyumlu) Picture-in-Picture (PiP) küçük takip kartı yöneticisi.
/// Uygulama dışına çıkıldığında aktif kelimeyi, bağlamı, sayfa numarasını ve WPM bilgisini yüzen kart olarak gösterir.
final class PiPMiniCardManager: NSObject, ObservableObject {
    @Published var isPiPActive: Bool = false
    @Published var isPiPPossible: Bool = false

    let displayLayer = AVSampleBufferDisplayLayer()
    private var pipController: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?
    private var activeObservation: NSKeyValueObservation?

    var onTogglePlayPause: (() -> Void)?
    var onSkipWords: ((Int) -> Void)?
    var isCurrentlyPlayingProvider: (() -> Bool)?
    var onPiPStateChanged: ((Bool) -> Void)?

    private let renderSize = CGSize(width: 480, height: 190)
    private var pixelBufferPool: CVPixelBufferPool?
    private var lastFrameSignature: String = "" 

    override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor(red: 0.09, green: 0.10, blue: 0.14, alpha: 1.0).cgColor
        setupPixelBufferPool()
        setupController()
    }

    private func setupPixelBufferPool() {
        let poolAttrs: [String: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey as String: 3
        ]
        let bufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(renderSize.width),
            kCVPixelBufferHeightKey as String: Int(renderSize.height),
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, bufferAttrs as CFDictionary, &pool)
        self.pixelBufferPool = pool
    }

    deinit {
        possibleObservation?.invalidate()
        activeObservation?.invalidate()
    }

    private func setupController() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: contentSource)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        self.pipController = controller

        possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] ctrl, _ in
            DispatchQueue.main.async {
                self?.isPiPPossible = ctrl.isPictureInPicturePossible
            }
        }
        activeObservation = controller.observe(\.isPictureInPictureActive, options: [.initial, .new]) { [weak self] ctrl, _ in
            DispatchQueue.main.async {
                self?.isPiPActive = ctrl.isPictureInPictureActive
                self?.onPiPStateChanged?(ctrl.isPictureInPictureActive)
            }
        }
    }

    func togglePiP() {
        guard let controller = pipController else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            // PiP başlamadan önce en az bir kare kuyruğa alınmış olmalı
            if displayLayer.status == .failed {
                displayLayer.flush()
            }
            controller.startPictureInPicture()
        }
    }

    func invalidatePlaybackState() {
        pipController?.invalidatePlaybackState()
    }

    /// Aktif kelime, çevreleyen kelimeler ve durum bilgisini şık bir kart olarak çizip PiP katmanına aktarır.
    func updateCard(
        previousWords: String,
        activeWord: String,
        nextWords: String,
        pageInfo: String,
        wpm: Int,
        isListening: Bool,
        highlightColor: UIColor,
        cardTheme: PiPCardTheme = .dark
    ) {
        let signature = "\(previousWords)|\(activeWord)|\(nextWords)|\(pageInfo)|\(wpm)|\(isListening)|\(cardTheme.rawValue)"
        if displayLayer.status == .failed {
            displayLayer.flush()
            lastFrameSignature = ""
        } else if signature == lastFrameSignature {
            return
        }
        lastFrameSignature = signature

        guard let pixelBuffer = renderPixelBuffer(
            previousWords: previousWords,
            activeWord: activeWord,
            nextWords: nextWords,
            pageInfo: pageInfo,
            wpm: wpm,
            isListening: isListening,
            highlightColor: highlightColor,
            cardTheme: cardTheme
        ),
        let sampleBuffer = makeSampleBuffer(from: pixelBuffer) else {
            return
        }

        displayLayer.enqueue(sampleBuffer)
    }

    private func renderPixelBuffer(
        previousWords: String,
        activeWord: String,
        nextWords: String,
        pageInfo: String,
        wpm: Int,
        isListening: Bool,
        highlightColor: UIColor,
        cardTheme: PiPCardTheme
    ) -> CVPixelBuffer? {
        let width = Int(renderSize.width)
        let height = Int(renderSize.height)

        var pixelBuffer: CVPixelBuffer?
        let status: CVReturn
        if let pool = pixelBufferPool {
            status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
        } else {
            let attrs: [String: Any] = [
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
            status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                attrs as CFDictionary,
                &pixelBuffer
            )
        }
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let context = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return nil
        }

        // UIKit koordinat sistemine çevir (üstten aşağı)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1.0, y: -1.0)

        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }

        let rect = CGRect(origin: .zero, size: renderSize)

        // Seçilen temaya göre kart arka planı
        cardTheme.backgroundUIColor.setFill()
        UIRectFill(rect)

        // Üst bilgi çubuğu (canlı durum noktası + sayfa + WPM)
        let dotColor = isListening ? UIColor.systemGreen : UIColor.systemOrange
        dotColor.setFill()
        UIBezierPath(ovalIn: CGRect(x: 20, y: 18, width: 10, height: 10)).fill()

        let headerAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: cardTheme.secondaryTextUIColor
        ]
        let statusText = isListening ? "CANLI TAKİP" : "HAZIR"
        NSString(string: "\(statusText)  •  Sayfa \(pageInfo)").draw(at: CGPoint(x: 38, y: 14), withAttributes: headerAttrs)

        let wpmText = NSString(string: "\(wpm) WPM")
        let wpmAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .bold),
            .foregroundColor: highlightColor
        ]
        let wpmSize = wpmText.size(withAttributes: wpmAttrs)
        wpmText.draw(at: CGPoint(x: renderSize.width - wpmSize.width - 20, y: 14), withAttributes: wpmAttrs)

        // Ayırıcı çizgi
        UIColor(white: 1.0, alpha: 0.12).setFill()
        UIRectFill(CGRect(x: 20, y: 44, width: renderSize.width - 40, height: 1))

        // Önceki kelimeler (soluk)
        let prevParagraph = NSMutableParagraphStyle()
        prevParagraph.alignment = .center
        prevParagraph.lineBreakMode = .byTruncatingHead
        let prevAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 17, weight: .regular),
            .foregroundColor: cardTheme.secondaryTextUIColor,
            .paragraphStyle: prevParagraph
        ]
        NSString(string: previousWords).draw(
            in: CGRect(x: 20, y: 54, width: renderSize.width - 40, height: 24),
            withAttributes: prevAttrs
        )

        // Aktif kelime (vurgulu hap kutusu)
        let activeDisplay = activeWord.isEmpty ? "t'Lectio Hazır" : activeWord
        let activeAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 30, weight: .bold),
            .foregroundColor: UIColor.black
        ]
        let activeSize = NSString(string: activeDisplay).size(withAttributes: activeAttrs)
        let pillWidth = min(renderSize.width - 36, activeSize.width + 32)
        let pillRect = CGRect(
            x: (renderSize.width - pillWidth) / 2.0,
            y: 84,
            width: pillWidth,
            height: 46
        )
        highlightColor.setFill()
        UIBezierPath(roundedRect: pillRect, cornerRadius: 12).fill()

        let activeCentered = NSMutableParagraphStyle()
        activeCentered.alignment = .center
        activeCentered.lineBreakMode = .byTruncatingTail
        var activeDrawAttrs = activeAttrs
        activeDrawAttrs[.paragraphStyle] = activeCentered
        NSString(string: activeDisplay).draw(
            in: CGRect(x: pillRect.minX + 10, y: pillRect.minY + 5, width: pillRect.width - 20, height: 38),
            withAttributes: activeDrawAttrs
        )

        // Sıradaki kelimeler
        let nextParagraph = NSMutableParagraphStyle()
        nextParagraph.alignment = .center
        nextParagraph.lineBreakMode = .byTruncatingTail
        let nextAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 18, weight: .medium),
            .foregroundColor: cardTheme.primaryTextUIColor,
            .paragraphStyle: nextParagraph
        ]
        NSString(string: nextWords).draw(
            in: CGRect(x: 20, y: 142, width: renderSize.width - 40, height: 28),
            withAttributes: nextAttrs
        )

        return buffer
    }

    private func makeSampleBuffer(from pixelBuffer: CVPixelBuffer) -> CMSampleBuffer? {
        var formatDescription: CMVideoFormatDescription?
        let descStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDescription
        )
        guard descStatus == noErr, let formatDesc = formatDescription else { return nil }

        var timingInfo = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDesc,
            sampleTiming: &timingInfo,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let readyBuffer = sampleBuffer else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(readyBuffer, createIfNecessary: true) as? [NSMutableDictionary],
           let first = attachments.first {
            first[kCMSampleAttachmentKey_DisplayImmediately as String] = true
        }
        return readyBuffer
    }
}

extension PiPMiniCardManager: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async { self.isPiPActive = true }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        DispatchQueue.main.async { self.isPiPActive = false }
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
}

extension PiPMiniCardManager: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.onTogglePlayPause?()
        }
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        !(isCurrentlyPlayingProvider?() ?? false)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        // Sabit 480x190 yüksek çözünürlüklü kart tüm PiP boyutlarında net ölçeklenir
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        let delta = skipInterval.seconds >= 0 ? 5 : -5
        DispatchQueue.main.async { [weak self] in
            self?.onSkipWords?(delta)
            completionHandler()
        }
    }

    func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }
}

/// PiP'nin çalışması için AVSampleBufferDisplayLayer'ı SwiftUI görünüm ağacına sessizce bağlayan yardımcı görünüm.
struct PiPHostLayerView: UIViewRepresentable {
    let displayLayer: AVSampleBufferDisplayLayer

    func makeUIView(context: Context) -> PiPHostContainerUIView {
        let view = PiPHostContainerUIView()
        view.attach(displayLayer)
        return view
    }

    func updateUIView(_ uiView: PiPHostContainerUIView, context: Context) {
        uiView.attach(displayLayer)
    }
}

final class PiPHostContainerUIView: UIView {
    private weak var hostedLayer: AVSampleBufferDisplayLayer?

    func attach(_ sampleLayer: AVSampleBufferDisplayLayer) {
        if hostedLayer !== sampleLayer {
            hostedLayer?.removeFromSuperlayer()
            sampleLayer.frame = bounds
            layer.addSublayer(sampleLayer)
            hostedLayer = sampleLayer
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        hostedLayer?.frame = bounds
    }
}
