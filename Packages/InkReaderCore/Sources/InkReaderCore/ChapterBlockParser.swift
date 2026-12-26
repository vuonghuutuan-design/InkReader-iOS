import Foundation

public enum SpanStyleType: String, Codable, Sendable {
    case bold
    case italic
}

public struct TextSpan: Codable, Equatable, Sendable {
    public var startUtf16: Int
    public var endUtf16: Int
    public var type: SpanStyleType

    public init(startUtf16: Int, endUtf16: Int, type: SpanStyleType) {
        self.startUtf16 = startUtf16
        self.endUtf16 = endUtf16
        self.type = type
    }
}

public enum ChapterBlock: Equatable, Sendable {
    case heading(level: Int, text: String, startChar: Int, endChar: Int)
    case paragraph(text: String, spans: [TextSpan], isQuote: Bool, isListItem: Bool, startChar: Int, endChar: Int)
    case image(relativePath: String, alt: String, startChar: Int, endChar: Int)
    case divider(startChar: Int, endChar: Int)

    public var startChar: Int {
        switch self {
        case .heading(_, _, let s, _),
             .paragraph(_, _, _, _, let s, _),
             .image(_, _, let s, _),
             .divider(let s, _):
            return s
        }
    }

    public var endChar: Int {
        switch self {
        case .heading(_, _, _, let e),
             .paragraph(_, _, _, _, _, let e),
             .image(_, _, _, let e),
             .divider(_, let e):
            return e
        }
    }
}

/// Pure-Swift HTML/XHTML chapter parser producing UTF-16 span-aligned [ChapterBlock]s for CoreText & SwiftUI.
public enum ChapterBlockParser {

    private static let commentRegex = try! NSRegularExpression(pattern: "<!--.*?-->", options: [.dotMatchesLineSeparators])
    private static let xmlPiRegex = try! NSRegularExpression(pattern: "<\\?.*?\\?>", options: [.dotMatchesLineSeparators])
    private static let doctypeRegex = try! NSRegularExpression(pattern: "<!DOCTYPE[^>]*>", options: [.caseInsensitive])
    private static let skipSectionRegex = try! NSRegularExpression(
        pattern: "<(head|script|style|noscript|title)(\\s[^>]*)?>.*?</\\1\\s*>",
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let tokenRegex = try! NSRegularExpression(pattern: "<(/?)([a-zA-Z0-9:_-]+)([^>]*)>")
    private static let attrRegex = try! NSRegularExpression(pattern: "([a-zA-Z0-9:_-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'=<>`]+))")
    private static let numericEntityRegex = try! NSRegularExpression(pattern: "&#(x?[0-9a-fA-F]+);")

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "nbsp": " ", "ensp": " ", "emsp": " ", "thinsp": " ",
        "mdash": "—", "ndash": "–", "hellip": "…",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
        "laquo": "«", "raquo": "»", "copy": "©", "reg": "®", "trade": "™",
        "bull": "•", "middot": "·", "times": "×", "divide": "÷", "deg": "°",
        "para": "¶", "sect": "§"
    ]

    private static let blockTags: Set<String> = [
        "p", "div", "section", "article", "aside", "header", "footer", "main",
        "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "li", "pre", "figcaption", "dt", "dd"
    ]

    public static func parseFile(baseDir: URL, chapterRelativePath: String) -> [ChapterBlock] {
        let normalized = EpubParser.normalizePath(chapterRelativePath)
        let url = baseDir.appendingPathComponent(normalized)
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let chapterDir = EpubParser.parentDir(normalized)
        return parseHtml(raw, chapterDirRelative: chapterDir)
    }

    public static func parseHtml(_ rawHtml: String, chapterDirRelative: String = "") -> [ChapterBlock] {
        if rawHtml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }

        var cleaned = rawHtml
        if cleaned.hasPrefix("\u{FEFF}") { cleaned.removeFirst() }
        cleaned = stripRegex(commentRegex, in: cleaned, with: " ")
        cleaned = stripRegex(xmlPiRegex, in: cleaned, with: " ")
        cleaned = stripRegex(doctypeRegex, in: cleaned, with: " ")
        cleaned = stripRegex(skipSectionRegex, in: cleaned, with: " ")

        let nsCleaned = cleaned as NSString
        var blocks: [ChapterBlock] = []
        var textUtf16: [UInt16] = []
        var rawSpans: [TextSpan] = []
        var boldStack: [Int] = []
        var italicStack: [Int] = []

        var headingLevel = 0
        var inQuoteDepth = 0
        var inListItem = false
        var charCursor = 0

        func appendString(_ s: String) {
            textUtf16.append(contentsOf: s.utf16)
        }

        func flushBlock() {
            defer {
                textUtf16.removeAll(keepingCapacity: true)
                rawSpans.removeAll(keepingCapacity: true)
                boldStack.removeAll(keepingCapacity: true)
                italicStack.removeAll(keepingCapacity: true)
            }
            if textUtf16.isEmpty { return }
            let rawStr = String(utf16CodeUnits: textUtf16, count: textUtf16.count)
            let trimmed = rawStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return }

            // Compute normalized UTF-16 buffer & index mapping so spans survive space normalization
            var leadTrim = 0
            while leadTrim < textUtf16.count && isWhitespaceUnit(textUtf16[leadTrim]) {
                leadTrim += 1
            }

            var normUnits: [UInt16] = []
            normUnits.reserveCapacity(textUtf16.count - leadTrim)
            var indexMap = [Int](repeating: -1, count: textUtf16.count + 1)

            var lastWasSpace = false
            for i in leadTrim..<textUtf16.count {
                let u = textUtf16[i]
                indexMap[i] = normUnits.count
                if u == 0x000A { // '\n'
                    if normUnits.last == 0x0020 {
                        normUnits.removeLast()
                    }
                    normUnits.append(0x000A)
                    lastWasSpace = true
                } else if u == 0x0020 || u == 0x0009 || u == 0x000D || u == 0x00A0 {
                    if !lastWasSpace && !normUnits.isEmpty {
                        normUnits.append(0x0020)
                        lastWasSpace = true
                    }
                } else {
                    normUnits.append(u)
                    lastWasSpace = false
                }
            }
            indexMap[textUtf16.count] = normUnits.count

            while let last = normUnits.last, isWhitespaceUnit(last) {
                normUnits.removeLast()
            }
            guard !normUnits.isEmpty else { return }

            let finalLen = normUnits.count
            let finalText = String(utf16CodeUnits: normUnits, count: finalLen)
            let startChar = charCursor
            let endChar = startChar + finalLen
            charCursor = endChar + 1

            if (1...6).contains(headingLevel) {
                blocks.append(.heading(level: headingLevel, text: finalText, startChar: startChar, endChar: endChar))
            } else {
                let remapped: [TextSpan] = rawSpans.compactMap { sp in
                    let rs = max(0, min(sp.startUtf16, textUtf16.count))
                    let re = max(0, min(sp.endUtf16, textUtf16.count))
                    let s = indexMap[rs]
                    let e = indexMap[re]
                    guard s >= 0, e > s else { return nil }
                    let cs = min(s, finalLen)
                    let ce = min(e, finalLen)
                    return ce > cs ? TextSpan(startUtf16: cs, endUtf16: ce, type: sp.type) : nil
                }
                blocks.append(
                    .paragraph(
                        text: finalText,
                        spans: remapped,
                        isQuote: inQuoteDepth > 0,
                        isListItem: inListItem,
                        startChar: startChar,
                        endChar: endChar
                    )
                )
            }
        }

        let matches = tokenRegex.matches(in: cleaned, range: NSRange(location: 0, length: nsCleaned.length))
        var pos = 0
        for match in matches {
            let loc = match.range.location
            if loc > pos {
                let rawChunk = nsCleaned.substring(with: NSRange(location: pos, length: loc - pos))
                appendString(decodeEntities(rawChunk))
            }
            pos = loc + match.range.length

            let isClose = nsCleaned.substring(with: match.range(at: 1)) == "/"
            let tagName = nsCleaned.substring(with: match.range(at: 2)).lowercased()
            let attrText = nsCleaned.substring(with: match.range(at: 3))
            let isSelfClosing = attrText.trimmingCharacters(in: .whitespaces).hasSuffix("/")

            if tagName == "br" {
                appendString("\n")
            } else if tagName == "hr" {
                flushBlock()
                let s = charCursor
                charCursor += 1
                blocks.append(.divider(startChar: s, endChar: charCursor))
            } else if tagName == "img" || tagName == "image" {
                let attrs = parseAttributes(attrText)
                let src = attrs["src"] ?? attrs["xlink:href"] ?? attrs["href"]
                if let src, !src.isEmpty,
                   !src.lowercased().hasPrefix("http"),
                   !src.lowercased().hasPrefix("data:") {
                    flushBlock()
                    let resolved = resolveRelative(baseDir: chapterDirRelative, href: src)
                    let s = charCursor
                    charCursor += 1
                    blocks.append(.image(relativePath: resolved, alt: decodeEntities(attrs["alt"] ?? ""), startChar: s, endChar: charCursor))
                }
            } else if tagName == "b" || tagName == "strong" {
                if !isSelfClosing {
                    if !isClose {
                        boldStack.append(textUtf16.count)
                    } else if let start = boldStack.popLast(), textUtf16.count > start {
                        rawSpans.append(TextSpan(startUtf16: start, endUtf16: textUtf16.count, type: .bold))
                    }
                }
            } else if tagName == "i" || tagName == "em" {
                if !isSelfClosing {
                    if !isClose {
                        italicStack.append(textUtf16.count)
                    } else if let start = italicStack.popLast(), textUtf16.count > start {
                        rawSpans.append(TextSpan(startUtf16: start, endUtf16: textUtf16.count, type: .italic))
                    }
                }
            } else if tagName == "blockquote" {
                flushBlock()
                if !isClose && !isSelfClosing {
                    inQuoteDepth += 1
                } else if isClose && inQuoteDepth > 0 {
                    inQuoteDepth -= 1
                }
            } else if tagName == "li" {
                flushBlock()
                inListItem = !isClose && !isSelfClosing
            } else if tagName.count == 2, tagName.first == "h", let lvl = Int(String(tagName.last!)), (1...6).contains(lvl) {
                flushBlock()
                headingLevel = (!isClose && !isSelfClosing) ? lvl : 0
            } else if blockTags.contains(tagName) {
                flushBlock()
                if isClose {
                    headingLevel = 0
                    inListItem = false
                }
            }
        }

        if pos < nsCleaned.length {
            appendString(decodeEntities(nsCleaned.substring(from: pos)))
        }
        flushBlock()
        return blocks
    }

    public static func decodeEntities(_ input: String) -> String {
        if !input.contains("&") {
            return input.replacingOccurrences(of: "[ \\t\\r\\n\\u{00A0}]+", with: " ", options: .regularExpression)
        }
        var res = input
        for (name, val) in namedEntities where res.contains("&\(name);") {
            res = res.replacingOccurrences(of: "&\(name);", with: val)
        }
        let ns = res as NSString
        let matches = numericEntityRegex.matches(in: res, range: NSRange(location: 0, length: ns.length))
        if !matches.isEmpty {
            let mut = NSMutableString(string: res)
            for m in matches.reversed() {
                let rawCode = ns.substring(with: m.range(at: 1))
                let cp: UInt32? = rawCode.lowercased().hasPrefix("x")
                    ? UInt32(rawCode.dropFirst(), radix: 16)
                    : UInt32(rawCode, radix: 10)
                if let cp, let scalar = UnicodeScalar(cp) {
                    mut.replaceCharacters(in: m.range, with: String(scalar))
                }
            }
            res = mut as String
        }
        return res.replacingOccurrences(of: "[ \\t\\r\\n\\u{00A0}]+", with: " ", options: .regularExpression)
    }

    private static func parseAttributes(_ attrText: String) -> [String: String] {
        let ns = attrText as NSString
        let matches = attrRegex.matches(in: attrText, range: NSRange(location: 0, length: ns.length))
        var dict: [String: String] = [:]
        for m in matches {
            let key = ns.substring(with: m.range(at: 1)).lowercased()
            let v2 = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : ""
            let v3 = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : ""
            let v4 = m.range(at: 4).location != NSNotFound ? ns.substring(with: m.range(at: 4)) : ""
            dict[key] = !v2.isEmpty ? v2 : (!v3.isEmpty ? v3 : v4)
        }
        return dict
    }

    private static func resolveRelative(baseDir: String, href: String) -> String {
        let withoutFrag = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? href
        let withoutQuery = withoutFrag.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? withoutFrag
        let decoded = EpubParser.decodeHref(withoutQuery)
        let combined = baseDir.isEmpty ? decoded : "\(baseDir)/\(decoded)"
        return EpubParser.normalizePath(combined)
    }

    private static func stripRegex(_ regex: NSRegularExpression, in string: String, with replacement: String) -> String {
        let ns = string as NSString
        return regex.stringByReplacingMatches(in: string, range: NSRange(location: 0, length: ns.length), withTemplate: replacement)
    }

    private static func isWhitespaceUnit(_ u: UInt16) -> Bool {
        u == 0x0020 || u == 0x0009 || u == 0x000A || u == 0x000D || u == 0x00A0
    }
}
