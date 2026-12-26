import Foundation

/// Pure-Swift decoder for Kindle / Mobipocket HUFF/CDIC compression (type 17480).
public final class HuffCdicDecoder {
    private var dict1CodeLen = [Int](repeating: 0, count: 256)
    private var dict1Term = [Bool](repeating: false, count: 256)
    private var dict1MaxCode = [UInt64](repeating: 0, count: 256)

    // 1-indexed by code length (1...32)
    private var minCodes = [UInt64](repeating: 0, count: 33)
    private var maxCodes = [UInt64](repeating: 0, count: 33)

    private let entriesPerCdic: Int
    private var dictionaries: [[CdicEntry]]

    private final class CdicEntry {
        var bytes: [UInt8]
        var isExpanded: Bool
        init(bytes: [UInt8], isExpanded: Bool) {
            self.bytes = bytes
            self.isExpanded = isExpanded
        }
    }

    private static let maxRecursionDepth = 32

    public init(huffRecord: Data, cdicRecords: [Data]) throws {
        let huffBytes = [UInt8](huffRecord)
        guard huffBytes.count >= 24, Self.readAscii(huffBytes, offset: 0, length: 4) == "HUFF" else {
            throw BookParseError.corruptedFile("Record HUFF không hợp lệ hoặc bị hỏng")
        }
        let off1 = Int(Self.readU32(huffBytes, offset: 8))
        let off2 = Int(Self.readU32(huffBytes, offset: 12))

        guard off1 >= 0, off1 + 256 * 4 <= huffBytes.count else {
            throw BookParseError.corruptedFile("Bảng dict1 trong record HUFF bị thiếu dữ liệu")
        }
        guard off2 >= 0, off2 + 64 * 4 <= huffBytes.count else {
            throw BookParseError.corruptedFile("Bảng dict2 trong record HUFF bị thiếu dữ liệu")
        }

        for i in 0..<256 {
            let v = Self.readU32(huffBytes, offset: off1 + i * 4)
            let codeLen = Int(v & 0x1F)
            let term = (v & 0x80) != 0
            let rawMax = v >> 8
            dict1CodeLen[i] = codeLen
            dict1Term[i] = term
            if (1...32).contains(codeLen) {
                dict1MaxCode[i] = ((rawMax &+ 1) << (32 - codeLen)) &- 1
            } else {
                dict1MaxCode[i] = 0
            }
        }

        for len in 1...32 {
            let rawMin = Self.readU32(huffBytes, offset: off2 + (len - 1) * 8)
            let rawMax = Self.readU32(huffBytes, offset: off2 + (len - 1) * 8 + 4)
            let shift = 32 - len
            minCodes[len] = rawMin << shift
            maxCodes[len] = ((rawMax &+ 1) << shift) &- 1
        }

        guard !cdicRecords.isEmpty else {
            throw BookParseError.corruptedFile("Thiếu record CDIC cho dữ liệu nén HUFF/CDIC")
        }

        var bitsWidth = 0
        var totalPhrases = 0
        var parsedDicts: [[CdicEntry]] = []

        for (recordIdx, cdicData) in cdicRecords.enumerated() {
            let cdic = [UInt8](cdicData)
            guard cdic.count >= 16, Self.readAscii(cdic, offset: 0, length: 4) == "CDIC" else {
                throw BookParseError.corruptedFile("Record CDIC #\(recordIdx) không hợp lệ")
            }
            let headerLen = Int(Self.readU32(cdic, offset: 4))
            let phrases = Int(Self.readU32(cdic, offset: 8))
            let bits = Int(Self.readU32(cdic, offset: 12))
            if recordIdx == 0 {
                totalPhrases = phrases
                bitsWidth = bits
            }
            guard (1...20).contains(bitsWidth) else {
                throw BookParseError.corruptedFile("Giá trị entryBits không hợp lệ trong CDIC: \(bitsWidth)")
            }
            let perDict = 1 << bitsWidth
            let count = max(0, min(perDict, totalPhrases - recordIdx * perDict))
            guard headerLen >= 0, headerLen + count * 2 <= cdic.count else {
                throw BookParseError.corruptedFile("Bảng offset trong CDIC #\(recordIdx) bị cắt cụt")
            }

            var list: [CdicEntry] = []
            list.reserveCapacity(count)
            for i in 0..<count {
                let relOffset = Self.readU16(cdic, offset: headerLen + i * 2)
                let entryPos = headerLen + relOffset
                guard entryPos + 2 <= cdic.count else {
                    throw BookParseError.corruptedFile("Mục CDIC vượt ngoài kích thước record")
                }
                let blen = Self.readU16(cdic, offset: entryPos)
                let sliceLen = blen & 0x7FFF
                let isFinal = (blen & 0x8000) != 0
                let dataStart = entryPos + 2
                let dataEnd = dataStart + sliceLen
                guard dataEnd <= cdic.count else {
                    throw BookParseError.corruptedFile("Dữ liệu mục CDIC vượt ngoài kích thước record")
                }
                list.append(CdicEntry(bytes: Array(cdic[dataStart..<dataEnd]), isExpanded: isFinal))
            }
            parsedDicts.append(list)
        }

        self.entriesPerCdic = 1 << bitsWidth
        self.dictionaries = parsedDicts
    }

    public func decompress(_ data: Data) throws -> Data {
        let out = try unpack([UInt8](data), depth: 0)
        return Data(out)
    }

    private func unpack(_ data: [UInt8], depth: Int) throws -> [UInt8] {
        guard depth <= Self.maxRecursionDepth else {
            throw BookParseError.corruptedFile("Độ sâu giải nén HUFF/CDIC vượt quá giới hạn an toàn")
        }
        let bitCount = data.count * 8
        if bitCount == 0 { return [] }

        let padded = data + [UInt8](repeating: 0, count: 8)
        var out: [UInt8] = []
        out.reserveCapacity(data.count * 3)

        var bitPos = 0
        while bitPos < bitCount {
            let word = read32BitsAt(padded, bitPos: bitPos)
            let prefix = Int((word >> 24) & 0xFF)
            var codeLen = dict1CodeLen[prefix]
            var maxCode = dict1MaxCode[prefix]

            if !dict1Term[prefix] {
                if codeLen <= 0 { codeLen = 1 }
                while codeLen <= 32 && word < minCodes[codeLen] {
                    codeLen += 1
                }
                if codeLen > 32 {
                    throw BookParseError.corruptedFile("Không tìm thấy mã Huffman hợp lệ khi giải nén AZW3")
                }
                maxCode = maxCodes[codeLen]
            }

            guard (1...32).contains(codeLen) else {
                throw BookParseError.corruptedFile("Độ dài mã Huffman không hợp lệ: \(codeLen)")
            }

            bitPos += codeLen
            if bitPos > bitCount { break }

            let dictIndex = Int((maxCode &- word) >> (32 - codeLen))
            let entry = try resolveEntry(dictIndex)
            if !entry.isExpanded {
                entry.isExpanded = true
                entry.bytes = try unpack(entry.bytes, depth: depth + 1)
            }
            out.append(contentsOf: entry.bytes)
        }
        return out
    }

    private func resolveEntry(_ dictIndex: Int) throws -> CdicEntry {
        guard dictIndex >= 0 else {
            throw BookParseError.corruptedFile("Chỉ số từ điển CDIC âm: \(dictIndex)")
        }
        let cdicIndex = dictIndex / entriesPerCdic
        let localIndex = dictIndex % entriesPerCdic
        guard cdicIndex < dictionaries.count else {
            throw BookParseError.corruptedFile("Không tìm thấy bucket CDIC #\(cdicIndex)")
        }
        let bucket = dictionaries[cdicIndex]
        guard localIndex < bucket.count else {
            throw BookParseError.corruptedFile("Không tìm thấy mục CDIC #\(localIndex) trong bucket #\(cdicIndex)")
        }
        return bucket[localIndex]
    }

    private func read32BitsAt(_ bytes: [UInt8], bitPos: Int) -> UInt64 {
        let byteIndex = bitPos >> 3
        let bitOffset = bitPos & 7
        var acc: UInt64 = 0
        for i in 0..<5 {
            acc = (acc << 8) | UInt64(bytes[byteIndex + i])
        }
        return (acc >> (8 - bitOffset)) & 0xFFFF_FFFF
    }

    public static func stripTrailingEntries(_ recordData: Data, extraDataFlags: Int) -> Data {
        if extraDataFlags == 0 || recordData.isEmpty { return recordData }
        let record = [UInt8](recordData)
        var end = record.count

        var flags = extraDataFlags >> 1
        while flags != 0 {
            if (flags & 1) != 0 {
                let entrySize = readTrailingVarLen(record, end: end)
                if entrySize <= 0 || entrySize > end { break }
                end -= entrySize
            }
            flags >>= 1
        }

        if (extraDataFlags & 1) != 0 && end > 0 {
            let multibyteSize = Int(record[end - 1] & 0x03) + 1
            if multibyteSize <= end {
                end -= multibyteSize
            }
        }

        return end == record.count ? recordData : Data(record[0..<end])
    }

    private static func readTrailingVarLen(_ data: [UInt8], end: Int) -> Int {
        var value = 0
        var shift = 0
        var idx = end - 1
        var bytesRead = 0
        while idx >= 0 && bytesRead < 4 {
            let b = Int(data[idx])
            value |= (b & 0x7F) << shift
            shift += 7
            bytesRead += 1
            idx -= 1
            if (b & 0x80) != 0 { break }
        }
        return value
    }

    private static func readU16(_ bytes: [UInt8], offset: Int) -> Int {
        (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
    }

    private static func readU32(_ bytes: [UInt8], offset: Int) -> UInt64 {
        (UInt64(bytes[offset]) << 24) |
        (UInt64(bytes[offset + 1]) << 16) |
        (UInt64(bytes[offset + 2]) << 8) |
        UInt64(bytes[offset + 3])
    }

    private static func readAscii(_ bytes: [UInt8], offset: Int, length: Int) -> String {
        String(bytes: bytes[offset..<(offset + length)], encoding: .ascii) ?? ""
    }
}
