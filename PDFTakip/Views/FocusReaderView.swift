import SwiftUI
import UIKit

/// iOS 16+ Native Layout protokolü ile yüksek performanslı kelime sarma (FlowLayout).
struct WordFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? UIScreen.main.bounds.width - 32
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            currentX += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > bounds.maxX && currentX > bounds.minX {
                currentX = bounds.minX
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

/// Göz yormayan büyük puntolu akıcı okuma (Odak) görünümü.
/// Kelimeye dokunarak atlama ve uzun basarak Kelime Defterine kaydetme destekler.
struct FocusWordCell: View, Equatable {
    let text: String
    let isActive: Bool
    let isPast: Bool
    let theme: ReaderTheme
    let highlightColor: Color
    let highlightStyle: HighlightStyleOption
    let fontDesign: FocusFontDesign
    let fontSize: Double
    let dimPastWords: Bool

    static func == (lhs: FocusWordCell, rhs: FocusWordCell) -> Bool {
        lhs.isActive == rhs.isActive &&
        lhs.isPast == rhs.isPast &&
        lhs.theme == rhs.theme &&
        lhs.highlightStyle == rhs.highlightStyle &&
        lhs.fontDesign == rhs.fontDesign &&
        lhs.fontSize == rhs.fontSize &&
        lhs.dimPastWords == rhs.dimPastWords &&
        lhs.text == rhs.text
    }

    var body: some View {
        let textColor: Color = {
            if isActive {
                return highlightStyle == .filled ? .black : theme.primaryTextColor
            }
            return (isPast && dimPastWords) ? theme.secondaryTextColor : theme.primaryTextColor
        }()

        Text(text)
            .font(.system(size: fontSize, weight: isActive ? .bold : .regular, design: fontDesign.swiftUIDesign))
            .foregroundColor(textColor)
            .padding(.horizontal, isActive ? 6 : 2)
            .padding(.vertical, 2)
            .background(
                Group {
                    if isActive {
                        switch highlightStyle {
                        case .filled:
                            RoundedRectangle(cornerRadius: 6).fill(highlightColor)
                        case .bordered:
                            RoundedRectangle(cornerRadius: 6).stroke(highlightColor, lineWidth: 2.5)
                        case .underline:
                            VStack {
                                Spacer()
                                Capsule().fill(highlightColor).frame(height: 4)
                            }
                        }
                    }
                }
            )
    }
}

struct FocusReaderView: View {
    let chunks: [FocusChunk]
    let activeWordIndex: Int
    let theme: ReaderTheme
    let highlightColor: Color
    let highlightStyle: HighlightStyleOption
    let fontDesign: FocusFontDesign
    let fontSize: Double
    let lineSpacing: Double
    let dimPastWords: Bool
    let onTapWord: (Int) -> Void
    let onLongPressWord: (WordToken) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(chunks) { chunk in
                        VStack(alignment: .leading, spacing: 8) {
                            if chunk.showPageHeader {
                                Text("Sayfa \(chunk.pageNumber)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(theme.secondaryTextColor)
                                    .padding(.top, 4)
                            }

                            WordFlowLayout(horizontalSpacing: 6, verticalSpacing: CGFloat(lineSpacing)) {
                                ForEach(chunk.tokens) { token in
                                    FocusWordCell(
                                        text: token.rawText,
                                        isActive: token.index == activeWordIndex,
                                        isPast: token.index < activeWordIndex,
                                        theme: theme,
                                        highlightColor: highlightColor,
                                        highlightStyle: highlightStyle,
                                        fontDesign: fontDesign,
                                        fontSize: fontSize,
                                        dimPastWords: dimPastWords
                                    )
                                    .equatable()
                                    .id(token.index)
                                    .onTapGesture {
                                        onTapWord(token.index)
                                    }
                                    .onLongPressGesture(minimumDuration: 0.45) {
                                        onLongPressWord(token)
                                    }
                                }
                            }
                        }
                        .id("chunk_\(chunk.id)")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 24)
            }
            .background(theme.backgroundColor)
            .onChange(of: activeWordIndex) { newIndex in
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo(newIndex, anchor: .center)
                }
            }
            .onAppear {
                proxy.scrollTo(activeWordIndex, anchor: .center)
            }
        }
    }
}
