import InkReaderCore
import PDFKit
import SwiftUI
import UIKit

/// Native Apple PDFKit 120Hz reader for iPhone 18 Pro Max OLED, featuring margin auto-crop
/// via InkReaderCore.PdfMarginCropper and pure-black OLED night inversion.
struct PdfReaderView: View {
    let pdfURL: URL
    let currentPageIndex: Int
    let preferences: ReadingPreferences

    let onPageChanged: (_ pageIndex: Int, _ totalPages: Int) -> Void
    let onToggleChrome: () -> Void

    @Environment(\.horizontalSizeClass) private var hSizeClass

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let useTwoUp = preferences.readingMode == .paged && preferences.twoColumnsInLandscape && isLandscape && geo.size.width >= 660
            let shouldInvertDark = preferences.theme.isDark && preferences.pdfNightInvertOnDarkTheme

            ZStack {
                preferences.theme.bgColor.ignoresSafeArea()

                NativePdfKitRepresentable(
                    pdfURL: pdfURL,
                    targetPageIndex: currentPageIndex,
                    fitMode: preferences.pdfFitMode,
                    readingMode: preferences.readingMode,
                    twoUp: useTwoUp,
                    autoCropMargins: preferences.autoCropPdfMargins,
                    backgroundColor: shouldInvertDark ? UIColor.white : preferences.theme.uiBgColor,
                    hapticsEnabled: preferences.hapticsEnabled,
                    onPageChanged: onPageChanged,
                    onToggleChrome: onToggleChrome
                )
                .ifTransform(shouldInvertDark) { view in
                    view
                        .colorInvert()
                        .contrast(1.06)
                }
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func ifTransform<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition {
            transform(self)
        } else {
            self
        }
    }
}

private struct NativePdfKitRepresentable: UIViewRepresentable {
    let pdfURL: URL
    let targetPageIndex: Int
    let fitMode: PdfFitMode
    let readingMode: ReadingMode
    let twoUp: Bool
    let autoCropMargins: Bool
    let backgroundColor: UIColor
    let hapticsEnabled: Bool
    let onPageChanged: (_ pageIndex: Int, _ totalPages: Int) -> Void
    let onToggleChrome: () -> Void

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.displaysPageBreaks = true
        pdfView.pageBreakMargins = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        pdfView.backgroundColor = backgroundColor

        let doc = PDFDocument(url: pdfURL)
        if autoCropMargins, let doc {
            applyAutoMarginCropIfNeeded(to: doc)
        }
        pdfView.document = doc
        context.coordinator.loadedURL = pdfURL
        context.coordinator.didApplyCrop = autoCropMargins

        applyLayoutSettings(pdfView)

        if let doc, targetPageIndex >= 0, targetPageIndex < doc.pageCount, let page = doc.page(at: targetPageIndex) {
            pdfView.go(to: page)
        }

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.handlePdfPageChanged(_:)),
            name: .PDFViewPageChanged,
            object: pdfView
        )

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        if let doubleTap = pdfView.gestureRecognizers?.first(where: { ($0 as? UITapGestureRecognizer)?.numberOfTapsRequired == 2 }) {
            tap.require(toFail: doubleTap)
        }
        pdfView.addGestureRecognizer(tap)

        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.parent = self
        pdfView.backgroundColor = backgroundColor

        if context.coordinator.loadedURL != pdfURL {
            let doc = PDFDocument(url: pdfURL)
            if autoCropMargins, let doc { applyAutoMarginCropIfNeeded(to: doc) }
            pdfView.document = doc
            context.coordinator.loadedURL = pdfURL
            context.coordinator.didApplyCrop = autoCropMargins
        } else if autoCropMargins && !context.coordinator.didApplyCrop, let doc = pdfView.document {
            applyAutoMarginCropIfNeeded(to: doc)
            context.coordinator.didApplyCrop = true
        }

        applyLayoutSettings(pdfView)

        if let doc = pdfView.document,
           targetPageIndex >= 0,
           targetPageIndex < doc.pageCount {
            let currentIdx = pdfView.currentPage.map { doc.index(for: $0) } ?? -1
            if currentIdx != targetPageIndex, let page = doc.page(at: targetPageIndex) {
                context.coordinator.isProgrammaticNavigation = true
                pdfView.go(to: page)
                context.coordinator.isProgrammaticNavigation = false
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    private func applyLayoutSettings(_ pdfView: PDFView) {
        let wantMode: PDFDisplayMode
        if readingMode == .verticalScroll {
            wantMode = twoUp ? .twoUpContinuous : .singlePageContinuous
        } else {
            wantMode = twoUp ? .twoUp : .singlePage
        }
        if pdfView.displayMode != wantMode {
            pdfView.displayMode = wantMode
        }

        let usePVC = (readingMode == .paged)
        if pdfView.isUsingPageViewController != usePVC {
            pdfView.usePageViewController(usePVC, withViewOptions: nil)
        }

        pdfView.displayDirection = (readingMode == .paged) ? .horizontal : .vertical
        pdfView.displayBox = autoCropMargins ? .cropBox : .mediaBox
        pdfView.autoScales = true

        if fitMode == .fitWidth, let doc = pdfView.document, let page = pdfView.currentPage ?? doc.page(at: 0) {
            let box = page.bounds(for: pdfView.displayBox)
            if box.width > 0 && pdfView.bounds.width > 0 {
                let targetScale = (pdfView.bounds.width - 12) / box.width
                if abs(pdfView.scaleFactor - targetScale) > 0.03 {
                    pdfView.scaleFactor = max(pdfView.minScaleFactor, min(pdfView.maxScaleFactor, targetScale))
                }
            }
        }
    }

    private func applyAutoMarginCropIfNeeded(to doc: PDFDocument) {
        // Sample representative early page to auto-detect scanner whitespace margins cleanly
        let sampleIdx = min(2, max(0, doc.pageCount - 1))
        guard let samplePage = doc.page(at: sampleIdx) else { return }
        let media = samplePage.bounds(for: .mediaBox)
        let currentCrop = samplePage.bounds(for: .cropBox)
        guard abs(media.width - currentCrop.width) < 4 && abs(media.height - currentCrop.height) < 4 else {
            return
        }

        let w = 220
        let h = max(120, Int(Double(w) * (media.height / max(1.0, media.width))))
        let thumb = samplePage.thumbnail(of: CGSize(width: w, height: h), for: .mediaBox)
        guard let cgImage = thumb.cgImage else { return }

        let bytesPerRow = w * 4
        var rgba = [UInt8](repeating: 255, count: h * bytesPerRow)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &rgba,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        let crop = PdfMarginCropper.detectContentBounds(rgbaPixels: rgba, width: w, height: h)
        guard crop != .full else { return }

        let applyCount = min(doc.pageCount, 300)
        for i in 0..<applyCount {
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let rect = CGRect(
                x: box.minX + crop.left * box.width,
                y: box.minY + (1.0 - crop.bottom) * box.height,
                width: crop.width * box.width,
                height: crop.height * box.height
            )
            page.setBounds(rect, for: .cropBox)
        }
    }

    final class Coordinator: NSObject {
        var parent: NativePdfKitRepresentable
        var loadedURL: URL?
        var didApplyCrop = false
        var isProgrammaticNavigation = false

        init(parent: NativePdfKitRepresentable) {
            self.parent = parent
        }

        @objc func handlePdfPageChanged(_ notification: Notification) {
            guard !isProgrammaticNavigation,
                  let pdfView = notification.object as? PDFView,
                  let doc = pdfView.document,
                  let currentPage = pdfView.currentPage else { return }
            let idx = doc.index(for: currentPage)
            if idx != NSNotFound && idx >= 0 {
                parent.onPageChanged(idx, max(1, doc.pageCount))
            }
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let pdfView = recognizer.view as? PDFView,
                  pdfView.bounds.width > 0 else { return }
            let x = recognizer.location(in: pdfView).x / pdfView.bounds.width
            if x < 0.25 {
                if pdfView.canGoToPreviousPage {
                    HapticTrigger.selection(enabled: parent.hapticsEnabled)
                    pdfView.goToPreviousPage(nil)
                }
            } else if x > 0.75 {
                if pdfView.canGoToNextPage {
                    HapticTrigger.selection(enabled: parent.hapticsEnabled)
                    pdfView.goToNextPage(nil)
                }
            } else {
                parent.onToggleChrome()
            }
        }
    }
}
