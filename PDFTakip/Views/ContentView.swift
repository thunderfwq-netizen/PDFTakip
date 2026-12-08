import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var viewModel: ReaderViewModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var showFileImporter = false
    @State private var showReportSheet = false
    @State private var showVocabularySheet = false
    @State private var showSettingsSheet = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let doc = viewModel.extractedDoc, let pdf = viewModel.pdfDocument {
                    // Çift Görünüm Modu (Orijinal PDF <-> Odak Akışı)
                    Group {
                        if viewModel.viewMode == .pdf {
                            PDFKitContainerView(
                                pdfDocument: pdf,
                                tokens: doc.tokens,
                                activeWordIndex: viewModel.uiSyncedWordIndex,
                                highlightColor: viewModel.settings.highlightColor.uiColor,
                                onTapWordIndex: { index in
                                    viewModel.jumpToWord(index: index)
                                }
                            )
                        } else {
                            FocusReaderView(
                                tokens: doc.tokens,
                                activeWordIndex: viewModel.uiSyncedWordIndex,
                                theme: viewModel.settings.theme,
                                highlightColor: viewModel.settings.highlightColor.swiftUIColor,
                                fontSize: viewModel.settings.focusFontSize,
                                onTapWord: { index in
                                    viewModel.jumpToWord(index: index)
                                },
                                onLongPressWord: { token in
                                    viewModel.selectedTokenForVocab = token
                                }
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    emptyStateView
                }

                ControlBarView()
            }
            .background(viewModel.settings.theme.backgroundColor)
            .navigationTitle(viewModel.extractedDoc?.fileName ?? "PDFTakip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("PDF Aç", systemImage: "folder.badge.plus")
                    }
                }

                ToolbarItem(placement: .principal) {
                    Picker("Görünüm", selection: $viewModel.viewMode) {
                        ForEach(ReaderViewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 145)
                }

                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showReportSheet = true
                    } label: {
                        Image(systemName: "chart.bar.xaxis")
                    }
                    .accessibilityLabel("Oturum Raporu")

                    Button {
                        showVocabularySheet = true
                    } label: {
                        Image(systemName: "bookmark.fill")
                    }
                    .accessibilityLabel("Kelime Defteri")

                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                    }
                    .accessibilityLabel("Ayarlar")
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.pdf],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        viewModel.importPDF(from: url)
                    }
                case .failure(let error):
                    viewModel.alertMessage = "Dosya seçilemedi: \(error.localizedDescription)"
                    viewModel.showAlert = true
                }
            }
            .sheet(isPresented: $showReportSheet) {
                SessionReportSheet()
                    .environmentObject(viewModel)
            }
            .sheet(isPresented: $showVocabularySheet) {
                VocabularyNotebookSheet()
                    .environmentObject(viewModel)
            }
            .sheet(isPresented: $showSettingsSheet) {
                SettingsSheet()
                    .environmentObject(viewModel)
            }
            .sheet(item: $viewModel.selectedTokenForVocab) { token in
                AddVocabularyNoteSheet(token: token) { note in
                    viewModel.addVocabularyItem(token: token, note: note)
                }
            }
            .alert("Bilgi", isPresented: $viewModel.showAlert) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text(viewModel.alertMessage ?? "")
            }
            .onChange(of: scenePhase) { newPhase in
                viewModel.handleScenePhaseChange(newPhase)
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 56))
                .foregroundColor(.accentColor)

            Text("Sesli PDF Takibine Hazır")
                .font(.title2.bold())
                .foregroundColor(viewModel.settings.theme.primaryTextColor)

            Text("iPhone Dosyalar uygulamasından bir PDF seçin. Ekran kilitliyken bile sesli okumanızı milisaniyeler içinde takip eder.")
                .font(.subheadline)
                .foregroundColor(viewModel.settings.theme.secondaryTextColor)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Button {
                showFileImporter = true
            } label: {
                Label("PDF Dosyası Seç", systemImage: "folder.fill")
                    .font(.headline)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .background(Color.accentColor)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
