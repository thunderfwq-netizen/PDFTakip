import Foundation
import SwiftUI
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
    @Published var statusBanner: String = "PDF seçin ve okumaya başlayın"
    @Published var alertMessage: String?
    @Published var showAlert: Bool = false

    @Published var settings: AppSettings
    @Published var stats = SessionStats()
    @Published var vocabularyItems: [VocabularyItem] = []

    // Kelime defteri ekleme modal durumu
    @Published var selectedTokenForVocab: WordToken?
    @Published var hasDeepgramKey: Bool = false

    // MARK: - Dahili Servisler
    private let extractor = PDFExtractor()
    private let matcher = WordMatcherEngine()
    private let persistence = PersistenceStore()
    private let audioManager = BackgroundAudioManager()
    private let appleSTT = SpeechRecognizerService()
    private let deepgramSTT = DeepgramWebSocketService()

    private var sessionTimer: Timer?
    private var simulatorTimer: Timer?
    private var isAppInForeground: Bool = true
    private var lastProgressSaveDate: Date = .distantPast

    init() {
        self.settings = persistence.loadSettings()
        self.vocabularyItems = persistence.loadVocabulary()
        self.hasDeepgramKey = (KeychainHelper.loadDeepgramAPIKey() != nil)
        restoreLastOpenedPDFIfAvailable()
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
            localeIdentifier: settings.speechLanguage.rawValue
        )

        if resumeIndex > 0 {
            statusBanner = "Kaldığınız yerden devam: Sayfa \((doc.tokens[resumeIndex].pageIndex) + 1)"
        } else {
            statusBanner = "\(doc.fileName) hazır (\(doc.tokens.count) kelime)"
        }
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
        guard extractedDoc != nil else {
            presentAlert("Lütfen önce bir PDF dosyası seçin.")
            return
        }

        if isSimulating {
            stopSimulation()
        }

        Task {
            let micGranted = await audioManager.requestMicrophonePermission()
            guard micGranted else {
                presentAlert(AudioEngineError.microphonePermissionDenied.localizedDescription)
                return
            }

            if settings.sttEngine == .appleSpeech {
                let speechGranted = await appleSTT.requestAuthorization()
                guard speechGranted else {
                    presentAlert("Konuşma tanıma izni verilmedi. Lütfen Ayarlar > PDFTakip üzerinden izin verin.")
                    return
                }
                startAudioPipelineWithAppleSTT()
            } else {
                guard let apiKey = KeychainHelper.loadDeepgramAPIKey(), !apiKey.isEmpty else {
                    presentAlert("Deepgram Pro motoru için Ayarlar ekranından geçerli bir Deepgram API anahtarı girin.")
                    return
                }
                startAudioPipelineWithDeepgram(apiKey: apiKey)
            }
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
                onBuffer: { [weak self] buffer, _ in
                    self?.appleSTT.appendAudioBuffer(buffer)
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
                onBuffer: { [weak self] buffer, format in
                    self?.deepgramSTT.sendAudioBuffer(buffer, inputFormat: format)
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
        } catch {
            deepgramSTT.stop()
            presentAlert(error.localizedDescription)
        }
    }

    func stopListening() {
        audioManager.stopEngine()
        appleSTT.stop()
        deepgramSTT.stop()
        isListening = false
        stopSessionTimer()
        saveProgressNow()
        statusBanner = "Dinleme duraklatıldı"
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
        stats.wordsReadInSession += update.newlyAdvancedCount

        if !update.newlySkippedIndices.isEmpty {
            for idx in update.newlySkippedIndices where !stats.skippedIndices.contains(idx) {
                stats.skippedIndices.append(idx)
            }
        }

        // Arka plandayken UI çizimini yormuyoruz; ön plandayken anında güncelliyoruz
        if isAppInForeground {
            uiSyncedWordIndex = currentWordIndex
        }

        if settings.sttEngine == .appleSpeech && currentWordIndex % 15 == 0 {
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

    // MARK: - Dokunarak Atlama
    func jumpToWord(index: Int) {
        guard let tokens = extractedDoc?.tokens, !tokens.isEmpty else { return }
        let clamped = max(0, min(index, tokens.count - 1))
        currentWordIndex = clamped
        uiSyncedWordIndex = clamped
        matcher.jump(to: clamped)
        updateContextualHints()
        saveProgressNow()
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
        settings = newSettings
        persistence.saveSettings(newSettings)
        matcher.updateLookahead(newSettings.lookaheadWindowSize)

        if languageChanged, let doc = extractedDoc {
            matcher.configure(
                tokens: doc.tokens,
                startIndex: currentWordIndex,
                lookaheadWindow: newSettings.lookaheadWindowSize,
                localeIdentifier: newSettings.speechLanguage.rawValue
            )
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
            updated.sttEngine = .appleSpeech
            updateSettings(updated)
        }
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
            return "PDFTakip Kelime Defteri şu an boş."
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.locale = Locale(identifier: "tr_TR")

        var lines: [String] = ["=== PDFTakip Kişisel Kelime Defteri ===", ""]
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
    }

    private func presentAlert(_ message: String) {
        alertMessage = message
        showAlert = true
    }
}
