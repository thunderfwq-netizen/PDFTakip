import SwiftUI

/// Kullanıcının istediği sayfaya anında atlayıp o sayfadaki istediği kelimeden takibi başlatmasını sağlayan seçici.
struct PageJumpSheet: View {
    @EnvironmentObject var viewModel: ReaderViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPage: Int = 1
    @State private var searchQuery: String = ""

    private var totalPages: Int {
        max(1, viewModel.extractedDoc?.pageCount ?? 1)
    }

    private var tokensOnSelectedPage: [WordToken] {
        let pageIdx = selectedPage - 1
        let pageTokens = viewModel.extractedDoc?.tokensByPage[pageIdx] ?? []
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return pageTokens
        }
        let normQuery = TextNormalizer.normalizeWord(trimmed, localeIdentifier: viewModel.settings.speechLanguage.rawValue)
        return pageTokens.filter {
            $0.normalizedText.contains(normQuery) || $0.rawText.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                // Sayfa seçici üst panel
                VStack(spacing: 10) {
                    HStack {
                        Text("Sayfa Seç")
                            .font(.headline)
                        Spacer()
                        HStack(spacing: 12) {
                            Button {
                                if selectedPage > 1 { selectedPage -= 1 }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title3)
                            }
                            .disabled(selectedPage <= 1)

                            Text("\(selectedPage) / \(totalPages)")
                                .font(.headline.monospacedDigit())
                                .frame(minWidth: 74)

                            Button {
                                if selectedPage < totalPages { selectedPage += 1 }
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title3)
                            }
                            .disabled(selectedPage >= totalPages)
                        }
                    }

                    if totalPages > 1 {
                        Slider(
                            value: Binding(
                                get: { Double(selectedPage) },
                                set: { selectedPage = Int($0.rounded()) }
                            ),
                            in: 1...Double(totalPages),
                            step: 1
                        )
                    }

                    Button {
                        if let first = tokensOnSelectedPage.first {
                            viewModel.jumpToWord(index: first.index, announce: true)
                            dismiss()
                        }
                    } label: {
                        Label("Sayfa \(selectedPage) Başından Başla", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.accentColor)
                            .foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(tokensOnSelectedPage.isEmpty)
                }
                .padding()
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal)

                // Sayfa içi kelime arama
                TextField("Bu sayfada kelime ara...", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal)

                // Sayfadaki kelimeler (dokunulan kelimeden başlar)
                if tokensOnSelectedPage.isEmpty {
                    Spacer()
                    Text("Bu sayfada eşleşen kelime bulunamadı.")
                        .foregroundColor(.secondary)
                    Spacer()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Başlamak istediğiniz kelimeye dokunun:")
                                .font(.caption)
                                .foregroundColor(.secondary)

                            WordFlowLayout(horizontalSpacing: 6, verticalSpacing: 8) {
                                ForEach(tokensOnSelectedPage) { token in
                                    let isCurrent = (token.index == viewModel.currentWordIndex)
                                    Text(token.rawText)
                                        .font(.system(size: 16, weight: isCurrent ? .bold : .regular))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8)
                                                .fill(isCurrent ? viewModel.settings.highlightColor.swiftUIColor : Color(.secondarySystemBackground))
                                        )
                                        .foregroundColor(isCurrent ? .black : .primary)
                                        .onTapGesture {
                                            viewModel.jumpToWord(index: token.index, announce: true)
                                            dismiss()
                                        }
                                }
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 20)
                    }
                }
            }
            .padding(.top, 8)
            .navigationTitle("Sayfa ve Başlangıç Noktası")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let active = viewModel.activeToken {
                    selectedPage = active.pageIndex + 1
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kapat") { dismiss() }
                }
            }
        }
    }
}
