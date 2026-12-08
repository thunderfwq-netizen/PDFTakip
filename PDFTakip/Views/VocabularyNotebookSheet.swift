import SwiftUI
import UIKit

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
                        preview: SharePreview("tLectio_Kelime_Defteri.txt")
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
    @EnvironmentObject var viewModel: ReaderViewModel
    let token: WordToken
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var noteText: String = ""
    @State private var aiExplanation: String?
    @State private var aiError: String?
    @State private var isLoadingAI: Bool = false
    @State private var showSystemDictionary: Bool = false

    private var cleanWord: String {
        token.rawText.trimmingCharacters(in: .punctuationCharacters)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Seçilen Kelime ve Bağlam") {
                    Text(cleanWord)
                        .font(.title3.bold())
                    Text(token.sentenceContext)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }

                Section("Yapay Zeka Anlam Açıklaması (Gemini)") {
                    if isLoadingAI {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Cümle bağlamına göre anlamı çıkarılıyor...")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                    } else if let explanation = aiExplanation {
                        Text(explanation)
                            .font(.subheadline)

                        Button {
                            noteText = explanation
                        } label: {
                            Label("Bu Açıklamayı Notuma Aktar", systemImage: "text.insert")
                        }
                    } else if let err = aiError {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.orange)
                    }

                    HStack {
                        Button {
                            fetchAI()
                        } label: {
                            Label(aiExplanation == nil ? "Yapay Zeka ile Açıkla" : "Yeniden Açıkla", systemImage: "sparkles")
                        }
                        .disabled(isLoadingAI)

                        Spacer()

                        Button {
                            showSystemDictionary = true
                        } label: {
                            Label("iOS Sözlük", systemImage: "book")
                        }
                    }
                }

                Section("Kişisel Notunuz") {
                    TextField("Anlamı, telaffuzu veya hatırlatma notu...", text: $noteText, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .navigationTitle("Kelime Anlamı ve Defter")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if viewModel.settings.autoFetchAIMeaning && viewModel.hasGeminiKey && aiExplanation == nil {
                    fetchAI()
                }
            }
            .sheet(isPresented: $showSystemDictionary) {
                SystemDictionaryView(term: cleanWord)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        let finalNote = noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? (aiExplanation ?? "")
                            : noteText
                        onSave(finalNote)
                        dismiss()
                    }
                }
            }
        }
    }

    private func fetchAI() {
        isLoadingAI = true
        aiError = nil
        Task {
            do {
                let result = try await viewModel.explainWordWithAI(token)
                await MainActor.run {
                    aiExplanation = result
                    isLoadingAI = false
                }
            } catch {
                await MainActor.run {
                    aiError = error.localizedDescription
                    isLoadingAI = false
                }
            }
        }
    }
}

/// İnternetsiz ve API anahtarsız çalışan iOS yerleşik sistem sözlüğü köprüsü.
struct SystemDictionaryView: UIViewControllerRepresentable {
    let term: String

    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }

    func updateUIViewController(_ uiViewController: UIReferenceLibraryViewController, context: Context) {}
}
