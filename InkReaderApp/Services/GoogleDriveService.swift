import AuthenticationServices
import CryptoKit
import Foundation
import InkReaderCore
import UIKit

enum DriveServiceError: Error, LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let msg): return msg
        }
    }
}

/// Zero-Google-SDK Google Drive REST v3 + OAuth 2.0 PKCE (`ASWebAuthenticationSession`)
/// + public shared Folder/File downloader (`embeddedfolderview` & `drive.usercontent.google.com`).
final class GoogleDriveService {
    private let filesApi = "https://www.googleapis.com/drive/v3/files"
    private let uploadApi = "https://www.googleapis.com/upload/drive/v3/files"
    private let authEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    private let tokenEndpoint = "https://oauth2.googleapis.com/token"
    private let userInfoEndpoint = "https://www.googleapis.com/oauth2/v2/userinfo"
    private let scopes = "https://www.googleapis.com/auth/drive.readonly https://www.googleapis.com/auth/drive.file https://www.googleapis.com/auth/userinfo.email"
    private let backupFolderName = "InkReader Backup"
    private let backupFileName = "inkreader_backup.json"

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 120
        return URLSession(configuration: cfg)
    }()

    // MARK: - Folder & Search Listing

    func listItems(
        folderId: String?,
        searchQuery: String = "",
        pageToken: String? = nil,
        config: DriveConnectionConfig,
        onConfigUpdated: @escaping @Sendable (DriveConnectionConfig) async -> Void
    ) async throws -> DriveFolderListing {
        let bearer = try await resolveBearerToken(config: config, onConfigUpdated: onConfigUpdated)
        let cleanQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        if let bearer, !bearer.isEmpty {
            return try await listViaDriveV3Api(
                folderId: folderId,
                searchQuery: cleanQuery,
                pageToken: pageToken,
                bearerToken: bearer,
                apiKey: nil
            )
        }
        let cleanApiKey = config.driveApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if let folderId, !folderId.isEmpty, !cleanApiKey.isEmpty {
            return try await listViaDriveV3Api(
                folderId: folderId,
                searchQuery: cleanQuery,
                pageToken: pageToken,
                bearerToken: nil,
                apiKey: cleanApiKey
            )
        }
        if let folderId, !folderId.isEmpty {
            return try await listPublicFolderZeroKey(folderId: folderId, searchQuery: cleanQuery)
        }

        throw DriveServiceError.message(
            "Hãy dán link thư mục Google Drive chia sẻ hoặc kết nối tài khoản Google Drive cá nhân."
        )
    }

    func resolveSingleFileInfo(
        fileId: String,
        config: DriveConnectionConfig,
        onConfigUpdated: @escaping @Sendable (DriveConnectionConfig) async -> Void
    ) async -> DriveRemoteItem {
        let fallback = DriveRemoteItem(
            id: fileId,
            name: "drive_\(fileId)",
            isFolder: false,
            webUrl: "https://drive.google.com/file/d/\(fileId)/view"
        )
        do {
            let bearer = try await resolveBearerToken(config: config, onConfigUpdated: onConfigUpdated)
            let apiKey = config.driveApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (bearer?.isEmpty == false) || !apiKey.isEmpty else { return fallback }

            var comp = URLComponents(string: "\(filesApi)/\(urlEncodePath(fileId))")!
            var q = [
                URLQueryItem(name: "fields", value: "id,name,mimeType,size,modifiedTime"),
                URLQueryItem(name: "supportsAllDrives", value: "true")
            ]
            if bearer?.isEmpty != false && !apiKey.isEmpty {
                q.append(URLQueryItem(name: "key", value: apiKey))
            }
            comp.queryItems = q
            var req = URLRequest(url: comp.url!)
            if let bearer, !bearer.isEmpty {
                req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            }
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return fallback
            }
            let mime = obj["mimeType"] as? String ?? ""
            let sizeVal = Int64(obj["size"] as? String ?? "") ?? -1
            return DriveRemoteItem(
                id: (obj["id"] as? String) ?? fileId,
                name: (obj["name"] as? String) ?? fallback.name,
                isFolder: mime == "application/vnd.google-apps.folder",
                sizeBytes: sizeVal,
                modifiedTime: (obj["modifiedTime"] as? String) ?? "",
                webUrl: fallback.webUrl
            )
        } catch {
            return fallback
        }
    }

    // MARK: - Download

    func downloadFile(
        fileId: String,
        preferredName: String,
        destURL: URL,
        config: DriveConnectionConfig,
        onConfigUpdated: @escaping @Sendable (DriveConnectionConfig) async -> Void,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> (fileURL: URL, resolvedName: String) {
        let fm = FileManager.default
        try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let bearer = try await resolveBearerToken(config: config, onConfigUpdated: onConfigUpdated)
        let apiKey = config.driveApiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        let resolvedName: String
        if let bearer, !bearer.isEmpty {
            let url = URL(string: "\(filesApi)/\(urlEncodePath(fileId))?alt=media&supportsAllDrives=true")!
            resolvedName = try await streamDownload(url: url, destURL: destURL, preferredName: preferredName, bearer: bearer, onProgress: onProgress)
        } else if !apiKey.isEmpty {
            var comp = URLComponents(string: "\(filesApi)/\(urlEncodePath(fileId))")!
            comp.queryItems = [
                URLQueryItem(name: "alt", value: "media"),
                URLQueryItem(name: "supportsAllDrives", value: "true"),
                URLQueryItem(name: "key", value: apiKey)
            ]
            resolvedName = try await streamDownload(url: comp.url!, destURL: destURL, preferredName: preferredName, bearer: nil, onProgress: onProgress)
        } else {
            var comp = URLComponents(string: "https://drive.usercontent.google.com/download")!
            comp.queryItems = [
                URLQueryItem(name: "id", value: fileId),
                URLQueryItem(name: "export", value: "download"),
                URLQueryItem(name: "confirm", value: "t")
            ]
            resolvedName = try await streamDownloadPublicWithConfirm(
                initialURL: comp.url!,
                fileId: fileId,
                destURL: destURL,
                preferredName: preferredName,
                onProgress: onProgress
            )
        }

        let attrs = try? fm.attributesOfItem(atPath: destURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard fm.fileExists(atPath: destURL.path), size > 0 else {
            throw DriveServiceError.message("Tải tệp thất bại hoặc tệp rỗng.")
        }

        // Guard against HTML login/interstitial responses accidentally saved as book file
        if let handle = try? FileHandle(forReadingFrom: destURL) {
            let headData = (try? handle.read(upToCount: 256)) ?? Data()
            try? handle.close()
            let headStr = (String(data: headData, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if headStr.hasPrefix("<!doctype html") || headStr.hasPrefix("<html") {
                try? fm.removeItem(at: destURL)
                throw DriveServiceError.message(
                    "Google Drive trả về trang HTML thay vì sách. Hãy kiểm tra tệp đã bật quyền 'Bất kỳ ai có đường liên kết' hoặc đăng nhập Google Drive trong ứng dụng."
                )
            }
        }

        return (destURL, resolvedName)
    }

    // MARK: - Cloud Backup Push / Pull

    func uploadBackupJson(
        jsonContent: String,
        config: DriveConnectionConfig,
        onConfigUpdated: @escaping @Sendable (DriveConnectionConfig) async -> Void
    ) async throws -> String {
        guard let bearer = try await resolveBearerToken(config: config, onConfigUpdated: onConfigUpdated),
              !bearer.isEmpty else {
            throw DriveServiceError.message("Cần kết nối Google Drive (OAuth) hoặc dán Access Token để đồng bộ sao lưu lên Drive cá nhân.")
        }

        let folderId = try await findOrCreateBackupFolder(bearer: bearer)
        let existing = try await findLatestBackupFile(folderId: folderId, bearer: bearer)
        let boundary = "inkreader_ios_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"

        var metaDict: [String: Any] = [
            "name": backupFileName,
            "mimeType": "application/json"
        ]
        if existing == nil {
            metaDict["parents"] = [folderId]
        }
        let metaData = try JSONSerialization.data(withJSONObject: metaDict)
        let metaStr = String(data: metaData, encoding: .utf8) ?? "{}"

        var body = ""
        body += "--\(boundary)\r\n"
        body += "Content-Type: application/json; charset=UTF-8\r\n\r\n"
        body += metaStr
        body += "\r\n--\(boundary)\r\n"
        body += "Content-Type: application/json; charset=UTF-8\r\n\r\n"
        body += jsonContent
        body += "\r\n--\(boundary)--"

        let urlStr = existing != nil
            ? "\(uploadApi)/\(urlEncodePath(existing!.id))?uploadType=multipart"
            : "\(uploadApi)?uploadType=multipart"
        var req = URLRequest(url: URL(string: urlStr)!)
        req.httpMethod = existing != nil ? "PATCH" : "POST"
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(body.utf8)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw DriveServiceError.message("Phản hồi Drive không hợp lệ.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw DriveServiceError.message("Tải sao lưu lên Drive thất bại (HTTP \(http.statusCode)): \(extractGoogleError(data))")
        }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return (json["id"] as? String) ?? ""
    }

    func downloadBackupJson(
        config: DriveConnectionConfig,
        onConfigUpdated: @escaping @Sendable (DriveConnectionConfig) async -> Void
    ) async throws -> String {
        guard let bearer = try await resolveBearerToken(config: config, onConfigUpdated: onConfigUpdated),
              !bearer.isEmpty else {
            throw DriveServiceError.message("Cần kết nối Google Drive (OAuth) hoặc dán Access Token để tải sao lưu từ Drive cá nhân.")
        }
        guard let folderId = try await findBackupFolder(bearer: bearer) else {
            throw DriveServiceError.message("Chưa có thư mục '\(backupFolderName)' trên Drive của bạn.")
        }
        guard let backupFile = try await findLatestBackupFile(folderId: folderId, bearer: bearer) else {
            throw DriveServiceError.message("Chưa tìm thấy tệp \(backupFileName) trên Drive.")
        }

        let url = URL(string: "\(filesApi)/\(urlEncodePath(backupFile.id))?alt=media")!
        var req = URLRequest(url: url)
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let raw = String(data: data, encoding: .utf8) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw DriveServiceError.message("Không tải được sao lưu (HTTP \(code)): \(extractGoogleError(data))")
        }
        return raw
    }

    // MARK: - iOS ASWebAuthenticationSession PKCE OAuth

    @MainActor
    func signInWithPKCE(clientId: String, clientSecret: String) async throws -> (accessToken: String, refreshToken: String, expiresAtMs: Int64, email: String) {
        let cleanId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else {
            throw DriveServiceError.message("Chưa nhập Google iOS OAuth Client ID.")
        }

        guard let reversedScheme = Self.reversedClientScheme(from: cleanId) else {
            throw DriveServiceError.message("Client ID không hợp lệ. Cần định dạng dạng '...apps.googleusercontent.com'.")
        }
        let redirectUri = "\(reversedScheme):/oauth2redirect"
        let codeVerifier = generateCodeVerifier()
        let codeChallenge = sha256Base64Url(codeVerifier)
        let state = String(generateCodeVerifier().prefix(24))

        var comp = URLComponents(string: authEndpoint)!
        comp.queryItems = [
            URLQueryItem(name: "client_id", value: cleanId),
            URLQueryItem(name: "redirect_uri", value: redirectUri),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent")
        ]

        let callbackURL = try await runWebAuthSession(url: comp.url!, callbackScheme: reversedScheme)
        let items = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let err = items.first(where: { $0.name == "error" })?.value, !err.isEmpty {
            throw DriveServiceError.message("Google từ chối đăng nhập: \(err)")
        }
        let returnedState = items.first(where: { $0.name == "state" })?.value
        guard returnedState == state,
              let code = items.first(where: { $0.name == "code" })?.value,
              !code.isEmpty else {
            throw DriveServiceError.message("Mã xác thực OAuth không hợp lệ hoặc đã bị hủy.")
        }

        return try await exchangeCodeForToken(
            clientId: cleanId,
            clientSecret: clientSecret.trimmingCharacters(in: .whitespacesAndNewlines),
            code: code,
            codeVerifier: codeVerifier,
            redirectUri: redirectUri
        )
    }

    static func reversedClientScheme(from clientId: String) -> String? {
        let trimmed = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = ".apps.googleusercontent.com"
        if trimmed.hasSuffix(suffix) {
            let prefix = String(trimmed.dropLast(suffix.count))
            guard !prefix.isEmpty else { return nil }
            return "com.googleusercontent.apps.\(prefix)"
        }
        return nil
    }

    @MainActor
    private func runWebAuthSession(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let anchorProvider = WebAuthPresentationAnchor()
            let authSession = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: callbackScheme
            ) { callbackURL, error in
                _ = anchorProvider
                if let error {
                    continuation.resume(throwing: error)
                } else if let callbackURL {
                    continuation.resume(returning: callbackURL)
                } else {
                    continuation.resume(throwing: DriveServiceError.message("Không nhận được phản hồi OAuth từ Google."))
                }
            }
            authSession.presentationContextProvider = anchorProvider
            authSession.prefersEphemeralWebBrowserSession = false
            authSession.start()
        }
    }

    // MARK: - Private HTTP Helpers

    private func resolveBearerToken(
        config: DriveConnectionConfig,
        onConfigUpdated: @escaping @Sendable (DriveConnectionConfig) async -> Void
    ) async throws -> String? {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let cleanAccess = config.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanAccess.isEmpty && (config.tokenExpiresAtMs == 0 || config.tokenExpiresAtMs - 60_000 > nowMs) {
            return cleanAccess
        }

        let cleanRefresh = config.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanClientId = config.oauthClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanRefresh.isEmpty && !cleanClientId.isEmpty {
            if let refreshed = try? await refreshAccessToken(
                clientId: cleanClientId,
                clientSecret: config.oauthClientSecret.trimmingCharacters(in: .whitespacesAndNewlines),
                refreshToken: cleanRefresh
            ) {
                var next = config
                next.accessToken = refreshed.accessToken
                next.refreshToken = refreshed.refreshToken
                next.tokenExpiresAtMs = refreshed.expiresAtMs
                await onConfigUpdated(next)
                return refreshed.accessToken
            }
        }
        return cleanAccess.isEmpty ? nil : cleanAccess
    }

    private func exchangeCodeForToken(
        clientId: String,
        clientSecret: String,
        code: String,
        codeVerifier: String,
        redirectUri: String
    ) async throws -> (accessToken: String, refreshToken: String, expiresAtMs: Int64, email: String) {
        var pairs: [(String, String)] = [
            ("client_id", clientId),
            ("code", code),
            ("code_verifier", codeVerifier),
            ("redirect_uri", redirectUri),
            ("grant_type", "authorization_code")
        ]
        if !clientSecret.isEmpty {
            pairs.append(("client_secret", clientSecret))
        }
        let json = try await postForm(tokenEndpoint, params: pairs)
        guard let access = json["access_token"] as? String else {
            throw DriveServiceError.message("Google không trả về access_token.")
        }
        let refresh = (json["refresh_token"] as? String) ?? ""
        let expiresIn = (json["expires_in"] as? NSNumber)?.int64Value ?? 3500
        let email = await fetchUserEmail(accessToken: access)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return (access, refresh, nowMs + expiresIn * 1000, email)
    }

    private func refreshAccessToken(
        clientId: String,
        clientSecret: String,
        refreshToken: String
    ) async throws -> (accessToken: String, refreshToken: String, expiresAtMs: Int64) {
        var pairs: [(String, String)] = [
            ("client_id", clientId),
            ("refresh_token", refreshToken),
            ("grant_type", "refresh_token")
        ]
        if !clientSecret.isEmpty {
            pairs.append(("client_secret", clientSecret))
        }
        let json = try await postForm(tokenEndpoint, params: pairs)
        guard let access = json["access_token"] as? String else {
            throw DriveServiceError.message("Làm mới token Google Drive thất bại.")
        }
        let newRefresh = (json["refresh_token"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? refreshToken
        let expiresIn = (json["expires_in"] as? NSNumber)?.int64Value ?? 3500
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return (access, newRefresh, nowMs + expiresIn * 1000)
    }

    private func fetchUserEmail(accessToken: String) async -> String {
        guard let url = URL(string: userInfoEndpoint) else { return "" }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ""
        }
        return (obj["email"] as? String) ?? ""
    }

    private func postForm(_ endpoint: String, params: [(String, String)]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: endpoint)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let encoded = params.map { k, v in "\(urlEncodeQuery(k))=\(urlEncodeQuery(v))" }.joined(separator: "&")
        req.httpBody = Data(encoded.utf8)
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200...299).contains(status) else {
            let errDesc = (obj["error_description"] as? String) ?? (obj["error"] as? String) ?? "HTTP \(status)"
            throw DriveServiceError.message("OAuth lỗi: \(errDesc)")
        }
        return obj
    }

    private func listViaDriveV3Api(
        folderId: String?,
        searchQuery: String,
        pageToken: String?,
        bearerToken: String?,
        apiKey: String?
    ) async throws -> DriveFolderListing {
        let targetFolder = folderId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyFolder = (targetFolder?.isEmpty == false) ? targetFolder : nil

        let ebookFilter = "(mimeType = 'application/vnd.google-apps.folder' or name contains '.epub' or name contains '.pdf' or name contains '.azw3' or name contains '.mobi' or mimeType = 'application/pdf' or mimeType = 'application/epub+zip')"
        var queryParts = ["trashed = false", ebookFilter]
        if !searchQuery.isEmpty {
            let escaped = searchQuery.replacingOccurrences(of: "'", with: "\\'")
            queryParts.append("name contains '\(escaped)'")
        } else {
            let parentId = nonEmptyFolder ?? "root"
            queryParts.append("'\(parentId)' in parents")
        }

        var comp = URLComponents(string: filesApi)!
        var qItems = [
            URLQueryItem(name: "q", value: queryParts.joined(separator: " and ")),
            URLQueryItem(name: "fields", value: "nextPageToken,files(id,name,mimeType,size,modifiedTime,webViewLink)"),
            URLQueryItem(name: "orderBy", value: "folder,name_natural"),
            URLQueryItem(name: "pageSize", value: "100"),
            URLQueryItem(name: "supportsAllDrives", value: "true"),
            URLQueryItem(name: "includeItemsFromAllDrives", value: "true")
        ]
        if let pageToken, !pageToken.isEmpty {
            qItems.append(URLQueryItem(name: "pageToken", value: pageToken))
        }
        if let apiKey, !apiKey.isEmpty {
            qItems.append(URLQueryItem(name: "key", value: apiKey))
        }
        comp.queryItems = qItems

        var req = URLRequest(url: comp.url!)
        if let bearerToken, !bearerToken.isEmpty {
            req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw DriveServiceError.message("Lỗi Google Drive API (HTTP \(status)): \(extractGoogleError(data))")
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = root["files"] as? [[String: Any]] else {
            throw DriveServiceError.message("Dữ liệu Google Drive không đúng định dạng.")
        }

        var items: [DriveRemoteItem] = []
        for f in files {
            let id = (f["id"] as? String) ?? ""
            let name = (f["name"] as? String) ?? ""
            let mime = (f["mimeType"] as? String) ?? ""
            let isFolder = mime == "application/vnd.google-apps.folder"
            if isFolder || DriveLinkParser.isSupportedEbookFileName(name) || mime == "application/pdf" || mime == "application/epub+zip" {
                let sizeBytes = Int64(f["size"] as? String ?? "") ?? -1
                items.append(
                    DriveRemoteItem(
                        id: id,
                        name: name,
                        isFolder: isFolder,
                        sizeBytes: sizeBytes,
                        modifiedTime: (f["modifiedTime"] as? String) ?? "",
                        webUrl: (f["webViewLink"] as? String) ?? ""
                    )
                )
            }
        }

        let title: String
        if !searchQuery.isEmpty {
            title = "Kết quả: \"\(searchQuery)\""
        } else if nonEmptyFolder == nil || nonEmptyFolder == "root" {
            title = "Google Drive của tôi"
        } else {
            title = "Thư mục Drive"
        }

        let nextToken = (root["nextPageToken"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return DriveFolderListing(folderId: nonEmptyFolder, folderTitle: title, items: items, nextPageToken: nextToken)
    }

    private func listPublicFolderZeroKey(folderId: String, searchQuery: String) async throws -> DriveFolderListing {
        var comp = URLComponents(string: "https://drive.google.com/embeddedfolderview")!
        comp.queryItems = [URLQueryItem(name: "id", value: folderId)]
        comp.fragment = "list"

        var req = URLRequest(url: comp.url!)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) InkReader/0.1", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            throw DriveServiceError.message("Không mở được thư mục Drive công khai (HTTP \(status)). Hãy kiểm tra quyền chia sẻ 'Bất kỳ ai có đường liên kết'.")
        }

        let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        if html.range(of: "accounts.google.com/ServiceLogin", options: .caseInsensitive) != nil ||
           html.range(of: "<title>Google Drive - Access Denied", options: .caseInsensitive) != nil {
            throw DriveServiceError.message("Thư mục này đang đặt riêng tư. Hãy bật 'Bất kỳ ai có đường liên kết đều xem được' hoặc kết nối OAuth / API Key.")
        }

        let parsed = DriveLinkParser.parseEmbeddedFolderHtml(html)
        let filtered = searchQuery.isEmpty ? parsed : parsed.filter {
            $0.name.range(of: searchQuery, options: .caseInsensitive) != nil
        }
        let title = DriveLinkParser.extractPageTitle(html)
        return DriveFolderListing(
            folderId: folderId,
            folderTitle: title.isEmpty ? "Thư mục Drive chia sẻ" : title,
            items: filtered,
            nextPageToken: nil
        )
    }

    private func streamDownloadPublicWithConfirm(
        initialURL: URL,
        fileId: String,
        destURL: URL,
        preferredName: String,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> String {
        var req = URLRequest(url: initialURL)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) InkReader/0.1", forHTTPHeaderField: "User-Agent")

        let (tempURL, resp) = try await performDownloadWithProgress(request: req, onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let http = resp as? HTTPURLResponse
        let contentType = http?.value(forHTTPHeaderField: "Content-Type") ?? ""
        let status = http?.statusCode ?? 0

        if (200...299).contains(status) && contentType.range(of: "text/html", options: .caseInsensitive) == nil {
            try replaceFile(from: tempURL, to: destURL)
            let cd = http?.value(forHTTPHeaderField: "Content-Disposition")
            return DriveLinkParser.parseContentDispositionFileName(cd) ?? preferredName
        }

        let htmlData = (try? Data(contentsOf: tempURL)) ?? Data()
        let html = String(data: htmlData, encoding: .utf8) ?? ""
        let confirmStr = DriveLinkParser.extractLargeFileConfirmUrl(html)
            ?? "https://drive.google.com/uc?export=download&confirm=t&id=\(urlEncodeQuery(fileId))"
        guard let confirmURL = URL(string: confirmStr) else {
            throw DriveServiceError.message("Không xác nhận được link tải tệp lớn trên Google Drive.")
        }
        return try await streamDownload(url: confirmURL, destURL: destURL, preferredName: preferredName, bearer: nil, onProgress: onProgress)
    }

    private func streamDownload(
        url: URL,
        destURL: URL,
        preferredName: String,
        bearer: String?,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> String {
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) InkReader/0.1", forHTTPHeaderField: "User-Agent")
        if let bearer, !bearer.isEmpty {
            req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }

        let (tempURL, resp) = try await performDownloadWithProgress(request: req, onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard let http = resp as? HTTPURLResponse else {
            throw DriveServiceError.message("Không nhận được phản hồi HTTP từ Google Drive.")
        }
        guard (200...299).contains(http.statusCode) else {
            let errData = (try? Data(contentsOf: tempURL)) ?? Data()
            throw DriveServiceError.message("Tải tệp thất bại (HTTP \(http.statusCode)): \(extractGoogleError(errData))")
        }

        try replaceFile(from: tempURL, to: destURL)
        let cd = http.value(forHTTPHeaderField: "Content-Disposition")
        return DriveLinkParser.parseContentDispositionFileName(cd) ?? preferredName
    }

    private func performDownloadWithProgress(
        request: URLRequest,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> (URL, URLResponse) {
        let delegate = ProgressDownloadDelegate(onProgress: onProgress)
        let dlSession = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { dlSession.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { continuation in
            delegate.continuation = continuation
            let task = dlSession.downloadTask(with: request)
            task.resume()
        }
    }

    private func replaceFile(from src: URL, to dst: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dst.path) {
            try fm.removeItem(at: dst)
        }
        try fm.moveItem(at: src, to: dst)
    }

    private func findBackupFolder(bearer: String) async throws -> String? {
        var comp = URLComponents(string: filesApi)!
        comp.queryItems = [
            URLQueryItem(name: "q", value: "name = '\(backupFolderName)' and mimeType = 'application/vnd.google-apps.folder' and trashed = false"),
            URLQueryItem(name: "fields", value: "files(id,name)"),
            URLQueryItem(name: "pageSize", value: "5")
        ]
        var req = URLRequest(url: comp.url!)
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = obj["files"] as? [[String: Any]] else {
            return nil
        }
        return files.first?["id"] as? String
    }

    private func findOrCreateBackupFolder(bearer: String) async throws -> String {
        if let existing = try await findBackupFolder(bearer: bearer) {
            return existing
        }
        var req = URLRequest(url: URL(string: filesApi)!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "name": backupFolderName,
            "mimeType": "application/vnd.google-apps.folder"
        ])
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = obj["id"] as? String else {
            throw DriveServiceError.message("Không tạo được thư mục sao lưu trên Drive: \(extractGoogleError(data))")
        }
        return id
    }

    private func findLatestBackupFile(folderId: String, bearer: String) async throws -> DriveRemoteItem? {
        var comp = URLComponents(string: filesApi)!
        comp.queryItems = [
            URLQueryItem(name: "q", value: "'\(folderId)' in parents and name = '\(backupFileName)' and trashed = false"),
            URLQueryItem(name: "fields", value: "files(id,name,modifiedTime,size)"),
            URLQueryItem(name: "orderBy", value: "modifiedTime desc"),
            URLQueryItem(name: "pageSize", value: "1")
        ]
        var req = URLRequest(url: comp.url!)
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (obj["files"] as? [[String: Any]])?.first,
              let id = first["id"] as? String else {
            return nil
        }
        return DriveRemoteItem(
            id: id,
            name: (first["name"] as? String) ?? backupFileName,
            isFolder: false,
            sizeBytes: Int64(first["size"] as? String ?? "") ?? -1,
            modifiedTime: (first["modifiedTime"] as? String) ?? ""
        )
    }

    private func extractGoogleError(_ data: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? [String: Any],
           let msg = err["message"] as? String, !msg.isEmpty {
            return msg
        }
        let raw = String(data: data, encoding: .utf8) ?? ""
        return String(raw.prefix(160))
    }

    private func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64Url(Data(bytes))
    }

    private func sha256Base64Url(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return base64Url(Data(digest))
    }

    private func base64Url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func urlEncodePath(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }

    private func urlEncodeQuery(_ s: String) -> String {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&+=?")
        return s.addingPercentEncoding(withAllowedCharacters: set) ?? s
    }
}

private final class ProgressDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let onProgress: @Sendable (Int64, Int64) -> Void
    var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var copiedTempURL: URL?

    init(onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let stableTemp = FileManager.default.temporaryDirectory.appendingPathComponent("dl_\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(at: location, to: stableTemp)
            copiedTempURL = stableTemp
        } catch {
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let cont = continuation else { return }
        continuation = nil
        if let error {
            if let tmp = copiedTempURL { try? FileManager.default.removeItem(at: tmp) }
            cont.resume(throwing: error)
        } else if let tmp = copiedTempURL, let resp = task.response {
            cont.resume(returning: (tmp, resp))
        } else {
            cont.resume(throwing: DriveServiceError.message("Tải xuống bị gián đoạn."))
        }
    }
}

private final class WebAuthPresentationAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
        }
    }
}
