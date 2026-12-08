import Foundation

struct WordMatchUpdate {
    let newWordIndex: Int
    let newlyAdvancedCount: Int
    let newlySkippedIndices: [Int]
    let wasWideResync: Bool
}

final class WordMatcherEngine {
    private var tokens: [WordToken] = []
    private var currentIndex: Int = 0
    private var lookaheadWindow: Int = 8
    private var classroomMode: Bool = true
    private var wideResyncEnabled: Bool = true
    private var localeIdentifier: String = "tr_TR"
    private let similarityThreshold: Double = 0.75

    // Aynı partial akışının tekrar tekrar tetiklenmesini engellemek için son tüketilen kuyruk
    private var lastProcessedTail: [String] = []
    private var unmatchedStreak: Int = 0

    func configure(
        tokens: [WordToken],
        startIndex: Int,
        lookaheadWindow: Int,
        classroomMode: Bool = true,
        wideResyncEnabled: Bool = true,
        localeIdentifier: String
    ) {
        self.tokens = tokens
        self.currentIndex = max(0, min(startIndex, max(0, tokens.count - 1)))
        self.classroomMode = classroomMode
        self.wideResyncEnabled = wideResyncEnabled
        self.lookaheadWindow = max(6, min(lookaheadWindow, 14))
        self.localeIdentifier = localeIdentifier
        self.lastProcessedTail = []
        self.unmatchedStreak = 0
    }

    func updateOptions(lookahead: Int, classroomMode: Bool, wideResyncEnabled: Bool) {
        self.lookaheadWindow = max(6, min(lookahead, 14))
        self.classroomMode = classroomMode
        self.wideResyncEnabled = wideResyncEnabled
    }

    func jump(to index: Int) {
        guard !tokens.isEmpty else { return }
        currentIndex = max(0, min(index, tokens.count - 1))
        lastProcessedTail = []
        unmatchedStreak = 0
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

        let effectiveLookahead = classroomMode ? max(lookaheadWindow, 14) : lookaheadWindow
        let windowEnd = min(tokens.count - 1, currentIndex + effectiveLookahead)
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

        // 1.5 Öncelik: Ultra-Hızlı Canlı Ön-Ek Eşleşmesi (uzun Türkçe kelimede konuşma bitmeden anlık yakalama)
        if lastWord.count >= 4 {
            let expectedNext = tokens[currentIndex].normalizedText
            if expectedNext.count >= 5 && expectedNext.hasPrefix(lastWord) {
                return commitAdvance(to: currentIndex, matchedSpan: 1)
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
            let baseThreshold = (targetWord.count >= 6 && candidate == currentIndex) ? 0.70 : similarityThreshold
            let requiredThreshold = isStopWord ? 0.95 : baseThreshold

            if sim >= requiredThreshold {
                let distance = Double(candidate - currentIndex)
                // Yakın kelimelere daha yüksek ağırlık; uzak sıçramalar daha yüksek benzerlik gerektirir
                let distancePenalty = distance * (isStopWord ? 0.25 : 0.065)
                let score = sim - distancePenalty

                // Uzak sıçrama (>2 kelime) tek kelimeyle ancak yüksek güven varsa kabul edilir
                if distance > 2 && sim < 0.86 {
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

        // 3. Öncelik (Sınıf / Uzak Ses Kurtarma): 3+ kez üst üste eşleşme yoksa sonraki 120 kelimede
        // ardışık 2-3 anlamlı kelimeyle otomatik yeniden kilitlen (atlanan paragraf / duyulmayan öğrenci kurtarması)
        if wideResyncEnabled && recentSpoken.count >= 2 {
            let meaningfulCount = recentSpoken.filter {
                !TextNormalizer.shortStopWords.contains($0) && $0.count >= 4
            }.count
            if meaningfulCount >= 2 {
                unmatchedStreak += 1
                if unmatchedStreak >= 4 {
                    if let resyncTarget = attemptWideResync(recentSpoken: recentSpoken, startAfter: windowEnd) {
                        return commitAdvance(to: resyncTarget, matchedSpan: 2, wasWideResync: true)
                    }
                }
            }
        }

        return nil
    }

    private func attemptWideResync(recentSpoken: [String], startAfter: Int) -> Int? {
        let searchStart = max(currentIndex + 2, startAfter + 1)
        let searchEnd = min(tokens.count - 1, currentIndex + 120)
        guard searchStart <= searchEnd else { return nil }

        let w2 = recentSpoken[recentSpoken.count - 1]
        let w1 = recentSpoken[recentSpoken.count - 2]
        let w0: String? = recentSpoken.count >= 3 ? recentSpoken[recentSpoken.count - 3] : nil

        // En az biri kısa bağlaç olmayan anlamlı kelimeler olmalı (yanlış sıçramayı önler)
        let meaningfulPair = (!TextNormalizer.shortStopWords.contains(w1) && w1.count >= 4)
            || (!TextNormalizer.shortStopWords.contains(w2) && w2.count >= 4)
        guard meaningfulPair else { return nil }

        // Önce 3'lü ardışık kelime (trigram) ara
        if let w0 = w0 {
            for idx in max(searchStart, 2)...searchEnd {
                let s0 = TextNormalizer.similarity(w0, tokens[idx - 2].normalizedText)
                let s1 = TextNormalizer.similarity(w1, tokens[idx - 1].normalizedText)
                let s2 = TextNormalizer.similarity(w2, tokens[idx].normalizedText)
                if s0 >= 0.78 && s1 >= 0.78 && s2 >= 0.78 {
                    return idx
                }
            }
        }

        // Ardından yüksek güvenli 2'li anlamlı kelime (bigram) ara
        if !TextNormalizer.shortStopWords.contains(w1) && !TextNormalizer.shortStopWords.contains(w2)
            && w1.count >= 4 && w2.count >= 4 {
            for idx in max(searchStart, 1)...searchEnd {
                let s1 = TextNormalizer.similarity(w1, tokens[idx - 1].normalizedText)
                let s2 = TextNormalizer.similarity(w2, tokens[idx].normalizedText)
                if s1 >= 0.85 && s2 >= 0.85 {
                    return idx
                }
            }
        }

        return nil
    }

    private func commitAdvance(to matchedIndex: Int, matchedSpan: Int = 1, wasWideResync: Bool = false) -> WordMatchUpdate? {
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
        unmatchedStreak = 0

        return WordMatchUpdate(
            newWordIndex: matchedIndex,
            newlyAdvancedCount: advancedCount,
            newlySkippedIndices: skipped,
            wasWideResync: wasWideResync
        )
    }
}
