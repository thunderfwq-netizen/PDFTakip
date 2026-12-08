import Foundation

enum AIWordMeaningError: LocalizedError {
    case missingAPIKey
    case invalidURL
    case networkFailed(String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Yapay zeka anlamı için Ayarlar ekranından ücretsiz Gemini API anahtarınızı ekleyin (aistudio.google.com)."
        case .invalidURL:
            return "API adresi oluşturulamadı."
        case .networkFailed(let msg):
            return "Yapay zeka yanıtı alınamadı: \(msg)"
        case .emptyResponse:
            return "Yapay zekadan boş yanıt döndü."
        }
    }
}

/// Seçilen kelimenin kitapta geçtiği cümle bağlamına göre Gemini 2.5 Flash ile Türkçe anlam, edebi kullanım ve eş anlamlılarını üretir.
final class AIWordMeaningService {
    func explainWord(_ word: String, inSentence sentence: String) async throws -> String {
        guard let apiKey = KeychainHelper.loadGeminiAPIKey(), !apiKey.isEmpty else {
            throw AIWordMeaningError.missingAPIKey
        }

        let endpoint = "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=\(apiKey)"
        guard let url = URL(string: endpoint) else {
            throw AIWordMeaningError.invalidURL
        }

        let prompt = """
        Sen bir Türk dili ve edebiyatı öğretmenisin. Aşağıdaki kelimenin verilen cümledeki anlamını kısa, anlaşılır ve öğrenci dostu şekilde Türkçe açıkla.
        Kelime: "\(word)"
        Geçtiği cümle: "\(sentence)"

        Yanıtı tam olarak şu 3 kısa satırda ver (fazla uzatma):
        • Anlamı: ...
        • Bu cümledeki kullanımı: ...
        • Eş anlamlıları: ...
        """

        let body: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        ["text": prompt]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.3,
                "maxOutputTokens": 240
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw AIWordMeaningError.networkFailed(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if http.statusCode == 400 || http.statusCode == 403 {
                throw AIWordMeaningError.networkFailed("API anahtarı geçersiz veya yetkisiz (HTTP \(http.statusCode)).")
            }
            throw AIWordMeaningError.networkFailed("Sunucu hatası (HTTP \(http.statusCode)).")
        }

        guard let decoded = try? JSONDecoder().decode(GeminiGenerateResponse.self, from: data),
              let text = decoded.candidates?.first?.content?.parts?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            throw AIWordMeaningError.emptyResponse
        }

        return text
    }
}

private struct GeminiGenerateResponse: Decodable {
    let candidates: [Candidate]?

    struct Candidate: Decodable {
        let content: Content?
    }

    struct Content: Decodable {
        let parts: [Part]?
    }

    struct Part: Decodable {
        let text: String?
    }
}
