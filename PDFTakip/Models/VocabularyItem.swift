import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct VocabularyItem: Identifiable, Codable, Equatable {
    let id: UUID
    let documentID: String
    let documentName: String
    let word: String
    let sentence: String
    var note: String
    let pageNumber: Int
    let wordIndex: Int
    let createdAt: Date

    init(
        id: UUID = UUID(),
        documentID: String,
        documentName: String,
        word: String,
        sentence: String,
        note: String,
        pageNumber: Int,
        wordIndex: Int,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.documentID = documentID
        self.documentName = documentName
        self.word = word
        self.sentence = sentence
        self.note = note
        self.pageNumber = pageNumber
        self.wordIndex = wordIndex
        self.createdAt = createdAt
    }
}

struct VocabularyExportDocument: Transferable {
    let content: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { doc in
            Data(doc.content.utf8)
        }
        .suggestedFileName("PDFTakip_Kelime_Defteri.txt")
    }
}
