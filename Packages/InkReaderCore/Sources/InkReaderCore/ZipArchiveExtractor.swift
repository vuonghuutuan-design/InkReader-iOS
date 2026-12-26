import Foundation
import Compression

/// Pure-Apple-framework ZIP archive extractor built on `Compression` (`COMPRESSION_ZLIB` raw DEFLATE)
/// with Zip-slip traversal validation and Central Directory parsing (no external ZIP SDK required).
public enum ZipArchiveExtractor {

    public static func extract(zipURL: URL, to destinationDir: URL) throws {
        let data = try Data(contentsOf: zipURL, options: [.mappedIfSafe])
        try extract(zipData: data, to: destinationDir)
    }

    public static func extract(zipData data: Data, to destinationDir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let destRoot = destinationDir.standardizedFileURL.resolvingSymlinksInPath()
        let destPrefix = destRoot.path.hasSuffix("/") ? destRoot.path : destRoot.path + "/"

        guard let eocdOffset = findEndOfCentralDirectory(in: data) else {
            throw BookParseError.corruptedFile("Tệp EPUB không đúng định dạng ZIP (thiếu EOCD)")
        }

        let cdEntryCount = Int(data.readUInt16LE(at: eocdOffset + 10))
        let cdOffset = Int(data.readUInt32LE(at: eocdOffset + 16))
        guard cdOffset >= 0, cdOffset < data.count else {
            throw BookParseError.corruptedFile("Bảng Central Directory trong EPUB bị hỏng")
        }

        var cursor = cdOffset
        for _ in 0..<cdEntryCount {
            guard cursor + 46 <= data.count, data.readUInt32LE(at: cursor) == 0x02014B50 else {
                break
            }

            let compressionMethod = data.readUInt16LE(at: cursor + 10)
            let compressedSize = Int(data.readUInt32LE(at: cursor + 20))
            let uncompressedSize = Int(data.readUInt32LE(at: cursor + 24))
            let fileNameLen = Int(data.readUInt16LE(at: cursor + 28))
            let extraLen = Int(data.readUInt16LE(at: cursor + 30))
            let commentLen = Int(data.readUInt16LE(at: cursor + 32))
            let localHeaderOffset = Int(data.readUInt32LE(at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + fileNameLen
            guard nameEnd <= data.count else {
                throw BookParseError.corruptedFile("Tên mục ZIP bị cắt cụt")
            }
            let entryName = String(data: data[nameStart..<nameEnd], encoding: .utf8)
                ?? String(data: data[nameStart..<nameEnd], encoding: .isoLatin1)
                ?? ""

            cursor = nameEnd + extraLen + commentLen

            if entryName.isEmpty { continue }

            // Guard against path traversal ("Zip Slip")
            let normalizedEntry = entryName.replacingOccurrences(of: "\\", with: "/")
            let targetURL = destRoot.appendingPathComponent(normalizedEntry).standardizedFileURL.resolvingSymlinksInPath()
            guard targetURL.path == destRoot.path || targetURL.path.hasPrefix(destPrefix) else {
                throw BookParseError.corruptedFile("Phát hiện đường dẫn không an toàn trong EPUB")
            }

            if normalizedEntry.hasSuffix("/") {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                continue
            }

            guard localHeaderOffset >= 0,
                  localHeaderOffset + 30 <= data.count,
                  data.readUInt32LE(at: localHeaderOffset) == 0x04034B50 else {
                throw BookParseError.corruptedFile("Local file header không hợp lệ trong EPUB")
            }

            let localNameLen = Int(data.readUInt16LE(at: localHeaderOffset + 26))
            let localExtraLen = Int(data.readUInt16LE(at: localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compressedSize
            guard dataStart >= 0, dataEnd <= data.count, dataEnd >= dataStart else {
                throw BookParseError.corruptedFile("Dữ liệu mục '\(entryName)' vượt kích thước EPUB")
            }

            let payloadSlice = data[dataStart..<dataEnd]
            let decoded: Data
            switch compressionMethod {
            case 0: // Stored (uncompressed)
                decoded = Data(payloadSlice)
            case 8: // Deflate (raw DEFLATE stream -> COMPRESSION_ZLIB in Apple Compression)
                decoded = try inflateRawDeflate(Data(payloadSlice), expectedSize: uncompressedSize)
            default:
                throw BookParseError.unsupportedCompression("Phương thức nén ZIP \(compressionMethod) chưa được hỗ trợ")
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try decoded.write(to: targetURL, options: .atomic)
        }
    }

    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let minOffset = max(0, data.count - 65_557)
        var pos = data.count - 22
        while pos >= minOffset {
            if data.readUInt32LE(at: pos) == 0x06054B50 {
                return pos
            }
            pos -= 1
        }
        return nil
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) throws -> Data {
        if compressed.isEmpty || expectedSize == 0 {
            return Data()
        }
        var capacity = max(expectedSize + 64, max(compressed.count * 4, 4096))
        for _ in 0..<5 {
            var dst = [UInt8](repeating: 0, count: capacity)
            let decodedCount = compressed.withUnsafeBytes { rawSrc -> Int in
                guard let base = rawSrc.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return dst.withUnsafeMutableBufferPointer { dstPtr -> Int in
                    guard let dstBase = dstPtr.baseAddress else { return 0 }
                    return compression_decode_buffer(
                        dstBase,
                        capacity,
                        base,
                        compressed.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            if decodedCount > 0 && decodedCount < capacity {
                return Data(dst.prefix(decodedCount))
            }
            if decodedCount == capacity {
                capacity *= 2
                continue
            }
            break
        }
        throw BookParseError.corruptedFile("Giải nén mục EPUB bị lỗi")
    }
}

private extension Data {
    func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset]) |
        (UInt32(self[offset + 1]) << 8) |
        (UInt32(self[offset + 2]) << 16) |
        (UInt32(self[offset + 3]) << 24)
    }
}
