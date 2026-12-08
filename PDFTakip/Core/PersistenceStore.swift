import Foundation

final class PersistenceStore {
    private let defaults = UserDefaults.standard
    private let ioQueue = DispatchQueue(label: "com.pdftakip.persistence.io", qos: .utility)
    private let settingsKey = "pdftakip.settings.v1"
    private let progressMapKey = "pdftakip.progressMap.v1"
    private let vocabularyKey = "pdftakip.vocabulary.v1"
    private let lastOpenedDocKey = "pdftakip.lastOpenedDoc.v1"

    struct LastOpenedDocument: Codable {
        let documentID: String
        let fileName: String
        let relativePath: String
    }

    // MARK: - Ayarlar
    func loadSettings() -> AppSettings {
        guard let data = defaults.data(forKey: settingsKey),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    func saveSettings(_ settings: AppSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: settingsKey)
        }
    }

    // MARK: - Kaldığın Yer (PDF Hash Bazlı)
    func loadProgress(for documentID: String) -> SavedReadingProgress? {
        loadAllProgress()[documentID]
    }

    func saveProgress(_ progress: SavedReadingProgress) {
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            var all = self.loadAllProgress()
            all[progress.documentID] = progress
            if let data = try? JSONEncoder().encode(all) {
                self.defaults.set(data, forKey: self.progressMapKey)
            }
        }
    }

    private func loadAllProgress() -> [String: SavedReadingProgress] {
        guard let data = defaults.data(forKey: progressMapKey),
              let decoded = try? JSONDecoder().decode([String: SavedReadingProgress].self, from: data) else {
            return [:]
        }
        return decoded
    }

    // MARK: - Son Açılan PDF
    func saveLastOpenedDocument(documentID: String, fileName: String, localURL: URL) {
        let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let rel = localURL.path.replacingOccurrences(of: docsDir.path + "/", with: "")
        let record = LastOpenedDocument(documentID: documentID, fileName: fileName, relativePath: rel)
        if let data = try? JSONEncoder().encode(record) {
            defaults.set(data, forKey: lastOpenedDocKey)
        }
    }

    func loadLastOpenedDocument() -> (documentID: String, fileName: String, url: URL)? {
        guard let data = defaults.data(forKey: lastOpenedDocKey),
              let record = try? JSONDecoder().decode(LastOpenedDocument.self, from: data) else {
            return nil
        }
        let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let fullURL = docsDir.appendingPathComponent(record.relativePath)
        guard FileManager.default.fileExists(atPath: fullURL.path) else {
            return nil
        }
        return (record.documentID, record.fileName, fullURL)
    }

    // MARK: - Kişisel Kelime Defteri
    func loadVocabulary() -> [VocabularyItem] {
        guard let data = defaults.data(forKey: vocabularyKey),
              let decoded = try? JSONDecoder().decode([VocabularyItem].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveVocabulary(_ items: [VocabularyItem]) {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: vocabularyKey)
        }
    }
}
