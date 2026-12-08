import SwiftUI

struct ControlBarView: View {
    @EnvironmentObject var viewModel: ReaderViewModel

    var body: some View {
        VStack(spacing: 10) {
            // Canlı ilerleme çubuğu ve durum özeti
            VStack(spacing: 6) {
                ProgressView(value: viewModel.progressPercentage)
                    .tint(viewModel.settings.highlightColor.swiftUIColor)

                HStack {
                    Label(viewModel.statusBanner, systemImage: viewModel.isListening ? "waveform" : (viewModel.isSimulating ? "play.circle" : "info.circle"))
                        .font(.caption)
                        .foregroundColor(viewModel.settings.theme.secondaryTextColor)
                        .lineLimit(1)

                    Spacer()

                    Text("Sayfa \(viewModel.currentPageDisplay) • %\(Int(viewModel.progressPercentage * 100))")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundColor(viewModel.settings.theme.secondaryTextColor)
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
