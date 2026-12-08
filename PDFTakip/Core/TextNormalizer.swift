import Foundation

enum TextNormalizer {
    private static let turkishLocale = Locale(identifier: "tr_TR")

    static let shortStopWords: Set<String> = [
        "ve", "bir", "da", "de", "bu", "ki", "ile", "mi", "mı", "mu", "mü",
        "ya", "ne", "o", "şu", "için", "gibi", "daha", "en", "çok", "ama",
        "the", "a", "an", "in", "on", "of", "to", "is", "it", "and", "or"
    ]

    /// Satır sonu tire ile bölünmüş kelimeleri birleştirir (örn: "geliş-" + "tirme" -> "geliştirme").
    private static let hyphenRegex = try? NSRegularExpression(
        pattern: #"([\p{L}])-\s*[\r\n]+\s*([\p{L}])"#,
        options: []
    )

    static func rejoinHyphenatedLines(_ text: String) -> String {
        guard let regex = hyphenRegex else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "$1$2")
    }

    /// Türkçe karakter kurallarına uygun küçük harfe çevirir ve noktalama işaretlerini temizler.
    static func normalizeWord(_ raw: String, localeIdentifier: String = "tr_TR") -> String {
        let locale = localeIdentifier.lowercased().hasPrefix("tr")
            ? turkishLocale
            : Locale(identifier: localeIdentifier)
        let lowered = raw.lowercased(with: locale)
        let cleaned = lowered.unicodeScalars.filter { scalar in
            CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)
        }
        return String(String.UnicodeScalarView(cleaned))
    }

    /// Bir metin dizisini normalize edilmiş kelimelere böler.
    static func tokenizeTranscript(_ text: String, localeIdentifier: String = "tr_TR") -> [String] {
        text
            .components(separatedBy: .whitespacesAndNewlines)
            .map { normalizeWord($0, localeIdentifier: localeIdentifier) }
            .filter { !$0.isEmpty }
    }

    /// Normalize edilmiş Levenshtein benzerlik oranı [0.0, 1.0].
    static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1.0 }
        if a.isEmpty || b.isEmpty { return 0.0 }

        let aChars = Array(a)
        let bChars = Array(b)
        let m = aChars.count
        let n = bChars.count

        // Türkçe ek ve kısmi telaffuz toleransı için güçlü ortak ön ek kontrolü
        let minLen = min(m, n)
        let maxLen = max(m, n)
        if minLen >= 4 {
            var commonPrefix = 0
            while commonPrefix < minLen && aChars[commonPrefix] == bChars[commonPrefix] {
                commonPrefix += 1
            }
            let prefixRatio = Double(commonPrefix) / Double(maxLen)
            if commonPrefix >= 4 && prefixRatio >= 0.72 {
                return max(0.80, prefixRatio)
            }
        }

        // Hızlı Levenshtein mesafesi (tek satır tamponlu)
        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)

        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                let cost = aChars[i - 1] == bChars[j - 1] ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }

        let distance = prev[n]
        return max(0.0, 1.0 - (Double(distance) / Double(maxLen)))
    }

    /// PDF içindeki karakter adları (cümle içi büyük harfli özel isimler) ve uzun/nadir edebiyat terimlerini çıkarır.
    /// Deepgram Nova-3 `keyterm` parametresi için en değerli en fazla `limit` kelimeyi döndürür.
    static func extractKeyterms(from tokens: [WordToken], limit: Int = 35) -> [String] {
        guard !tokens.isEmpty else { return [] }

        var scores: [String: Int] = [:]
        var displayForm: [String: String] = [:]
        var frequencies: [String: Int] = [:]

        for idx in 0..<tokens.count {
            let raw = tokens[idx].rawText.trimmingCharacters(in: .punctuationCharacters)
            let norm = tokens[idx].normalizedText
            guard norm.count >= 4, !shortStopWords.contains(norm) else { continue }
            guard raw.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }) else { continue }

            frequencies[norm, default: 0] += 1
            if displayForm[norm] == nil {
                displayForm[norm] = raw
            }

            // Cümle başı değilse ve büyük harfle başlıyorsa yüksek olasılıkla özel isimdir (karakter/yer adı)
            let isAfterSentenceEnd: Bool = {
                guard idx > 0 else { return true }
                let prev = tokens[idx - 1].rawText
                return prev.hasSuffix(".") || prev.hasSuffix("!") || prev.hasSuffix("?") || prev.hasSuffix(":")
            }()

            if let firstChar = raw.first, firstChar.isUppercase, !isAfterSentenceEnd {
                scores[norm, default: 0] += 6
                displayForm[norm] = raw
            } else if norm.count >= 8 {
                scores[norm, default: 0] += 2
            }
        }

        // Çok sık geçen sıradan kelimeleri ele, özel isim ve nadir edebiyat kelimelerini öne al
        let ranked = scores.compactMap { norm, baseScore -> (String, Int)? in
            guard let term = displayForm[norm] else { return nil }
            let freq = frequencies[norm] ?? 1
            let bonus = (freq >= 2 && freq <= 25) ? 4 : 0
            return (term, baseScore + bonus)
        }
        .sorted { $0.1 > $1.1 }

        var unique: [String] = []
        var seen = Set<String>()
        for (term, _) in ranked {
            let key = term.lowercased()
            if seen.insert(key).inserted {
                unique.append(term)
                if unique.count >= limit { break }
            }
        }
        return unique
    }
}
