import XCTest
@testable import InkReaderCore

final class BackupCodecTests: XCTestCase {

    func testExportsAndRestoresV4BackupMatchingByDriveIdAndFingerprint() throws {
        let book = Book(
            id: "ios-book-1",
            title: "Dế Mèn Phiêu Lưu Ký",
            author: "Tô Hoài",
            format: .epub,
            localFileName: "book.epub",
            totalUnits: 12,
            currentUnitIndex: 4,
            progressInUnit: 0.42,
            overallProgress: 0.36,
            readingStatus: .reading,
            isFavorite: true,
            readingTimeMs: 420_000,
            sourceFingerprint: "fp-demen-01",
            driveFileId: "drive-file-demen",
            fileSizeBytes: 1_500_000,
            shelfIds: ["shelf-vn"]
        )
        let shelf = Shelf(id: "shelf-vn", name: "Văn học Việt Nam", createdAtMs: 1_700_000_000_000)
        let bm = Bookmark(bookId: "ios-book-1", unitIndex: 4, progressInUnit: 0.42, label: "Chương 5 · Dế Choắt", createdAtMs: 1_700_000_000_500)
        let hl = Highlight(bookId: "ios-book-1", unitIndex: 4, progressInUnit: 0.45, selectedText: "Đời người phải biết tự lập", note: "Câu hay", color: .blue, createdAtMs: 1_700_000_000_900)
        let rule = TextReplacement(sourcePattern: "Tô Hoai", replacementText: "Tô Hoài", caseSensitive: true, enabled: true)

        var prefs = ReadingPreferences()
        prefs.theme = .oledPureBlack
        prefs.fontSizePt = 21
        prefs.pdfNightInvertOnDarkTheme = true
        prefs.readingRulerEnabled = true

        let (json, count) = try BackupCodec.exportJson(
            books: [book],
            shelves: [shelf],
            bookmarks: [bm],
            highlights: [hl],
            replacements: [rule],
            preferences: prefs
        )
        XCTAssertEqual(count, 1)
        XCTAssertTrue(json.contains("\"backupVersion\" : 4"))
        XCTAssertTrue(json.contains("\"oledTheme\" : \"AMOLED_DARK\""))

        // Simulate fresh device where local book got a brand-new UUID, matched via driveFileId
        let freshBook = Book(
            id: "new-device-uuid",
            title: "demen",
            author: "",
            format: .epub,
            localFileName: "book.epub",
            totalUnits: 12,
            sourceFingerprint: "different",
            driveFileId: "drive-file-demen"
        )
        let snapshot = try BackupCodec.importJson(
            json,
            existingBooks: [freshBook],
            existingShelves: [],
            existingBookmarks: [],
            existingHighlights: [],
            existingReplacements: [],
            currentPreferences: ReadingPreferences()
        )

        XCTAssertEqual(snapshot.books.count, 1)
        XCTAssertEqual(snapshot.books[0].title, "Dế Mèn Phiêu Lưu Ký")
        XCTAssertEqual(snapshot.books[0].currentUnitIndex, 4)
        XCTAssertEqual(snapshot.books[0].readingStatus, .reading)
        XCTAssertTrue(snapshot.books[0].isFavorite)
        XCTAssertEqual(snapshot.books[0].shelfIds, ["shelf-vn"])
        XCTAssertEqual(snapshot.bookmarks.count, 1)
        XCTAssertEqual(snapshot.bookmarks[0].bookId, "new-device-uuid")
        XCTAssertEqual(snapshot.highlights.count, 1)
        XCTAssertEqual(snapshot.highlights[0].note, "Câu hay")
        XCTAssertEqual(snapshot.replacements.count, 1)
        XCTAssertEqual(snapshot.preferences?.theme, .oledPureBlack)
        XCTAssertEqual(snapshot.preferences?.fontSizePt, 21)
        XCTAssertEqual(snapshot.preferences?.readingRulerEnabled, true)
    }

    func testImportsFoldReaderAndAndroidInkReaderBackupsCrossPlatform() throws {
        let androidInkReaderJson = """
        {
          "backupVersion": 4,
          "appName": "InkReader",
          "preferences": {
            "einkTheme": "WARM_PAPER",
            "fontSizeSp": 20,
            "marginHorizontalDp": 24,
            "autoJoinBrokenLines": false
          },
          "shelves": [],
          "books": [
            {
              "id": "android-id-9",
              "title": "Clean Architecture",
              "author": "Robert C. Martin",
              "sourceFingerprint": "sha-clean-arch",
              "currentUnitIndex": 7,
              "progressInUnit": 0.85,
              "overallProgress": 0.55,
              "readingStatus": "READING",
              "isFavorite": false,
              "readingTimeMs": 90000
            }
          ],
          "bookShelves": [],
          "bookmarks": [],
          "highlights": []
        }
        """

        let localPdf = Book(
            id: "ios-pdf-9",
            title: "Clean Architecture",
            author: "Robert C. Martin",
            format: .pdf,
            localFileName: "book.pdf",
            totalUnits: 20,
            sourceFingerprint: "sha-clean-arch"
        )

        let snap = try BackupCodec.importJson(
            androidInkReaderJson,
            existingBooks: [localPdf],
            existingShelves: [],
            existingBookmarks: [],
            existingHighlights: [],
            existingReplacements: [],
            currentPreferences: ReadingPreferences()
        )

        XCTAssertEqual(snap.preferences?.theme, .sepia)
        XCTAssertEqual(snap.preferences?.fontSizePt, 20)
        XCTAssertEqual(snap.preferences?.marginHorizontalPt, 24)
        XCTAssertEqual(snap.preferences?.autoJoinBrokenLines, false)
        XCTAssertEqual(snap.books[0].currentUnitIndex, 7)
        XCTAssertEqual(snap.books[0].overallProgress, 0.55, accuracy: 0.001)
    }
}
