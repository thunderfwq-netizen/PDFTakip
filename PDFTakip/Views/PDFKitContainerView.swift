import SwiftUI
import UIKit
import PDFKit

/// Orijinal PDF sayfası üzerinde anlık PDFAnnotation vurgusu, otomatik sayfa/konum kaydırma ve dokunarak atlama sunan köprü.
struct PDFKitContainerView: UIViewRepresentable {
    let pdfDocument: PDFDocument
    let tokens: [WordToken]
    let tokensByPage: [Int: [WordToken]]
    let activeWordIndex: Int
    let highlightColor: UIColor
    let onTapWordIndex: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.usePageViewController(false)
        pdfView.pageShadowsEnabled = false
        pdfView.interpolationQuality = .medium
        pdfView.document = pdfDocument

        let tapGesture = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tapGesture.cancelsTouchesInView = false
        pdfView.addGestureRecognizer(tapGesture)

        context.coordinator.pdfView = pdfView
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.parent = self

        if pdfView.document !== pdfDocument {
            context.coordinator.clearExistingHighlight()
            pdfView.document = pdfDocument
        }

        context.coordinator.updateHighlight(
            in: pdfView,
            wordIndex: activeWordIndex,
            color: highlightColor
        )
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        coordinator.clearExistingHighlight()
    }

    final class Coordinator: NSObject {
        var parent: PDFKitContainerView
        weak var pdfView: PDFView?

        private var lastHighlightedIndex: Int = -1
        private var lastHighlightColor: UIColor?
        private var activeAnnotation: PDFAnnotation?
        private weak var activeAnnotationPage: PDFPage?

        init(parent: PDFKitContainerView) {
            self.parent = parent
        }

        func clearExistingHighlight() {
            if let page = activeAnnotationPage, let annotation = activeAnnotation {
                page.removeAnnotation(annotation)
            }
            activeAnnotation = nil
            activeAnnotationPage = nil
            lastHighlightedIndex = -1
        }

        func updateHighlight(in pdfView: PDFView, wordIndex: Int, color: UIColor) {
            guard wordIndex >= 0, wordIndex < parent.tokens.count else { return }
            if wordIndex == lastHighlightedIndex && lastHighlightColor == color {
                return
            }

            let token = parent.tokens[wordIndex]
            guard let page = pdfView.document?.page(at: token.pageIndex) else { return }

            clearExistingHighlight()

            if token.bounds != .zero {
                let paddedBounds = token.bounds.insetBy(dx: -2.0, dy: -1.5)
                let annotation = PDFAnnotation(bounds: paddedBounds, forType: .highlight, withProperties: nil)
                annotation.color = color.withAlphaComponent(0.45)
                page.addAnnotation(annotation)
                activeAnnotation = annotation
                activeAnnotationPage = page

                // Aktif kelimeye otomatik sayfa geçişi ve görünür alana kaydırma
                let visibleRect = pdfView.convert(pdfView.bounds, to: page)
                let safeZone = visibleRect.insetBy(dx: 0, dy: visibleRect.height * 0.15)
                if pdfView.currentPage !== page || !safeZone.contains(token.bounds) {
                    let destinationPoint = CGPoint(x: token.bounds.minX, y: min(page.bounds(for: .mediaBox).maxY, token.bounds.maxY + 120))
                    let destination = PDFDestination(page: page, at: destinationPoint)
                    pdfView.go(to: destination)
                }
            } else if pdfView.currentPage !== page {
                pdfView.go(to: page)
            }

            lastHighlightedIndex = wordIndex
            lastHighlightColor = color
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let pdfView = pdfView else { return }
            let locationInView = recognizer.location(in: pdfView)
            guard let page = pdfView.page(for: locationInView, nearest: true),
                  let pageIndex = pdfView.document?.index(for: page) else {
                return
            }

            let pagePoint = pdfView.convert(locationInView, to: page)

            // Tıklanan sayfadaki en yakın kelimeyi O(1) sözlükten bul
            let pageTokens = (parent.tokensByPage[pageIndex] ?? []).filter { $0.bounds != .zero }
            guard !pageTokens.isEmpty else { return }

            if let exact = pageTokens.first(where: { $0.bounds.insetBy(dx: -6, dy: -6).contains(pagePoint) }) {
                parent.onTapWordIndex(exact.index)
                return
            }

            var closestToken: WordToken?
            var minDistance = CGFloat.greatestFiniteMagnitude
            for token in pageTokens {
                let cx = token.bounds.midX
                let cy = token.bounds.midY
                let dist = hypot(cx - pagePoint.x, cy - pagePoint.y)
                if dist < minDistance {
                    minDistance = dist
                    closestToken = token
                }
            }

            if let best = closestToken, minDistance < 48 {
                parent.onTapWordIndex(best.index)
            }
        }
    }
}
