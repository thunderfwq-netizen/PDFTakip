import Foundation
import PDFKit
import CryptoKit

enum PDFExtractionError: LocalizedError {
    case unreadableDocument
    case copyFailed
    case noTextLayer

    var errorDescription: String? {
        switch self {
        case .unreadableDocument:
            return "Seçilen PDF dosyası açılamadı veya bozuk."
        case .copyFailed:
            return "PDF dosyası uygulama klasörüne kopyalanamadı."
        case .noTextLayer:
            return "Bu PDF dosyasında seçilebilir metin katmanı bulunamadı (taranmış fotoğraf olabilir). Lütfen metin içeren bir PDF seçin."
        }
    }
}

final class PDFExtractor: Sendable {
    private static let importedFolderName = "ImportedPDFs"
    private static let cachedWordRegex = try? NSRegularExpression(pattern: #"[^\s]+"#, options: [])

    /// iOS Dosyalar uygulamasından seçilen security-scoped URL'yi güvenli şekilde uygulama Belgeler klasörüne kopyalar ve kelimeleri çıkarır.
    func importAndExtract(from securityScopedURL: URL, localeIdentifier: String) throws -> ExtractedPDFDocument {
        let didStartAccessing = securityScopedURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                securityScopedURL.stopAccessingSecurityScopedResource()
            }
        }

        let data: Data
        do {
            data = try Data(contentsOf: securityScopedURL)
        } catch {
            throw PDFExtractionError.copyFailed
        }

        let docHash = sha256Hex(data)
        let localURL = try persistLocalCopy(data: data, hash: docHash, originalName: securityScopedURL.lastPathComponent)

        return try extractFromLocalURL(
            localURL,
            documentID: docHash,
            fileName: securityScopedURL.lastPathComponent,
            localeIdentifier: localeIdentifier
        )
    }

    func extractFromLocalURL(
        _ url: URL,
        documentID: String,
        fileName: String,
        localeIdentifier: String
    ) throws -> ExtractedPDFDocument {
        guard let pdfDoc = PDFDocument(url: url) else {
            throw PDFExtractionError.unreadableDocument
        }

        var allTokens: [WordToken] = []
        var globalIndex = 0

        let wordRegex = Self.cachedWordRegex

        for pageIndex in 0..<pdfDoc.pageCount {
            autoreleasepool {
                guard let page = pdfDoc.page(at: pageIndex),
                      let rawPageText = page.string,
                      !rawPageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return
                }

            let nsText = rawPageText as NSString
            let fullRange = NSRange(location: 0, length: nsText.length)
                guard let matches = wordRegex?.matches(in: rawPageText, options: [], range: fullRange) else {
                    return
                }

            var matchIdx = 0
            while matchIdx < matches.count {
                let match = matches[matchIdx]
                var wordRaw = nsText.substring(with: match.range)
                var combinedRange = match.range

                // Satır sonu tire ile bölünmüş kelimeyi birleştir (örn: "geliş-" + "tirme")
                if wordRaw.hasSuffix("-"),
                   wordRaw.count > 1,
                   matchIdx + 1 < matches.count {
                    let nextMatch = matches[matchIdx + 1]
                    let betweenRange = NSRange(
                        location: match.range.location + match.range.length,
                        length: max(0, nextMatch.range.location - (match.range.location + match.range.length))
                    )
                    let betweenText = nsText.substring(with: betweenRange)
                    if betweenText.contains("\n") || betweenText.contains("\r") {
                        let nextWord = nsText.substring(with: nextMatch.range)
                        wordRaw = String(wordRaw.dropLast()) + nextWord
                        combinedRange = NSUnionRange(match.range, nextMatch.range)
                        matchIdx += 1
                    }
                }

                let normalized = TextNormalizer.normalizeWord(wordRaw, localeIdentifier: localeIdentifier)
                if !normalized.isEmpty {
                    let rect = page.selection(for: combinedRange)?.bounds(for: page) ?? .zero
                    let sentence = extractSentenceContext(nsText: nsText, around: combinedRange)

                    let token = WordToken(
                        id: globalIndex,
                        index: globalIndex,
                        pageIndex: pageIndex,
                        rawText: wordRaw,
                        normalizedText: normalized,
                        bounds: rect,
                        sentenceContext: sentence
                    )
                    allTokens.append(token)
                    globalIndex += 1
                }

                matchIdx += 1
            }
            }
        }

        guard !allTokens.isEmpty else {
            throw PDFExtractionError.noTextLayer
        }

        return ExtractedPDFDocument(
            documentID: documentID,
            fileName: fileName,
            localURL: url,
            pageCount: pdfDoc.pageCount,
            tokens: allTokens
        )
    }

    private func extractSentenceContext(nsText: NSString, around range: NSRange) -> String {
        let start = max(0, range.location - 90)
        let end = min(nsText.length, range.location + range.length + 110)
        let slice = nsText.substring(with: NSRange(location: start, length: max(0, end - start)))
        let cleaned = TextNormalizer.rejoinHyphenatedLines(slice)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned
    }

    private func persistLocalCopy(data: Data, hash: String, originalName: String) throws -> URL {
        let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = docsDir.appendingPathComponent(Self.importedFolderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let safeFileName = "\(hash.prefix(16))_\(originalName)"
        let destination = folderURL.appendingPathComponent(safeFileName)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    private func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
