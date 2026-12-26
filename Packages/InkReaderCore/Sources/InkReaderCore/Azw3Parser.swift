import Foundation

/// Pure-Swift DRM-free AZW3 (KF8) / MOBI parser supporting uncompressed, PalmDOC LZ77,
/// and HUFF/CDIC (17480) records cleanly on iOS & macOS.
public final class Azw3Parser {
    public static let compressionNone = 1
    public static let compressionPalmDoc = 2
    public static let compressionHuffCdic = 17480

    private struct MobiMetadata {
        var title: String
        var author: String
        var textEncoding: Int
        var firstImageIndex: Int
        var coverOffset: Int
        var huffRecordOffset: Int
        var huffRecordCount: Int
        var extraDataFlags: Int
    }

    public init() {}

    public func parse(bookURL: URL, outputDir: URL, fallbackTitle: String) throws -> ParsedBook {
        let bytes = try [UInt8](Data(contentsOf: bookURL, options: [.mappedIfSafe]))
        guard bytes.count >= 78 else {
            throw BookParseError.corruptedFile("Tệp AZW3 quá nhỏ hoặc bị hỏng")
        }

        let pdbType = readAscii(bytes, offset: 60, length: 8)
        guard pdbType == "BOOKMOBI" else {
            throw BookParseError.unsupportedFormat("Không phải định dạng Kindle BOOKMOBI/AZW3 hợp lệ (\(pdbType))")
        }

        let recordCount = readU16(bytes, offset: 76)
        guard recordCount >= 2, bytes.count >= 78 + recordCount * 8 else {
            throw BookParseError.corruptedFile("Bảng record PalmDB không hợp lệ")
        }

        var recordOffsets: [Int] = []
        recordOffsets.reserveCapacity(recordCount)
        for i in 0..<recordCount {
            recordOffsets.append(Int(readU32(bytes, offset: 78 + i * 8)))
        }

        func recordSlice(_ index: Int) throws -> Data {
            let start = recordOffsets[index]
            let end = (index + 1 < recordCount) ? recordOffsets[index + 1] : bytes.count
            guard start >= 0, end >= start, end <= bytes.count else {
                throw BookParseError.corruptedFile("Record \(index) vượt ngoài kích thước tệp")
            }
            return Data(bytes[start..<end])
        }

        var baseHeaderRecordIndex = 0
        for i in 1..<recordCount {
            let rec = try recordSlice(i)
            if rec.count == 8 && String(data: rec, encoding: .ascii) == "BOUNDARY" && i + 1 < recordCount {
                baseHeaderRecordIndex = i + 1
                break
            }
        }

        let headerRec = try recordSlice(baseHeaderRecordIndex)
        guard headerRec.count >= 16 else {
            throw BookParseError.corruptedFile("PalmDOC header không hợp lệ")
        }
        let headerBytes = [UInt8](headerRec)
        let compression = readU16(headerBytes, offset: 0)
        let textRecordCount = readU16(headerBytes, offset: 8)
        let encryptionType = readU16(headerBytes, offset: 12)

        guard encryptionType == 0 else {
            throw BookParseError.drmProtected(
                "Tệp AZW3 này có khóa DRM (mã \(encryptionType)). Hãy dùng bản không DRM hoặc chuyển sang EPUB."
            )
        }

        guard compression == Self.compressionNone ||
              compression == Self.compressionPalmDoc ||
              compression == Self.compressionHuffCdic else {
            throw BookParseError.unsupportedCompression("Kiểu nén PalmDOC không hỗ trợ: \(compression)")
        }

        let metadata = parseMobiAndExthMetadata(headerBytes, fallbackTitle: fallbackTitle)
        let encoding: String.Encoding = (metadata.textEncoding == 65001) ? .utf8 : .windowsCP1252

        let huffDecoder: HuffCdicDecoder?
        if compression == Self.compressionHuffCdic {
            huffDecoder = try buildHuffDecoder(
                baseHeaderRecordIndex: baseHeaderRecordIndex,
                recordCount: recordCount,
                huffOffset: metadata.huffRecordOffset,
                huffCount: metadata.huffRecordCount,
                readRecord: recordSlice
            )
        } else {
            huffDecoder = nil
        }

        var textData = Data()
        let firstTextIndex = baseHeaderRecordIndex + 1
        let lastTextIndex = min(recordCount, firstTextIndex + textRecordCount)
        for idx in firstTextIndex..<lastTextIndex {
            let raw = HuffCdicDecoder.stripTrailingEntries(try recordSlice(idx), extraDataFlags: metadata.extraDataFlags)
            switch compression {
            case Self.compressionNone:
                textData.append(raw)
            case Self.compressionPalmDoc:
                textData.append(Self.decompressPalmDoc(raw))
            case Self.compressionHuffCdic:
                textData.append(try huffDecoder!.decompress(raw))
            default:
                textData.append(raw)
            }
        }

        let fullHtml = String(data: textData, encoding: encoding)
            ?? String(decoding: textData, as: UTF8.self)
        guard !fullHtml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BookParseError.corruptedFile("Không giải mã được nội dung văn bản AZW3")
        }

        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        let coverFileName = try extractCoverImage(
            recordCount: recordCount,
            baseHeaderRecordIndex: baseHeaderRecordIndex,
            firstImageIndex: metadata.firstImageIndex,
            coverOffset: metadata.coverOffset,
            outputDir: outputDir,
            readRecord: recordSlice
        )

        let chunks = splitIntoChapters(fullHtml)
        var chapters: [ReflowableChapter] = []
        chapters.reserveCapacity(chunks.count)
        for (index, htmlChunk) in chunks.enumerated() {
            let relPath = String(format: "chapter_%03d.html", index)
            let wrapped = wrapAsHtmlDocument(htmlChunk, bookTitle: metadata.title, partNumber: index + 1)
            let outURL = outputDir.appendingPathComponent(relPath)
            try wrapped.write(to: outURL, atomically: true, encoding: .utf8)
            chapters.append(
                ReflowableChapter(
                    index: index,
                    title: extractChapterTitle(htmlChunk) ?? "Phần \(index + 1)",
                    href: relPath,
                    relativePath: relPath
                )
            )
        }

        return ParsedBook(
            title: metadata.title,
            author: metadata.author,
            format: .azw3,
            coverFileName: coverFileName,
            totalUnits: chapters.count,
            chapters: chapters,
            toc: chapters.map { TocItem(title: $0.title, unitIndex: $0.index, href: $0.href) }
        )
    }

    private func buildHuffDecoder(
        baseHeaderRecordIndex: Int,
        recordCount: Int,
        huffOffset: Int,
        huffCount: Int,
        readRecord: (Int) throws -> Data
    ) throws -> HuffCdicDecoder {
        guard huffOffset >= 0, huffCount >= 2 else {
            throw BookParseError.corruptedFile("Thiếu bảng HUFF/CDIC trong header AZW3")
        }
        var candidates = [baseHeaderRecordIndex + huffOffset]
        if huffOffset != baseHeaderRecordIndex + huffOffset {
            candidates.append(huffOffset)
        }
        var resolvedStart: Int?
        for idx in candidates where idx >= 0 && idx + huffCount <= recordCount {
            let rec = [UInt8](try readRecord(idx))
            if rec.count >= 24 && readAscii(rec, offset: 0, length: 4) == "HUFF" {
                resolvedStart = idx
                break
            }
        }
        guard let start = resolvedStart else {
            throw BookParseError.corruptedFile("Không tìm thấy record HUFF hợp lệ tại offset \(huffOffset)")
        }
        let huffRecord = try readRecord(start)
        let cdics = try (1..<huffCount).map { try readRecord(start + $0) }
        return try HuffCdicDecoder(huffRecord: huffRecord, cdicRecords: cdics)
    }

    private func parseMobiAndExthMetadata(_ headerRec: [UInt8], fallbackTitle: String) -> MobiMetadata {
        var meta = MobiMetadata(
            title: fallbackTitle,
            author: "Không rõ tác giả",
            textEncoding: 65001,
            firstImageIndex: -1,
            coverOffset: -1,
            huffRecordOffset: -1,
            huffRecordCount: 0,
            extraDataFlags: 0
        )
        guard headerRec.count >= 132, readAscii(headerRec, offset: 16, length: 4) == "MOBI" else {
            return meta
        }

        let mobiHeaderLength = Int(readU32(headerRec, offset: 20))
        meta.textEncoding = Int(readU32(headerRec, offset: 28))
        let charset: String.Encoding = (meta.textEncoding == 65001) ? .utf8 : .windowsCP1252

        let fullNameOffset = Int(readU32(headerRec, offset: 84))
        let fullNameLength = Int(readU32(headerRec, offset: 88))
        if fullNameOffset >= 0, fullNameLength > 0, fullNameOffset + fullNameLength <= headerRec.count {
            let candidate = String(bytes: headerRec[fullNameOffset..<(fullNameOffset + fullNameLength)], encoding: charset)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let candidate, !candidate.isEmpty { meta.title = candidate }
        }

        meta.firstImageIndex = Int(Int32(bitPattern: readU32(headerRec, offset: 108)))
        if headerRec.count >= 120 {
            meta.huffRecordOffset = Int(Int32(bitPattern: readU32(headerRec, offset: 112)))
            meta.huffRecordCount = Int(readU32(headerRec, offset: 116))
        }
        if mobiHeaderLength >= 0xE4 && headerRec.count >= 244 {
            meta.extraDataFlags = readU16(headerRec, offset: 242)
        }

        let exthFlags = readU32(headerRec, offset: 128)
        let exthStart = 16 + mobiHeaderLength
        if (exthFlags & 0x40) != 0,
           exthStart + 12 <= headerRec.count,
           readAscii(headerRec, offset: exthStart, length: 4) == "EXTH" {
            let exthCount = Int(readU32(headerRec, offset: exthStart + 8))
            var pos = exthStart + 12
            for _ in 0..<exthCount {
                guard pos + 8 <= headerRec.count else { break }
                let tag = readU32(headerRec, offset: pos)
                let len = Int(readU32(headerRec, offset: pos + 4))
                guard len >= 8, pos + len <= headerRec.count else { break }
                let valueSlice = Array(headerRec[(pos + 8)..<(pos + len)])
                switch tag {
                case 100:
                    if let s = String(bytes: valueSlice, encoding: charset)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                        meta.author = s
                    }
                case 503:
                    if let s = String(bytes: valueSlice, encoding: charset)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                        meta.title = s
                    }
                case 201 where valueSlice.count >= 4:
                    meta.coverOffset = Int(Int32(bitPattern: readU32(valueSlice, offset: 0)))
                default:
                    break
                }
                pos += len
            }
        }
        return meta
    }

    private func extractCoverImage(
        recordCount: Int,
        baseHeaderRecordIndex: Int,
        firstImageIndex: Int,
        coverOffset: Int,
        outputDir: URL,
        readRecord: (Int) throws -> Data
    ) throws -> String? {
        guard firstImageIndex >= 0, coverOffset >= 0 else { return nil }
        var candidates = [baseHeaderRecordIndex + firstImageIndex + coverOffset]
        if baseHeaderRecordIndex != 0 {
            candidates.append(firstImageIndex + coverOffset)
        }
        for idx in candidates where idx >= 0 && idx < recordCount {
            let img = try readRecord(idx)
            let b = [UInt8](img.prefix(8))
            let ext: String
            if b.count >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF {
                ext = "jpg"
            } else if b.count >= 4 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 {
                ext = "png"
            } else {
                continue
            }
            let fileName = "cover.\(ext)"
            try img.write(to: outputDir.appendingPathComponent(fileName), options: .atomic)
            return fileName
        }
        return nil
    }

    private func splitIntoChapters(_ rawHtml: String) -> [String] {
        if let regex = try? NSRegularExpression(pattern: "<mbp:pagebreak\\s*/?>", options: [.caseInsensitive]) {
            let ns = rawHtml as NSString
            let ranges = regex.matches(in: rawHtml, range: NSRange(location: 0, length: ns.length))
            if !ranges.isEmpty {
                var parts: [String] = []
                var lastEnd = 0
                for m in ranges {
                    let sub = ns.substring(with: NSRange(location: lastEnd, length: m.range.location - lastEnd))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !sub.isEmpty { parts.append(sub) }
                    lastEnd = m.range.location + m.range.length
                }
                let tail = ns.substring(from: lastEnd).trimmingCharacters(in: .whitespacesAndNewlines)
                if !tail.isEmpty { parts.append(tail) }
                if parts.count > 1 { return parts }
            }
        }
        if let endRegex = try? NSRegularExpression(pattern: "</html>", options: [.caseInsensitive]) {
            let ns = rawHtml as NSString
            let matches = endRegex.matches(in: rawHtml, range: NSRange(location: 0, length: ns.length))
            if matches.count > 1 {
                var parts: [String] = []
                var lastStart = 0
                for m in matches {
                    let end = m.range.location + m.range.length
                    let sub = ns.substring(with: NSRange(location: lastStart, length: end - lastStart))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !sub.isEmpty { parts.append(sub) }
                    lastStart = end
                }
                if parts.count > 1 { return parts }
            }
        }
        return [rawHtml]
    }

    private func extractChapterTitle(_ html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "<h[1-3][^>]*>(.*?)</h[1-3]>", options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let rawTitle = ns.substring(with: match.range(at: 1))
        let stripped = rawTitle.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : String(stripped.prefix(80))
    }

    private func wrapAsHtmlDocument(_ chunk: String, bookTitle: String, partNumber: Int) -> String {
        if chunk.range(of: "<html", options: .caseInsensitive) != nil {
            return chunk
        }
        return """
        <!DOCTYPE html>
        <html lang="vi">
        <head>
          <meta charset="utf-8" />
          <title>\(bookTitle) — Phần \(partNumber)</title>
        </head>
        <body>
        \(chunk)
        </body>
        </html>
        """
    }

    private func readU16(_ bytes: [UInt8], offset: Int) -> Int {
        (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
    }

    private func readU32(_ bytes: [UInt8], offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) |
        (UInt32(bytes[offset + 1]) << 16) |
        (UInt32(bytes[offset + 2]) << 8) |
        UInt32(bytes[offset + 3])
    }

    private func readAscii(_ bytes: [UInt8], offset: Int, length: Int) -> String {
        String(bytes: bytes[offset..<(offset + length)], encoding: .ascii) ?? ""
    }

    public static func decompressPalmDoc(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count * 2)
        var i = 0
        while i < bytes.count {
            let b = Int(bytes[i])
            i += 1
            if b == 0x00 || (0x09...0x7F).contains(b) {
                out.append(UInt8(b))
            } else if (0x01...0x08).contains(b) {
                for _ in 0..<b {
                    if i < bytes.count {
                        out.append(bytes[i])
                        i += 1
                    }
                }
            } else if (0x80...0xBF).contains(b) {
                if i >= bytes.count { break }
                let next = Int(bytes[i])
                i += 1
                let pair = (b << 8) | next
                let distance = (pair >> 3) & 0x07FF
                let length = (pair & 0x07) + 3
                if distance <= 0 { continue }
                for _ in 0..<length {
                    let srcIdx = out.count - distance
                    if srcIdx >= 0 && srcIdx < out.count {
                        out.append(out[srcIdx])
                    }
                }
            } else {
                out.append(UInt8(ascii: " "))
                out.append(UInt8(b ^ 0x80))
            }
        }
        return Data(out)
    }
}
