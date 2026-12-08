import SwiftUI

@main
struct PDFTakipApp: App {
    @StateObject private var viewModel = ReaderViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(viewModel)
                .preferredColorScheme(viewModel.settings.theme.preferredColorScheme)
        }
    }
}
