import Foundation

/// Pure-Swift parser for Google Drive URLs, public embeddedfolderview HTML,
/// large-file virus-scan confirmation forms, and Content-Disposition filenames.
public enum DriveLinkParser {

    private static let supportedExtensions: Set<String> = ["epub", "pdf", "azw3", "mobi", "prc"]

    private static let folderUrlRegex = try! NSRegularExpression(pattern: "/folders/([A-Za-z0-9_-]{10,})")
    private static let fileUrlRegex = try! NSRegularExpression(pattern: "/file/d/([A-Za-z0-9_-]{10,})")
    private static let idQueryRegex = try! NSRegularExpression(pattern: "[?&]id=([A-Za-z0-9_-]{10,})")
    private static let rawIdRegex = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{18,}$")

    private static let flipEntryRegex = try! NSRegularExpression(
        pattern: "<div[^>]+class=\"[^\"]*flip-entry[^\"]*\"[^>]+id=\"entry-([A-Za-z0-9_-]+)\"[^>]*>(.*?)</div>\\s*</div>",
        options: [.dotMatchesLineSeparators, .caseInsensitive]
    )
    private static let titleRegex = try! NSRegularExpression(
        pattern: "class=\"[^\"]*flip-entry-title[^\"]*\"[^>]*>(.*?)</div>",
        options: [.dotMatchesLineSeparators, .caseInsensitive]
    )
    private static let hrefRegex = try! NSRegularExpression(pattern: "href=\"([^\"]+)\"", options: [.caseInsensitive])
    private static let genericDriveAnchorRegex = try! NSRegularExpression(
        pattern: "<a[^>]+href=\"(https://drive\\.google\\.com/(?:file/d/|drive/(?:u/\\d+/)?folders/|open\\?id=)[^\"]+)\"[^>]*>(.*?)</a>",
        options: [.dotMatchesLineSeparators, .caseInsensitive]
    )
    private static let htmlTagRegex = try! NSRegularExpression(pattern: "<[^>]+>")
    private static let pageTitleRegex = try! NSRegularExpression(
        pattern: "<title[^>]*>(.*?)</title>",
        options: [.dotMatchesLineSeparators, .caseInsensitive]
    )
    private static let formActionRegex = try! NSRegularExpression(
        pattern: "<form[^>]+id=\"download-form\"[^>]+action=\"([^\"]+)\"",
        options: [.caseInsensitive]
    )
    private static let hiddenInputRegex = try! NSRegularExpression(
        pattern: "<input[^>]+type=\"hidden\"[^>]+name=\"([^\"]+)\"[^>]+value=\"([^\"]*)\"[^>]*/?>",
        options: [.caseInsensitive]
    )
    private static let cdUtf8Regex = try! NSRegularExpression(
        pattern: "filename\\*\\s*=\\s*UTF-8''([^;\\r\\n]+)",
        options: [.caseInsensitive]
    )
    private static let cdPlainRegex = try! NSRegularExpression(
        pattern: "filename\\s*=\\s*\"?([^\";\\r\\n]+)\"?",
        options: [.caseInsensitive]
    )

    public static func parseDriveUrl(_ rawInput: String) -> ParsedDriveRef? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let id = firstCapture(folderUrlRegex, in: trimmed) {
            return ParsedDriveRef(id: id, kind: .folder)
        }
        if trimmed.range(of: "folderview", options: .caseInsensitive) != nil,
           let id = firstCapture(idQueryRegex, in: trimmed) {
            return ParsedDriveRef(id: id, kind: .folder)
        }
        if let id = firstCapture(fileUrlRegex, in: trimmed) {
            return ParsedDriveRef(id: id, kind: .file)
        }
        if let id = firstCapture(idQueryRegex, in: trimmed) {
            return ParsedDriveRef(id: id, kind: .unknown)
        }
        let ns = trimmed as NSString
        if rawIdRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) != nil {
            return ParsedDriveRef(id: trimmed, kind: .unknown)
        }
        return nil
    }

    public static func isSupportedEbookFileName(_ fileName: String) -> Bool {
        guard let dot = fileName.lastIndex(of: ".") else { return false }
        let ext = String(fileName[fileName.index(after: dot)...]).lowercased()
        return supportedExtensions.contains(ext)
    }

    public static func extractPageTitle(_ html: String) -> String {
        let raw = firstCapture(pageTitleRegex, in: html) ?? ""
        return decodeHtmlEntities(stripHtmlTags(raw))
            .replacingOccurrences(of: " - Google Drive", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func parseEmbeddedFolderHtml(_ html: String) -> [DriveRemoteItem] {
        var orderedIds: [String] = []
        var byId: [String: DriveRemoteItem] = [:]

        let ns = html as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        for match in flipEntryRegex.matches(in: html, range: fullRange) {
            let id = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let body = ns.substring(with: match.range(at: 2))
            let href = firstCapture(hrefRegex, in: body) ?? ""
            let rawTitle = firstCapture(titleRegex, in: body) ?? ""
            let title = decodeHtmlEntities(stripHtmlTags(rawTitle)).trimmingCharacters(in: .whitespacesAndNewlines)

            if !id.isEmpty && !title.isEmpty {
                let isFolder = href.range(of: "/folders/", options: .caseInsensitive) != nil
                if isFolder || isSupportedEbookFileName(title) {
                    if byId[id] == nil {
                        orderedIds.append(id)
                        byId[id] = DriveRemoteItem(
                            id: id,
                            name: title,
                            isFolder: isFolder,
                            webUrl: decodeHtmlEntities(href)
                        )
                    }
                }
            }
        }

        if byId.isEmpty {
            for match in genericDriveAnchorRegex.matches(in: html, range: fullRange) {
                let url = decodeHtmlEntities(ns.substring(with: match.range(at: 1)))
                let rawTitle = ns.substring(with: match.range(at: 2))
                let title = decodeHtmlEntities(stripHtmlTags(rawTitle)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let parsed = parseDriveUrl(url), !title.isEmpty else { continue }
                let isFolder = parsed.kind == .folder
                if isFolder || isSupportedEbookFileName(title) {
                    if byId[parsed.id] == nil {
                        orderedIds.append(parsed.id)
                        byId[parsed.id] = DriveRemoteItem(
                            id: parsed.id,
                            name: title,
                            isFolder: isFolder,
                            webUrl: url
                        )
                    }
                }
            }
        }

        let items = orderedIds.compactMap { byId[$0] }
        return items.sorted { lhs, rhs in
            if lhs.isFolder != rhs.isFolder {
                return lhs.isFolder && !rhs.isFolder
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public static func extractLargeFileConfirmUrl(_ html: String) -> String? {
        guard let rawAction = firstCapture(formActionRegex, in: html) else { return nil }
        let action = decodeHtmlEntities(rawAction)
        let ns = html as NSString
        var params: [String] = []
        for m in hiddenInputRegex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let k = decodeHtmlEntities(ns.substring(with: m.range(at: 1)))
            let v = decodeHtmlEntities(ns.substring(with: m.range(at: 2)))
            if !k.isEmpty {
                let encK = urlEncode(k)
                let encV = urlEncode(v)
                params.append("\(encK)=\(encV)")
            }
        }
        guard !params.isEmpty else { return action }
        let sep = action.contains("?") ? "&" : "?"
        return "\(action)\(sep)\(params.joined(separator: "&"))"
    }

    public static func parseContentDispositionFileName(_ headerValue: String?) -> String? {
        guard let header = headerValue, !header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        if let encoded = firstCapture(cdUtf8Regex, in: header) {
            let cleaned = encoded.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.removingPercentEncoding ?? cleaned
        }
        if let plain = firstCapture(cdPlainRegex, in: header) {
            let trimmed = plain.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    public static func decodeHtmlEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    private static func stripHtmlTags(_ text: String) -> String {
        let ns = text as NSString
        return htmlTagRegex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
    }

    private static func firstCapture(_ regex: NSRegularExpression, in text: String, group: Int = 1) -> String? {
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > group else {
            return nil
        }
        let range = m.range(at: group)
        guard range.location != NSNotFound else { return nil }
        return ns.substring(with: range)
    }

    private static func urlEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
