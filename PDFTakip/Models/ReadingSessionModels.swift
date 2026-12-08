import Foundation

enum ReaderViewMode: String, CaseIterable, Identifiable {
    case pdf = "PDF"
    case focus = "Odak"

    var id: String { rawValue }
    var iconName: String {
        switch self {
        case .pdf: return "doc.richtext"
        case .focus: return "text.alignleft"
        }
    }
}

enum STTEngineMode: String, CaseIterable, Identifiable, Codable {
    case appleAnalyzer = "Apple Yeni Nesil (iOS 26/27)"
    case appleSpeech = "Apple Klasik (iOS 16+)"
    case deepgramCloud = "Deepgram Nova-3 (Pro)"

    var id: String { rawValue }
}

enum DeepgramModelOption: String, CaseIterable, Identifiable, Codable {
    case nova3 = "nova-3"
    case nova2 = "nova-2"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .nova3: return "Nova-3 (En Hızlı & Doğru)"
        case .nova2: return "Nova-2 (Yedek)"
        }
    }
}

enum SpeechLanguage: String, CaseIterable, Identifiable, Codable {
    case turkish = "tr-TR"
    case englishUS = "en-US"
    case englishGB = "en-GB"
    case german = "de-DE"
    case french = "fr-FR"
    case spanish = "es-ES"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .turkish: return "Türkçe (tr-TR)"
        case .englishUS: return "İngilizce - ABD (en-US)"
        case .englishGB: return "İngilizce - Birleşik Krallık (en-GB)"
        case .german: return "Almanca (de-DE)"
        case .french: return "Fransızca (fr-FR)"
        case .spanish: return "İspanyolca (es-ES)"
        }
    }

    var deepgramCode: String {
        switch self {
        case .turkish: return "tr"
        case .englishUS, .englishGB: return "en"
        case .german: return "de"
        case .french: return "fr"
        case .spanish: return "es"
        }
    }
}

struct SavedReadingProgress: Codable {
    let documentID: String
    let fileName: String
    var currentWordIndex: Int
    var currentPageIndex: Int
    var totalWordsRead: Int
    var lastUpdated: Date
}

struct SessionStats {
    var wordsReadInSession: Int = 0
    var elapsedSeconds: TimeInterval = 0
    var skippedIndices: [Int] = []
    var sessionRotationsCount: Int = 0
    var lastTranscriptPreview: String = ""

    var wordsPerMinute: Int {
        guard elapsedSeconds >= 3 else { return 0 }
        let minutes = elapsedSeconds / 60.0
        return Int((Double(wordsReadInSession) / minutes).rounded())
    }

    var formattedDuration: String {
        let total = Int(elapsedSeconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
