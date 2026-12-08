import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var viewModel: ReaderViewModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var showFileImporter = false
    @State private var activeMenuTab: AppMenuTab?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let doc = viewModel.extractedDoc, let pdf = viewModel.pdfDocument {
                    // Çift Görünüm Modu (Orijinal PDF <-> Odak Akışı — akıcı geçiş animasyonu)
                    ZStack {
                        if viewModel.viewMode == .pdf {
                            PDFKitContainerView(
                                pdfDocument: pdf,
                                tokens: doc.tokens,
                                tokensByPage: doc.tokensByPage,
                                activeWordIndex: viewModel.uiSyncedWordIndex,
                                highlightColor: viewModel.settings.highlightColor.uiColor,
                                onTapWordIndex: { index in
                                    viewModel.jumpToWord(index: index)
                                }
                            )
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .leading)),
                                removal: .opacity.combined(with: .move(edge: .leading))
                            ))
                        } else {
                            FocusReaderView(
                                chunks: doc.focusChunks,
                                activeWordIndex: viewModel.uiSyncedWordIndex,
                                theme: viewModel.settings.theme,
                                highlightColor: viewModel.settings.highlightColor.swiftUIColor,
                                highlightStyle: viewModel.settings.highlightStyle,
                                fontDesign: viewModel.settings.focusFontDesign,
                                fontSize: viewModel.settings.focusFontSize,
                                lineSpacing: viewModel.settings.focusLineSpacing,
                                dimPastWords: viewModel.settings.dimPastWords,
                                onTapWord: { index in
                                    viewModel.jumpToWord(index: index)
                                },
                                onLongPressWord: { token in
                                    viewModel.selectedTokenForVocab = token
                                }
                            )
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .trailing)),
                                removal: .opacity.combined(with: .move(edge: .trailing))
                            ))
                        }
                    }
                    .animation(.spring(response: 0.28, dampingFraction: 0.88), value: viewModel.viewMode)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    emptyStateView
                }

                ControlBarView {
                    activeMenuTab = .pageJump
                }
            }
            .background(viewModel.settings.theme.backgroundColor)
            .navigationTitle(viewModel.extractedDoc?.fileName ?? "t'Lectio")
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
                        viewModel.togglePiPMiniCard()
                    } label: {
                        Image(systemName: viewModel.isPiPActive ? "pip.exit" : "pip.enter")
                    }
                    .accessibilityLabel("Küçük Kart (PiP)")

                    Button {
                        activeMenuTab = .report
                    } label: {
                        Image(systemName: "chart.bar.xaxis")
                    }
                    .accessibilityLabel("Oturum Raporu")

                    Button {
                        activeMenuTab = .vocabulary
                    } label: {
                        Image(systemName: "bookmark.fill")
                    }
                    .accessibilityLabel("Kelime Defteri")

                    Button {
                        activeMenuTab = .settings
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
            .sheet(item: $activeMenuTab) { tab in
                MenuHubSheet(selectedTab: tab)
                    .environmentObject(viewModel)
            }
            .background(
                PiPHostLayerView(displayLayer: viewModel.pipManager.displayLayer)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
            )
            .sheet(item: $viewModel.selectedTokenForVocab) { token in
                AddVocabularyNoteSheet(token: token) { note in
                    viewModel.addVocabularyItem(token: token, note: note)
                }
                .environmentObject(viewModel)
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
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)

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
