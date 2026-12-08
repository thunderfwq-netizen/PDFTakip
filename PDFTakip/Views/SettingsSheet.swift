import SwiftUI

struct SettingsSheet: View {
    @EnvironmentObject var viewModel: ReaderViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var draftSettings: AppSettings = AppSettings()
    @State private var apiKeyInput: String = ""
    @State private var keySavedFeedback: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Ses Algılama Motoru (STT)") {
                    Picker("Motor", selection: $draftSettings.sttEngine) {
                        ForEach(STTEngineMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }

                    Picker("Okuma Dili", selection: $draftSettings.speechLanguage) {
                        ForEach(SpeechLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }

                    if draftSettings.sttEngine == .appleSpeech {
                        Toggle("Cihaz İçi (Çevrimdışı) Öncelikli", isOn: $draftSettings.preferOnDeviceRecognition)
                    }

                    Stepper("İleri Bakış Penceresi: \(draftSettings.lookaheadWindowSize) kelime", value: $draftSettings.lookaheadWindowSize, in: 6...10)
                }

                Section("Deepgram Pro API Anahtarı (iOS Keychain)") {
                    SecureField("Deepgram API Anahtarı", text: $apiKeyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    HStack {
                        Button("Keychain'e Kaydet") {
                            viewModel.saveDeepgramKey(apiKeyInput)
                            apiKeyInput = ""
                            keySavedFeedback = "API anahtarı iOS Keychain içinde güvenle saklandı."
                        }
                        .disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()

                        if viewModel.hasDeepgramKey {
                            Button("Anahtarı Sil", role: .destructive) {
                                viewModel.deleteDeepgramKey()
                                keySavedFeedback = "API anahtarı Keychain'den silindi."
                            }
                        }
                    }

                    if viewModel.hasDeepgramKey {
                        Label("Deepgram anahtarı kayıtlı", systemImage: "checkmark.shield.fill")
                            .font(.caption)
                            .foregroundColor(.green)
                    }

                    if let feedback = keySavedFeedback {
                        Text(feedback)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Section("Görünüm ve Tema") {
                    Picker("Tema", selection: $draftSettings.theme) {
                        ForEach(ReaderTheme.allCases) { theme in
                            Text(theme.rawValue).tag(theme)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Vurgu Rengi", selection: $draftSettings.highlightColor) {
                        ForEach(HighlightColorOption.allCases) { option in
                            HStack {
                                Circle()
                                    .fill(option.swiftUIColor)
                                    .frame(width: 14, height: 14)
                                Text(option.rawValue)
                            }
                            .tag(option)
                        }
                    }

                    VStack(alignment: .leading) {
                        Text("Odak Modu Yazı Boyutu: \(Int(draftSettings.focusFontSize)) pt")
                        Slider(value: $draftSettings.focusFontSize, in: 16...36, step: 1)
                    }
                }

                Section("Dahili Test / Simülasyon Modu") {
                    VStack(alignment: .leading) {
                        Text("Simülasyon Hızı: \(Int(draftSettings.simulatorWPM)) WPM")
                        Slider(value: $draftSettings.simulatorWPM, in: 80...300, step: 10)
                    }

                    Toggle("Kelime Atlama Testi (Her 9 kelimede 1 atla)", isOn: $draftSettings.simulatorSkipWords)
                }
            }
            .navigationTitle("Ayarlar")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                draftSettings = viewModel.settings
            }
            .onChange(of: draftSettings) { updated in
                viewModel.updateSettings(updated)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Bitti") { dismiss() }
                }
            }
        }
    }
}
