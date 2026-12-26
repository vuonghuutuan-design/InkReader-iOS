import InkReaderCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LibraryView: View {
    @ObservedObject var repository: IosBookRepository
    @Binding var openedBookId: String?

    @State private var searchText = ""
    @State private var activeFilter: LibraryFilter = .all
    @State private var selectedShelfId: String?
    @State private var sortOption: LibrarySortOption = .recent

    @State private var showFileImporter = false
    @State private var showDriveBrowser = false
    @State private var showShelvesSheet = false
    @State private var showReplacementsSheet = false
    @State private var showTrashSheet = false
    @State private var showStatsSheet = false
    @State private var showBackupSheet = false
    @State private var editingBook: Book?

    @State private var isSelectionMode = false
    @State private var selectedBookIds: Set<String> = []

    @State private var isImportingFiles = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var lastTrashedBookId: String?

    private static let importContentTypes: [UTType] = {
        var types: [UTType] = [.epub, .pdf]
        if let azw3 = UTType(filenameExtension: "azw3") { types.append(azw3) }
        if let mobi = UTType(filenameExtension: "mobi") { types.append(mobi) }
        types.append(.data)
        return types
    }()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                topQuickActionHeader

                filterStrip

                if let statusMessage {
                    bannerBar(text: statusMessage, isError: false)
                } else if let errorMessage {
                    bannerBar(text: errorMessage, isError: true)
                }

                if isImportingFiles {
                    ProgressView("Đang nhập & phân tích sách…")
                        .padding(.vertical, 10)
                }

                List {
                    ForEach(displayedBooks) { book in
                        bookRow(book)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                handleBookTap(book)
                            }
                            .contextMenu {
                                bookContextMenu(book)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    trashBookWithUndo(book.id)
                                } label: {
                                    Label("Thùng rác", systemImage: "trash")
                                }
                                Button {
                                    repository.toggleFavorite(bookId: book.id)
                                } label: {
                                    Label(
                                        book.isFavorite ? "Bỏ thích" : "Yêu thích",
                                        systemImage: book.isFavorite ? "heart.slash" : "heart.fill"
                                    )
                                }
                                .tint(.orange)
                            }
                    }
                }
                .listStyle(.plain)
                .overlay {
                    if displayedBooks.isEmpty && !isImportingFiles {
                        emptyLibraryPlaceholder
                    }
                }

                if let undoId = lastTrashedBookId,
                   let trashed = repository.books.first(where: { $0.id == undoId && $0.deletedAtMs != nil }) {
                    undoTrashBanner(book: trashed)
                }
            }
            .searchable(text: $searchText, prompt: "Tìm tên sách hoặc tác giả…")
            .navigationTitle("InkReader")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if isSelectionMode {
                        if !selectedBookIds.isEmpty {
                            Button("Xóa (\(selectedBookIds.count))", role: .destructive) {
                                for id in selectedBookIds { repository.moveToTrash(bookId: id) }
                                selectedBookIds.removeAll()
                                isSelectionMode = false
                            }
                        }
                        Button("Xong") {
                            isSelectionMode = false
                            selectedBookIds.removeAll()
                        }
                    } else {
                        sortMenu
                        moreToolsMenu
                    }
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { openedBookId != nil },
                set: { if !$0 { openedBookId = nil } }
            )) {
                if let bookId = openedBookId {
                    ReaderContainerView(bookId: bookId, repository: repository)
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: Self.importContentTypes,
                allowsMultipleSelection: true
            ) { result in
                handleFileImporterResult(result)
            }
            .sheet(isPresented: $showDriveBrowser) {
                DriveBrowserView(repository: repository) { book in
                    openedBookId = book.id
                }
            }
            .sheet(isPresented: $showShelvesSheet) {
                ShelvesManagerSheet(
                    repository: repository,
                    selectedShelfId: selectedShelfId,
                    onSelectShelf: { selectedShelfId = $0 }
                )
            }
            .sheet(isPresented: $showReplacementsSheet) {
                TextReplacementsSheet(repository: repository)
            }
            .sheet(isPresented: $showTrashSheet) {
                TrashManagerSheet(repository: repository)
            }
            .sheet(isPresented: $showStatsSheet) {
                ReadingStatsSheet(repository: repository)
            }
            .sheet(isPresented: $showBackupSheet) {
                BackupAndStorageSheet(repository: repository)
            }
            .sheet(item: $editingBook) { book in
                EditBookSheet(book: book, repository: repository)
            }
        }
    }

    // MARK: - Top Actions & Filters

    private var topQuickActionHeader: some View {
        HStack(spacing: 10) {
            Button {
                showDriveBrowser = true
            } label: {
                Label("Google Drive", systemImage: "icloud.and.arrow.down.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
            }
            .buttonStyle(.borderedProminent)

            Button {
                showFileImporter = true
            } label: {
                Label("Mở Tệp (Files)", systemImage: "doc.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LibraryFilter.allCases, id: \.self) { filter in
                    let isSelected = (activeFilter == filter && selectedShelfId == nil)
                    Button {
                        activeFilter = filter
                        selectedShelfId = nil
                    } label: {
                        Text(filter.label)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? Color.accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                }

                ForEach(repository.shelves) { shelf in
                    let isSelected = selectedShelfId == shelf.id
                    Button {
                        selectedShelfId = isSelected ? nil : shelf.id
                    } label: {
                        Label(shelf.name, systemImage: "books.vertical")
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? Color.accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder
    private func bookRow(_ book: Book) -> some View {
        HStack(spacing: 14) {
            if isSelectionMode {
                Image(systemName: selectedBookIds.contains(book.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selectedBookIds.contains(book.id) ? Color.accentColor : .secondary)
            }

            BookCoverThumbnailView(
                coverURL: repository.coverImageURL(for: book),
                title: book.title,
                format: book.format
            )

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top) {
                    Text(book.title)
                        .font(.headline)
                        .lineLimit(2)
                    Spacer()
                    if book.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                if !book.author.isEmpty {
                    Text(book.author)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text(book.format.displayLabel)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.16), in: Capsule())

                    if book.driveFileId != nil {
                        Label(
                            book.isDownloadedLocal ? "Drive · Trên máy" : "Trên Drive",
                            systemImage: book.isDownloadedLocal ? "checkmark.icloud" : "icloud.and.arrow.down"
                        )
                        .font(.caption2)
                        .foregroundStyle(book.isDownloadedLocal ? Color.secondary : Color.blue)
                    }

                    if book.fileSizeBytes > 0 {
                        Text("· \(formatByteSize(book.fileSizeBytes))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if book.overallProgress > 0.002 || book.readingStatus == .completed {
                    VStack(alignment: .leading, spacing: 3) {
                        ProgressView(value: book.readingStatus == .completed ? 1.0 : book.overallProgress)
                            .tint(book.readingStatus == .completed ? .green : .accentColor)
                        Text(book.readingStatus == .completed
                             ? "Đã đọc xong"
                             : "\(Int((book.overallProgress * 100).rounded()))% · \(book.readingStatus.label)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func bookContextMenu(_ book: Book) -> some View {
        Button {
            openedBookId = book.id
        } label: {
            Label("Đọc ngay", systemImage: "book.pages")
        }

        Button {
            editingBook = book
        } label: {
            Label("Sửa tên / Gắn giá sách", systemImage: "pencil")
        }

        Button {
            repository.toggleFavorite(bookId: book.id)
        } label: {
            Label(book.isFavorite ? "Bỏ yêu thích" : "Yêu thích", systemImage: "heart")
        }

        Menu("Trạng thái đọc") {
            ForEach(ReadingStatus.allCases, id: \.self) { st in
                Button(st.label) {
                    repository.updateReadingStatus(bookId: book.id, status: st)
                }
            }
        }

        if book.driveFileId != nil && book.isDownloadedLocal {
            Button {
                repository.freeLocalStorageForDriveBook(book.id)
            } label: {
                Label("Giải phóng bộ nhớ (giữ trên Drive)", systemImage: "icloud")
            }
        }

        Button(role: .destructive) {
            trashBookWithUndo(book.id)
        } label: {
            Label("Chuyển vào thùng rác", systemImage: "trash")
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(LibrarySortOption.allCases, id: \.self) { opt in
                Button {
                    sortOption = opt
                } label: {
                    HStack {
                        Text(opt.label)
                        if sortOption == opt { Image(systemName: "checkmark") }
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
    }

    private var moreToolsMenu: some View {
        Menu {
            Button {
                isSelectionMode = true
            } label: {
                Label("Chọn nhiều sách", systemImage: "checkmark.circle")
            }
            Button {
                showShelvesSheet = true
            } label: {
                Label("Quản lý giá sách", systemImage: "books.vertical")
            }
            Button {
                showReplacementsSheet = true
            } label: {
                Label("Quy tắc thay thế từ", systemImage: "text.badge.checkmark")
            }
            Button {
                showBackupSheet = true
            } label: {
                Label("Sao lưu & Dung lượng", systemImage: "externaldrive")
            }
            Button {
                showStatsSheet = true
            } label: {
                Label("Thống kê đọc", systemImage: "chart.bar")
            }
            Button {
                showTrashSheet = true
            } label: {
                Label("Thùng rác (\(repository.trashedBooks.count))", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    private func bannerBar(text: String, isError: Bool) -> some View {
        HStack {
            Text(text)
                .font(.caption)
                .foregroundStyle(isError ? .red : .green)
            Spacer()
            Button {
                statusMessage = nil
                errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.08))
    }

    private func undoTrashBanner(book: Book) -> some View {
        HStack {
            Text("Đã chuyển \"\(book.title)\" vào thùng rác")
                .font(.caption)
                .lineLimit(1)
            Spacer()
            Button("Hoàn tác") {
                repository.restoreFromTrash(bookId: book.id)
                lastTrashedBookId = nil
            }
            .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var emptyLibraryPlaceholder: some View {
        ContentUnavailableView {
            Label("Thư viện chưa có sách", systemImage: "books.vertical")
        } description: {
            Text("Nhấn Google Drive để nạp trực tiếp từ Drive, hoặc Mở Tệp để thêm EPUB, PDF, AZW3 từ iPhone / iCloud.")
        } actions: {
            HStack(spacing: 12) {
                Button("Mở Google Drive") { showDriveBrowser = true }
                    .buttonStyle(.borderedProminent)
                Button("Chọn tệp") { showFileImporter = true }
                    .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Computed Books & Handlers

    private var displayedBooks: [Book] {
        var list = repository.activeBooks

        if let shelfId = selectedShelfId {
            list = list.filter { $0.shelfIds.contains(shelfId) }
        } else {
            switch activeFilter {
            case .all: break
            case .reading: list = list.filter { $0.readingStatus == .reading }
            case .wantToRead: list = list.filter { $0.readingStatus == .wantToRead }
            case .completed: list = list.filter { $0.readingStatus == .completed }
            case .favorite: list = list.filter(\.isFavorite)
            case .onDrive: list = list.filter { $0.driveFileId != nil }
            }
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            list = list.filter {
                $0.title.range(of: q, options: .caseInsensitive) != nil ||
                $0.author.range(of: q, options: .caseInsensitive) != nil
            }
        }

        switch sortOption {
        case .recent:
            list.sort {
                let lhs = $0.lastReadAtMs ?? $0.addedAtMs
                let rhs = $1.lastReadAtMs ?? $1.addedAtMs
                return lhs > rhs
            }
        case .title:
            list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .author:
            list.sort { $0.author.localizedCaseInsensitiveCompare($1.author) == .orderedAscending }
        case .progress:
            list.sort { $0.overallProgress > $1.overallProgress }
        case .size:
            list.sort { $0.fileSizeBytes > $1.fileSizeBytes }
        }
        return list
    }

    private func handleBookTap(_ book: Book) {
        if isSelectionMode {
            if selectedBookIds.contains(book.id) {
                selectedBookIds.remove(book.id)
            } else {
                selectedBookIds.insert(book.id)
            }
        } else {
            openedBookId = book.id
        }
    }

    private func trashBookWithUndo(_ bookId: String) {
        repository.moveToTrash(bookId: bookId)
        lastTrashedBookId = bookId
    }

    private func handleFileImporterResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let urls):
            guard !urls.isEmpty else { return }
            isImportingFiles = true
            errorMessage = nil
            statusMessage = nil

            Task {
                var addedCount = 0
                var lastBookId: String?
                for url in urls {
                    do {
                        let book = try await repository.importLocalFile(url: url, isSecurityScoped: true)
                        addedCount += 1
                        lastBookId = book.id
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                isImportingFiles = false
                if addedCount == 1, let lastBookId {
                    statusMessage = "Đã thêm sách mới vào thư viện."
                    openedBookId = lastBookId
                } else if addedCount > 1 {
                    statusMessage = "Đã nhập \(addedCount) cuốn sách."
                }
            }
        }
    }
}

private struct BookCoverThumbnailView: View {
    let coverURL: URL?
    let title: String
    let format: BookFormat

    var body: some View {
        Group {
            if let coverURL, let uiImg = UIImage(contentsOfFile: coverURL.path) {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: gradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    VStack(spacing: 4) {
                        Text(format.displayLabel)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                        Text(String(title.prefix(18)))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 4)
                    }
                }
            }
        }
        .frame(width: 58, height: 84)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 0.5)
        )
    }

    private var gradientColors: [Color] {
        switch format {
        case .epub: return [Color(hex: "#284B63"), Color(hex: "#3C6E71")]
        case .pdf: return [Color(hex: "#6B2D2D"), Color(hex: "#8E443D")]
        case .azw3: return [Color(hex: "#3B3355"), Color(hex: "#5D5D81")]
        }
    }
}
