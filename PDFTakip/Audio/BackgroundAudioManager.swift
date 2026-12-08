import Foundation
import AVFAudio

enum AudioEngineError: LocalizedError {
    case microphonePermissionDenied
    case sessionActivationFailed(String)
    case invalidInputFormat
    case engineStartFailed(String)

    var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "Mikrofon izni verilmedi. Lütfen iPhone Ayarlar > t'Lectio bölümünden mikrofon erişimini açın."
        case .sessionActivationFailed(let detail):
            return "Ses oturumu başlatılamadı: \(detail)"
        case .invalidInputFormat:
            return "Mikrofon ses girişi algılanamadı."
        case .engineStartFailed(let detail):
            return "AVAudioEngine başlatılamadı: \(detail)"
        }
    }
}

/// Ekran kilitliyken veya uygulama arka plandayken AVAudioEngine'i kesintisiz canlı tutan ses yöneticisi.
final class BackgroundAudioManager {
    private let audioEngine = AVAudioEngine()
    private let dspProcessor = ClassroomAudioProcessor()
    private let lock = NSLock()

    private var bufferHandler: ((AVAudioPCMBuffer, AVAudioFormat) -> Void)?
    private var levelHandler: ((Float) -> Void)?
    private var interruptionBeganHandler: (() -> Void)?
    private var interruptionEndedHandler: (() -> Void)?
    private var isRunning = false
    private var isTapInstalled = false
    private var classroomModeEnabled = true
    private var lastLevelEmitTime: CFAbsoluteTime = 0

    init() {
        registerNotifications()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        stopEngine()
    }

    func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    /// Uygulama ön plandayken "Başlat" butonuna dokunulduğunda çağrılır.
    func startEngine(
        classroomMode: Bool = true,
        onBuffer: @escaping (AVAudioPCMBuffer, AVAudioFormat) -> Void,
        onAudioLevel: @escaping (Float) -> Void = { _ in },
        onInterruptionBegan: @escaping () -> Void,
        onInterruptionEnded: @escaping () -> Void
    ) throws {
        lock.lock()
        self.classroomModeEnabled = classroomMode
        self.bufferHandler = onBuffer
        self.levelHandler = onAudioLevel
        self.interruptionBeganHandler = onInterruptionBegan
        self.interruptionEndedHandler = onInterruptionEnded
        lock.unlock()

        dspProcessor.reset()
        try configureAudioSession()
        try installTapAndStart()
    }

    func stopEngine(deactivateSession: Bool = true) {
        lock.lock()
        isRunning = false
        bufferHandler = nil
        levelHandler = nil
        lock.unlock()

        if isTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
        if audioEngine.isRunning {
            audioEngine.stop()
        }

        if deactivateSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        lock.lock()
        let isClassroom = classroomModeEnabled
        lock.unlock()

        do {
            // Sınıf modunda uzak sesleri daha güçlü alan .videoRecording profili kullanılır
            let preferredMode: AVAudioSession.Mode = isClassroom ? .videoRecording : .measurement
            try session.setCategory(
                .playAndRecord,
                mode: preferredMode,
                options: [.mixWithOthers, .allowBluetooth, .defaultToSpeaker]
            )
            try session.setPreferredIOBufferDuration(0.01)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            if isClassroom && session.isInputGainSettable {
                try? session.setInputGain(1.0)
            }
        } catch {
            throw AudioEngineError.sessionActivationFailed(error.localizedDescription)
        }
    }

    private func installTapAndStart() throws {
        let inputNode = audioEngine.inputNode
        if isTapInstalled {
            inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }

        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw AudioEngineError.invalidInputFormat
        }

        inputNode.installTap(onBus: 0, bufferSize: 512, format: format) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.lock.lock()
            let handler = self.bufferHandler
            let levelCb = self.levelHandler
            let isClassroom = self.classroomModeEnabled
            self.lock.unlock()

            let level = self.dspProcessor.processInPlace(buffer, sampleRate: format.sampleRate, classroomMode: isClassroom)
            let now = CFAbsoluteTimeGetCurrent()
            if now - self.lastLevelEmitTime >= 0.08 {
                self.lastLevelEmitTime = now
                levelCb?(level)
            }
            handler?(buffer, format)
        }
        isTapInstalled = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
            lock.lock()
            isRunning = true
            lock.unlock()
        } catch {
            throw AudioEngineError.engineStartFailed(error.localizedDescription)
        }
    }

    // MARK: - Kesinti ve Rota Değişimi Yönetimi
    private func registerNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }

        switch type {
        case .began:
            if audioEngine.isRunning {
                audioEngine.pause()
            }
            lock.lock()
            let cb = interruptionBeganHandler
            lock.unlock()
            cb?()

        case .ended:
            lock.lock()
            let shouldBeRunning = isRunning
            let cb = interruptionEndedHandler
            lock.unlock()

            guard shouldBeRunning else { return }

            do {
                try configureAudioSession()
                if !audioEngine.isRunning {
                    try installTapAndStart()
                }
                cb?()
            } catch {
                // Yeniden başlatma hatası olursa üst katmana bildirilebilir
            }

        @unknown default:
            break
        }
    }

    @objc private func handleRouteChange(_ notification: Notification) {
        lock.lock()
        let shouldBeRunning = isRunning
        lock.unlock()
        guard shouldBeRunning else { return }

        guard let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
            return
        }

        if reason == .oldDeviceUnavailable || reason == .newDeviceAvailable {
            do {
                try configureAudioSession()
                try installTapAndStart()
            } catch {
                // Bluetooth/kulaklık geçişinde format yenileme denemesi
            }
        }
    }
}
