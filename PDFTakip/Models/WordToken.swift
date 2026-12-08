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

struct ExtractedPDFDocument {
    let documentID: String
    let fileName: String
    let localURL: URL
    let pageCount: Int
    let tokens: [WordToken]
}
