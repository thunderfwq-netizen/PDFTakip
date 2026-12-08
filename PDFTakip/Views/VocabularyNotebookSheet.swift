import SwiftUI

struct VocabularyNotebookSheet: View {
    @EnvironmentObject var viewModel: ReaderViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.vocabularyItems.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "book.closed")
                            .font(.system(size: 44))
                            .foregroundColor(.secondary)
                        Text("Kelime Defteriniz Boş")
                            .font(.headline)
                        Text("Odak görünümünde herhangi bir kelimeye uzun basarak bulunduğu cümle ve notunuzla birlikte buraya kaydedebilirsiniz.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                } else {
                    List {
                        ForEach(viewModel.vocabularyItems) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.word)
                                        .font(.headline)
                                    Spacer()
                                    Text("Sayfa \(item.pageNumber)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }

                                Text(item.sentence)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)

                                if !item.note.isEmpty {
                                    Text("Not: \(item.note)")
                                        .font(.caption.weight(.medium))
                                        .foregroundColor(.accentColor)
                                }

                                Text(item.documentName)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if viewModel.extractedDoc?.documentID == item.documentID {
                                    viewModel.jumpToWord(index: item.wordIndex)
                                    dismiss()
                                }
                            }
                        }
                        .onDelete { offsets in
                            viewModel.deleteVocabularyItems(at: offsets)
                        }
                    }
                }
            }
            .navigationTitle("Kelime Defteri")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    ShareLink(
                        item: VocabularyExportDocument(content: viewModel.exportVocabularyText()),
                        preview: SharePreview("PDFTakip_Kelime_Defteri.txt")
                    ) {
                        Label("Dışa Aktar", systemImage: "square.and.arrow.up")
                    }
                    .disabled(viewModel.vocabularyItems.isEmpty)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Kapat") { dismiss() }
                }
            }
        }
    }
}

struct AddVocabularyNoteSheet: View {
    let token: WordToken
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var noteText: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Seçilen Kelime") {
                    Text(token.rawText)
                        .font(.title3.bold())
                    Text(token.sentenceContext)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }

                Section("Kişisel Notunuz") {
                    TextField("Anlamı, telaffuzu veya hatırlatma notu...", text: $noteText, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle("Kelime Defterine Ekle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        onSave(noteText)
                        dismiss()
                    }
                }
            }
        }
    }
}
