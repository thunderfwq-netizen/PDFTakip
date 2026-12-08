import SwiftUI

struct SessionReportSheet: View {
    @EnvironmentObject var viewModel: ReaderViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Canlı Okuma İstatistikleri") {
                    LabeledContent("Okuma Hızı", value: "\(viewModel.stats.wordsPerMinute) kelime/dk (WPM)")
                    LabeledContent("Okunan Kelime", value: "\(viewModel.stats.wordsReadInSession)")
                    LabeledContent("Geçen Süre", value: viewModel.stats.formattedDuration)
                    LabeledContent("İlerleme", value: "%\(Int(viewModel.progressPercentage * 100)) (Sayfa \(viewModel.currentPageDisplay))")
                    LabeledContent("Arka Plan Oturum Yenileme", value: "\(viewModel.stats.sessionRotationsCount) kez")
                }

                if !viewModel.stats.lastTranscriptPreview.isEmpty {
                    Section("Son Algılanan Konuşma") {
                        Text(viewModel.stats.lastTranscriptPreview)
                            .font(.callout)
                            .foregroundColor(.secondary)
                    }
                }

                Section("Atlanan Kelimeler (\(viewModel.stats.skippedIndices.count))") {
                    if viewModel.stats.skippedIndices.isEmpty {
                        Text("Henüz atlanan kelime yok.")
                            .foregroundColor(.secondary)
                    } else if let tokens = viewModel.extractedDoc?.tokens {
                        ForEach(viewModel.stats.skippedIndices, id: \.self) { idx in
                            if idx < tokens.count {
                                let token = tokens[idx]
                                Button {
                                    viewModel.jumpToWord(index: token.index)
                                    dismiss()
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(token.rawText)
                                                .font(.headline)
                                                .foregroundColor(.primary)
                                            Text(token.sentenceContext)
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                                .lineLimit(2)
                                        }
                                        Spacer()
                                        Text("S.\(token.pageIndex + 1)")
                                            .font(.caption.monospacedDigit())
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.accentColor.opacity(0.15))
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        viewModel.resetSessionStats()
                    } label: {
                        Label("Oturum İstatistiklerini Sıfırla", systemImage: "arrow.counterclockwise")
                    }
                }
            }
            .navigationTitle("Oturum Raporu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kapat") { dismiss() }
                }
            }
        }
    }
}
