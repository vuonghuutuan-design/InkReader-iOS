import Foundation

public enum BookFormat: String, Codable, CaseIterable, Sendable {
    case epub = "epub"
    case pdf = "pdf"
    case azw3 = "azw3"

    public var displayLabel: String {
        switch self {
        case .epub: return "EPUB"
        case .pdf: return "PDF"
        case .azw3: return "AZW3"
        }
    }

    public static func fromExtension(_ ext: String) -> BookFormat? {
        let clean = ext.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        switch clean {
        case "epub": return .epub
        case "pdf": return .pdf
        case "azw3", "mobi", "prc": return .azw3
        default: return nil
        }
    }
}

public enum ReadingStatus: String, Codable, CaseIterable, Sendable {
    case reading = "READING"
    case wantToRead = "WANT_TO_READ"
    case completed = "COMPLETED"

    public var label: String {
        switch self {
        case .reading: return "Đang đọc"
        case .wantToRead: return "Muốn đọc"
        case .completed: return "Đã xong"
        }
    }

    public static func fromName(_ name: String?) -> ReadingStatus {
        guard let name else { return .wantToRead }
        return Self.allCases.first { $0.rawValue.caseInsensitiveCompare(name) == .orderedSame } ?? .wantToRead
    }
}

public enum LibrarySortOption: String, Codable, CaseIterable, Sendable {
    case recent = "RECENT"
    case title = "TITLE"
    case author = "AUTHOR"
    case progress = "PROGRESS"
    case size = "SIZE"

    public var label: String {
        switch self {
        case .recent: return "Gần đây"
        case .title: return "Tên A–Z"
        case .author: return "Tác giả"
        case .progress: return "Tiến độ"
        case .size: return "Dung lượng"
        }
    }
}

public enum LibraryFilter: String, Codable, CaseIterable, Sendable {
    case all
    case reading
    case wantToRead
    case completed
    case favorite
    case onDrive

    public var label: String {
        switch self {
        case .all: return "Tất cả"
        case .reading: return "Đang đọc"
        case .wantToRead: return "Muốn đọc"
        case .completed: return "Đã xong"
        case .favorite: return "Yêu thích"
        case .onDrive: return "Từ Drive"
        }
    }
}

public enum HighlightColor: String, Codable, CaseIterable, Sendable {
    case yellow = "YELLOW"
    case green = "GREEN"
    case blue = "BLUE"
    case pink = "PINK"

    public var label: String {
        switch self {
        case .yellow: return "Vàng"
        case .green: return "Xanh lá"
        case .blue: return "Xanh dương"
        case .pink: return "Hồng"
        }
    }

    public var hex: String {
        switch self {
        case .yellow: return "#FFF3A1"
        case .green: return "#C6F0C2"
        case .blue: return "#BFDFFF"
        case .pink: return "#FFD1DC"
        }
    }

    public static func fromName(_ name: String) -> HighlightColor {
        Self.allCases.first { $0.rawValue.caseInsensitiveCompare(name) == .orderedSame } ?? .yellow
    }
}

public enum OLEDReaderTheme: String, Codable, CaseIterable, Sendable {
    case systemLight = "LIGHT"
    case sepia = "SEPIA"
    case einkPaper = "EINK"
    case twilight = "TWILIGHT"
    case oledPureBlack = "AMOLED_DARK"

    public var label: String {
        switch self {
        case .systemLight: return "Ngày"
        case .sepia: return "Giấy cũ"
        case .einkPaper: return "Giấy dịu mắt"
        case .twilight: return "Chạng vạng"
        case .oledPureBlack: return "Đêm OLED 1-nit"
        }
    }

    public var backgroundHex: String {
        switch self {
        case .systemLight: return "#FFFFFF"
        case .sepia: return "#F4ECD8"
        case .einkPaper: return "#F1F1EC"
        case .twilight: return "#252930"
        case .oledPureBlack: return "#000000"
        }
    }

    public var textHex: String {
        switch self {
        case .systemLight: return "#1C1B1A"
        case .sepia: return "#3E2F1C"
        case .einkPaper: return "#2B2B28"
        case .twilight: return "#D6D9DF"
        case .oledPureBlack: return "#D8D4CC"
        }
    }

    public var secondaryTextHex: String {
        switch self {
        case .systemLight: return "#5F5B55"
        case .sepia: return "#7A664D"
        case .einkPaper: return "#63635C"
        case .twilight: return "#959CA6"
        case .oledPureBlack: return "#8C877E"
        }
    }

    public var surfaceHex: String {
        switch self {
        case .systemLight: return "#F7F5F2"
        case .sepia: return "#ECE2CA"
        case .einkPaper: return "#E8E8E1"
        case .twilight: return "#2D323B"
        case .oledPureBlack: return "#0E0E0E"
        }
    }

    public var isDark: Bool {
        self == .twilight || self == .oledPureBlack
    }
}

public enum ReaderFontFamily: String, Codable, CaseIterable, Sendable {
    case serif = "SERIF"
    case sans = "SANS"
    case mono = "MONO"

    public var label: String {
        switch self {
        case .serif: return "Có chân (Serif)"
        case .sans: return "Không chân (Sans)"
        case .mono: return "Đều chữ (Mono)"
        }
    }
}

public enum PdfFitMode: String, Codable, CaseIterable, Sendable {
    case fitPage = "FIT_PAGE"
    case fitWidth = "FIT_WIDTH"

    public var label: String {
        switch self {
        case .fitPage: return "Vừa trang"
        case .fitWidth: return "Vừa ngang"
        }
    }
}

public enum ReadingMode: String, Codable, CaseIterable, Sendable {
    case paged = "PAGED"
    case verticalScroll = "VERTICAL_SCROLL"

    public var label: String {
        switch self {
        case .paged: return "Lật trang sách"
        case .verticalScroll: return "Cuộn dọc"
        }
    }
}

public enum TextAlignMode: String, Codable, CaseIterable, Sendable {
    case left = "LEFT"
    case justify = "JUSTIFY"

    public var label: String {
        switch self {
        case .left: return "Trái"
        case .justify: return "Đều"
        }
    }
}

public enum OrientationLock: String, Codable, CaseIterable, Sendable {
    case auto = "AUTO"
    case portrait = "PORTRAIT"
    case landscape = "LANDSCAPE"

    public var label: String {
        switch self {
        case .auto: return "Tự động"
        case .portrait: return "Khóa dọc"
        case .landscape: return "Khóa ngang"
        }
    }
}

public struct ReadingPreferences: Codable, Equatable, Sendable {
    public var theme: OLEDReaderTheme = .sepia
    public var fontSizePt: Int = 19
    public var lineHeight: Double = 1.55
    public var fontFamily: ReaderFontFamily = .serif
    public var boldWeightBoost: Int = 0
    public var marginHorizontalPt: Int = 20
    public var marginVerticalPt: Int = 14
    public var paragraphSpacingPt: Int = 12
    public var textAlignMode: TextAlignMode = .justify
    public var autoJoinBrokenLines: Bool = true
    public var readingMode: ReadingMode = .paged
    public var twoColumnsInLandscape: Bool = true
    public var pdfFitMode: PdfFitMode = .fitPage
    public var autoCropPdfMargins: Bool = true
    public var pdfNightInvertOnDarkTheme: Bool = true
    public var showFooterStatus: Bool = true
    public var dimmerAlpha: Double = 0.0
    public var readingRulerEnabled: Bool = false
    public var hapticsEnabled: Bool = true
    public var orientationLock: OrientationLock = .auto
    public var autoOpenLastBook: Bool = false

    public init() {}
}

public struct Book: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var author: String
    public var format: BookFormat
    public var localFileName: String
    public var coverFileName: String?
    public var extractedDirName: String?
    public var totalUnits: Int
    public var currentUnitIndex: Int
    public var progressInUnit: Double
    public var overallProgress: Double
    public var addedAtMs: Int64
    public var lastReadAtMs: Int64?
    public var readingStatus: ReadingStatus
    public var isFavorite: Bool
    public var deletedAtMs: Int64?
    public var readingTimeMs: Int64
    public var sourceFingerprint: String?
    public var driveFileId: String?
    public var driveSourceUrl: String?
    public var fileSizeBytes: Int64
    public var isDownloadedLocal: Bool
    public var shelfIds: [String]

    public init(
        id: String,
        title: String,
        author: String,
        format: BookFormat,
        localFileName: String,
        coverFileName: String? = nil,
        extractedDirName: String? = nil,
        totalUnits: Int = 1,
        currentUnitIndex: Int = 0,
        progressInUnit: Double = 0,
        overallProgress: Double = 0,
        addedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        lastReadAtMs: Int64? = nil,
        readingStatus: ReadingStatus = .wantToRead,
        isFavorite: Bool = false,
        deletedAtMs: Int64? = nil,
        readingTimeMs: Int64 = 0,
        sourceFingerprint: String? = nil,
        driveFileId: String? = nil,
        driveSourceUrl: String? = nil,
        fileSizeBytes: Int64 = 0,
        isDownloadedLocal: Bool = true,
        shelfIds: [String] = []
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.format = format
        self.localFileName = localFileName
        self.coverFileName = coverFileName
        self.extractedDirName = extractedDirName
        self.totalUnits = totalUnits
        self.currentUnitIndex = currentUnitIndex
        self.progressInUnit = progressInUnit
        self.overallProgress = overallProgress
        self.addedAtMs = addedAtMs
        self.lastReadAtMs = lastReadAtMs
        self.readingStatus = readingStatus
        self.isFavorite = isFavorite
        self.deletedAtMs = deletedAtMs
        self.readingTimeMs = readingTimeMs
        self.sourceFingerprint = sourceFingerprint
        self.driveFileId = driveFileId
        self.driveSourceUrl = driveSourceUrl
        self.fileSizeBytes = fileSizeBytes
        self.isDownloadedLocal = isDownloadedLocal
        self.shelfIds = shelfIds
    }
}

public struct Shelf: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var createdAtMs: Int64

    public init(id: String, name: String, createdAtMs: Int64) {
        self.id = id
        self.name = name
        self.createdAtMs = createdAtMs
    }
}

public struct TextReplacement: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var sourcePattern: String
    public var replacementText: String
    public var caseSensitive: Bool
    public var enabled: Bool
    public var createdAtMs: Int64

    public init(
        id: String = UUID().uuidString,
        sourcePattern: String,
        replacementText: String,
        caseSensitive: Bool = false,
        enabled: Bool = true,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.sourcePattern = sourcePattern
        self.replacementText = replacementText
        self.caseSensitive = caseSensitive
        self.enabled = enabled
        self.createdAtMs = createdAtMs
    }
}

public struct Bookmark: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let bookId: String
    public var unitIndex: Int
    public var progressInUnit: Double
    public var label: String
    public var createdAtMs: Int64

    public init(
        id: String = UUID().uuidString,
        bookId: String,
        unitIndex: Int,
        progressInUnit: Double,
        label: String,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.bookId = bookId
        self.unitIndex = unitIndex
        self.progressInUnit = progressInUnit
        self.label = label
        self.createdAtMs = createdAtMs
    }
}

public struct Highlight: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let bookId: String
    public var unitIndex: Int
    public var progressInUnit: Double
    public var selectedText: String
    public var note: String
    public var color: HighlightColor
    public var createdAtMs: Int64

    public init(
        id: String = UUID().uuidString,
        bookId: String,
        unitIndex: Int,
        progressInUnit: Double,
        selectedText: String,
        note: String,
        color: HighlightColor,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.bookId = bookId
        self.unitIndex = unitIndex
        self.progressInUnit = progressInUnit
        self.selectedText = selectedText
        self.note = note
        self.color = color
        self.createdAtMs = createdAtMs
    }
}

public struct TocItem: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(unitIndex)_\(title)_\(href ?? "")" }
    public let title: String
    public let unitIndex: Int
    public let href: String?

    public init(title: String, unitIndex: Int, href: String? = nil) {
        self.title = title
        self.unitIndex = unitIndex
        self.href = href
    }
}

public struct SearchResult: Identifiable, Equatable, Sendable {
    public let id = UUID().uuidString
    public let unitIndex: Int
    public let chapterTitle: String
    public let snippet: String
    public let progressInUnit: Double

    public init(unitIndex: Int, chapterTitle: String, snippet: String, progressInUnit: Double) {
        self.unitIndex = unitIndex
        self.chapterTitle = chapterTitle
        self.snippet = snippet
        self.progressInUnit = progressInUnit
    }
}

public struct ReflowableChapter: Identifiable, Codable, Equatable, Sendable {
    public var id: Int { index }
    public let index: Int
    public let title: String
    public let href: String
    public let relativePath: String

    public init(index: Int, title: String, href: String, relativePath: String) {
        self.index = index
        self.title = title
        self.href = href
        self.relativePath = relativePath
    }
}

public struct ParsedBook: Codable, Equatable, Sendable {
    public let title: String
    public let author: String
    public let format: BookFormat
    public let coverFileName: String?
    public let totalUnits: Int
    public let chapters: [ReflowableChapter]
    public let toc: [TocItem]

    public init(
        title: String,
        author: String,
        format: BookFormat,
        coverFileName: String? = nil,
        totalUnits: Int,
        chapters: [ReflowableChapter] = [],
        toc: [TocItem] = []
    ) {
        self.title = title
        self.author = author
        self.format = format
        self.coverFileName = coverFileName
        self.totalUnits = totalUnits
        self.chapters = chapters
        self.toc = toc
    }
}

public struct BackupOptions: Codable, Equatable, Sendable {
    public var includePreferences: Bool = true
    public var includeReplacements: Bool = true
    public var includeTrash: Bool = false

    public init(includePreferences: Bool = true, includeReplacements: Bool = true, includeTrash: Bool = false) {
        self.includePreferences = includePreferences
        self.includeReplacements = includeReplacements
        self.includeTrash = includeTrash
    }
}

public enum BookParseError: Error, LocalizedError, Equatable {
    case unsupportedFormat(String)
    case drmProtected(String)
    case unsupportedCompression(String)
    case corruptedFile(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let msg),
             .drmProtected(let msg),
             .unsupportedCompression(let msg),
             .corruptedFile(let msg):
            return msg
        }
    }
}
