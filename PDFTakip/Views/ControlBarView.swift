import SwiftUI

struct ControlBarView: View {
    @EnvironmentObject var viewModel: ReaderViewModel
    let onOpenPageJump: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            // Canlı ilerleme çubuğu ve durum özeti
            VStack(spacing: 6) {
                ProgressView(value: viewModel.progressPercentage)
                    .tint(viewModel.settings.highlightColor.swiftUIColor)

                HStack(spacing: 8) {
                    if viewModel.isListening {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.gray.opacity(0.25))
                                Capsule()
                                    .fill(viewModel.audioInputLevel > 0.15 ? Color.green : Color.orange)
                                    .frame(width: max(4, geo.size.width * CGFloat(viewModel.audioInputLevel)))
                                    .animation(.linear(duration: 0.08), value: viewModel.audioInputLevel)
                            }
                        }
                        .frame(width: 28, height: 6)
                    }

                    Label(viewModel.statusBanner, systemImage: viewModel.isListening ? "waveform" : (viewModel.isSimulating ? "play.circle" : "info.circle"))
                        .font(.caption)
                        .foregroundColor(viewModel.settings.theme.secondaryTextColor)
                        .lineLimit(1)

                    Spacer()

                    Button {
                        onOpenPageJump()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.and.down.text.horizontal")
                                .font(.caption2)
                            Text("Sayfa \(viewModel.currentPageDisplay) • %\(Int(viewModel.progressPercentage * 100))")
                                .font(.caption.monospacedDigit().weight(.semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(viewModel.settings.theme.secondaryBackgroundColor)
                        .foregroundColor(viewModel.settings.theme.primaryTextColor)
                        .clipShape(Capsule())
                    }
                    .disabled(viewModel.extractedDoc == nil)
                }
            }

            // Ana kontrol butonları
            HStack(spacing: 12) {
                // Mikrofon Başlat / Durdur
                Button {
                    viewModel.toggleListening()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: viewModel.isListening ? "stop.fill" : "mic.fill")
                        Text(viewModel.isListening ? "Durdur" : "Başlat")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(viewModel.isListening ? Color.red : Color.accentColor)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(viewModel.extractedDoc == nil)

                // Aktif Kelimenin Yapay Zeka Anlamı Butonu
                Button {
                    viewModel.openAIWordLookupForActiveWord()
                } label: {
                    Image(systemName: "sparkles")
                        .font(.headline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .background(viewModel.settings.theme.secondaryBackgroundColor)
                        .foregroundColor(.accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(viewModel.activeToken == nil)
                .accessibilityLabel("Aktif Kelime Anlamı")

                // Simülasyon Test Butonu
                Button {
                    viewModel.toggleSimulation()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: viewModel.isSimulating ? "pause.fill" : "hare.fill")
                        Text(viewModel.isSimulating ? "Dur" : "Test")
                            .fontWeight(.medium)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(viewModel.isSimulating ? Color.orange : viewModel.settings.theme.secondaryBackgroundColor)
                    .foregroundColor(viewModel.isSimulating ? .white : viewModel.settings.theme.primaryTextColor)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(viewModel.extractedDoc == nil)

                // Canlı WPM göstergesi
                VStack(spacing: 2) {
                    Text("\(viewModel.stats.wordsPerMinute)")
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundColor(viewModel.settings.theme.primaryTextColor)
                    Text("WPM")
                        .font(.caption2)
                        .foregroundColor(viewModel.settings.theme.secondaryTextColor)
                }
                .frame(width: 48)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(viewModel.settings.theme.backgroundColor)
        .overlay(alignment: .top) {
            Divider()
        }
    }
}
