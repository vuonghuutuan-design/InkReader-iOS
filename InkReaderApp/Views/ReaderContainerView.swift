import InkReaderCore
import SwiftUI
import UIKit

struct ReaderContainerView: View {
    let bookId: String
    @ObservedObject var repository: IosBookRepository
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var parsedBook: ParsedBook?
    @State private var isLoadingBook = true
    @State private var loadErrorMessage: String?

    @State private var activeUnitIndex: Int = 0
    @State private var activeProgressInUnit: Double = 0
    @State private var pageInChapter: Int = 1
    @State private var totalPagesInChapter: Int = 1

    @State private var showChrome = false
    @State private var showSettingsSheet = false
    @State private var showNavigationSheet = false
    @State private var showSearchSheet = false

    @State private var pendingHighlightText: String?
    @State private var pendingHighlightProgress: Double = 0
    @State private var highlightNoteDraft = ""
    @State private var highlightColorDraft: HighlightColor = .yellow

    @State private var isReDownloading = false
    @State private var reDownloadProgress: Double?
    @State private var reDownloadError: String?

    @State private var sessionStartTime = Date()
    @State private var rulerYNormalized: CGFloat = 0.45

    private var book: Book? {
        repository.books.first(where: { $0.id == bookId })
    }

    private var theme: OLEDReaderTheme {
        repository.preferences.theme
    }

    var body: some View {
        ZStack {
            theme.bgColor.ignoresSafeArea()

            if let book {
                if !book.isDownloadedLocal {
                    offloadedBookPrompt(book)
                } else if isLoadingBook {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                            .tint(theme.fgColor)
                        Text("Đang mở sách…")
                            .font(.subheadline)
                            .foregroundStyle(theme.secondaryFgColor)
                    }
                } else if let err = loadErrorMessage {
                    errorPlaceholder(err)
                } else if book.format == .pdf {
                    PdfReaderView(
                        pdfURL: repository.bookFileURL(for: book),
                        currentPageIndex: activeUnitIndex,
                        preferences: repository.preferences,
                        onPageChanged: { pageIdx, total in
                            activeUnitIndex = pageIdx
                            totalPagesInChapter = max(1, total)
                            pageInChapter = pageIdx + 1
                            let overall = total > 1 ? Double(pageIdx) / Double(total - 1) : 1.0
                            repository.updateProgress(bookId: book.id, unitIndex: pageIdx, progressInUnit: 0, overallProgress: overall)
                        },
                        onToggleChrome: {
                            withAnimation(.easeInOut(duration: 0.18)) { showChrome.toggle() }
                        }
                    )
                } else if let parsed = parsedBook {
                    ReflowableReaderView(
                        bookDirURL: repository.extractedDirectoryURL(for: book),
                        chapters: parsed.chapters,
                        currentUnitIndex: activeUnitIndex,
                        initialProgressInUnit: activeProgressInUnit,
                        preferences: repository.preferences,
                        replacements: repository.replacements,
                        highlights: repository.highlights(for: book.id),
                        onLocationChanged: { unitIdx, progInUnit, pageIdx, pageTotal in
                            activeUnitIndex = unitIdx
                            activeProgressInUnit = progInUnit
                            pageInChapter = pageIdx
                            totalPagesInChapter = pageTotal
                            let unitCount = max(1, parsed.chapters.count)
                            let overall = min(1.0, (Double(unitIdx) + progInUnit) / Double(unitCount))
                            repository.updateProgress(
                                bookId: book.id,
                                unitIndex: unitIdx,
                                progressInUnit: progInUnit,
                                overallProgress: overall
                            )
                        },
                        onToggleChrome: {
                            withAnimation(.easeInOut(duration: 0.18)) { showChrome.toggle() }
                        },
                        onRequestHighlight: { selectedText, prog in
                            pendingHighlightText = selectedText
                            pendingHighlightProgress = prog
                            highlightNoteDraft = ""
                            highlightColorDraft = .yellow
                        }
                    )
                }

                // Reading Ruler Overlay
                if repository.preferences.readingRulerEnabled && book.isDownloadedLocal && !isLoadingBook {
                    readingRulerOverlay
                }

                // Subtle OLED Dimmer Overlay (effective down to sub-1-nit comfort)
                if repository.preferences.dimmerAlpha > 0.01 {
                    Color.black
                        .opacity(repository.preferences.dimmerAlpha)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                // Minimal persistent status bar
                if (repository.preferences.showFooterStatus || showChrome) && !isLoadingBook {
                    VStack {
                        Spacer()
                        minimalFooterBar(book: book)
                    }
                    .allowsHitTesting(false)
                }

                // Dynamic Island & thumb-ergonomic Reader Chrome
                if showChrome {
                    readerChromeOverlay(book: book)
                        .transition(.opacity)
                }
            } else {
                errorPlaceholder("Không tìm thấy dữ liệu sách.")
            }
        }
        .statusBarHidden(!showChrome)
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(theme.preferredColorScheme)
        .task(id: bookId) {
            await loadBookInitially()
        }
        .onAppear {
            sessionStartTime = Date()
            applyOrientationPreference()
        }
        .onDisappear {
            flushReadingTime()
            restoreAutoOrientation()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || phase == .inactive {
                flushReadingTime()
            } else if phase == .active {
                sessionStartTime = Date()
            }
        }
        .onChange(of: repository.preferences.orientationLock) { _, _ in
            applyOrientationPreference()
        }
        .sheet(isPresented: $showSettingsSheet) {
            ReaderSettingsSheet(
                bookFormat: book?.format ?? .epub,
                preferences: $repository.preferences
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showNavigationSheet) {
            if let book {
                ReaderNavigationSheet(
                    book: book,
                    toc: parsedBook?.toc ?? [],
                    bookmarks: repository.bookmarks(for: book.id),
                    highlights: repository.highlights(for: book.id),
                    onJumpTo: { unitIdx, prog in
                        activeUnitIndex = unitIdx
                        activeProgressInUnit = prog
                        showNavigationSheet = false
                    },
                    onDeleteBookmark: { id in repository.deleteBookmark(id: id) },
                    onUpdateHighlight: { id, note, col in repository.updateHighlight(id: id, note: note, color: col) },
                    onDeleteHighlight: { id in repository.deleteHighlight(id: id) }
                )
            }
        }
        .sheet(isPresented: $showSearchSheet) {
            if let book, let parsed = parsedBook {
                ReaderSearchSheet(
                    bookDir: repository.extractedDirectoryURL(for: book),
                    chapters: parsed.chapters,
                    onJumpToResult: { hit in
                        activeUnitIndex = hit.unitIndex
                        activeProgressInUnit = hit.progressInUnit
                        showSearchSheet = false
                    }
                )
            }
        }
        .sheet(item: Binding(
            get: { pendingHighlightText.map { PendingHighlightDraft(text: $0) } },
            set: { if $0 == nil { pendingHighlightText = nil } }
        )) { draft in
            HighlightEditorSheet(
                selectedText: draft.text,
                note: $highlightNoteDraft,
                color: $highlightColorDraft,
                onSave: {
                    if let book {
                        repository.addHighlight(
                            bookId: book.id,
                            unitIndex: activeUnitIndex,
                            progressInUnit: pendingHighlightProgress,
                            selectedText: draft.text,
                            note: highlightNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines),
                            color: highlightColorDraft
                        )
                        HapticTrigger.success(enabled: repository.preferences.hapticsEnabled)
                    }
                    pendingHighlightText = nil
                }
            )
            .presentationDetents([.medium])
        }
    }

    // MARK: - Overlays & Bars

    private func readerChromeOverlay(book: Book) -> some View {
        VStack {
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(theme.surfaceColor.opacity(0.92), in: Circle())
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(currentUnitSubtitle(book: book))
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryFgColor)
                        .lineLimit(1)
                }

                Spacer()

                if book.format != .pdf {
                    Button { showSearchSheet = true } label: {
                        Image(systemName: "magnifyingglass")
                            .frame(width: 36, height: 36)
                            .background(theme.surfaceColor.opacity(0.92), in: Circle())
                    }
                }

                Button { addCurrentBookmark(book: book) } label: {
                    Image(systemName: "bookmark.fill")
                        .frame(width: 36, height: 36)
                        .background(theme.surfaceColor.opacity(0.92), in: Circle())
                }

                Button { showNavigationSheet = true } label: {
                    Image(systemName: "list.bullet")
                        .frame(width: 36, height: 36)
                        .background(theme.surfaceColor.opacity(0.92), in: Circle())
                }

                Button { showSettingsSheet = true } label: {
                    Image(systemName: "textformat.size")
                        .frame(width: 36, height: 36)
                        .background(theme.surfaceColor.opacity(0.92), in: Circle())
                }
            }
            .foregroundStyle(theme.fgColor)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)

            Spacer()

            VStack(spacing: 10) {
                HStack {
                    Button {
                        if activeUnitIndex > 0 {
                            activeUnitIndex -= 1
                            activeProgressInUnit = 0
                        }
                    } label: {
                        Image(systemName: "backward.frame.fill")
                    }
                    .disabled(activeUnitIndex <= 0)

                    Slider(
                        value: Binding(
                            get: { Double(activeUnitIndex) },
                            set: { newVal in
                                let idx = Int(newVal.rounded())
                                if idx != activeUnitIndex {
                                    activeUnitIndex = idx
                                    activeProgressInUnit = 0
                                }
                            }
                        ),
                        in: 0...Double(max(1, book.totalUnits - 1)),
                        step: 1
                    )
                    .tint(theme.accentTintColor)

                    Button {
                        if activeUnitIndex + 1 < book.totalUnits {
                            activeUnitIndex += 1
                            activeProgressInUnit = 0
                        }
                    } label: {
                        Image(systemName: "forward.frame.fill")
                    }
                    .disabled(activeUnitIndex + 1 >= book.totalUnits)
                }

                HStack {
                    Text(book.format == .pdf
                         ? "Trang \(activeUnitIndex + 1) / \(max(1, book.totalUnits))"
                         : "Chương \(activeUnitIndex + 1) / \(max(1, book.totalUnits)) · Tr. \(pageInChapter)/\(totalPagesInChapter)")
                    Spacer()
                    Text("\(Int((book.overallProgress * 100).rounded()))%")
                }
                .font(.caption)
                .foregroundStyle(theme.secondaryFgColor)
            }
            .foregroundStyle(theme.fgColor)
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .background(.ultraThinMaterial)
        }
    }

    private func minimalFooterBar(book: Book) -> some View {
        HStack {
            Text(currentUnitSubtitle(book: book))
                .lineLimit(1)
            Spacer()
            if book.format == .pdf {
                Text("\(activeUnitIndex + 1)/\(max(1, book.totalUnits))")
            } else {
                Text("Ch.\(activeUnitIndex + 1) · \(pageInChapter)/\(totalPagesInChapter) · \(Int((book.overallProgress * 100).rounded()))%")
            }
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(theme.secondaryFgColor.opacity(0.85))
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
    }

    private var readingRulerOverlay: some View {
        GeometryReader { geo in
            let yPos = max(60, min(geo.size.height - 60, geo.size.height * rulerYNormalized))
            Rectangle()
                .fill(theme.accentTintColor.opacity(theme.isDark ? 0.14 : 0.12))
                .frame(height: 54)
                .overlay(alignment: .trailing) {
                    Image(systemName: "line.3.horizontal")
                        .font(.caption2)
                        .foregroundStyle(theme.accentTintColor)
                        .padding(.trailing, 8)
                }
                .position(x: geo.size.width / 2, y: yPos)
                .gesture(
                    DragGesture()
                        .onChanged { val in
                            rulerYNormalized = max(0.08, min(0.9, val.location.y / max(1, geo.size.height)))
                        }
                )
        }
    }

    private func offloadedBookPrompt(_ book: Book) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "icloud.and.arrow.down")
                .font(.system(size: 50))
                .foregroundStyle(theme.accentTintColor)

            Text(book.title)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(theme.fgColor)

            Text("Tệp sách đã được giải phóng để tiết kiệm dung lượng iPhone. Tiến độ (\(Int((book.overallProgress * 100).rounded()))%) và ghi chú vẫn được giữ nguyên.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(theme.secondaryFgColor)
                .padding(.horizontal, 28)

            if isReDownloading {
                VStack(spacing: 8) {
                    if let p = reDownloadProgress {
                        ProgressView(value: p)
                            .frame(width: 220)
                    } else {
                        ProgressView()
                    }
                    Text("Đang tải từ Google Drive…")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryFgColor)
                }
            } else {
                Button {
                    reDownloadBook(book)
                } label: {
                    Label("Tải lại sách từ Drive (\(formatByteSize(book.fileSizeBytes)))", systemImage: "arrow.down.circle.fill")
                        .font(.headline)
                }
                .buttonStyle(.borderedProminent)
            }

            if let err = reDownloadError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Button("Quay lại Thư viện") {
                dismiss()
            }
            .buttonStyle(.bordered)
        }
    }

    private func errorPlaceholder(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.orange)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(theme.fgColor)
                .padding(.horizontal, 24)
            Button("Đóng") { dismiss() }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Helpers

    private func currentUnitSubtitle(book: Book) -> String {
        if book.format == .pdf {
            return "Trang \(activeUnitIndex + 1) / \(max(1, book.totalUnits))"
        }
        if let ch = parsedBook?.chapters[safe: activeUnitIndex] {
            return ch.title
        }
        return "Chương \(activeUnitIndex + 1)"
    }

    private func loadBookInitially() async {
        guard let book else {
            isLoadingBook = false
            return
        }
        activeUnitIndex = min(max(0, book.currentUnitIndex), max(0, book.totalUnits - 1))
        activeProgressInUnit = book.progressInUnit

        guard book.isDownloadedLocal else {
            isLoadingBook = false
            return
        }

        isLoadingBook = true
        loadErrorMessage = nil
        if let parsed = await repository.loadParsedBook(for: book) {
            parsedBook = parsed
            activeUnitIndex = min(max(0, book.currentUnitIndex), max(0, parsed.totalUnits - 1))
        } else if book.format != .pdf {
            loadErrorMessage = "Không đọc được cấu trúc tệp sách."
        }
        isLoadingBook = false
    }

    private func reDownloadBook(_ book: Book) {
        isReDownloading = true
        reDownloadProgress = nil
        reDownloadError = nil
        Task {
            do {
                _ = try await repository.reDownloadDriveBook(book.id) { got, total in
                    Task { @MainActor in
                        if total > 0 { reDownloadProgress = Double(got) / Double(total) }
                    }
                }
                isReDownloading = false
                await loadBookInitially()
            } catch {
                reDownloadError = error.localizedDescription
                isReDownloading = false
            }
        }
    }

    private func addCurrentBookmark(book: Book) {
        let label: String
        if book.format == .pdf {
            label = "Trang \(activeUnitIndex + 1)"
        } else {
            let chTitle = parsedBook?.chapters[safe: activeUnitIndex]?.title ?? "Chương \(activeUnitIndex + 1)"
            label = "\(chTitle) · Tr. \(pageInChapter)"
        }
        repository.addBookmark(
            bookId: book.id,
            unitIndex: activeUnitIndex,
            progressInUnit: activeProgressInUnit,
            label: label
        )
        HapticTrigger.success(enabled: repository.preferences.hapticsEnabled)
    }

    private func flushReadingTime() {
        let elapsedMs = Int64(Date().timeIntervalSince(sessionStartTime) * 1000)
        sessionStartTime = Date()
        if elapsedMs >= 2000 && elapsedMs < 3_600_000 {
            repository.addReadingTime(bookId: bookId, deltaMs: elapsedMs)
        }
    }

    private func applyOrientationPreference() {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        let mask: UIInterfaceOrientationMask
        switch repository.preferences.orientationLock {
        case .auto: mask = .allButUpsideDown
        case .portrait: mask = .portrait
        case .landscape: mask = .landscape
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }

    private func restoreAutoOrientation() {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .allButUpsideDown)) { _ in }
    }
}

private struct PendingHighlightDraft: Identifiable {
    let id = UUID()
    let text: String
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Sub-Sheets (TOC/Bookmarks/Highlights, Highlight Note Editor, Search)

private struct ReaderNavigationSheet: View {
    let book: Book
    let toc: [TocItem]
    let bookmarks: [Bookmark]
    let highlights: [Highlight]
    let onJumpTo: (_ unitIndex: Int, _ progressInUnit: Double) -> Void
    let onDeleteBookmark: (String) -> Void
    let onUpdateHighlight: (_ id: String, _ note: String, _ color: HighlightColor) -> Void
    let onDeleteHighlight: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = 0
    @State private var editingHighlight: Highlight?
    @State private var editNote = ""
    @State private var editColor: HighlightColor = .yellow

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Mục", selection: $selectedTab) {
                    Text("Mục lục (\(toc.count))").tag(0)
                    Text("Đánh dấu (\(bookmarks.count))").tag(1)
                    Text("Ghi chú (\(highlights.count))").tag(2)
                }
                .pickerStyle(.segmented)
                .padding()

                if selectedTab == 0 {
                    List(toc) { item in
                        Button {
                            onJumpTo(item.unitIndex, 0.0)
                        } label: {
                            HStack {
                                Text(item.title)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(book.format == .pdf ? "Tr.\(item.unitIndex + 1)" : "#\(item.unitIndex + 1)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .overlay {
                        if toc.isEmpty {
                            ContentUnavailableView("Chưa có mục lục", systemImage: "list.bullet")
                        }
                    }
                } else if selectedTab == 1 {
                    List {
                        ForEach(bookmarks) { bm in
                            Button {
                                onJumpTo(bm.unitIndex, bm.progressInUnit)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(bm.label)
                                        .foregroundStyle(.primary)
                                    Text("\(Int((bm.progressInUnit * 100).rounded()))%")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets { onDeleteBookmark(bookmarks[idx].id) }
                        }
                    }
                    .overlay {
                        if bookmarks.isEmpty {
                            ContentUnavailableView("Chưa có dấu trang", systemImage: "bookmark")
                        }
                    }
                } else {
                    List {
                        ForEach(highlights) { hl in
                            Button {
                                onJumpTo(hl.unitIndex, hl.progressInUnit)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        Circle()
                                            .fill(Color(hex: hl.color.hex))
                                            .frame(width: 12, height: 12)
                                        Text(hl.selectedText)
                                            .lineLimit(3)
                                            .foregroundStyle(.primary)
                                    }
                                    if !hl.note.isEmpty {
                                        Text("Ghi chú: \(hl.note)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    onDeleteHighlight(hl.id)
                                } label: {
                                    Label("Xóa", systemImage: "trash")
                                }
                                Button {
                                    editingHighlight = hl
                                    editNote = hl.note
                                    editColor = hl.color
                                } label: {
                                    Label("Sửa", systemImage: "pencil")
                                }
                                .tint(.blue)
                            }
                        }
                    }
                    .overlay {
                        if highlights.isEmpty {
                            ContentUnavailableView("Nhấn giữ đoạn văn bản khi đọc để đánh dấu & ghi chú", systemImage: "highlighter")
                        }
                    }
                }
            }
            .navigationTitle("Điều hướng sách")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
            .sheet(item: $editingHighlight) { hl in
                HighlightEditorSheet(
                    selectedText: hl.selectedText,
                    note: $editNote,
                    color: $editColor,
                    onSave: {
                        onUpdateHighlight(hl.id, editNote.trimmingCharacters(in: .whitespacesAndNewlines), editColor)
                        editingHighlight = nil
                    }
                )
                .presentationDetents([.medium])
            }
        }
    }
}

private struct HighlightEditorSheet: View {
    let selectedText: String
    @Binding var note: String
    @Binding var color: HighlightColor
    let onSave: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Đoạn đã chọn") {
                    Text(selectedText)
                        .font(.subheadline)
                        .lineLimit(4)
                        .padding(6)
                        .background(Color(hex: color.hex).opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                }

                Section("Màu đánh dấu") {
                    HStack(spacing: 16) {
                        ForEach(HighlightColor.allCases, id: \.self) { c in
                            Button {
                                color = c
                            } label: {
                                Circle()
                                    .fill(Color(hex: c.hex))
                                    .frame(width: 34, height: 34)
                                    .overlay(
                                        Circle()
                                            .stroke(color == c ? Color.primary : Color.secondary.opacity(0.3), lineWidth: color == c ? 2.5 : 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section("Ghi chú cá nhân") {
                    TextField("Nhập ghi chú của bạn…", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                }
            }
            .navigationTitle("Đánh dấu & Ghi chú")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Lưu") { onSave() }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}

private struct ReaderSearchSheet: View {
    let bookDir: URL
    let chapters: [ReflowableChapter]
    let onJumpToResult: (SearchResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [SearchResult] = []
    @State private var isSearching = false

    var body: some View {
        NavigationStack {
            List(results) { hit in
                Button {
                    onJumpToResult(hit)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hit.chapterTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(hit.snippet)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(3)
                    }
                }
            }
            .searchable(text: $query, prompt: "Tìm từ khóa trong toàn bộ sách…")
            .onSubmit(of: .search) {
                runSearch()
            }
            .onChange(of: query) { _, val in
                if val.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                    runSearch()
                } else if val.isEmpty {
                    results = []
                }
            }
            .overlay {
                if isSearching {
                    ProgressView("Đang tìm…")
                } else if results.isEmpty && !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if query.isEmpty {
                    ContentUnavailableView("Nhập ít nhất 2 ký tự để tìm trong sách", systemImage: "magnifyingglass")
                }
            }
            .navigationTitle("Tìm trong sách")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
    }

    private func runSearch() {
        let q = query
        isSearching = true
        Task.detached(priority: .userInitiated) {
            let hits = BookTextSearcher.searchChapters(bookDir: bookDir, chapters: chapters, query: q)
            await MainActor.run {
                if self.query == q {
                    self.results = hits
                    self.isSearching = false
                }
            }
        }
    }
}
