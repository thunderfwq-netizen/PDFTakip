import Foundation
import AVFAudio
import Speech

/// iOS 26 / iOS 27 için 60 saniye sınırı olmayan, tamamen cihaz içi yeni nesil Apple SpeechAnalyzer servisi.
/// Daha eski Xcode SDK'larında veya desteklenmeyen cihaz/dillerde otomatik olarak klasik SFSpeechRecognizer'a düşer.
final class SpeechAnalyzerService {
    private let bufferLock = NSLock()
    private var isRunning = false
    private var audioConverter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?
    private var targetFormat: AVAudioFormat?

    #if compiler(>=6.2)
    private var activeStopHandler: (() -> Void)?
    private var activeBufferSender: ((AVAudioPCMBuffer) -> Void)?
    #endif

    /// Cihaz ve seçilen dil iOS 26/27 SpeechAnalyzer'ı destekliyorsa başlatır ve `true` döner; aksi halde `false` döner.
    func startIfSupported(
        language: SpeechLanguage,
        onTranscript: @escaping (String, Bool) -> Void,
        onStatusChange: @escaping (String) -> Void
    ) async -> Bool {
        stop()

        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return await startModernAnalyzer(
                language: language,
                onTranscript: onTranscript,
                onStatusChange: onStatusChange
            )
        }
        #endif

        return false
    }

    func appendAudioBuffer(_ buffer: AVAudioPCMBuffer, inputFormat: AVAudioFormat) {
        #if compiler(>=6.2)
        bufferLock.lock()
        let running = isRunning
        let sender = activeBufferSender
        let outFmt = targetFormat
        if running, let outFmt = outFmt {
            if sourceFormat != inputFormat || audioConverter == nil {
                sourceFormat = inputFormat
                audioConverter = AVAudioConverter(from: inputFormat, to: outFmt)
            }
        }
        let converter = audioConverter
        bufferLock.unlock()

        guard running, let sender = sender, let outFmt = outFmt else { return }

        if inputFormat == outFmt {
            sender(buffer)
            return
        }

        guard let converter = converter else { return }
        let ratio = outFmt.sampleRate / inputFormat.sampleRate
        let frameCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let converted = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: frameCapacity) else { return }

        var provided = false
        var error: NSError?
        _ = converter.convert(to: converted, error: &error) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return buffer
        }

        if error == nil, converted.frameLength > 0 {
            sender(converted)
        }
        #endif
    }

    func stop() {
        bufferLock.lock()
        isRunning = false
        audioConverter = nil
        sourceFormat = nil
        targetFormat = nil
        #if compiler(>=6.2)
        let stopHandler = activeStopHandler
        activeStopHandler = nil
        activeBufferSender = nil
        #endif
        bufferLock.unlock()

        #if compiler(>=6.2)
        stopHandler?()
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private func startModernAnalyzer(
        language: SpeechLanguage,
        onTranscript: @escaping (String, Bool) -> Void,
        onStatusChange: @escaping (String) -> Void
    ) async -> Bool {
        guard SpeechTranscriber.isAvailable else {
            return false
        }

        let requestedLocale = Locale(identifier: language.rawValue)
        guard let supportedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: requestedLocale) else {
            return false
        }

        let transcriber = SpeechTranscriber(
            locale: supportedLocale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: []
        )

        do {
            if let installRequest = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                onStatusChange("iOS 26/27 konuşma modeli indiriliyor...")
                try await installRequest.downloadAndInstall()
            }

            guard let bestFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                return false
            }

            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)

            let resultsTask = Task {
                do {
                    for try await result in transcriber.results {
                        let plainText = String(result.text.characters)
                        if !plainText.isEmpty {
                            onTranscript(plainText, result.isFinal)
                        }
                    }
                } catch {
                    // Oturum sonlandı
                }
            }

            try await analyzer.start(inputSequence: stream)

            bufferLock.lock()
            self.targetFormat = bestFormat
            self.isRunning = true
            self.activeBufferSender = { pcmBuffer in
                continuation.yield(AnalyzerInput(buffer: pcmBuffer))
            }
            self.activeStopHandler = {
                continuation.finish()
                resultsTask.cancel()
                Task {
                    try? await analyzer.finalizeAndFinishThroughEndOfInput()
                }
            }
            bufferLock.unlock()

            onStatusChange("Dinleniyor • Apple SpeechAnalyzer (iOS 26/27 Sınırsız)")
            return true
        } catch {
            stop()
            return false
        }
    }
    #endif
}
