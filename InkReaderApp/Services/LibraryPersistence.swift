import Foundation
import InkReaderCore

/// Atomic JSON persistence under Application Support so reading state, shelves, highlights,
/// and Google Drive settings survive app updates cleanly regardless of sandbox container path shifts.
final class LibraryPersistence {
    private let fm = FileManager.default
    let appSupportDir: URL
    let booksRootDir: URL
    let tempDownloadsDir: URL

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private let decoder = JSONDecoder()

    init() {
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory

        self.appSupportDir = support.appendingPathComponent("InkReader", isDirectory: true)
        self.booksRootDir = docs.appendingPathComponent("Books", isDirectory: true)
        self.tempDownloadsDir = fm.temporaryDirectory.appendingPathComponent("InkReaderDownloads", isDirectory: true)

        try? fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: booksRootDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: tempDownloadsDir, withIntermediateDirectories: true)
    }

    func bookDirectory(for bookId: String) -> URL {
        booksRootDir.appendingPathComponent(bookId, isDirectory: true)
    }

    func loadBooks() -> [Book] { load("library_books.json", defaultValue: []) }
    func saveBooks(_ books: [Book]) { save(books, to: "library_books.json") }

    func loadShelves() -> [Shelf] { load("library_shelves.json", defaultValue: []) }
    func saveShelves(_ shelves: [Shelf]) { save(shelves, to: "library_shelves.json") }

    func loadBookmarks() -> [Bookmark] { load("library_bookmarks.json", defaultValue: []) }
    func saveBookmarks(_ bookmarks: [Bookmark]) { save(bookmarks, to: "library_bookmarks.json") }

    func loadHighlights() -> [Highlight] { load("library_highlights.json", defaultValue: []) }
    func saveHighlights(_ highlights: [Highlight]) { save(highlights, to: "library_highlights.json") }

    func loadReplacements() -> [TextReplacement] { load("library_replacements.json", defaultValue: []) }
    func saveReplacements(_ replacements: [TextReplacement]) { save(replacements, to: "library_replacements.json") }

    func loadPreferences() -> ReadingPreferences { load("reading_preferences.json", defaultValue: ReadingPreferences()) }
    func savePreferences(_ preferences: ReadingPreferences) { save(preferences, to: "reading_preferences.json") }

    func loadDriveConfig() -> DriveConnectionConfig { load("drive_config.json", defaultValue: DriveConnectionConfig()) }
    func saveDriveConfig(_ config: DriveConnectionConfig) { save(config, to: "drive_config.json") }

    func clearTempDownloads() -> Int64 {
        let size = directorySize(at: tempDownloadsDir)
        try? fm.removeItem(at: tempDownloadsDir)
        try? fm.createDirectory(at: tempDownloadsDir, withIntermediateDirectories: true)
        return size
    }

    func directorySize(at url: URL) -> Int64 {
        guard fm.fileExists(atPath: url.path) else { return 0 }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let s = values.fileSize {
                total += Int64(s)
            }
        }
        return total
    }

    private func load<T: Decodable>(_ fileName: String, defaultValue: T) -> T {
        let url = appSupportDir.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return defaultValue }
        return (try? decoder.decode(T.self, from: data)) ?? defaultValue
    }

    private func save<T: Encodable>(_ value: T, to fileName: String) {
        let url = appSupportDir.appendingPathComponent(fileName)
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
