import CryptoKit
import Foundation
import InkReaderCore
import PDFKit
import UIKit

enum RepositoryError: Error, LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let msg): return msg
        }
    }
}

@MainActor
final class IosBookRepository: ObservableObject {
    @Published private(set) var books: [Book] = []
    @Published private(set) var shelves: [Shelf] = []
    @Published private(set) var bookmarks: [Bookmark] = []
    @Published private(set) var highlights: [Highlight] = []
    @Published private(set) var replacements: [TextReplacement] = []
    @Published var preferences: ReadingPreferences {
        didSet { persistence.savePreferences(preferences) }
    }
    @Published var driveConfig: DriveConnectionConfig {
        didSet { persistence.saveDriveConfig(driveConfig) }
    }

    let persistence = LibraryPersistence()
    let driveService = GoogleDriveService()

    init() {
        self.books = persistence.loadBooks()
        self.shelves = persistence.loadShelves()
        self.bookmarks = persistence.loadBookmarks()
        self.highlights = persistence.loadHighlights()
        self.replacements = persistence.loadReplacements()
        self.preferences = persistence.loadPreferences()
        self.driveConfig = persistence.loadDriveConfig()
    }

    var activeBooks: [Book] {
        books.filter { $0.deletedAtMs == nil }
    }

    var trashedBooks: [Book] {
        books.filter { $0.deletedAtMs != nil }
            .sorted { ($0.deletedAtMs ?? 0) > ($1.deletedAtMs ?? 0) }
    }

    var totalStorageBytes: Int64 {
        persistence.directorySize(at: persistence.booksRootDir)
    }

    func bookDirectoryURL(for bookId: String) -> URL {
        persistence.bookDirectory(for: bookId)
    }

    func bookFileURL(for book: Book) -> URL {
        bookDirectoryURL(for: book.id).appendingPathComponent(book.localFileName)
    }

    func coverImageURL(for book: Book) -> URL? {
        guard let coverName = book.coverFileName, !coverName.isEmpty else { return nil }
        let url = bookDirectoryURL(for: book.id).appendingPathComponent(coverName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func extractedDirectoryURL(for book: Book) -> URL {
        let dirName = (book.extractedDirName?.isEmpty == false) ? book.extractedDirName! : "content"
        return bookDirectoryURL(for: book.id).appendingPathComponent(dirName, isDirectory: true)
    }

    func diskSizeBytes(for book: Book) -> Int64 {
        persistence.directorySize(at: bookDirectoryURL(for: book.id))
    }

    func parsedManifestURL(for bookId: String) -> URL {
        bookDirectoryURL(for: bookId).appendingPathComponent("manifest.json")
    }

    // MARK: - Importing & Parsing (Zero WebKit, Pure Swift + PDFKit)

    @discardableResult
    func importLocalFile(
        url: URL,
        isSecurityScoped: Bool,
        driveFileId: String? = nil,
        driveSourceUrl: String? = nil
    ) async throws -> Book {
        let scopedAccessed = isSecurityScoped ? url.startAccessingSecurityScopedResource() : false
        defer {
            if scopedAccessed { url.stopAccessingSecurityScopedResource() }
        }

        let sourceName = url.lastPathComponent
        let tempCopy = persistence.tempDownloadsDir.appendingPathComponent("imp_\(UUID().uuidString)_\(sourceName)")
        try FileManager.default.createDirectory(at: persistence.tempDownloadsDir, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: tempCopy.path) {
            try FileManager.default.removeItem(at: tempCopy)
        }
        try FileManager.default.copyItem(at: url, to: tempCopy)
        defer { try? FileManager.default.removeItem(at: tempCopy) }

        let attrs = try FileManager.default.attributesOfItem(atPath: tempCopy.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0

        let handle = try FileHandle(forReadingFrom: tempCopy)
        let head = (try? handle.read(upToCount: 128)) ?? Data()
        try? handle.close()

        guard let detectedFormat = FormatDetector.detect(fileName: sourceName, headerBytes: head) else {
            throw RepositoryError.message("Định dạng tệp chưa hỗ trợ. Hãy chọn EPUB, PDF hoặc AZW3/MOBI.")
        }

        let fingerprint = try await Task.detached(priority: .userInitiated) {
            try Self.computeSHA256Hex(fileURL: tempCopy)
        }.value

        // Reuse existing record cleanly when matching Drive File ID or exact SHA-256 fingerprint
        var targetBookId = UUID().uuidString
        var existingBookIdx: Int?

        if let driveId = driveFileId, !driveId.isEmpty,
           let idx = books.firstIndex(where: { $0.driveFileId == driveId }) {
            existingBookIdx = idx
            targetBookId = books[idx].id
        } else if let idx = books.firstIndex(where: { $0.sourceFingerprint == fingerprint && $0.deletedAtMs == nil }) {
            existingBookIdx = idx
            targetBookId = books[idx].id
            if books[idx].isDownloadedLocal && FileManager.default.fileExists(atPath: bookFileURL(for: books[idx]).path) {
                if let driveFileId, !driveFileId.isEmpty, books[idx].driveFileId == nil {
                    books[idx].driveFileId = driveFileId
                    books[idx].driveSourceUrl = driveSourceUrl
                    persistence.saveBooks(books)
                }
                return books[idx]
            }
        }

        let fallbackTitle = (sourceName as NSString).deletingPathExtension
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let ext = detectedFormat.rawValue
        let localFileName = "book.\(ext)"
        let bookDir = bookDirectoryURL(for: targetBookId)
        try FileManager.default.createDirectory(at: bookDir, withIntermediateDirectories: true)

        let destBookURL = bookDir.appendingPathComponent(localFileName)
        if FileManager.default.fileExists(atPath: destBookURL.path) {
            try FileManager.default.removeItem(at: destBookURL)
        }
        try FileManager.default.moveItem(at: tempCopy, to: destBookURL)

        let extractedDir = bookDir.appendingPathComponent("content", isDirectory: true)
        if FileManager.default.fileExists(atPath: extractedDir.path) {
            try? FileManager.default.removeItem(at: extractedDir)
        }

        let parsed: ParsedBook = try await Task.detached(priority: .userInitiated) {
            switch detectedFormat {
            case .epub:
                let p = try EpubParser().parse(
                    bookURL: destBookURL,
                    outputDir: extractedDir,
                    fallbackTitle: fallbackTitle.isEmpty ? "Sách EPUB" : fallbackTitle
                )
                return p
            case .azw3:
                let p = try Azw3Parser().parse(
                    bookURL: destBookURL,
                    outputDir: extractedDir,
                    fallbackTitle: fallbackTitle.isEmpty ? "Sách AZW3" : fallbackTitle
                )
                return p
            case .pdf:
                return try Self.parsePdfMetadataAndCover(
                    pdfURL: destBookURL,
                    bookDir: bookDir,
                    fallbackTitle: fallbackTitle.isEmpty ? "Tài liệu PDF" : fallbackTitle
                )
            }
        }.value

        // Move cover from extractedDir into bookDir/cover.ext if needed so cover stays cached even after offloading
        var finalCoverName: String? = parsed.coverFileName
        if let cov = parsed.coverFileName, !cov.isEmpty {
            let covInExtracted = extractedDir.appendingPathComponent(cov)
            let covInRoot = bookDir.appendingPathComponent(cov)
            if FileManager.default.fileExists(atPath: covInExtracted.path) && !FileManager.default.fileExists(atPath: covInRoot.path) {
                let covExt = (cov as NSString).pathExtension
                let canonicalCover = covExt.isEmpty ? "cover.jpg" : "cover.\(covExt)"
                let targetCoverURL = bookDir.appendingPathComponent(canonicalCover)
                try? FileManager.default.removeItem(at: targetCoverURL)
                try? FileManager.default.copyItem(at: covInExtracted, to: targetCoverURL)
                finalCoverName = canonicalCover
            }
        }

        if let manifestData = try? JSONEncoder().encode(parsed) {
            try? manifestData.write(to: parsedManifestURL(for: targetBookId), options: .atomic)
        }

        if let idx = existingBookIdx {
            var updated = books[idx]
            updated.localFileName = localFileName
            updated.coverFileName = finalCoverName ?? updated.coverFileName
            updated.extractedDirName = (detectedFormat == .pdf) ? nil : "content"
            updated.totalUnits = max(1, parsed.totalUnits)
            updated.deletedAtMs = nil
            updated.sourceFingerprint = fingerprint
            if let driveFileId, !driveFileId.isEmpty { updated.driveFileId = driveFileId }
            if let driveSourceUrl, !driveSourceUrl.isEmpty { updated.driveSourceUrl = driveSourceUrl }
            updated.fileSizeBytes = fileSize
            updated.isDownloadedLocal = true
            books[idx] = updated
            persistence.saveBooks(books)
            return updated
        } else {
            let newBook = Book(
                id: targetBookId,
                title: parsed.title,
                author: parsed.author,
                format: detectedFormat,
                localFileName: localFileName,
                coverFileName: finalCoverName,
                extractedDirName: (detectedFormat == .pdf) ? nil : "content",
                totalUnits: max(1, parsed.totalUnits),
                readingStatus: .wantToRead,
                sourceFingerprint: fingerprint,
                driveFileId: driveFileId,
                driveSourceUrl: driveSourceUrl,
                fileSizeBytes: fileSize,
                isDownloadedLocal: true
            )
            books.insert(newBook, at: 0)
            persistence.saveBooks(books)
            return newBook
        }
    }

    func loadParsedBook(for book: Book) async -> ParsedBook? {
        let manifestURL = parsedManifestURL(for: book.id)
        if let data = try? Data(contentsOf: manifestURL),
           let cached = try? JSONDecoder().decode(ParsedBook.self, from: data) {
            return cached
        }

        let fileURL = bookFileURL(for: book)
        let extractedDir = extractedDirectoryURL(for: book)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }

        return await Task.detached(priority: .userInitiated) {
            do {
                let parsed: ParsedBook
                switch book.format {
                case .epub:
                    parsed = try EpubParser().parse(bookURL: fileURL, outputDir: extractedDir, fallbackTitle: book.title)
                case .azw3:
                    parsed = try Azw3Parser().parse(bookURL: fileURL, outputDir: extractedDir, fallbackTitle: book.title)
                case .pdf:
                    parsed = try Self.parsePdfMetadataAndCover(
                        pdfURL: fileURL,
                        bookDir: extractedDir.deletingLastPathComponent(),
                        fallbackTitle: book.title
                    )
                }
                if let encoded = try? JSONEncoder().encode(parsed) {
                    try? encoded.write(to: extractedDir.deletingLastPathComponent().appendingPathComponent("manifest.json"), options: .atomic)
                }
                return parsed
            } catch {
                return nil
            }
        }.value
    }

    // MARK: - Storage Offload & Google Drive Re-download

    func freeLocalStorageForDriveBook(_ bookId: String) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }),
              let driveId = books[idx].driveFileId, !driveId.isEmpty else {
            return
        }
        let bookDir = bookDirectoryURL(for: bookId)
        let fileURL = bookDir.appendingPathComponent(books[idx].localFileName)
        let contentURL = extractedDirectoryURL(for: books[idx])
        let manifestURL = parsedManifestURL(for: bookId)

        try? FileManager.default.removeItem(at: fileURL)
        try? FileManager.default.removeItem(at: contentURL)
        try? FileManager.default.removeItem(at: manifestURL)

        books[idx].isDownloadedLocal = false
        persistence.saveBooks(books)
    }

    @discardableResult
    func reDownloadDriveBook(
        _ bookId: String,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }
    ) async throws -> Book {
        guard let book = books.first(where: { $0.id == bookId }),
              let driveFileId = book.driveFileId, !driveFileId.isEmpty else {
            throw RepositoryError.message("Sách này không có liên kết Google Drive để tải lại.")
        }
        let remote = DriveRemoteItem(
            id: driveFileId,
            name: "\(book.title).\(book.format.rawValue)",
            isFolder: false,
            sizeBytes: book.fileSizeBytes,
            webUrl: book.driveSourceUrl ?? "https://drive.google.com/file/d/\(driveFileId)/view"
        )
        return try await downloadDriveItem(remote, onProgress: onProgress)
    }

    @discardableResult
    func downloadDriveItem(
        _ item: DriveRemoteItem,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }
    ) async throws -> Book {
        let safeName = item.name.replacingOccurrences(of: "/", with: "_")
        let dest = persistence.tempDownloadsDir.appendingPathComponent("drv_\(item.id)_\(safeName)")
        defer { try? FileManager.default.removeItem(at: dest) }

        let (fileURL, resolvedName) = try await driveService.downloadFile(
            fileId: item.id,
            preferredName: item.name,
            destURL: dest,
            config: driveConfig,
            onConfigUpdated: { [weak self] next in
                guard let repo = self else { return }
                await MainActor.run { repo.driveConfig = next }
            },
            onProgress: onProgress
        )

        let finalDest: URL
        if resolvedName != item.name && !resolvedName.isEmpty {
            let renamed = persistence.tempDownloadsDir.appendingPathComponent("drv_\(item.id)_\(resolvedName.replacingOccurrences(of: "/", with: "_"))")
            try? FileManager.default.removeItem(at: renamed)
            if (try? FileManager.default.moveItem(at: fileURL, to: renamed)) != nil {
                finalDest = renamed
            } else {
                finalDest = fileURL
            }
        } else {
            finalDest = fileURL
        }
        defer { try? FileManager.default.removeItem(at: finalDest) }

        let sourceUrl = item.webUrl.isEmpty ? "https://drive.google.com/file/d/\(item.id)/view" : item.webUrl
        return try await importLocalFile(
            url: finalDest,
            isSecurityScoped: false,
            driveFileId: item.id,
            driveSourceUrl: sourceUrl
        )
    }

    @discardableResult
    func downloadDriveFileByLink(
        _ rawLink: String,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }
    ) async throws -> Book {
        guard let ref = DriveLinkParser.parseDriveUrl(rawLink) else {
            throw RepositoryError.message("Không nhận diện được ID hoặc link Google Drive hợp lệ.")
        }
        let meta = await driveService.resolveSingleFileInfo(
            fileId: ref.id,
            config: driveConfig,
            onConfigUpdated: { [weak self] next in
                guard let repo = self else { return }
                await MainActor.run { repo.driveConfig = next }
            }
        )
        if meta.isFolder {
            throw RepositoryError.message("Đây là thư mục Drive — hãy nhấn Mở thư mục để duyệt sách bên trong.")
        }
        return try await downloadDriveItem(meta, onProgress: onProgress)
    }

    // MARK: - Drive Config & Cloud Backup

    func updateDriveConfig(_ update: (inout DriveConnectionConfig) -> Void) {
        var next = driveConfig
        update(&next)
        driveConfig = next
    }

    func pinDriveFolder(id: String, name: String, url: String) {
        updateDriveConfig { cfg in
            cfg.pinnedFolders.removeAll { $0.folderId == id }
            cfg.pinnedFolders.insert(PinnedDriveFolder(folderId: id, name: name, url: url), at: 0)
        }
    }

    func unpinDriveFolder(id: String) {
        updateDriveConfig { cfg in
            cfg.pinnedFolders.removeAll { $0.folderId == id }
        }
    }

    func signInDrivePKCE(clientId: String, clientSecret: String) async throws {
        updateDriveConfig { cfg in
            cfg.oauthClientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
            cfg.oauthClientSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let auth = try await driveService.signInWithPKCE(clientId: clientId, clientSecret: clientSecret)
        updateDriveConfig { cfg in
            cfg.accessToken = auth.accessToken
            if !auth.refreshToken.isEmpty { cfg.refreshToken = auth.refreshToken }
            cfg.tokenExpiresAtMs = auth.expiresAtMs
            if !auth.email.isEmpty { cfg.connectedEmail = auth.email }
        }
    }

    func signOutDrive() {
        updateDriveConfig { cfg in
            cfg.accessToken = ""
            cfg.refreshToken = ""
            cfg.tokenExpiresAtMs = 0
            cfg.connectedEmail = ""
        }
    }

    func pushBackupToDrive(options: BackupOptions = BackupOptions()) async throws -> String {
        let (json, count) = try BackupCodec.exportJson(
            books: books,
            shelves: shelves,
            bookmarks: bookmarks,
            highlights: highlights,
            replacements: replacements,
            preferences: preferences,
            options: options
        )
        _ = try await driveService.uploadBackupJson(
            jsonContent: json,
            config: driveConfig,
            onConfigUpdated: { [weak self] next in
                guard let repo = self else { return }
                await MainActor.run { repo.driveConfig = next }
            }
        )
        updateDriveConfig { cfg in
            cfg.lastBackupTimeMs = Int64(Date().timeIntervalSince1970 * 1000)
        }
        return "Đã sao lưu \(count) sách, \(bookmarks.count) dấu & \(highlights.count) ghi chú lên Drive."
    }

    func pullBackupFromDrive() async throws -> String {
        let rawJson = try await driveService.downloadBackupJson(
            config: driveConfig,
            onConfigUpdated: { [weak self] next in
                guard let repo = self else { return }
                await MainActor.run { repo.driveConfig = next }
            }
        )
        return try applyImportedBackupJson(rawJson)
    }

    func exportBackupJsonData(options: BackupOptions) throws -> (data: Data, count: Int) {
        let (json, count) = try BackupCodec.exportJson(
            books: books,
            shelves: shelves,
            bookmarks: bookmarks,
            highlights: highlights,
            replacements: replacements,
            preferences: preferences,
            options: options
        )
        return (Data(json.utf8), count)
    }

    @discardableResult
    func applyImportedBackupJson(_ rawJson: String) throws -> String {
        let snapshot = try BackupCodec.importJson(
            rawJson,
            existingBooks: books,
            existingShelves: shelves,
            existingBookmarks: bookmarks,
            existingHighlights: highlights,
            existingReplacements: replacements,
            currentPreferences: preferences
        )
        books = snapshot.books
        shelves = snapshot.shelves
        bookmarks = snapshot.bookmarks
        highlights = snapshot.highlights
        replacements = snapshot.replacements
        if let prefs = snapshot.preferences {
            preferences = prefs
        }
        saveAllLibraryCollections()
        return snapshot.summary
    }

    // MARK: - Reading State & Library Mutations

    func updateProgress(bookId: String, unitIndex: Int, progressInUnit: Double, overallProgress: Double) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        books[idx].currentUnitIndex = max(0, unitIndex)
        books[idx].progressInUnit = min(1.0, max(0.0, progressInUnit))
        books[idx].overallProgress = min(1.0, max(0.0, overallProgress))
        books[idx].lastReadAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        if books[idx].overallProgress >= 0.985 {
            books[idx].readingStatus = .completed
        } else if books[idx].readingStatus == .wantToRead && (unitIndex > 0 || progressInUnit > 0.01) {
            books[idx].readingStatus = .reading
        }
        persistence.saveBooks(books)
    }

    func addReadingTime(bookId: String, deltaMs: Int64) {
        guard deltaMs > 0, let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        books[idx].readingTimeMs += deltaMs
        persistence.saveBooks(books)
    }

    func renameBook(bookId: String, title: String, author: String) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty { books[idx].title = cleanTitle }
        books[idx].author = author.trimmingCharacters(in: .whitespacesAndNewlines)
        persistence.saveBooks(books)
    }

    func updateReadingStatus(bookId: String, status: ReadingStatus) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        books[idx].readingStatus = status
        persistence.saveBooks(books)
    }

    func toggleFavorite(bookId: String) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        books[idx].isFavorite.toggle()
        persistence.saveBooks(books)
    }

    func moveToTrash(bookId: String) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        books[idx].deletedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        persistence.saveBooks(books)
    }

    func restoreFromTrash(bookId: String) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        books[idx].deletedAtMs = nil
        persistence.saveBooks(books)
    }

    func deletePermanently(bookId: String) {
        books.removeAll { $0.id == bookId }
        bookmarks.removeAll { $0.bookId == bookId }
        highlights.removeAll { $0.bookId == bookId }
        try? FileManager.default.removeItem(at: bookDirectoryURL(for: bookId))
        persistence.saveBooks(books)
        persistence.saveBookmarks(bookmarks)
        persistence.saveHighlights(highlights)
    }

    func emptyTrash() {
        let deadIds = Set(trashedBooks.map(\.id))
        for id in deadIds {
            try? FileManager.default.removeItem(at: bookDirectoryURL(for: id))
        }
        books.removeAll { deadIds.contains($0.id) }
        bookmarks.removeAll { deadIds.contains($0.bookId) }
        highlights.removeAll { deadIds.contains($0.bookId) }
        persistence.saveBooks(books)
        persistence.saveBookmarks(bookmarks)
        persistence.saveHighlights(highlights)
    }

    // MARK: - Shelves

    func createShelf(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let shelf = Shelf(
            id: UUID().uuidString,
            name: clean,
            createdAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        shelves.append(shelf)
        persistence.saveShelves(shelves)
    }

    func deleteShelf(id: String) {
        shelves.removeAll { $0.id == id }
        for i in books.indices {
            books[i].shelfIds.removeAll { $0 == id }
        }
        persistence.saveShelves(shelves)
        persistence.saveBooks(books)
    }

    func toggleBookShelf(bookId: String, shelfId: String) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        if books[idx].shelfIds.contains(shelfId) {
            books[idx].shelfIds.removeAll { $0 == shelfId }
        } else {
            books[idx].shelfIds.append(shelfId)
        }
        persistence.saveBooks(books)
    }

    // MARK: - Bookmarks & Highlights

    func bookmarks(for bookId: String) -> [Bookmark] {
        bookmarks.filter { $0.bookId == bookId }.sorted { $0.createdAtMs > $1.createdAtMs }
    }

    func addBookmark(bookId: String, unitIndex: Int, progressInUnit: Double, label: String) {
        let bm = Bookmark(
            bookId: bookId,
            unitIndex: unitIndex,
            progressInUnit: progressInUnit,
            label: label
        )
        bookmarks.insert(bm, at: 0)
        persistence.saveBookmarks(bookmarks)
    }

    func deleteBookmark(id: String) {
        bookmarks.removeAll { $0.id == id }
        persistence.saveBookmarks(bookmarks)
    }

    func highlights(for bookId: String) -> [Highlight] {
        highlights.filter { $0.bookId == bookId }.sorted { $0.createdAtMs > $1.createdAtMs }
    }

    func addHighlight(
        bookId: String,
        unitIndex: Int,
        progressInUnit: Double,
        selectedText: String,
        note: String,
        color: HighlightColor
    ) {
        let hl = Highlight(
            bookId: bookId,
            unitIndex: unitIndex,
            progressInUnit: progressInUnit,
            selectedText: selectedText,
            note: note,
            color: color
        )
        highlights.insert(hl, at: 0)
        persistence.saveHighlights(highlights)
    }

    func updateHighlight(id: String, note: String, color: HighlightColor) {
        guard let idx = highlights.firstIndex(where: { $0.id == id }) else { return }
        highlights[idx].note = note
        highlights[idx].color = color
        persistence.saveHighlights(highlights)
    }

    func deleteHighlight(id: String) {
        highlights.removeAll { $0.id == id }
        persistence.saveHighlights(highlights)
    }

    // MARK: - Text Replacements

    func addTextReplacement(sourcePattern: String, replacementText: String, caseSensitive: Bool) {
        let cleanSrc = sourcePattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSrc.isEmpty else { return }
        replacements.insert(
            TextReplacement(sourcePattern: cleanSrc, replacementText: replacementText, caseSensitive: caseSensitive, enabled: true),
            at: 0
        )
        persistence.saveReplacements(replacements)
    }

    func toggleTextReplacement(id: String) {
        guard let idx = replacements.firstIndex(where: { $0.id == id }) else { return }
        replacements[idx].enabled.toggle()
        persistence.saveReplacements(replacements)
    }

    func deleteTextReplacement(id: String) {
        replacements.removeAll { $0.id == id }
        persistence.saveReplacements(replacements)
    }

    func updatePreferences(_ update: (inout ReadingPreferences) -> Void) {
        var next = preferences
        update(&next)
        preferences = next
    }

    func clearTempCaches() -> Int64 {
        persistence.clearTempDownloads()
    }

    private func saveAllLibraryCollections() {
        persistence.saveBooks(books)
        persistence.saveShelves(shelves)
        persistence.saveBookmarks(bookmarks)
        persistence.saveHighlights(highlights)
        persistence.saveReplacements(replacements)
        persistence.savePreferences(preferences)
    }

    // MARK: - Non-isolated Parsing Helpers

    nonisolated private static func computeSHA256Hex(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func parsePdfMetadataAndCover(
        pdfURL: URL,
        bookDir: URL,
        fallbackTitle: String
    ) throws -> ParsedBook {
        guard let doc = PDFDocument(url: pdfURL) else {
            throw BookParseError.corruptedFile("Không thể mở tệp PDF này.")
        }
        if doc.isEncrypted && doc.isLocked {
            throw BookParseError.drmProtected("Tệp PDF được bảo vệ bằng mật khẩu.")
        }
        let attrs = doc.documentAttributes ?? [:]
        let rawTitle = (attrs[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawAuthor = (attrs[PDFDocumentAttribute.authorAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (rawTitle?.isEmpty == false) ? rawTitle! : fallbackTitle
        let author = rawAuthor ?? ""

        var coverFileName: String?
        if doc.pageCount > 0, let page = doc.page(at: 0) {
            let thumb = page.thumbnail(of: CGSize(width: 480, height: 680), for: .cropBox)
            if let jpegData = thumb.jpegData(compressionQuality: 0.85) {
                let coverURL = bookDir.appendingPathComponent("cover.jpg")
                try? jpegData.write(to: coverURL, options: .atomic)
                coverFileName = "cover.jpg"
            }
        }

        let toc: [TocItem] = {
            var items: [TocItem] = []
            if let outline = doc.outlineRoot {
                collectPdfOutline(outline, in: doc, into: &items, limit: 200)
            }
            return items
        }()

        return ParsedBook(
            title: title,
            author: author,
            format: .pdf,
            coverFileName: coverFileName,
            totalUnits: max(1, doc.pageCount),
            chapters: [],
            toc: toc
        )
    }

    nonisolated private static func collectPdfOutline(
        _ node: PDFOutline,
        in doc: PDFDocument,
        into out: inout [TocItem],
        limit: Int
    ) {
        guard out.count < limit else { return }
        if let label = node.label?.trimmingCharacters(in: .whitespacesAndNewlines),
           !label.isEmpty,
           let page = node.destination?.page {
            let idx = doc.index(for: page)
            if idx != NSNotFound && idx >= 0 {
                out.append(TocItem(title: label, unitIndex: idx))
            }
        }
        for i in 0..<node.numberOfChildren {
            if let child = node.child(at: i) {
                collectPdfOutline(child, in: doc, into: &out, limit: limit)
            }
        }
    }
}
