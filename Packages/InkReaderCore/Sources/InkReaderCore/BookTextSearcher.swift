import Foundation

/// In-book keyword search across EPUB and AZW3 XHTML/HTML chapters.
public enum BookTextSearcher {

    private static let stripTagsRegex = try! NSRegularExpression(
        pattern: "<(script|style|head)(\\s[^>]*)?>.*?</\\1\\s*>|<[^>]+>",
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    public static func searchChapters(
        bookDir: URL,
        chapters: [ReflowableChapter],
        query: String,
        maxResults: Int = 100
    ) -> [SearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, maxResults > 0 else { return [] }

        var results: [SearchResult] = []
        for chapter in chapters {
            let normalized = EpubParser.normalizePath(chapter.relativePath)
            let url = bookDir.appendingPathComponent(normalized)
            guard let raw = try? String(contentsOf: url, encoding: .utf8) else { continue }

            let plain = extractPlainText(raw)
            let nsPlain = plain as NSString
            guard nsPlain.length > 0 else { continue }

            var searchRange = NSRange(location: 0, length: nsPlain.length)
            while searchRange.length > 0 {
                let match = nsPlain.range(
                    of: trimmed,
                    options: [.caseInsensitive],
                    range: searchRange
                )
                if match.location == NSNotFound { break }

                let snippetStart = max(0, match.location - 48)
                let snippetEnd = min(nsPlain.length, match.location + match.length + 72)
                var snippet = nsPlain.substring(with: NSRange(location: snippetStart, length: snippetEnd - snippetStart))
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if snippetStart > 0 { snippet = "…" + snippet }
                if snippetEnd < nsPlain.length { snippet += "…" }

                let progress = Double(match.location) / Double(max(1, nsPlain.length))
                results.append(
                    SearchResult(
                        unitIndex: chapter.index,
                        chapterTitle: chapter.title,
                        snippet: snippet,
                        progressInUnit: min(1.0, max(0.0, progress))
                    )
                )
                if results.count >= maxResults { return results }

                let nextLoc = match.location + max(1, match.length)
                if nextLoc >= nsPlain.length { break }
                searchRange = NSRange(location: nextLoc, length: nsPlain.length - nextLoc)
            }
        }
        return results
    }

    public static func extractPlainText(_ rawHtml: String) -> String {
        let ns = rawHtml as NSString
        let stripped = stripTagsRegex.stringByReplacingMatches(
            in: rawHtml,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: " "
        )
        return ChapterBlockParser.decodeEntities(stripped)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
