import SwiftUI

enum AppMenuTab: String, CaseIterable, Identifiable {
    case pageJump = "Sayfa"
    case report = "Rapor"
    case vocabulary = "Defter"
    case settings = "Ayarlar"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .pageJump: return "arrow.up.and.down.text.horizontal"
        case .report: return "chart.bar.xaxis"
        case .vocabulary: return "bookmark.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

/// Tüm menüler arasında tek dokunuşla yumuşak geçiş (Sayfa <-> Rapor <-> Defter <-> Ayarlar) sunan birleşik menü kapsayıcısı.
struct MenuHubSheet: View {
    @EnvironmentObject var viewModel: ReaderViewModel
    @State var selectedTab: AppMenuTab
    @Namespace private var tabNamespace

    var body: some View {
        VStack(spacing: 0) {
            // Üst menü geçiş çubuğu (SF Symbols, sıfır emoji)
            HStack(spacing: 6) {
                ForEach(AppMenuTab.allCases) { tab in
                    let isSelected = (selectedTab == tab)
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.iconName)
                                .font(.caption.weight(.semibold))
                            Text(tab.rawValue)
                                .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundColor(isSelected ? .white : .primary)
                        .background(
                            ZStack {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.accentColor)
                                        .matchedGeometryEffect(id: "activeMenuPill", in: tabNamespace)
                                }
                            }
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 13))
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 4)

            // Seçili menü içeriği (yumuşak geçiş animasyonu ile)
            ZStack {
                switch selectedTab {
                case .pageJump:
                    PageJumpSheet()
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                case .report:
                    SessionReportSheet()
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                case .vocabulary:
                    VocabularyNotebookSheet()
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                case .settings:
                    SettingsSheet()
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
            .animation(.easeInOut(duration: 0.20), value: selectedTab)
        }
    }
}
