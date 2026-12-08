import Foundation
import SwiftUI
import UIKit
import PDFKit

@MainActor
final class ReaderViewModel: ObservableObject {
    // MARK: - Yayınlanan Durumlar
    @Published var extractedDoc: ExtractedPDFDocument?
    @Published var pdfDocument: PDFDocument?
    @Published var currentWordIndex: Int = 0
    @Published var uiSyncedWordIndex: Int = 0
    @Published var viewMode: ReaderViewMode = .pdf

    @Published var isListening: Bool = false
    @Published var isSimulating: Bool = false
    @Published var isPiPActive: Bool = false
    @Published var audioInputLevel: Float = 0.0
    @Published var statusBanner: String = "PDF seçin ve okumaya başlayın"
    @Published var alertMessage: String?
    @Published var showAlert: Bool = false

    @Published var settings: AppSettings
    @Published var stats = SessionStats()
    @Published var vocabularyItems: [VocabularyItem] = []

    // Kelime defteri ekleme modal durumu
    @Published var selectedTokenForVocab: WordToken?
    @Published var hasDeepgramKey: Bool = false
    @Published var hasGeminiKey: Bool = false

    // MARK: - Dahili Servisler
    private nonisolated let extractor = PDFExtractor()
    private let matcher = WordMatcherEngine()
    private let persistence = PersistenceStore()
    private let aiMeaningService = AIWordMeaningService()
    let pipManager = PiPMiniCardManager()

    private let audioManager = BackgroundAudioManager()
    private let appleAnalyzerSTT = SpeechAnalyzerService()
    private let appleSTT = SpeechRecognizerService()
    private let deepgramSTT = DeepgramWebSocketService()

    private var sessionTimer: Timer?
    private var simulatorTimer: Timer?
    private var isAppInForeground: Bool = true
    private var isStartingListening: Bool = false
    private var lastProgressSaveDate: Date = .distantPast
    private var documentKeyterms: [String] = []
    private var skippedIndexSet: Set<Int> = []

    private static let exportDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.locale = Locale(identifier: "tr_TR")
        return f
    }()

    init() {
        self.settings = persistence.loadSettings()
        self.vocabularyItems = persistence.loadVocabulary()
        self.hasDeepgramKey = (KeychainHelper.loadDeepgramAPIKey() != nil)
        self.hasGeminiKey = (KeychainHelper.loadGeminiAPIKey() != nil)
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
        configurePiPCallbacks()
        restoreLastOpenedPDFIfAvailable()
        refreshPiPCard()
    }

    private func configurePiPCallbacks() {
        pipManager.onTogglePlayPause = { [weak self] in
            self?.toggleListening()
        }
        pipManager.onSkipWords = { [weak self] delta in
            guard let self = self else { return }
            self.jumpToWord(index: self.currentWordIndex + delta, announce: false)
        }
        pipManager.isCurrentlyPlayingProvider = { [weak self] in
            guard let self = self else { return false }
            return self.isListening || self.isSimulating
        }
        pipManager.onPiPStateChanged = { [weak self] active in
            self?.isPiPActive = active
            if active { self?.refreshPiPCard() }
        }
    }

    func togglePiPMiniCard() {
        refreshPiPCard()
        pipManager.togglePiP()
    }

    func refreshPiPCard() {
        guard let tokens = extractedDoc?.tokens, !tokens.isEmpty else {
            pipManager.updateCard(
                previousWords: "",
                activeWord: "PDF Seçin",
                nextWords: "Başlatınca kelime takibi burada görünür",
                pageInfo: "0 / 0",
                wpm: 0,
                isListening: false,
                highlightColor: settings.highlightColor.uiColor,
                cardTheme: settings.pipTheme
            )
            return
        }

        let idx = max(0, min(currentWordIndex, tokens.count - 1))
        let prevStart = max(0, idx - 4)
        let prevStr = prevStart < idx ? tokens[prevStart..<idx].map(\.rawText).joined(separator: " ") : ""
        let activeStr = tokens[idx].rawText
        let nextEnd = min(tokens.count, idx + 5)
        let nextStr = (idx + 1) < nextEnd ? tokens[(idx + 1)..<nextEnd].map(\.rawText).joined(separator: " ") : ""
        let pageInfo = "\(tokens[idx].pageIndex + 1) / \(extractedDoc?.pageCount ?? 1)"

        pipManager.updateCard(
            previousWords: prevStr,
            activeWord: activeStr,
            nextWords: nextStr,
            pageInfo: pageInfo,
            wpm: stats.wordsPerMinute,
            isListening: isListening || isSimulating,
            highlightColor: settings.highlightColor.uiColor,
            cardTheme: settings.pipTheme
        )
        pipManager.invalidatePlaybackState()
    }

    // MARK: - Hesaplanan Özellikler
    var activeToken: WordToken? {
        guard let tokens = extractedDoc?.tokens,
              uiSyncedWordIndex >= 0,
              uiSyncedWordIndex < tokens.count else {
            return nil
        }
        return tokens[uiSyncedWordIndex]
    }

    var currentPageDisplay: String {
        guard let doc = extractedDoc, let token = activeToken else { return "0 / 0" }
        return "\(token.pageIndex + 1) / \(doc.pageCount)"
    }

    var progressPercentage: Double {
        guard let total = extractedDoc?.tokens.count, total > 0 else { return 0 }
        return min(1.0, Double(currentWordIndex + 1) / Double(total))
    }

    // MARK: - ScenePhase (Arka Plan / Ön Plan Optimizasyonu)
    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .active:
            isAppInForeground = true
            // Arka planda ilerleyen indeksi tek seferde UI'ya yansıt
            if uiSyncedWordIndex != currentWordIndex {
                uiSyncedWordIndex = currentWordIndex
            }
        case .inactive, .background:
            isAppInForeground = false
            saveProgressNow()
        @unknown default:
            break
        }
    }

    // MARK: - PDF Yükleme
    func importPDF(from url: URL) {
        stopAllTracking()
        statusBanner = "PDF çözümleniyor..."

        let localeID = settings.speechLanguage.rawValue
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let extracted = try self.extractor.importAndExtract(from: url, localeIdentifier: localeID)
                let pdf = PDFDocument(url: extracted.localURL)
                DispatchQueue.main.async {
                    self.applyLoadedDocument(extracted, pdf: pdf)
                }
            } catch {
                DispatchQueue.main.async {
                    self.statusBanner = "PDF yüklenemedi"
                    self.presentAlert(error.localizedDescription)
                }
            }
        }
    }

    private func restoreLastOpenedPDFIfAvailable() {
        guard let last = persistence.loadLastOpenedDocument() else { return }
        let localeID = settings.speechLanguage.rawValue
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            if let extracted = try? self.extractor.extractFromLocalURL(
                last.url,
                documentID: last.documentID,
                fileName: last.fileName,
                localeIdentifier: localeID
            ) {
                let pdf = PDFDocument(url: extracted.localURL)
                DispatchQueue.main.async {
                    self.applyLoadedDocument(extracted, pdf: pdf)
                }
            }
        }
    }

    private func applyLoadedDocument(_ doc: ExtractedPDFDocument, pdf: PDFDocument?) {
        extractedDoc = doc
        pdfDocument = pdf
        documentKeyterms = TextNormalizer.extractKeyterms(from: doc.tokens, limit: 35)
        persistence.saveLastOpenedDocument(documentID: doc.documentID, fileName: doc.fileName, localURL: doc.localURL)

        let saved = persistence.loadProgress(for: doc.documentID)
        let resumeIndex = min(saved?.currentWordIndex ?? 0, max(0, doc.tokens.count - 1))

        currentWordIndex = resumeIndex
        uiSyncedWordIndex = resumeIndex
        stats = SessionStats()

        matcher.configure(
            tokens: doc.tokens,
            startIndex: resumeIndex,
            lookaheadWindow: settings.lookaheadWindowSize,
            classroomMode: settings.classroomModeEnabled,
            wideResyncEnabled: settings.wideResyncEnabled,
            localeIdentifier: settings.speechLanguage.rawValue
        )

        if resumeIndex > 0 {
            statusBanner = "Kaldığınız yerden devam: Sayfa \((doc.tokens[resumeIndex].pageIndex) + 1)"
        } else {
            statusBanner = "\(doc.fileName) hazır (\(doc.tokens.count) kelime)"
        }
        refreshPiPCard()
    }

    // MARK: - Sesli Takip Başlat / Durdur
    func toggleListening() {
        if isListening {
            stopListening()
        } else {
            startListening()
        }
    }

    func startListening() {
        guard !isStartingListening, !isListening else { return }
        guard extractedDoc != nil else {
            presentAlert("Lütfen önce bir PDF dosyası seçin.")
            return
        }

        if isSimulating {
            stopSimulation()
        }

        isStartingListening = true
        Task {
            defer { isStartingListening = false }
            let micGranted = await audioManager.requestMicrophonePermission()
            guard micGranted else {
                presentAlert(AudioEngineError.microphonePermissionDenied.localizedDescription)
                return
            }

            switch settings.sttEngine {
            case .appleAnalyzer:
                let speechGranted = await appleSTT.requestAuthorization()
                guard speechGranted else {
                    presentAlert("Konuşma tanıma izni verilmedi. Lütfen Ayarlar > t'Lectio üzerinden izin verin.")
                    return
                }
                let startedModern = await startAudioPipelineWithSpeechAnalyzer()
                if !startedModern {
                    startAudioPipelineWithAppleSTT()
                }

            case .appleSpeech:
                let speechGranted = await appleSTT.requestAuthorization()
                guard speechGranted else {
                    presentAlert("Konuşma tanıma izni verilmedi. Lütfen Ayarlar > t'Lectio üzerinden izin verin.")
                    return
                }
                startAudioPipelineWithAppleSTT()

            case .deepgramCloud:
                guard let apiKey = KeychainHelper.loadDeepgramAPIKey(), !apiKey.isEmpty else {
                    presentAlert("Deepgram Nova-3 motoru için Ayarlar ekranından geçerli bir Deepgram API anahtarı girin.")
                    return
                }
                startAudioPipelineWithDeepgram(apiKey: apiKey)
            }
        }
    }

    private func startAudioPipelineWithSpeechAnalyzer() async -> Bool {
        matcher.resetTranscriptBuffer()

        let started = await appleAnalyzerSTT.startIfSupported(
            language: settings.speechLanguage,
            onTranscript: { [weak self] transcript, _ in
                Task { @MainActor [weak self] in
                    self?.handleIncomingTranscript(transcript)
                }
            },
            onStatusChange: { [weak self] status in
                Task { @MainActor [weak self] in
                    self?.statusBanner = status
                }
            }
        )

        guard started else { return false }

        do {
            try audioManager.startEngine(
                classroomMode: settings.classroomModeEnabled,
                onBuffer: { [weak self] buffer, format in
                    self?.appleAnalyzerSTT.appendAudioBuffer(buffer, inputFormat: format)
                },
                onAudioLevel: { [weak self] level in
                    DispatchQueue.main.async { [weak self] in guard let self, self.isAppInForeground else { return }; self.audioInputLevel = level }
                },
                onInterruptionBegan: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.statusBanner = "Ses kesintisi — bekleniyor..."
                    }
                },
                onInterruptionEnded: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.statusBanner = "Kesinti bitti — SpeechAnalyzer devam ediyor"
                    }
                }
            )
            isListening = true
            startSessionTimer()
            refreshPiPCard()
            return true
        } catch {
            appleAnalyzerSTT.stop()
            presentAlert(error.localizedDescription)
            return false
        }
    }

    private func startAudioPipelineWithAppleSTT() {
        matcher.resetTranscriptBuffer()
        updateContextualHints()

        appleSTT.start(
            language: settings.speechLanguage,
            preferOnDevice: settings.preferOnDeviceRecognition,
            onTranscript: { [weak self] transcript, _ in
                Task { @MainActor [weak self] in
                    self?.handleIncomingTranscript(transcript)
                }
            },
            onSessionRotated: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.stats.sessionRotationsCount += 1
                    self?.matcher.resetTranscriptBuffer()
                    self?.updateContextualHints()
                }
            },
            onStatusChange: { [weak self] status in
                Task { @MainActor [weak self] in
                    self?.statusBanner = status
                }
            }
        )

        do {
            try audioManager.startEngine(
                classroomMode: settings.classroomModeEnabled,
                onBuffer: { [weak self] buffer, _ in
                    self?.appleSTT.appendAudioBuffer(buffer)
                },
                onAudioLevel: { [weak self] level in
                    DispatchQueue.main.async { [weak self] in guard let self, self.isAppInForeground else { return }; self.audioInputLevel = level }
                },
                onInterruptionBegan: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.statusBanner = "Ses kesintisi (arama vb.) — bekleniyor..."
                    }
                },
                onInterruptionEnded: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.appleSTT.forceRotateNow()
                        self?.statusBanner = "Kesinti bitti — dinleme otomatik devam ediyor"
                    }
                }
            )
            isListening = true
            startSessionTimer()
            refreshPiPCard()
        } catch {
            appleSTT.stop()
            presentAlert(error.localizedDescription)
        }
    }

    private func startAudioPipelineWithDeepgram(apiKey: String) {
        matcher.resetTranscriptBuffer()

        deepgramSTT.start(
            apiKey: apiKey,
            language: settings.speechLanguage,
            model: settings.deepgramModel,
            keyterms: documentKeyterms,
            onTranscript: { [weak self] transcript, _ in
                Task { @MainActor [weak self] in
                    self?.handleIncomingTranscript(transcript)
                }
            },
            onStatusChange: { [weak self] status in
                Task { @MainActor [weak self] in
                    self?.statusBanner = status
                }
            },
            onError: { [weak self] message in
                Task { @MainActor [weak self] in
                    self?.stopListening()
                    self?.presentAlert(message)
                }
            }
        )

        do {
            try audioManager.startEngine(
                classroomMode: settings.classroomModeEnabled,
                onBuffer: { [weak self] buffer, format in
                    self?.deepgramSTT.sendAudioBuffer(buffer, inputFormat: format)
                },
                onAudioLevel: { [weak self] level in
                    DispatchQueue.main.async { [weak self] in guard let self, self.isAppInForeground else { return }; self.audioInputLevel = level }
                },
                onInterruptionBegan: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.statusBanner = "Ses kesintisi — bekleniyor..."
                    }
                },
                onInterruptionEnded: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.statusBanner = "Kesinti bitti — Deepgram akışı devam ediyor"
                    }
                }
            )
            isListening = true
            startSessionTimer()
            refreshPiPCard()
        } catch {
            deepgramSTT.stop()
            presentAlert(error.localizedDescription)
        }
    }

    func stopListening() {
        audioManager.stopEngine(deactivateSession: !isPiPActive)
        appleAnalyzerSTT.stop()
        appleSTT.stop()
        deepgramSTT.stop()
        isListening = false
        audioInputLevel = 0.0
        stopSessionTimer()
        saveProgressNow()
        statusBanner = "Dinleme duraklatıldı"
        refreshPiPCard()
    }

    func stopAllTracking() {
        if isListening { stopListening() }
        if isSimulating { stopSimulation() }
    }

    // MARK: - Kelime Eşleştirme İşleyici
    private func handleIncomingTranscript(_ transcript: String) {
        stats.lastTranscriptPreview = String(transcript.suffix(56))

        guard let update = matcher.processTranscript(transcript) else {
            return
        }

        currentWordIndex = update.newWordIndex
        if update.wasWideResync, let token = extractedDoc?.tokens[safe: update.newWordIndex] {
            statusBanner = "Sınıf otomatik yakalandı: S.\(token.pageIndex + 1) • ‘\(token.rawText)’"
        }
        stats.wordsReadInSession += update.newlyAdvancedCount

        if !update.newlySkippedIndices.isEmpty {
            for idx in update.newlySkippedIndices where skippedIndexSet.insert(idx).inserted {
                stats.skippedIndices.append(idx)
            }
        }

        // Arka plandayken ana UI çizimini yormuyoruz; ön plandayken anında güncelliyoruz
        if isAppInForeground {
            uiSyncedWordIndex = currentWordIndex
        }

        // Küçük PiP kartı aktifse arka planda da anlık güncelle
        if pipManager.isPiPActive || isAppInForeground {
            refreshPiPCard()
        }

        if settings.sttEngine == .appleSpeech && currentWordIndex % 8 == 0 {
            updateContextualHints()
        }

        if Date().timeIntervalSince(lastProgressSaveDate) > 5.0 {
            saveProgressNow()
        }
    }

    private func updateContextualHints() {
        guard let tokens = extractedDoc?.tokens, !tokens.isEmpty else { return }
        let start = max(0, currentWordIndex)
        let end = min(tokens.count, start + 35)
        guard start < end else { return }
        let upcoming = tokens[start..<end].map { $0.rawText }
        appleSTT.updateContextualStrings(upcoming)
    }

    // MARK: - İstediğin Sayfanın İstediğin Yerinden Başlama / Dokunarak Atlama
    func jumpToWord(index: Int, announce: Bool = true) {
        guard let tokens = extractedDoc?.tokens, !tokens.isEmpty else { return }
        let clamped = max(0, min(index, tokens.count - 1))
        currentWordIndex = clamped
        uiSyncedWordIndex = clamped
        matcher.jump(to: clamped)
        updateContextualHints()
        saveProgressNow()
        refreshPiPCard()

        if settings.hapticsEnabled {
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()
        }

        if announce {
            let token = tokens[clamped]
            statusBanner = "Başlangıç: S.\(token.pageIndex + 1) • ‘\(token.rawText)’"
        }
    }

    // MARK: - Dahili Test / Okuma Simülatörü (Mikrofonsuz)
    func toggleSimulation() {
        if isSimulating {
            stopSimulation()
        } else {
            startSimulation()
        }
    }

    func startSimulation() {
        guard let doc = extractedDoc, !doc.tokens.isEmpty else {
            presentAlert("Simülasyon için önce bir PDF dosyası seçin.")
            return
        }

        if isListening {
            stopListening()
        }

        isSimulating = true
        matcher.resetTranscriptBuffer()
        startSessionTimer()
        statusBanner = "Simülasyon aktif (\(Int(settings.simulatorWPM)) WPM)"

        let interval = max(0.15, 60.0 / settings.simulatorWPM)
        var simCursor = currentWordIndex
        var rollingBuffer: [String] = []

        simulatorTimer?.invalidate()
        simulatorTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isSimulating, let tokens = self.extractedDoc?.tokens else { return }
                if simCursor >= tokens.count {
                    self.stopSimulation()
                    self.statusBanner = "Simülasyon tamamlandı"
                    return
                }

                // İsteğe bağlı kelime atlama testi: her 9 kelimede 1 kelimeyi atla, sıradaki 2 kelimeyle motor toparlasın
                if self.settings.simulatorSkipWords && simCursor > 0 && simCursor % 9 == 0 && simCursor + 1 < tokens.count {
                    simCursor += 1
                }

                let word = tokens[simCursor].rawText
                rollingBuffer.append(word)
                if rollingBuffer.count > 6 {
                    rollingBuffer.removeFirst()
                }
                self.handleIncomingTranscript(rollingBuffer.joined(separator: " "))
                simCursor += 1
            }
        }
    }

    func stopSimulation() {
        simulatorTimer?.invalidate()
        simulatorTimer = nil
        isSimulating = false
        stopSessionTimer()
        saveProgressNow()
        statusBanner = "Simülasyon durduruldu"
    }

    // MARK: - Oturum Süre Sayacı
    private func startSessionTimer() {
        sessionTimer?.invalidate()
        sessionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, (self.isListening || self.isSimulating) else { return }
                self.stats.elapsedSeconds += 1
                if self.isPiPActive {
                    self.refreshPiPCard()
                }
            }
        }
        if let timer = sessionTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func stopSessionTimer() {
        sessionTimer?.invalidate()
        sessionTimer = nil
    }

    // MARK: - Kalıcı Kayıt & Ayarlar
    func saveProgressNow() {
        guard let doc = extractedDoc, !doc.tokens.isEmpty else { return }
        let clamped = max(0, min(currentWordIndex, doc.tokens.count - 1))
        let pageIdx = doc.tokens[clamped].pageIndex
        let progress = SavedReadingProgress(
            documentID: doc.documentID,
            fileName: doc.fileName,
            currentWordIndex: clamped,
            currentPageIndex: pageIdx,
            totalWordsRead: stats.wordsReadInSession,
            lastUpdated: Date()
        )
        persistence.saveProgress(progress)
        lastProgressSaveDate = Date()
    }

    func updateSettings(_ newSettings: AppSettings) {
        let languageChanged = (settings.speechLanguage != newSettings.speechLanguage)
        let audioPipelineChanged = (
            settings.sttEngine != newSettings.sttEngine ||
            settings.speechLanguage != newSettings.speechLanguage ||
            settings.classroomModeEnabled != newSettings.classroomModeEnabled ||
            settings.preferOnDeviceRecognition != newSettings.preferOnDeviceRecognition ||
            settings.deepgramModel != newSettings.deepgramModel
        )
        let wasListening = isListening

        settings = newSettings
        persistence.saveSettings(newSettings)
        UIApplication.shared.isIdleTimerDisabled = newSettings.keepScreenAwake
        refreshPiPCard()
        matcher.updateOptions(
            lookahead: newSettings.lookaheadWindowSize,
            classroomMode: newSettings.classroomModeEnabled,
            wideResyncEnabled: newSettings.wideResyncEnabled
        )

        if languageChanged, let doc = extractedDoc {
            matcher.configure(
                tokens: doc.tokens,
                startIndex: currentWordIndex,
                lookaheadWindow: newSettings.lookaheadWindowSize,
                classroomMode: newSettings.classroomModeEnabled,
                wideResyncEnabled: newSettings.wideResyncEnabled,
                localeIdentifier: newSettings.speechLanguage.rawValue
            )
        }

        if wasListening && audioPipelineChanged {
            stopListening()
            startListening()
        }
    }

    func saveDeepgramKey(_ key: String) {
        KeychainHelper.saveDeepgramAPIKey(key)
        hasDeepgramKey = (KeychainHelper.loadDeepgramAPIKey() != nil)
    }

    func deleteDeepgramKey() {
        KeychainHelper.deleteDeepgramAPIKey()
        hasDeepgramKey = false
        if settings.sttEngine == .deepgramCloud {
            var updated = settings
            updated.sttEngine = .appleAnalyzer
            updateSettings(updated)
        }
    }

    func saveGeminiKey(_ key: String) {
        KeychainHelper.saveGeminiAPIKey(key)
        hasGeminiKey = (KeychainHelper.loadGeminiAPIKey() != nil)
    }

    func deleteGeminiKey() {
        KeychainHelper.deleteGeminiAPIKey()
        hasGeminiKey = false
    }

    func explainWordWithAI(_ token: WordToken) async throws -> String {
        try await aiMeaningService.explainWord(token.rawText, inSentence: token.sentenceContext)
    }

    func openAIWordLookupForActiveWord() {
        guard let token = activeToken else { return }
        selectedTokenForVocab = token
    }

    // MARK: - Kişisel Kelime Defteri
    func addVocabularyItem(token: WordToken, note: String) {
        guard let doc = extractedDoc else { return }
        let item = VocabularyItem(
            documentID: doc.documentID,
            documentName: doc.fileName,
            word: token.rawText,
            sentence: token.sentenceContext,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            pageNumber: token.pageIndex + 1,
            wordIndex: token.index
        )
        vocabularyItems.insert(item, at: 0)
        persistence.saveVocabulary(vocabularyItems)
    }

    func deleteVocabularyItems(at offsets: IndexSet) {
        vocabularyItems.remove(atOffsets: offsets)
        persistence.saveVocabulary(vocabularyItems)
    }

    func exportVocabularyText() -> String {
        guard !vocabularyItems.isEmpty else {
            return "t'Lectio Kelime Defteri şu an boş."
        }
        let formatter = Self.exportDateFormatter

        var lines: [String] = ["=== t'Lectio Kişisel Kelime Defteri ===", ""]
        for item in vocabularyItems {
            lines.append("Kelime: \(item.word)")
            lines.append("Belge: \(item.documentName) (Sayfa \(item.pageNumber))")
            lines.append("Bağlam: \(item.sentence)")
            if !item.note.isEmpty {
                lines.append("Not: \(item.note)")
            }
            lines.append("Tarih: \(formatter.string(from: item.createdAt))")
            lines.append("----------------------------------------")
        }
        return lines.joined(separator: "\n")
    }

    func resetSessionStats() {
        stats = SessionStats()
        skippedIndexSet.removeAll()
    }

    private func presentAlert(_ message: String) {
        alertMessage = message
        showAlert = true
    }
}
