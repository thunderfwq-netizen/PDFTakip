import SwiftUI

struct SettingsSheet: View {
    @EnvironmentObject var viewModel: ReaderViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var draftSettings: AppSettings = AppSettings()
    @State private var apiKeyInput: String = ""
    @State private var keySavedFeedback: String?
    @State private var geminiKeyInput: String = ""
    @State private var geminiSavedFeedback: String?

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

                    if draftSettings.sttEngine == .appleSpeech || draftSettings.sttEngine == .appleAnalyzer {
                        Toggle("Cihaz İçi (Çevrimdışı) Öncelikli", isOn: $draftSettings.preferOnDeviceRecognition)
                    }

                    if draftSettings.sttEngine == .deepgramCloud {
                        Picker("Deepgram Modeli", selection: $draftSettings.deepgramModel) {
                            ForEach(DeepgramModelOption.allCases) { model in
                                Text(model.displayName).tag(model)
                            }
                        }
                    }

                    Toggle("Sınıf / Uzak Ses Modu (AGC + Gürültü Filtresi)", isOn: $draftSettings.classroomModeEnabled)
                    Toggle("Otomatik Yeniden Kilitlen (120 Kelime Tarama)", isOn: $draftSettings.wideResyncEnabled)
                    Stepper("İleri Bakış Penceresi: \(draftSettings.lookaheadWindowSize) kelime", value: $draftSettings.lookaheadWindowSize, in: 6...14)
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

                Section("Yapay Zeka Kelime Anlamı (Gemini API)") {
                    SecureField("Ücretsiz Gemini API Anahtarı", text: $geminiKeyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    HStack {
                        Button("Keychain'e Kaydet") {
                            viewModel.saveGeminiKey(geminiKeyInput)
                            geminiKeyInput = ""
                            geminiSavedFeedback = "Gemini API anahtarı Keychain'de güvenle saklandı."
                        }
                        .disabled(geminiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()

                        if viewModel.hasGeminiKey {
                            Button("Sil", role: .destructive) {
                                viewModel.deleteGeminiKey()
                                geminiSavedFeedback = "Gemini API anahtarı silindi."
                            }
                        }
                    }

                    if viewModel.hasGeminiKey {
                        Label("Gemini API anahtarı kayıtlı", systemImage: "sparkles")
                            .font(.caption)
                            .foregroundColor(.green)
                    }

                    if let feedback = geminiSavedFeedback {
                        Text(feedback)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Toggle("Kelimeye Basınca AI Otomatik Açıklasın", isOn: $draftSettings.autoFetchAIMeaning)
                }

                Section("Görünüm ve Kişiselleştirme") {
                    Picker("Uygulama Teması", selection: $draftSettings.theme) {
                        ForEach(ReaderTheme.allCases) { theme in
                            Text(theme.rawValue).tag(theme)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Küçük Kart (PiP) Teması", selection: $draftSettings.pipTheme) {
                        ForEach(PiPCardTheme.allCases) { theme in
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

                    Picker("Vurgu Stili (Odak)", selection: $draftSettings.highlightStyle) {
                        ForEach(HighlightStyleOption.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Odak Yazı Tipi", selection: $draftSettings.focusFontDesign) {
                        ForEach(FocusFontDesign.allCases) { design in
                            Text(design.rawValue).tag(design)
                        }
                    }

                    VStack(alignment: .leading) {
                        Text("Odak Yazı Boyutu: \(Int(draftSettings.focusFontSize)) pt")
                        Slider(value: $draftSettings.focusFontSize, in: 16...36, step: 1)
                    }

                    VStack(alignment: .leading) {
                        Text("Satır Aralığı: \(Int(draftSettings.focusLineSpacing)) pt")
                        Slider(value: $draftSettings.focusLineSpacing, in: 6...22, step: 2)
                    }

                    Toggle("Okunan Kelimeleri Soluklaştır", isOn: $draftSettings.dimPastWords)
                    Toggle("Okurken Ekranı Açık Tut", isOn: $draftSettings.keepScreenAwake)
                    Toggle("Dokunma Titreşimi", isOn: $draftSettings.hapticsEnabled)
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
