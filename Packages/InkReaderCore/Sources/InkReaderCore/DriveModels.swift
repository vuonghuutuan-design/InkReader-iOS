import Foundation

public struct PinnedDriveFolder: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { folderId }
    public let folderId: String
    public var name: String
    public var url: String

    public init(folderId: String, name: String, url: String) {
        self.folderId = folderId
        self.name = name
        self.url = url
    }
}

public struct DriveConnectionConfig: Codable, Equatable, Sendable {
    public var pinnedFolders: [PinnedDriveFolder] = []
    public var driveApiKey: String = ""
    public var oauthClientId: String = ""
    public var oauthClientSecret: String = ""
    public var accessToken: String = ""
    public var refreshToken: String = ""
    public var tokenExpiresAtMs: Int64 = 0
    public var connectedEmail: String = ""
    public var lastBackupTimeMs: Int64 = 0

    public var isOAuthConnected: Bool {
        !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public init() {}
}

public struct DriveRemoteItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let isFolder: Bool
    public let sizeBytes: Int64
    public let modifiedTime: String
    public let webUrl: String

    public var fileExtension: String {
        guard let dot = name.lastIndex(of: ".") else { return "" }
        return String(name[name.index(after: dot)...]).lowercased()
    }

    public init(
        id: String,
        name: String,
        isFolder: Bool,
        sizeBytes: Int64 = -1,
        modifiedTime: String = "",
        webUrl: String = ""
    ) {
        self.id = id
        self.name = name
        self.isFolder = isFolder
        self.sizeBytes = sizeBytes
        self.modifiedTime = modifiedTime
        self.webUrl = webUrl
    }
}

public struct DriveFolderListing: Equatable, Sendable {
    public let folderId: String?
    public let folderTitle: String
    public let items: [DriveRemoteItem]
    public let nextPageToken: String?

    public init(folderId: String?, folderTitle: String, items: [DriveRemoteItem], nextPageToken: String? = nil) {
        self.folderId = folderId
        self.folderTitle = folderTitle
        self.items = items
        self.nextPageToken = nextPageToken
    }
}

public enum DriveRefKind: String, Equatable, Sendable {
    case folder
    case file
    case unknown
}

public struct ParsedDriveRef: Equatable, Sendable {
    public let id: String
    public let kind: DriveRefKind

    public init(id: String, kind: DriveRefKind) {
        self.id = id
        self.kind = kind
    }
}
