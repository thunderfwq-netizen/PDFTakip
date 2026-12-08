import Foundation
import AVFAudio

/// AVAudioEngine'den gelen ham ses tamponlarını 16kHz Int16 PCM'e dönüştürüp
/// URLSessionWebSocketTask üzerinden Deepgram'a gerçek zamanlı aktaran Pro motor.
final class DeepgramWebSocketService {
    private let sendLock = NSLock()
    private var webSocketTask: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var audioConverter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?
    private var reusablePCMBuffer: AVAudioPCMBuffer?
    private var keepAliveTimer: Timer?

    private var isActive = false
    private var apiKey: String = ""
    private var language: SpeechLanguage = .turkish
    private var model: DeepgramModelOption = .nova3
    private var keyterms: [String] = []
    private var onTranscript: ((String, Bool) -> Void)?
    private var onStatusChange: ((String) -> Void)?
    private var onError: ((String) -> Void)?

    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 16_000,
        channels: 1,
        interleaved: true
    )!

    func start(
        apiKey: String,
        language: SpeechLanguage,
        model: DeepgramModelOption = .nova3,
        keyterms: [String] = [],
        onTranscript: @escaping (String, Bool) -> Void,
        onStatusChange: @escaping (String) -> Void,
        onError: @escaping (String) -> Void
    ) {
        stop()

        self.apiKey = apiKey
        self.language = language
        self.model = model
        self.keyterms = Array(keyterms.prefix(35))
        self.onTranscript = onTranscript
        self.onStatusChange = onStatusChange
        self.onError = onError
        self.isActive = true

        connectWebSocket()
        startKeepAliveTimer()
    }

    func stop() {
        isActive = false
        DispatchQueue.main.async { [weak self] in
            self?.keepAliveTimer?.invalidate()
            self?.keepAliveTimer = nil
        }

        sendLock.lock()
        let task = webSocketTask
        webSocketTask = nil
        audioConverter = nil
        sourceFormat = nil
        sendLock.unlock()

        task?.cancel(with: .normalClosure, reason: nil)
        urlSession?.invalidateAndCancel()
        urlSession = nil
    }

    /// AVAudioEngine tap thread'inden çağrılır; sesi 16kHz linear16 PCM'e dönüştürüp WebSocket'e gönderir.
    func sendAudioBuffer(_ buffer: AVAudioPCMBuffer, inputFormat: AVAudioFormat) {
        guard isActive else { return }

        sendLock.lock()
        let task = webSocketTask
        if sourceFormat != inputFormat || audioConverter == nil {
            sourceFormat = inputFormat
            audioConverter = AVAudioConverter(from: inputFormat, to: targetFormat)
        }
        let converter = audioConverter
        sendLock.unlock()

        guard let task = task, let converter = converter else { return }

        let ratio = targetFormat.sampleRate / inputFormat.sampleRate
        let outputFrameCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        sendLock.lock()
        if reusablePCMBuffer == nil || (reusablePCMBuffer?.frameCapacity ?? 0) < outputFrameCapacity {
            reusablePCMBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputFrameCapacity)
        }
        let pcmBuffer = reusablePCMBuffer
        sendLock.unlock()
        guard let pcmBuffer = pcmBuffer else { return }
        pcmBuffer.frameLength = 0

        var hasProvidedInput = false
        var conversionError: NSError?
        _ = converter.convert(to: pcmBuffer, error: &conversionError) { _, outStatus in
            if hasProvidedInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            hasProvidedInput = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard conversionError == nil,
              pcmBuffer.frameLength > 0,
              let channelData = pcmBuffer.int16ChannelData else {
            return
        }

        let byteCount = Int(pcmBuffer.frameLength) * MemoryLayout<Int16>.size
        let data = Data(bytes: channelData.pointee, count: byteCount)

        task.send(.data(data)) { _ in }
    }

    private func connectWebSocket() {
        guard isActive else { return }

        var components = URLComponents(string: "wss://api.deepgram.com/v1/listen")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "model", value: model.rawValue),
            URLQueryItem(name: "language", value: language.deepgramCode),
            URLQueryItem(name: "encoding", value: "linear16"),
            URLQueryItem(name: "sample_rate", value: "16000"),
            URLQueryItem(name: "channels", value: "1"),
            URLQueryItem(name: "interim_results", value: "true"),
            URLQueryItem(name: "smart_format", value: "false"),
            URLQueryItem(name: "punctuate", value: "false"),
            URLQueryItem(name: "endpointing", value: "100"),
            URLQueryItem(name: "mip_opt_out", value: "true")
        ]
        if model == .nova3 && !keyterms.isEmpty {
            for term in keyterms {
                items.append(URLQueryItem(name: "keyterm", value: term))
            }
        }
        components.queryItems = items

        guard let url = components.url else { return }
        var request = URLRequest(url: url)
        request.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")

        let session = URLSession(configuration: .default)
        let task = session.webSocketTask(with: request)

        sendLock.lock()
        self.urlSession = session
        self.webSocketTask = task
        sendLock.unlock()

        task.resume()
        onStatusChange?("Dinleniyor • Deepgram \(model.rawValue.uppercased()) (100ms)")
        receiveNextMessage(from: task)
    }

    private func receiveNextMessage(from task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self = self, self.isActive else { return }

            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    self.parseDeepgramJSON(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.parseDeepgramJSON(text)
                    }
                @unknown default:
                    break
                }
                self.receiveNextMessage(from: task)

            case .failure(let error):
                guard self.isActive else { return }
                self.onStatusChange?("Deepgram yeniden bağlanıyor...")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    guard let self = self, self.isActive else { return }
                    self.connectWebSocket()
                }
                if (error as NSError).code == -1011 {
                    self.onError?("Deepgram API anahtarı geçersiz veya yetkisiz.")
                }
            }
        }
    }

    private func parseDeepgramJSON(_ jsonString: String) {
        guard let data = jsonString.data(using: .utf8),
              let response = try? JSONDecoder().decode(DeepgramResponse.self, from: data),
              let transcript = response.channel?.alternatives.first?.transcript,
              !transcript.isEmpty else {
            return
        }
        onTranscript?(transcript, response.isFinal ?? false)
    }

    private func startKeepAliveTimer() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.keepAliveTimer?.invalidate()
            self.keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: true) { [weak self] _ in
                guard let self = self, self.isActive else { return }
                self.sendLock.lock()
                let task = self.webSocketTask
                self.sendLock.unlock()
                task?.send(.string(#"{"type":"KeepAlive"}"#)) { _ in }
            }
            if let timer = self.keepAliveTimer {
                RunLoop.main.add(timer, forMode: .common)
            }
        }
    }
}

private struct DeepgramResponse: Decodable {
    let isFinal: Bool?
    let channel: Channel?

    enum CodingKeys: String, CodingKey {
        case isFinal = "is_final"
        case channel
    }

    struct Channel: Decodable {
        let alternatives: [Alternative]
    }

    struct Alternative: Decodable {
        let transcript: String
    }
}
