import Foundation

public enum FormatDetector {
    private static let pdfMagic: [UInt8] = Array("%PDF-".utf8)
    private static let zipMagic: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
    private static let mobiMagic: [UInt8] = Array("BOOKMOBI".utf8)

    public static func detect(fileName: String, headerBytes: Data) -> BookFormat? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if let byExt = BookFormat.fromExtension(ext) {
            return byExt
        }

        let bytes = [UInt8](headerBytes.prefix(128))
        if bytes.count >= pdfMagic.count && Array(bytes[0..<pdfMagic.count]) == pdfMagic {
            return .pdf
        }
        if bytes.count >= zipMagic.count && Array(bytes[0..<zipMagic.count]) == zipMagic {
            return .epub
        }
        if bytes.count >= 68 && Array(bytes[60..<68]) == mobiMagic {
            return .azw3
        }
        return nil
    }
}
