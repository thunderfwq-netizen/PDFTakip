import Foundation

struct WordMatchUpdate {
    let newWordIndex: Int
    let newlyAdvancedCount: Int
    let newlySkippedIndices: [Int]
}

final class WordMatcherEngine {
    private var tokens: [WordToken] = []
    private var currentIndex: Int = 0
    private var lookaheadWindow: Int = 7
    private var localeIdentifier: String = "tr_TR"
    private let similarityThreshold: Double = 0.75

    // Aynı partial akışının tekrar tekrar tetiklenmesini engellemek için son tüketilen kuyruk
    private var lastProcessedTail: [String] = []

    func configure(tokens: [WordToken], startIndex: Int, lookaheadWindow: Int, localeIdentifier: String) {
        self.tokens = tokens
        self.currentIndex = max(0, min(startIndex, max(0, tokens.count - 1)))
        self.lookaheadWindow = max(6, min(lookaheadWindow, 10))
        self.localeIdentifier = localeIdentifier
        self.lastProcessedTail = []
    }

    func updateLookahead(_ size: Int) {
        self.lookaheadWindow = max(6, min(size, 10))
    }

    func jump(to index: Int) {
        guard !tokens.isEmpty else { return }
        currentIndex = max(0, min(index, tokens.count - 1))
        lastProcessedTail = []
    }

    func resetTranscriptBuffer() {
        lastProcessedTail = []
    }

    /// Gerçek zamanlı gelen partial veya final konuşma metnini ileri bakış penceresiyle eşleştirir.
    func processTranscript(_ transcript: String) -> WordMatchUpdate? {
        guard !tokens.isEmpty, currentIndex < tokens.count else { return nil }

        let spokenWords = TextNormalizer.tokenizeTranscript(transcript, localeIdentifier: localeIdentifier)
        guard !spokenWords.isEmpty else { return nil }

        let recentSpoken = Array(spokenWords.suffix(4))
        if recentSpoken == lastProcessedTail {
            return nil
        }
        lastProcessedTail = recentSpoken

        let windowEnd = min(tokens.count - 1, currentIndex + lookaheadWindow)
        guard currentIndex <= windowEnd else { return nil }

        let lastWord = recentSpoken[recentSpoken.count - 1]
        let prevWord: String? = recentSpoken.count >= 2 ? recentSpoken[recentSpoken.count - 2] : nil

        // 1. Öncelik: Ardışık 2 kelime (bigram) eşleşmesi -> Atlanan kelimelerde takılmadan güvenli sıçrama
        if let prev = prevWord, currentIndex + 1 <= windowEnd {
            var bestBigramTarget: Int?
            var bestBigramScore: Double = 0.0

            for candidate in (currentIndex + 1)...windowEnd {
                let targetA = tokens[candidate - 1].normalizedText
                let targetB = tokens[candidate].normalizedText

                let simA = TextNormalizer.similarity(prev, targetA)
                let simB = TextNormalizer.similarity(lastWord, targetB)

                if simA >= similarityThreshold && simB >= similarityThreshold {
                    let distance = Double(candidate - currentIndex)
                    let proximityBonus = 1.0 - (distance * 0.03)
                    let score = ((simA + simB) / 2.0) * proximityBonus
                    if score > bestBigramScore {
                        bestBigramScore = score
                        bestBigramTarget = candidate
                    }
                }
            }

            if let target = bestBigramTarget, target >= currentIndex {
                return commitAdvance(to: target, matchedSpan: 2)
            }
        }

        // 2. Öncelik: Tek kelime eşleşmesi (kısa bağlaçlarda yanlış ileri sıçramayı engelleyen yakınlık ağırlığı)
        let isStopWord = TextNormalizer.shortStopWords.contains(lastWord) || lastWord.count <= 2
        let maxSingleJump = isStopWord ? 1 : lookaheadWindow
        let singleEnd = min(windowEnd, currentIndex + maxSingleJump)

        var bestSingleTarget: Int?
        var bestSingleScore: Double = 0.0

        for candidate in currentIndex...singleEnd {
            let targetWord = tokens[candidate].normalizedText
            if targetWord.isEmpty { continue }

            let sim = TextNormalizer.similarity(lastWord, targetWord)
            let requiredThreshold = isStopWord ? 0.95 : similarityThreshold

            if sim >= requiredThreshold {
                let distance = Double(candidate - currentIndex)
                // Yakın kelimelere daha yüksek ağırlık; uzak sıçramalar daha yüksek benzerlik gerektirir
                let distancePenalty = distance * (isStopWord ? 0.25 : 0.065)
                let score = sim - distancePenalty

                // Uzak sıçrama (>2 kelime) tek kelimeyle ancak yüksek güven varsa kabul edilir
                if distance > 2 && sim < 0.88 {
                    continue
                }

                if score > bestSingleScore {
                    bestSingleScore = score
                    bestSingleTarget = candidate
                }
            }
        }

        if let target = bestSingleTarget {
            return commitAdvance(to: target)
        }

        return nil
    }

    private func commitAdvance(to matchedIndex: Int, matchedSpan: Int = 1) -> WordMatchUpdate? {
        // Eğer zaten aynı veya önceki noktadaysak ilerleme yok
        if matchedIndex < currentIndex {
            return nil
        }

        let firstMatchedIndex = max(currentIndex, matchedIndex - (matchedSpan - 1))
        var skipped: [Int] = []
        if firstMatchedIndex > currentIndex {
            for idx in currentIndex..<firstMatchedIndex {
                skipped.append(idx)
            }
        }

        let advancedCount = max(1, (matchedIndex - firstMatchedIndex) + 1)
        currentIndex = min(tokens.count, matchedIndex + 1)

        return WordMatchUpdate(
            newWordIndex: matchedIndex,
            newlyAdvancedCount: advancedCount,
            newlySkippedIndices: skipped
        )
    }
}
