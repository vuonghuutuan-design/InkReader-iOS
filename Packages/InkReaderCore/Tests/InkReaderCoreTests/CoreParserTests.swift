import XCTest
@testable import InkReaderCore

final class CoreParserTests: XCTestCase {

    func testFormatDetectorExtensionsAndMagicBytes() {
        XCTAssertEqual(FormatDetector.detect(fileName: "novel.epub", headerBytes: Data()), .epub)
        XCTAssertEqual(FormatDetector.detect(fileName: "paper.PDF", headerBytes: Data()), .pdf)
        XCTAssertEqual(FormatDetector.detect(fileName: "kindle.azw3", headerBytes: Data()), .azw3)
        XCTAssertEqual(FormatDetector.detect(fileName: "legacy.mobi", headerBytes: Data()), .azw3)

        XCTAssertEqual(FormatDetector.detect(fileName: "noext", headerBytes: Data("%PDF-1.7".utf8)), .pdf)
        XCTAssertEqual(FormatDetector.detect(fileName: "noext", headerBytes: Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0x00])), .epub)

        var mobiHeader = [UInt8](repeating: 0, count: 68)
        let magic = Array("BOOKMOBI".utf8)
        for i in 0..<magic.count { mobiHeader[60 + i] = magic[i] }
        XCTAssertEqual(FormatDetector.detect(fileName: "blob", headerBytes: Data(mobiHeader)), .azw3)

        XCTAssertNil(FormatDetector.detect(fileName: "notes.txt", headerBytes: Data("hello".utf8)))
    }

    func testChapterBlockParserPreservesUtf16SpansAndEntities() {
        let html = """
        <html><head><title>Ignored</title></head><body>
          <h1>Chương 1: Khởi đầu &amp; Hy vọng</h1>
          <p>Xin chào <b>thế giới</b> và <i>bạn đọc</i>!</p>
          <blockquote>Một đoạn trích dẫn &mdash; rất hay.</blockquote>
          <li>Mục thứ nhất</li>
          <img src="../Images/scene.png" alt="Minh họa"/>
          <hr/>
        </body></html>
        """

        let blocks = ChapterBlockParser.parseHtml(html, chapterDirRelative: "Text")
        XCTAssertEqual(blocks.count, 6)

        if case .heading(let level, let text, _, _) = blocks[0] {
            XCTAssertEqual(level, 1)
            XCTAssertEqual(text, "Chương 1: Khởi đầu & Hy vọng")
        } else {
            XCTFail("Expected heading block at index 0")
        }

        if case .paragraph(let text, let spans, let isQuote, let isList, _, _) = blocks[1] {
            XCTAssertEqual(text, "Xin chào thế giới và bạn đọc!")
            XCTAssertFalse(isQuote)
            XCTAssertFalse(isList)
            XCTAssertEqual(spans.count, 2)
            let ns = text as NSString
            let boldSlice = ns.substring(with: NSRange(location: spans[0].startUtf16, length: spans[0].endUtf16 - spans[0].startUtf16))
            let italicSlice = ns.substring(with: NSRange(location: spans[1].startUtf16, length: spans[1].endUtf16 - spans[1].startUtf16))
            XCTAssertEqual(spans[0].type, .bold)
            XCTAssertEqual(boldSlice, "thế giới")
            XCTAssertEqual(spans[1].type, .italic)
            XCTAssertEqual(italicSlice, "bạn đọc")
        } else {
            XCTFail("Expected paragraph block at index 1")
        }

        if case .paragraph(let qText, _, let isQuote, _, _, _) = blocks[2] {
            XCTAssertTrue(isQuote)
            XCTAssertEqual(qText, "Một đoạn trích dẫn — rất hay.")
        } else {
            XCTFail("Expected blockquote paragraph")
        }

        if case .image(let relPath, let alt, _, _) = blocks[4] {
            XCTAssertEqual(relPath, "Images/scene.png")
            XCTAssertEqual(alt, "Minh họa")
        } else {
            XCTFail("Expected normalized image path")
        }
    }

    func testTextReplacerUpdatesUtf16SpanOffsetsCleanly() {
        let text = "Hello oldName boldWord end"
        let ns = text as NSString
        let boldRange = ns.range(of: "boldWord")
        let spans = [TextSpan(startUtf16: boldRange.location, endUtf16: boldRange.location + boldRange.length, type: .bold)]
        let rules = [
            TextReplacement(sourcePattern: "oldName", replacementText: "muchLongerNewName", caseSensitive: true, enabled: true)
        ]

        let result = TextReplacer.apply(text: text, spans: spans, rules: rules)
        XCTAssertEqual(result.text, "Hello muchLongerNewName boldWord end")
        XCTAssertEqual(result.spans.count, 1)

        let updatedNs = result.text as NSString
        let s = result.spans[0]
        XCTAssertEqual(updatedNs.substring(with: NSRange(location: s.startUtf16, length: s.endUtf16 - s.startUtf16)), "boldWord")
    }

    func testLineJoinerUnwrapsHardNewlinesButKeepsDialogueAndParagraphs() {
        let input = "Hôm nay trời rất\nđẹp và nhiều mây.\n- Chào bạn!\n— Tôi cũng khỏe.\n\nĐoạn hai\ntiếp tục."
        let out = LineJoiner.unwrapHardNewlines(input)
        let expected = "Hôm nay trời rất đẹp và nhiều mây.\n- Chào bạn!\n— Tôi cũng khỏe.\n\nĐoạn hai tiếp tục."
        XCTAssertEqual(out, expected)
    }

    func testPdfMarginCropperDetectsInnerContentBounds() {
        let width = 100
        let height = 100
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 20..<80 {
            for x in 15..<85 {
                let idx = (y * width + x) * 4
                pixels[idx] = 20
                pixels[idx + 1] = 20
                pixels[idx + 2] = 20
                pixels[idx + 3] = 255
            }
        }
        let crop = PdfMarginCropper.detectContentBounds(rgbaPixels: pixels, width: width, height: height, step: 1)
        XCTAssertLessThan(crop.left, 0.16)
        XCTAssertGreaterThan(crop.left, 0.12)
        XCTAssertLessThan(crop.top, 0.21)
        XCTAssertGreaterThan(crop.right, 0.83)
        XCTAssertGreaterThan(crop.bottom, 0.78)
    }

    func testHuffCdicDecoderAndStripTrailingEntries() throws {
        // Construct minimal valid HUFF + CDIC records matching Kindle compression 17480
        var huff = [UInt8](repeating: 0, count: 24 + 256 * 4 + 64 * 4)
        let huffMagic = Array("HUFF".utf8)
        for i in 0..<4 { huff[i] = huffMagic[i] }
        writeU32BE(&huff, offset: 8, value: 24)
        writeU32BE(&huff, offset: 12, value: UInt32(24 + 256 * 4))

        // Entry 0 (code length = 8, term = true, maxCode prefix = 0 -> dict index 0)
        // Dict1 layout: ((rawMax << 8) | (term ? 0x80 : 0) | codeLen)
        for prefix in 0..<256 {
            let entryVal: UInt32 = (0 << 8) | 0x80 | 8
            writeU32BE(&huff, offset: 24 + prefix * 4, value: entryVal)
        }
        // dict2[0..63] unused when term=true, populate cleanly
        let dict2Start = 24 + 256 * 4
        for codeLen in 1...32 {
            let minOff = dict2Start + (codeLen - 1) * 8
            writeU32BE(&huff, offset: minOff, value: 0)
            writeU32BE(&huff, offset: minOff + 4, value: 0xFFFF_FFFF)
        }

        // Minimal CDIC with 1 dictionary entry = "OK" (len=2, isFinal=0x8000 -> 0x8002)
        var cdic = [UInt8](repeating: 0, count: 22)
        let cdicMagic = Array("CDIC".utf8)
        for i in 0..<4 { cdic[i] = cdicMagic[i] }
        writeU32BE(&cdic, offset: 4, value: 16)
        writeU32BE(&cdic, offset: 8, value: 1) // 1 entry
        writeU32BE(&cdic, offset: 12, value: 4) // 4 bits -> 16 entries per cdic
        writeU16BE(&cdic, offset: 16, value: 2) // offset of entry[0] relative to payload index 16
        writeU16BE(&cdic, offset: 18, value: 0x8002) // final leaf, length 2
        cdic[20] = 0x4F // 'O'
        cdic[21] = 0x4B // 'K'

        let decoder = try HuffCdicDecoder(huffRecord: Data(huff), cdicRecords: [Data(cdic)])
        let decoded = try decoder.decompress(Data([0x00, 0x00]))
        XCTAssertEqual(String(data: decoded, encoding: .utf8), "OKOK")

        // Verify trailing extraDataFlags stripping (bit 0 = multibyte overlap length)
        let rec3 = Data([0x41, 0x42, 0x01]) // (rec[end-1] & 3)+1 == 2 -> leaves 1 byte "A"
        let stripped = HuffCdicDecoder.stripTrailingEntries(rec3, extraDataFlags: 1)
        XCTAssertEqual(stripped, Data([0x41]))
    }

    func testEpubParserExtractsStoredEpubWithPreorderNcxTocAndSearch() throws {
        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("InkReaderTest_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpRoot) }
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)

        let containerXml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
        let opfXml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package version="2.0" xmlns="http://www.idpf.org/2007/opf">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Truyện Kiều Test</dc:title>
            <dc:creator>Nguyễn Du</dc:creator>
          </metadata>
          <manifest>
            <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
            <item id="ch1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>
            <item id="ch2" href="Text/ch2.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine toc="ncx">
            <itemref idref="ch1"/>
            <itemref idref="ch2"/>
          </spine>
        </package>
        """
        let ncxXml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <navMap>
            <navPoint id="p1" playOrder="1">
              <navLabel><text>Phần 1: Khởi đầu</text></navLabel>
              <content src="Text/ch1.xhtml"/>
              <navPoint id="c1" playOrder="2">
                <navLabel><text>Mục con: Trăm năm</text></navLabel>
                <content src="Text/ch2.xhtml"/>
              </navPoint>
            </navPoint>
          </navMap>
        </ncx>
        """
        let ch1Html = "<html><body><h1>Mở đầu</h1><p>Trăm năm trong cõi người ta.</p></body></html>"
        let ch2Html = "<html><body><h2>Tiếp theo</h2><p>Chữ tài chữ mệnh khéo là ghét nhau.</p></body></html>"

        let zipData = buildStoredZip(entries: [
            ("mimetype", Data("application/epub+zip".utf8)),
            ("META-INF/container.xml", Data(containerXml.utf8)),
            ("OEBPS/content.opf", Data(opfXml.utf8)),
            ("OEBPS/toc.ncx", Data(ncxXml.utf8)),
            ("OEBPS/Text/ch1.xhtml", Data(ch1Html.utf8)),
            ("OEBPS/Text/ch2.xhtml", Data(ch2Html.utf8))
        ])

        let epubURL = tmpRoot.appendingPathComponent("test.epub")
        let extractDir = tmpRoot.appendingPathComponent("out")
        try zipData.write(to: epubURL)

        let parsed = try EpubParser().parse(bookURL: epubURL, outputDir: extractDir, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.title, "Truyện Kiều Test")
        XCTAssertEqual(parsed.author, "Nguyễn Du")
        XCTAssertEqual(parsed.chapters.count, 2)
        // Verify preorder nested NCX emission: parent comes BEFORE nested child!
        XCTAssertEqual(parsed.toc.map(\.title), ["Phần 1: Khởi đầu", "Mục con: Trăm năm"])

        let searchHits = BookTextSearcher.searchChapters(bookDir: extractDir, chapters: parsed.chapters, query: "chữ mệnh")
        XCTAssertEqual(searchHits.count, 1)
        XCTAssertEqual(searchHits[0].unitIndex, 1)
    }

    func testAzw3ParserParsesMinimalUncompressedBookMobi() throws {
        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("InkReaderAzw3_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpRoot) }
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)

        let htmlPayload = Data("<html><body><h1>Chương Một</h1><p>Nội dung AZW3 thuần Swift.</p></body></html>".utf8)
        let titleBytes = Array("Sách AZW3 Test".utf8)

        var rec0 = [UInt8](repeating: 0, count: 16 + 116 + titleBytes.count)
        writeU16BE(&rec0, offset: 0, value: UInt16(Azw3Parser.compressionNone))
        writeU16BE(&rec0, offset: 8, value: 1) // 1 text record
        writeU16BE(&rec0, offset: 12, value: 0) // DRM none
        let mobiMagic = Array("MOBI".utf8)
        for i in 0..<4 { rec0[16 + i] = mobiMagic[i] }
        writeU32BE(&rec0, offset: 20, value: 116) // mobi header len
        writeU32BE(&rec0, offset: 28, value: 65001) // UTF-8
        writeU32BE(&rec0, offset: 84, value: UInt32(16 + 116)) // fullNameOffset
        writeU32BE(&rec0, offset: 88, value: UInt32(titleBytes.count))
        for i in 0..<titleBytes.count { rec0[16 + 116 + i] = titleBytes[i] }

        let rec0Data = Data(rec0)
        let headerSize = 78 + 2 * 8
        let rec0Off = headerSize
        let rec1Off = rec0Off + rec0Data.count

        var pdb = [UInt8](repeating: 0, count: headerSize)
        let bookMobi = Array("BOOKMOBI".utf8)
        for i in 0..<8 { pdb[60 + i] = bookMobi[i] }
        writeU16BE(&pdb, offset: 76, value: 2)
        writeU32BE(&pdb, offset: 78, value: UInt32(rec0Off))
        writeU32BE(&pdb, offset: 86, value: UInt32(rec1Off))

        var fullFile = Data(pdb)
        fullFile.append(rec0Data)
        fullFile.append(htmlPayload)

        let azwURL = tmpRoot.appendingPathComponent("sample.azw3")
        let outDir = tmpRoot.appendingPathComponent("azw_out")
        try fullFile.write(to: azwURL)

        let parsed = try Azw3Parser().parse(bookURL: azwURL, outputDir: outDir, fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.format, .azw3)
        XCTAssertEqual(parsed.title, "Sách AZW3 Test")
        XCTAssertGreaterThanOrEqual(parsed.chapters.count, 1)
    }

    // MARK: - Synthetic Test Helpers

    private func buildStoredZip(entries: [(name: String, data: Data)]) -> Data {
        var zip = Data()
        var centralDir = Data()

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let localOffset = UInt32(zip.count)
            let payloadSize = UInt32(entry.data.count)

            // Local file header (30 bytes)
            zip.appendU32LE(0x04034B50)
            zip.appendU16LE(20)
            zip.appendU16LE(0)
            zip.appendU16LE(0) // method 0 stored
            zip.appendU16LE(0)
            zip.appendU16LE(0)
            zip.appendU32LE(0) // crc unused in stored extractor test
            zip.appendU32LE(payloadSize)
            zip.appendU32LE(payloadSize)
            zip.appendU16LE(UInt16(nameData.count))
            zip.appendU16LE(0)
            zip.append(nameData)
            zip.append(entry.data)

            // Central directory entry (46 bytes)
            centralDir.appendU32LE(0x02014B50)
            centralDir.appendU16LE(20)
            centralDir.appendU16LE(20)
            centralDir.appendU16LE(0)
            centralDir.appendU16LE(0)
            centralDir.appendU16LE(0)
            centralDir.appendU16LE(0)
            centralDir.appendU32LE(0)
            centralDir.appendU32LE(payloadSize)
            centralDir.appendU32LE(payloadSize)
            centralDir.appendU16LE(UInt16(nameData.count))
            centralDir.appendU16LE(0)
            centralDir.appendU16LE(0)
            centralDir.appendU16LE(0)
            centralDir.appendU16LE(0)
            centralDir.appendU32LE(0)
            centralDir.appendU32LE(localOffset)
            centralDir.append(nameData)
        }

        let cdOffset = UInt32(zip.count)
        let cdSize = UInt32(centralDir.count)
        zip.append(centralDir)

        // End of central directory (22 bytes)
        zip.appendU32LE(0x06054B50)
        zip.appendU16LE(0)
        zip.appendU16LE(0)
        zip.appendU16LE(UInt16(entries.count))
        zip.appendU16LE(UInt16(entries.count))
        zip.appendU32LE(cdSize)
        zip.appendU32LE(cdOffset)
        zip.appendU16LE(0)
        return zip
    }

    private func writeU16BE(_ buf: inout [UInt8], offset: Int, value: UInt16) {
        buf[offset] = UInt8((value >> 8) & 0xFF)
        buf[offset + 1] = UInt8(value & 0xFF)
    }

    private func writeU32BE(_ buf: inout [UInt8], offset: Int, value: UInt32) {
        buf[offset] = UInt8((value >> 24) & 0xFF)
        buf[offset + 1] = UInt8((value >> 16) & 0xFF)
        buf[offset + 2] = UInt8((value >> 8) & 0xFF)
        buf[offset + 3] = UInt8(value & 0xFF)
    }
}

private extension Data {
    mutating func appendU16LE(_ v: UInt16) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
    }

    mutating func appendU32LE(_ v: UInt32) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8((v >> 16) & 0xFF))
        append(UInt8((v >> 24) & 0xFF))
    }
}
