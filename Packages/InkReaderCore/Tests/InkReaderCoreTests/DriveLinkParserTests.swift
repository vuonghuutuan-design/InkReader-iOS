import XCTest
@testable import InkReaderCore

final class DriveLinkParserTests: XCTestCase {

    func testParsesFolderUrlAndFolderviewUrl() {
        let folderUrl = "https://drive.google.com/drive/folders/15sAG5yeQTlJVzNLGeAtrIG1tdqFGD1nV?usp=sharing"
        let parsed1 = DriveLinkParser.parseDriveUrl(folderUrl)
        XCTAssertEqual(parsed1?.id, "15sAG5yeQTlJVzNLGeAtrIG1tdqFGD1nV")
        XCTAssertEqual(parsed1?.kind, .folder)

        let viewUrl = "https://drive.google.com/embeddedfolderview?id=15sAG5yeQTlJVzNLGeAtrIG1tdqFGD1nV#list"
        let parsed2 = DriveLinkParser.parseDriveUrl(viewUrl)
        XCTAssertEqual(parsed2?.id, "15sAG5yeQTlJVzNLGeAtrIG1tdqFGD1nV")
        XCTAssertEqual(parsed2?.kind, .folder)
    }

    func testParsesFileUrlAndRawId() {
        let fileUrl = "https://drive.google.com/file/d/1fkVze1QPFEkoIIbyjPKGKFbc-bFxdYGR/view?usp=drive_link"
        let parsedFile = DriveLinkParser.parseDriveUrl(fileUrl)
        XCTAssertEqual(parsedFile?.id, "1fkVze1QPFEkoIIbyjPKGKFbc-bFxdYGR")
        XCTAssertEqual(parsedFile?.kind, .file)

        let rawId = "11HTkSdmujbsOrra_o2D0kV_KMtgicQKL"
        let parsedRaw = DriveLinkParser.parseDriveUrl(rawId)
        XCTAssertEqual(parsedRaw?.id, rawId)
        XCTAssertEqual(parsedRaw?.kind, .unknown)
    }

    func testParsesEmbeddedFolderHtmlFiltersUnsupportedFilesAndSortsFoldersFirst() {
        let html = """
        <html>
        <head><title>Sách Văn Học - Google Drive</title></head>
        <body>
          <div class="flip-entry" id="entry-1234567890abcdef">
            <div class="flip-entry-info">
              <a href="https://drive.google.com/file/d/1234567890abcdef/view">
                <div class="flip-entry-title">Dune &amp; Messiah.epub</div>
              </a>
            </div>
          </div>
          <div class="flip-entry" id="entry-ignore00000000000">
            <div class="flip-entry-info">
              <a href="https://drive.google.com/file/d/ignore00000000000/view">
                <div class="flip-entry-title">readme.txt</div>
              </a>
            </div>
          </div>
          <div class="flip-entry" id="entry-folder00000000001">
            <div class="flip-entry-info">
              <a href="https://drive.google.com/drive/folders/folder00000000001">
                <div class="flip-entry-title">Tiểu thuyết</div>
              </a>
            </div>
          </div>
          <div class="flip-entry" id="entry-azw00000000000002">
            <div class="flip-entry-info">
              <a href="https://drive.google.com/file/d/azw00000000000002/view">
                <div class="flip-entry-title">Sherlock.azw3</div>
              </a>
            </div>
          </div>
        </body>
        </html>
        """

        XCTAssertEqual(DriveLinkParser.extractPageTitle(html), "Sách Văn Học")
        let items = DriveLinkParser.parseEmbeddedFolderHtml(html)
        XCTAssertEqual(items.count, 3)
        XCTAssertTrue(items[0].isFolder)
        XCTAssertEqual(items[0].name, "Tiểu thuyết")
        XCTAssertEqual(items[1].name, "Dune & Messiah.epub")
        XCTAssertEqual(items[2].name, "Sherlock.azw3")
    }

    func testExtractsLargeFileConfirmUrlAndContentDisposition() {
        let html = """
        <form id="download-form" action="https://drive.usercontent.google.com/download" method="get">
          <input type="hidden" name="id" value="1234567890abcdef" />
          <input type="hidden" name="confirm" value="t" />
          <input type="hidden" name="uuid" value="abc-xyz" />
        </form>
        """
        let url = DriveLinkParser.extractLargeFileConfirmUrl(html)
        XCTAssertNotNil(url)
        XCTAssertTrue(url?.contains("id=1234567890abcdef") == true)
        XCTAssertTrue(url?.contains("confirm=t") == true)
        XCTAssertTrue(url?.contains("uuid=abc-xyz") == true)

        let cdUtf8 = "attachment; filename*=UTF-8''S%C3%A1ch%20Hay.epub"
        XCTAssertEqual(DriveLinkParser.parseContentDispositionFileName(cdUtf8), "Sách Hay.epub")

        let cdPlain = "attachment; filename=\"test-book.pdf\""
        XCTAssertEqual(DriveLinkParser.parseContentDispositionFileName(cdPlain), "test-book.pdf")
    }
}
