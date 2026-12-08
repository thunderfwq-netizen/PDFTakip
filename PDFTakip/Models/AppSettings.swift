import Foundation
import SwiftUI
import UIKit

enum ReaderTheme: String, CaseIterable, Identifiable, Codable {
    case light = "Açık"
    case dark = "Koyu"
    case sepia = "Sepya"

    var id: String { rawValue }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .sepia: return .light
        }
    }

    var backgroundColor: Color {
        switch self {
        case .light: return Color(.systemBackground)
        case .dark: return Color(red: 0.08, green: 0.09, blue: 0.11)
        case .sepia: return Color(red: 0.96, green: 0.93, blue: 0.86)
        }
    }

    var secondaryBackgroundColor: Color {
        switch self {
        case .light: return Color(.secondarySystemBackground)
        case .dark: return Color(red: 0.14, green: 0.15, blue: 0.18)
        case .sepia: return Color(red: 0.92, green: 0.87, blue: 0.78)
        }
    }

    var primaryTextColor: Color {
        switch self {
        case .light: return Color(.label)
        case .dark: return Color(red: 0.93, green: 0.94, blue: 0.96)
        case .sepia: return Color(red: 0.24, green: 0.19, blue: 0.13)
        }
    }

    var secondaryTextColor: Color {
        switch self {
        case .light: return Color(.secondaryLabel)
        case .dark: return Color(red: 0.65, green: 0.68, blue: 0.74)
        case .sepia: return Color(red: 0.45, green: 0.38, blue: 0.29)
        }
    }
}

enum HighlightColorOption: String, CaseIterable, Identifiable, Codable {
    case yellow = "Sarı"
    case green = "Yeşil"
    case blue = "Mavi"
    case pink = "Pembe"
    case orange = "Turuncu"

    var id: String { rawValue }

    var swiftUIColor: Color {
        switch self {
        case .yellow: return Color(red: 1.0, green: 0.85, blue: 0.18)
        case .green: return Color(red: 0.28, green: 0.82, blue: 0.48)
        case .blue: return Color(red: 0.25, green: 0.62, blue: 0.98)
        case .pink: return Color(red: 0.98, green: 0.40, blue: 0.65)
        case .orange: return Color(red: 1.0, green: 0.58, blue: 0.18)
        }
    }

    var uiColor: UIColor {
        switch self {
        case .yellow: return UIColor(red: 1.0, green: 0.85, blue: 0.18, alpha: 1.0)
        case .green: return UIColor(red: 0.28, green: 0.82, blue: 0.48, alpha: 1.0)
        case .blue: return UIColor(red: 0.25, green: 0.62, blue: 0.98, alpha: 1.0)
        case .pink: return UIColor(red: 0.98, green: 0.40, blue: 0.65, alpha: 1.0)
        case .orange: return UIColor(red: 1.0, green: 0.58, blue: 0.18, alpha: 1.0)
        }
    }
}

struct AppSettings: Codable, Equatable {
    var theme: ReaderTheme = .light
    var highlightColor: HighlightColorOption = .yellow
    var focusFontSize: Double = 22.0
    var speechLanguage: SpeechLanguage = .turkish
    var sttEngine: STTEngineMode = .appleSpeech
    var preferOnDeviceRecognition: Bool = true
    var lookaheadWindowSize: Int = 7
    var simulatorWPM: Double = 150.0
    var simulatorSkipWords: Bool = false
}
