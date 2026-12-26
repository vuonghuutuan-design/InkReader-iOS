import InkReaderCore
import SwiftUI
import UIKit

/// Pure-Swift/TextKit 120Hz reflowable EPUB & AZW3 reader tailored for iPhone 18 Pro Max (6.9" OLED).
/// Native NSLayoutManager multi-container pagination (1-col portrait / 2-col landscape spread)
/// with exact UTF-16 TextSpan styling, inline illustrations, highlights, and vertical scroll mode.
struct ReflowableReaderView: View {
    let bookDirURL: URL
    let chapters: [ReflowableChapter]
    let currentUnitIndex: Int
    let initialProgressInUnit: Double
    let preferences: ReadingPreferences
    let replacements: [TextReplacement]
    let highlights: [Highlight]

    let onLocationChanged: (_ unitIndex: Int, _ progressInUnit: Double, _ pageInChapter: Int, _ totalPagesInChapter: Int) -> Void
    let onToggleChrome: () -> Void
    let onRequestHighlight: (_ selectedText: String, _ progressInUnit: Double) -> Void

    @Environment(\.horizontalSizeClass) private var hSizeClass
    @State private var loadedUnitIndex: Int = -1
    @State private var chapterBlocksVersion: Int = 0
    @State private var chapterBlocks: [ChapterBlock] = []
    @State private var anchorCharOffset: Int = 0
    @State private var currentPageIndex: Int = 0
    @State private var isLoadingChapter: Bool = false

    // Paginated TextKit snapshot computed for exact viewport size
    @State private var layoutSnapshot: PaginatedTextSnapshot?
    @State private var lastLayoutSignature: LayoutSignature?

    private struct LayoutSignature: Equatable {
        let unitIndex: Int
        let loadedUnitIndex: Int
        let chapterBlocksVersion: Int
        let width: Int
        let height: Int
        let isTwoColumns: Bool
        let theme: OLEDReaderTheme
        let fontSizePt: Int
        let lineHeight: Double
        let fontFamily: ReaderFontFamily
        let boldWeightBoost: Int
        let marginH: Int
        let marginV: Int
        let paragraphSpacing: Int
        let textAlign: TextAlignMode
        let autoJoin: Bool
        let replacementsHash: Int
        let highlightsHash: Int
    }

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let useTwoCols = preferences.readingMode == .paged && preferences.twoColumnsInLandscape && isLandscape && geo.size.width >= 660

            ZStack {
                preferences.theme.bgColor.ignoresSafeArea()

                if chapters.isEmpty {
                    emptyChapterView
                } else if preferences.readingMode == .verticalScroll {
                    verticalScrollView(availableWidth: geo.size.width)
                } else {
                    pagedReaderView(
                        size: geo.size,
                        useTwoCols: useTwoCols,
                        safeTop: geo.safeAreaInsets.top,
                        safeBottom: geo.safeAreaInsets.bottom
                    )
                }

                if isLoadingChapter {
                    ProgressView()
                        .tint(preferences.theme.fgColor)
                }
            }
            .onAppear {
                loadChapterIfNeeded(unit: currentUnitIndex, targetProgress: initialProgressInUnit)
            }
            .onChange(of: currentUnitIndex) { _, newUnit in
                if newUnit != loadedUnitIndex {
                    loadChapterIfNeeded(unit: newUnit, targetProgress: nil)
                }
            }
            .onChange(of: geo.size) { _, newSize in
                if preferences.readingMode == .paged {
                    rebuildPaginationIfNeeded(
                        viewSize: newSize,
                        safeTop: geo.safeAreaInsets.top,
                        safeBottom: geo.safeAreaInsets.bottom,
                        isTwoColumns: preferences.twoColumnsInLandscape && newSize.width > newSize.height && newSize.width >= 660
                    )
                }
            }
        }
    }

    // MARK: - Paged Mode (1-Col Portrait / 2-Col Landscape)

    @ViewBuilder
    private func pagedReaderView(size: CGSize, useTwoCols: Bool, safeTop: CGFloat, safeBottom: CGFloat) -> some View {
        let sig = currentSignature(viewSize: size, isTwoCols: useTwoCols)
        let snapshot = layoutSnapshot

        ZStack {
            if let snapshot, !snapshot.pages.isEmpty {
                let totalPages = snapshot.pages.count
                let step = useTwoCols ? 2 : 1
                let safePage = min(max(0, currentPageIndex), totalPages - 1)
                let leftPageIdx = useTwoCols ? (safePage - (safePage % 2)) : safePage
                let rightPageIdx = leftPageIdx + 1

                HStack(spacing: useTwoCols ? 28 : 0) {
                    TextKitPageColumnView(
                        layoutManager: snapshot.layoutManager,
                        glyphRange: snapshot.pages[leftPageIdx].glyphRange,
                        charRange: snapshot.pages[leftPageIdx].charRange,
                        totalChapterChars: max(1, snapshot.textStorage.length),
                        textContainerOrigin: .zero,
                        theme: preferences.theme,
                        hapticsEnabled: preferences.hapticsEnabled,
                        onTapZone: { zone in handleTap(zone: zone, totalPages: totalPages, step: step) },
                        onLongPressParagraph: { text, progress in
                            onRequestHighlight(text, progress)
                        }
                    )

                    if useTwoCols {
                        Divider()
                            .background(preferences.theme.secondaryFgColor.opacity(0.2))
                            .padding(.vertical, 20)

                        if rightPageIdx < totalPages {
                            TextKitPageColumnView(
                                layoutManager: snapshot.layoutManager,
                                glyphRange: snapshot.pages[rightPageIdx].glyphRange,
                                charRange: snapshot.pages[rightPageIdx].charRange,
                                totalChapterChars: max(1, snapshot.textStorage.length),
                                textContainerOrigin: .zero,
                                theme: preferences.theme,
                                hapticsEnabled: preferences.hapticsEnabled,
                                onTapZone: { zone in handleTap(zone: zone, totalPages: totalPages, step: step) },
                                onLongPressParagraph: { text, progress in
                                    onRequestHighlight(text, progress)
                                }
                            )
                        } else {
                            Spacer().frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .onTapGesture { handleTap(zone: .right, totalPages: totalPages, step: step) }
                        }
                    }
                }
                .padding(.horizontal, CGFloat(preferences.marginHorizontalPt))
                .padding(.top, max(CGFloat(preferences.marginVerticalPt), safeTop + 6))
                .padding(.bottom, max(CGFloat(preferences.marginVerticalPt), safeBottom + 24))
                .gesture(
                    DragGesture(minimumDistance: 36)
                        .onEnded { value in
                            if value.translation.width < -45 {
                                turnPageForward(totalPages: totalPages, step: step)
                            } else if value.translation.width > 45 {
                                turnPageBackward(totalPages: totalPages, step: step)
                            }
                        }
                )
            } else {
                Color.clear
            }
        }
        .task(id: sig) {
            rebuildPaginationIfNeeded(
                viewSize: size,
                safeTop: safeTop,
                safeBottom: safeBottom,
                isTwoColumns: useTwoCols
            )
        }
    }

    // MARK: - Vertical Scroll Mode

    @ViewBuilder
    private func verticalScrollView(availableWidth: CGFloat) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: CGFloat(preferences.paragraphSpacingPt)) {
                ForEach(Array(processedBlocks().enumerated()), id: \.offset) { idx, block in
                    verticalBlockView(block: block, maxWidth: max(200, availableWidth - CGFloat(preferences.marginHorizontalPt * 2)))
                        .onAppear {
                            let total = max(1, chapterBlocks.count)
                            let p = Double(idx) / Double(total)
                            onLocationChanged(currentUnitIndex, p, idx + 1, total)
                        }
                }

                // Bottom chapter switcher in vertical mode
                HStack(spacing: 12) {
                    if currentUnitIndex > 0 {
                        Button("← Chương trước") {
                            HapticTrigger.selection(enabled: preferences.hapticsEnabled)
                            loadChapterIfNeeded(unit: currentUnitIndex - 1, targetProgress: 0.0)
                        }
                        .buttonStyle(.bordered)
                    }
                    Spacer()
                    if currentUnitIndex + 1 < chapters.count {
                        Button("Chương tiếp theo →") {
                            HapticTrigger.selection(enabled: preferences.hapticsEnabled)
                            loadChapterIfNeeded(unit: currentUnitIndex + 1, targetProgress: 0.0)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.top, 28)
                .padding(.bottom, 54)
            }
            .padding(.horizontal, CGFloat(preferences.marginHorizontalPt))
            .padding(.top, 16)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onToggleChrome()
        }
    }

    @ViewBuilder
    private func verticalBlockView(block: ChapterBlock, maxWidth: CGFloat) -> some View {
        switch block {
        case .heading(let level, let text, _, _):
            let scale = max(1.15, 1.65 - Double(level) * 0.1)
            Text(text)
                .font(.system(size: CGFloat(Double(preferences.fontSizePt) * scale), weight: .bold, design: swiftFontDesign))
                .foregroundStyle(preferences.theme.fgColor)
                .padding(.top, level <= 2 ? 12 : 6)
                .textSelection(.enabled)

        case .paragraph(let text, let spans, let isQuote, let isListItem, let startChar, _):
            let totalChars = max(1, chapterBlocks.last?.endChar ?? 1)
            let approxProg = Double(startChar) / Double(totalChars)
            let attributed = buildSwiftUIAttributedString(text: isListItem ? "• \(text)" : text, spans: spans, offsetPrefix: isListItem ? 2 : 0)
            Text(attributed)
                .font(.system(size: CGFloat(preferences.fontSizePt), weight: boldSwiftWeight, design: swiftFontDesign))
                .foregroundStyle(isQuote ? preferences.theme.secondaryFgColor : preferences.theme.fgColor)
                .lineSpacing(CGFloat(Double(preferences.fontSizePt) * (preferences.lineHeight - 1.0)))
                .padding(.leading, isQuote ? 14 : (isListItem ? 10 : 0))
                .overlay(alignment: .leading) {
                    if isQuote {
                        Rectangle()
                            .fill(preferences.theme.accentTintColor.opacity(0.65))
                            .frame(width: 3)
                    }
                }
                .contextMenu {
                    Button {
                        onRequestHighlight(text, approxProg)
                    } label: {
                        Label("Đánh dấu & Ghi chú", systemImage: "highlighter")
                    }
                    Button {
                        UIPasteboard.general.string = text
                    } label: {
                        Label("Sao chép đoạn", systemImage: "doc.on.doc")
                    }
                }

        case .image(let relativePath, let alt, _, _):
            let imgURL = bookDirURL.appendingPathComponent(relativePath)
            if let uiImage = UIImage(contentsOfFile: imgURL.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: maxWidth, maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity)
            } else if !alt.isEmpty {
                Text("[\(alt)]")
                    .font(.caption)
                    .foregroundStyle(preferences.theme.secondaryFgColor)
            }

        case .divider:
            Divider()
                .background(preferences.theme.secondaryFgColor.opacity(0.35))
                .padding(.vertical, 8)
        }
    }

    private var emptyChapterView: some View {
        VStack(spacing: 10) {
            Image(systemName: "book.closed")
                .font(.largeTitle)
                .foregroundStyle(preferences.theme.secondaryFgColor)
            Text("Không có nội dung hiển thị cho chương này.")
                .foregroundStyle(preferences.theme.secondaryFgColor)
        }
        .onTapGesture { onToggleChrome() }
    }

    // MARK: - Paging Navigation & Loading

    private func handleTap(zone: TapZone, totalPages: Int, step: Int) {
        switch zone {
        case .left:
            turnPageBackward(totalPages: totalPages, step: step)
        case .center:
            onToggleChrome()
        case .right:
            turnPageForward(totalPages: totalPages, step: step)
        }
    }

    private func turnPageForward(totalPages: Int, step: Int) {
        HapticTrigger.selection(enabled: preferences.hapticsEnabled)
        let next = currentPageIndex + step
        if next < totalPages {
            currentPageIndex = next
            syncCurrentPageProgress()
        } else if currentUnitIndex + 1 < chapters.count {
            loadChapterIfNeeded(unit: currentUnitIndex + 1, targetProgress: 0.0)
        }
    }

    private func turnPageBackward(totalPages: Int, step: Int) {
        HapticTrigger.selection(enabled: preferences.hapticsEnabled)
        if currentPageIndex - step >= 0 {
            currentPageIndex -= step
            syncCurrentPageProgress()
        } else if currentUnitIndex > 0 {
            loadChapterIfNeeded(unit: currentUnitIndex - 1, targetProgress: 0.999)
        }
    }

    private func loadChapterIfNeeded(unit: Int, targetProgress: Double?) {
        guard chapters.indices.contains(unit) else { return }
        let chapter = chapters[unit]
        isLoadingChapter = true
        let rootDir = bookDirURL

        Task.detached(priority: .userInitiated) {
            let parsed = ChapterBlockParser.parseFile(baseDir: rootDir, chapterRelativePath: chapter.relativePath)
            await MainActor.run {
                self.loadedUnitIndex = unit
                self.chapterBlocks = parsed
                self.chapterBlocksVersion += 1
                self.lastLayoutSignature = nil
                if let p = targetProgress {
                    let maxChar = max(1, parsed.last?.endChar ?? 1)
                    self.anchorCharOffset = Int(Double(maxChar) * min(0.999, max(0.0, p)))
                } else {
                    self.anchorCharOffset = 0
                }
                self.isLoadingChapter = false
                if let p = targetProgress {
                    self.onLocationChanged(unit, p, 1, max(1, self.layoutSnapshot?.pages.count ?? 1))
                } else {
                    self.onLocationChanged(unit, 0.0, 1, max(1, self.layoutSnapshot?.pages.count ?? 1))
                }
            }
        }
    }

    private func syncCurrentPageProgress() {
        guard let snapshot = layoutSnapshot, !snapshot.pages.isEmpty else { return }
        let safeIdx = min(max(0, currentPageIndex), snapshot.pages.count - 1)
        let page = snapshot.pages[safeIdx]
        anchorCharOffset = page.charRange.location
        let totalChars = max(1, snapshot.textStorage.length)
        let prog = min(1.0, max(0.0, Double(page.charRange.location) / Double(totalChars)))
        onLocationChanged(currentUnitIndex, prog, safeIdx + 1, snapshot.pages.count)
    }

    private func rebuildPaginationIfNeeded(
        viewSize: CGSize,
        safeTop: CGFloat,
        safeBottom: CGFloat,
        isTwoColumns: Bool
    ) {
        guard loadedUnitIndex == currentUnitIndex else { return }
        let sig = currentSignature(viewSize: viewSize, isTwoCols: isTwoColumns)
        if sig == lastLayoutSignature, layoutSnapshot != nil { return }
        lastLayoutSignature = sig

        let blocks = processedBlocks()
        guard !blocks.isEmpty else {
            layoutSnapshot = nil
            return
        }

        let horizontalPad = CGFloat(preferences.marginHorizontalPt * 2)
        let interColGap: CGFloat = isTwoColumns ? 29.0 : 0.0
        let colWidth = max(120, floor((viewSize.width - horizontalPad - interColGap) / (isTwoColumns ? 2.0 : 1.0)))
        let topPad = max(CGFloat(preferences.marginVerticalPt), safeTop + 6)
        let bottomPad = max(CGFloat(preferences.marginVerticalPt), safeBottom + 24)
        let colHeight = max(180, floor(viewSize.height - topPad - bottomPad))
        let containerSize = CGSize(width: colWidth, height: colHeight)

        let unitHighlights = highlights.filter { $0.unitIndex == currentUnitIndex }
        let attrText = buildChapterAttributedString(
            blocks: blocks,
            columnSize: containerSize,
            unitHighlights: unitHighlights
        )

        let textStorage = NSTextStorage(attributedString: attrText)
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = false
        textStorage.addLayoutManager(layoutManager)

        var pages: [PaginatedPage] = []
        let totalGlyphs = layoutManager.numberOfGlyphs
        var guardIterations = 0

        if totalGlyphs == 0 {
            let tc = NSTextContainer(size: containerSize)
            tc.lineFragmentPadding = 0
            layoutManager.addTextContainer(tc)
            pages.append(PaginatedPage(glyphRange: NSRange(location: 0, length: 0), charRange: NSRange(location: 0, length: 0)))
        } else {
            while guardIterations < 2000 {
                guardIterations += 1
                let tc = NSTextContainer(size: containerSize)
                tc.lineFragmentPadding = 0
                layoutManager.addTextContainer(tc)
                layoutManager.ensureLayout(for: tc)

                let glyphRange = layoutManager.glyphRange(for: tc)
                if glyphRange.length == 0 {
                    // Advance past stuck glyph or oversized attachment if needed
                    break
                }
                let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
                pages.append(PaginatedPage(glyphRange: glyphRange, charRange: charRange))
                if NSMaxRange(glyphRange) >= totalGlyphs {
                    break
                }
            }
        }

        if pages.isEmpty {
            pages.append(PaginatedPage(glyphRange: NSRange(location: 0, length: 0), charRange: NSRange(location: 0, length: 0)))
        }

        layoutSnapshot = PaginatedTextSnapshot(textStorage: textStorage, layoutManager: layoutManager, pages: pages)

        // Restore page index containing anchorCharOffset
        let targetChar = min(max(0, anchorCharOffset), max(0, textStorage.length - 1))
        let matchedIdx = pages.firstIndex(where: { NSLocationInRange(targetChar, $0.charRange) })
            ?? (targetChar > 0 ? pages.count - 1 : 0)
        currentPageIndex = matchedIdx
        let prog = Double(pages[matchedIdx].charRange.location) / Double(max(1, textStorage.length))
        onLocationChanged(currentUnitIndex, prog, matchedIdx + 1, pages.count)
    }

    private func processedBlocks() -> [ChapterBlock] {
        var blocks = TextReplacer.applyToBlocks(chapterBlocks, rules: replacements)
        if preferences.autoJoinBrokenLines {
            blocks = blocks.map { b in
                switch b {
                case .paragraph(let text, let spans, let q, let l, let s, let e):
                    let joined = LineJoiner.unwrapHardNewlines(text)
                    return .paragraph(text: joined, spans: spans, isQuote: q, isListItem: l, startChar: s, endChar: e)
                default:
                    return b
                }
            }
        }
        return blocks
    }

    private func buildChapterAttributedString(
        blocks: [ChapterBlock],
        columnSize: CGSize,
        unitHighlights: [Highlight]
    ) -> NSAttributedString {
        let full = NSMutableAttributedString()
        let baseSize = CGFloat(preferences.fontSizePt)
        let paraSpace = CGFloat(preferences.paragraphSpacingPt)
        let lineMult = CGFloat(preferences.lineHeight)

        let bodyFont = makeUIFont(size: baseSize, isBold: preferences.boldWeightBoost >= 2, isMedium: preferences.boldWeightBoost == 1, isItalic: false)
        let boldFont = makeUIFont(size: baseSize, isBold: true, isMedium: false, isItalic: false)
        let italicFont = makeUIFont(size: baseSize, isBold: false, isMedium: false, isItalic: true)
        let boldItalicFont = makeUIFont(size: baseSize, isBold: true, isMedium: false, isItalic: true)

        for (index, block) in blocks.enumerated() {
            if index > 0 {
                full.append(NSAttributedString(string: "\n"))
            }

            switch block {
            case .heading(let level, let text, _, _):
                let scale = max(1.12, 1.62 - Double(level) * 0.1)
                let hFont = makeUIFont(size: baseSize * CGFloat(scale), isBold: true, isMedium: false, isItalic: false)
                let ps = NSMutableParagraphStyle()
                ps.alignment = .left
                ps.lineHeightMultiple = 1.25
                ps.paragraphSpacingBefore = level <= 2 ? paraSpace * 0.9 : paraSpace * 0.5
                ps.paragraphSpacing = paraSpace * 0.8
                full.append(NSAttributedString(
                    string: text,
                    attributes: [
                        .font: hFont,
                        .foregroundColor: preferences.theme.uiFgColor,
                        .paragraphStyle: ps
                    ]
                ))

            case .paragraph(let text, let spans, let isQuote, let isListItem, _, _):
                let displayStr = isListItem ? "• \(text)" : text
                let offsetShift = isListItem ? 2 : 0
                let ps = NSMutableParagraphStyle()
                ps.alignment = (preferences.textAlignMode == .justify && !isListItem) ? .justified : .left
                ps.lineHeightMultiple = lineMult
                ps.paragraphSpacing = paraSpace
                if isQuote {
                    ps.firstLineHeadIndent = 16
                    ps.headIndent = 16
                    ps.tailIndent = -8
                } else if isListItem {
                    ps.firstLineHeadIndent = 8
                    ps.headIndent = 20
                }

                let pAttr = NSMutableAttributedString(
                    string: displayStr,
                    attributes: [
                        .font: isQuote ? italicFont : bodyFont,
                        .foregroundColor: isQuote ? preferences.theme.uiSecondaryFgColor : preferences.theme.uiFgColor,
                        .paragraphStyle: ps
                    ]
                )

                // Apply inline bold/italic spans accurately in UTF-16 coordinates
                let len = pAttr.length
                for sp in spans {
                    let s = sp.startUtf16 + offsetShift
                    let e = sp.endUtf16 + offsetShift
                    guard s >= 0, e <= len, e > s else { continue }
                    let r = NSRange(location: s, length: e - s)
                    let f: UIFont = (sp.type == .bold)
                        ? (isQuote ? boldItalicFont : boldFont)
                        : italicFont
                    pAttr.addAttribute(.font, value: f, range: r)
                }

                // Overlay user highlights matching any snippet inside this paragraph
                let nsDisplay = displayStr as NSString
                for hl in unitHighlights where !hl.selectedText.isEmpty {
                    let hit = nsDisplay.range(of: hl.selectedText, options: [.caseInsensitive])
                    if hit.location != NSNotFound {
                        let bg = UIColor(hex: hl.color.hex).withAlphaComponent(preferences.theme.isDark ? 0.35 : 0.72)
                        pAttr.addAttribute(.backgroundColor, value: bg, range: hit)
                    }
                }

                full.append(pAttr)

            case .image(let relativePath, let alt, _, _):
                let imgURL = bookDirURL.appendingPathComponent(relativePath)
                if let img = UIImage(contentsOfFile: imgURL.path), img.size.width > 0, img.size.height > 0 {
                    let maxW = max(100, columnSize.width - 8)
                    let maxH = max(120, columnSize.height * 0.68)
                    let ratio = min(maxW / img.size.width, maxH / img.size.height, 1.0)
                    let drawSize = CGSize(width: floor(img.size.width * ratio), height: floor(img.size.height * ratio))

                    let attachment = NSTextAttachment()
                    attachment.image = img
                    attachment.bounds = CGRect(origin: .zero, size: drawSize)

                    let ps = NSMutableParagraphStyle()
                    ps.alignment = .center
                    ps.paragraphSpacing = paraSpace
                    let imgAttr = NSMutableAttributedString(attachment: attachment)
                    imgAttr.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: imgAttr.length))
                    full.append(imgAttr)
                } else if !alt.isEmpty {
                    full.append(NSAttributedString(
                        string: "[\(alt)]",
                        attributes: [
                            .font: italicFont,
                            .foregroundColor: preferences.theme.uiSecondaryFgColor
                        ]
                    ))
                }

            case .divider:
                let ps = NSMutableParagraphStyle()
                ps.alignment = .center
                ps.paragraphSpacing = paraSpace
                full.append(NSAttributedString(
                    string: "— ✦ —",
                    attributes: [
                        .font: bodyFont,
                        .foregroundColor: preferences.theme.uiSecondaryFgColor,
                        .paragraphStyle: ps
                    ]
                ))
            }
        }
        return full
    }

    private func buildSwiftUIAttributedString(text: String, spans: [TextSpan], offsetPrefix: Int) -> AttributedString {
        var attr = AttributedString(text)
        let ns = text as NSString
        for sp in spans {
            let start = sp.startUtf16 + offsetPrefix
            let end = sp.endUtf16 + offsetPrefix
            guard start >= 0, end <= ns.length, end > start else { continue }
            if let strRange = Range(NSRange(location: start, length: end - start), in: text),
               let lower = AttributedString.Index(strRange.lowerBound, within: attr),
               let upper = AttributedString.Index(strRange.upperBound, within: attr) {
                switch sp.type {
                case .bold:
                    attr[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
                case .italic:
                    attr[lower..<upper].inlinePresentationIntent = .emphasized
                }
            }
        }
        return attr
    }

    private func makeUIFont(size: CGFloat, isBold: Bool, isMedium: Bool, isItalic: Bool) -> UIFont {
        let weight: UIFont.Weight = isBold ? .bold : (isMedium ? .semibold : .regular)
        let base: UIFont
        switch preferences.fontFamily {
        case .serif:
            if let serif = UIFont(name: "Georgia", size: size) {
                base = serif
            } else {
                let sys = UIFont.systemFont(ofSize: size, weight: weight)
                if let desc = sys.fontDescriptor.withDesign(.serif) {
                    base = UIFont(descriptor: desc, size: size)
                } else {
                    base = sys
                }
            }
        case .sans:
            base = UIFont.systemFont(ofSize: size, weight: weight)
        case .mono:
            base = UIFont.monospacedSystemFont(ofSize: size * 0.94, weight: weight)
        }

        var traits: UIFontDescriptor.SymbolicTraits = []
        if isBold { traits.insert(.traitBold) }
        if isItalic { traits.insert(.traitItalic) }
        if !traits.isEmpty, let combined = base.fontDescriptor.withSymbolicTraits(traits) {
            return UIFont(descriptor: combined, size: size)
        }
        return base
    }

    private var swiftFontDesign: Font.Design {
        switch preferences.fontFamily {
        case .serif: return .serif
        case .sans: return .default
        case .mono: return .monospaced
        }
    }

    private var boldSwiftWeight: Font.Weight {
        switch preferences.boldWeightBoost {
        case 1: return .medium
        case 2: return .semibold
        default: return .regular
        }
    }

    private func currentSignature(viewSize: CGSize, isTwoCols: Bool) -> LayoutSignature {
        var repHash = Hasher()
        for r in replacements where r.enabled {
            repHash.combine(r.id)
            repHash.combine(r.sourcePattern)
            repHash.combine(r.replacementText)
        }
        var hlHash = Hasher()
        for h in highlights where h.unitIndex == currentUnitIndex {
            hlHash.combine(h.id)
            hlHash.combine(h.color.rawValue)
            hlHash.combine(h.selectedText)
        }
        return LayoutSignature(
            unitIndex: currentUnitIndex,
            loadedUnitIndex: loadedUnitIndex,
            chapterBlocksVersion: chapterBlocksVersion,
            width: Int(viewSize.width),
            height: Int(viewSize.height),
            isTwoColumns: isTwoCols,
            theme: preferences.theme,
            fontSizePt: preferences.fontSizePt,
            lineHeight: preferences.lineHeight,
            fontFamily: preferences.fontFamily,
            boldWeightBoost: preferences.boldWeightBoost,
            marginH: preferences.marginHorizontalPt,
            marginV: preferences.marginVerticalPt,
            paragraphSpacing: preferences.paragraphSpacingPt,
            textAlign: preferences.textAlignMode,
            autoJoin: preferences.autoJoinBrokenLines,
            replacementsHash: repHash.finalize(),
            highlightsHash: hlHash.finalize()
        )
    }
}

// MARK: - TextKit Single-Column Native Renderer

private struct PaginatedPage {
    let glyphRange: NSRange
    let charRange: NSRange
}

private final class PaginatedTextSnapshot {
    let textStorage: NSTextStorage
    let layoutManager: NSLayoutManager
    let pages: [PaginatedPage]

    init(textStorage: NSTextStorage, layoutManager: NSLayoutManager, pages: [PaginatedPage]) {
        self.textStorage = textStorage
        self.layoutManager = layoutManager
        self.pages = pages
    }
}

private enum TapZone {
    case left
    case center
    case right
}

private struct TextKitPageColumnView: UIViewRepresentable {
    let layoutManager: NSLayoutManager
    let glyphRange: NSRange
    let charRange: NSRange
    let totalChapterChars: Int
    let textContainerOrigin: CGPoint
    let theme: OLEDReaderTheme
    let hapticsEnabled: Bool
    let onTapZone: (TapZone) -> Void
    let onLongPressParagraph: (_ text: String, _ progressInUnit: Double) -> Void

    func makeUIView(context: Context) -> ColumnCanvasUIView {
        let view = ColumnCanvasUIView()
        view.backgroundColor = .clear
        view.contentMode = .redraw
        view.coordinator = context.coordinator
        view.setupGestures()
        return view
    }

    func updateUIView(_ uiView: ColumnCanvasUIView, context: Context) {
        context.coordinator.parent = self
        uiView.layoutManager = layoutManager
        uiView.glyphRange = glyphRange
        uiView.charRange = charRange
        uiView.setNeedsDisplay()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject {
        var parent: TextKitPageColumnView

        init(parent: TextKitPageColumnView) {
            self.parent = parent
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view, view.bounds.width > 0 else { return }
            let x = recognizer.location(in: view).x / view.bounds.width
            if x < 0.28 {
                parent.onTapZone(.left)
            } else if x > 0.72 {
                parent.onTapZone(.right)
            } else {
                parent.onTapZone(.center)
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began,
                  let view = recognizer.view,
                  let storage = parent.layoutManager.textStorage,
                  parent.charRange.length > 0 else { return }

            let loc = recognizer.location(in: view)
            guard let container = parent.layoutManager.textContainer(forGlyphAt: parent.glyphRange.location, effectiveRange: nil) else {
                return
            }

            let glyphIndex = parent.layoutManager.glyphIndex(for: loc, in: container)
            let charIdx = parent.layoutManager.characterIndexForGlyph(at: glyphIndex)
            let fullString = storage.string as NSString
            guard charIdx < fullString.length else { return }

            let paraRange = fullString.paragraphRange(for: NSRange(location: charIdx, length: 0))
            let extracted = fullString.substring(with: paraRange).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !extracted.isEmpty else { return }

            HapticTrigger.light(enabled: parent.hapticsEnabled)
            let prog = Double(paraRange.location) / Double(max(1, parent.totalChapterChars))
            parent.onLongPressParagraph(extracted, min(1.0, max(0.0, prog)))
        }
    }
}

private final class ColumnCanvasUIView: UIView {
    weak var coordinator: TextKitPageColumnView.Coordinator?
    var layoutManager: NSLayoutManager?
    var glyphRange = NSRange(location: 0, length: 0)
    var charRange = NSRange(location: 0, length: 0)

    func setupGestures() {
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(TextKitPageColumnView.Coordinator.handleTap(_:)))
        let longPress = UILongPressGestureRecognizer(target: coordinator, action: #selector(TextKitPageColumnView.Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.42
        addGestureRecognizer(tap)
        addGestureRecognizer(longPress)
    }

    override func draw(_ rect: CGRect) {
        guard let lm = layoutManager, glyphRange.length > 0 else { return }
        lm.drawBackground(forGlyphRange: glyphRange, at: .zero)
        lm.drawGlyphs(forGlyphRange: glyphRange, at: .zero)
    }
}
