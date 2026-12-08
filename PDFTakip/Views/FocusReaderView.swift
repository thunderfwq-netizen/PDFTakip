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
struct FocusReaderView: View {
    let tokens: [WordToken]
    let activeWordIndex: Int
    let theme: ReaderTheme
    let highlightColor: Color
    let fontSize: Double
    let onTapWord: (Int) -> Void
    let onLongPressWord: (WordToken) -> Void

    private let chunkSize = 48

    private var chunks: [(id: Int, pageNumber: Int, slice: ArraySlice<WordToken>)] {
        guard !tokens.isEmpty else { return [] }
        var result: [(Int, Int, ArraySlice<WordToken>)] = []
        var idx = 0
        var chunkID = 0
        while idx < tokens.count {
            let end = min(tokens.count, idx + chunkSize)
            let slice = tokens[idx..<end]
            let pageNum = (slice.first?.pageIndex ?? 0) + 1
            result.append((chunkID, pageNum, slice))
            idx = end
            chunkID += 1
        }
        return result
    }

    var body: some View {
        let allChunks = chunks
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(allChunks, id: \.id) { chunk in
                        VStack(alignment: .leading, spacing: 8) {
                            if chunk.id == 0 || (chunk.slice.first?.pageIndex != allChunks[max(0, chunk.id - 1)].slice.first?.pageIndex) {
                                Text("Sayfa \(chunk.pageNumber)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(theme.secondaryTextColor)
                                    .padding(.top, 4)
                            }

                            WordFlowLayout(horizontalSpacing: 6, verticalSpacing: 10) {
                                ForEach(chunk.slice) { token in
                                    let isActive = (token.index == activeWordIndex)
                                    let isPast = (token.index < activeWordIndex)

                                    Text(token.rawText)
                                        .font(.system(size: fontSize, weight: isActive ? .bold : .regular, design: .serif))
                                        .foregroundColor(isActive ? .black : (isPast ? theme.secondaryTextColor : theme.primaryTextColor))
                                        .padding(.horizontal, isActive ? 6 : 2)
                                        .padding(.vertical, 2)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6)
                                                .fill(isActive ? highlightColor : Color.clear)
                                        )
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
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(newIndex, anchor: .center)
                }
            }
            .onAppear {
                proxy.scrollTo(activeWordIndex, anchor: .center)
            }
        }
    }
}
