import Foundation
import CoreGraphics

struct WordToken: Identifiable, Hashable {
    let id: Int
    let index: Int
    let pageIndex: Int
    let rawText: String
    let normalizedText: String
    let bounds: CGRect
    let sentenceContext: String

    func hash(into hasher: inout Hasher) {
        hasher.combine(index)
    }

    static func == (lhs: WordToken, rhs: WordToken) -> Bool {
        lhs.index == rhs.index
    }
}

struct FocusChunk: Identifiable, Equatable {
    let id: Int
    let pageNumber: Int
    let showPageHeader: Bool
    let tokens: [WordToken]
}

struct ExtractedPDFDocument {
    let documentID: String
    let fileName: String
    let localURL: URL
    let pageCount: Int
    let tokens: [WordToken]
    let tokensByPage: [Int: [WordToken]]
    let focusChunks: [FocusChunk]

    init(documentID: String, fileName: String, localURL: URL, pageCount: Int, tokens: [WordToken]) {
        self.documentID = documentID
        self.fileName = fileName
        self.localURL = localURL
        self.pageCount = pageCount
        self.tokens = tokens
        self.tokensByPage = Dictionary(grouping: tokens, by: \.pageIndex)

        // Odak görünümü bloklarını bir kez önceden hesapla (SwiftUI body içinde tekrar bölme yok)
        var builtChunks: [FocusChunk] = []
        let chunkSize = 48
        var idx = 0
        var chunkID = 0
        var lastPage = -1
        while idx < tokens.count {
            let end = min(tokens.count, idx + chunkSize)
            let slice = Array(tokens[idx..<end])
            let pageIdx = slice.first?.pageIndex ?? 0
            let showHeader = (chunkID == 0 || pageIdx != lastPage)
            builtChunks.append(FocusChunk(id: chunkID, pageNumber: pageIdx + 1, showPageHeader: showHeader, tokens: slice))
            lastPage = pageIdx
            idx = end
            chunkID += 1
        }
        self.focusChunks = builtChunks
    }
}

extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
