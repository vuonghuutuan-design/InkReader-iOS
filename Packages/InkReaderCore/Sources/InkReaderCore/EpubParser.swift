import Foundation

/// Pure-Swift EPUB 2/3 parser built on `ZipArchiveExtractor` and Foundation `XMLParser`.
public final class EpubParser {
    private struct ManifestItem {
        let id: String
        let href: String
        let mediaType: String
        let properties: String
    }

    public init() {}

    public func parse(bookURL: URL, outputDir: URL, fallbackTitle: String) throws -> ParsedBook {
        guard FileManager.default.fileExists(atPath: bookURL.path) else {
            throw BookParseError.corruptedFile("Không tìm thấy tệp EPUB")
        }
        try ZipArchiveExtractor.extract(zipURL: bookURL, to: outputDir)

        let containerURL = outputDir.appendingPathComponent("META-INF/container.xml")
        guard FileManager.default.fileExists(atPath: containerURL.path) else {
            throw BookParseError.corruptedFile("Thiếu META-INF/container.xml trong EPUB")
        }

        guard let opfRelPath = try parseContainerForOpfPath(containerURL) else {
            throw BookParseError.corruptedFile("Không tìm thấy đường dẫn OPF trong container.xml")
        }
        let opfURL = outputDir.appendingPathComponent(opfRelPath)
        guard FileManager.default.fileExists(atPath: opfURL.path) else {
            throw BookParseError.corruptedFile("Không tìm thấy tệp OPF: \(opfRelPath)")
        }

        let opfDirRel = Self.parentDir(opfRelPath)
        let opfData = try Data(contentsOf: opfURL)
        let opfDelegate = OpfXmlDelegate()
        let opfXml = XMLParser(data: opfData)
        opfXml.delegate = opfDelegate
        opfXml.parse()

        let title = opfDelegate.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? fallbackTitle
        let author = opfDelegate.author?.trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? "Không rõ tác giả"

        var spineChapters: [ReflowableChapter] = []
        var spinePathToIndex: [String: Int] = [:]

        for idRef in opfDelegate.spineItemRefs {
            guard let item = opfDelegate.manifest[idRef] else { continue }
            let relPath = Self.resolveRelativePath(baseDir: opfDirRel, href: item.href)
            let chapterURL = outputDir.appendingPathComponent(relPath)
            if FileManager.default.fileExists(atPath: chapterURL.path) {
                let idx = spineChapters.count
                spinePathToIndex[Self.normalizePath(relPath)] = idx
                spineChapters.append(
                    ReflowableChapter(
                        index: idx,
                        title: "Chương \(idx + 1)",
                        href: item.href,
                        relativePath: relPath
                    )
                )
            }
        }

        guard !spineChapters.isEmpty else {
            throw BookParseError.corruptedFile("EPUB không có nội dung chương đọc hợp lệ")
        }

        let toc = parseToc(
            outputDir: outputDir,
            opfDirRel: opfDirRel,
            manifest: opfDelegate.manifest,
            spinePathToIndex: spinePathToIndex
        )
        let firstTitleByUnit = Dictionary(grouping: toc, by: \.unitIndex).compactMapValues { $0.first?.title }
        let namedChapters = spineChapters.map { ch -> ReflowableChapter in
            if let t = firstTitleByUnit[ch.index] {
                return ReflowableChapter(index: ch.index, title: t, href: ch.href, relativePath: ch.relativePath)
            }
            return ch
        }

        let coverItem = opfDelegate.manifest.values.first(where: {
            $0.properties.split(separator: " ").contains("cover-image")
        }) ?? opfDelegate.coverIdFromMeta.flatMap { opfDelegate.manifest[$0] }

        let coverFileName: String? = coverItem.flatMap { item in
            let rel = Self.resolveRelativePath(baseDir: opfDirRel, href: item.href)
            let url = outputDir.appendingPathComponent(rel)
            return FileManager.default.fileExists(atPath: url.path) ? rel : nil
        }

        return ParsedBook(
            title: title,
            author: author,
            format: .epub,
            coverFileName: coverFileName,
            totalUnits: namedChapters.count,
            chapters: namedChapters,
            toc: toc.isEmpty
                ? namedChapters.map { TocItem(title: $0.title, unitIndex: $0.index, href: $0.href) }
                : toc
        )
    }

    private func parseContainerForOpfPath(_ containerURL: URL) throws -> String? {
        let data = try Data(contentsOf: containerURL)
        let delegate = ContainerXmlDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.fullPath
    }

    private func parseToc(
        outputDir: URL,
        opfDirRel: String,
        manifest: [String: ManifestItem],
        spinePathToIndex: [String: Int]
    ) -> [TocItem] {
        if let navItem = manifest.values.first(where: { $0.properties.split(separator: " ").contains("nav") }) {
            let navPath = Self.resolveRelativePath(baseDir: opfDirRel, href: navItem.href)
            let navURL = outputDir.appendingPathComponent(navPath)
            if let data = try? Data(contentsOf: navURL) {
                let delegate = NavHtmlDelegate(
                    baseDir: Self.parentDir(navPath),
                    spinePathToIndex: spinePathToIndex
                )
                let parser = XMLParser(data: data)
                parser.delegate = delegate
                parser.parse()
                if !delegate.items.isEmpty { return delegate.items }
            }
        }

        if let ncxItem = manifest.values.first(where: {
            $0.mediaType.caseInsensitiveCompare("application/x-dtbncx+xml") == .orderedSame ||
            $0.href.lowercased().hasSuffix(".ncx")
        }) {
            let ncxPath = Self.resolveRelativePath(baseDir: opfDirRel, href: ncxItem.href)
            let ncxURL = outputDir.appendingPathComponent(ncxPath)
            if let data = try? Data(contentsOf: ncxURL) {
                let delegate = NcxXmlDelegate(
                    baseDir: Self.parentDir(ncxPath),
                    spinePathToIndex: spinePathToIndex
                )
                let parser = XMLParser(data: data)
                parser.delegate = delegate
                parser.parse()
                return delegate.items
            }
        }
        return []
    }

    static func decodeHref(_ raw: String) -> String {
        let plusSafe = raw.replacingOccurrences(of: "+", with: "%2B")
        return plusSafe.removingPercentEncoding ?? raw
    }

    static func parentDir(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    static func resolveRelativePath(baseDir: String, href: String) -> String {
        let withoutFrag = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? href
        let combined = baseDir.isEmpty ? withoutFrag : "\(baseDir)/\(withoutFrag)"
        return normalizePath(combined)
    }

    static func normalizePath(_ path: String) -> String {
        var stack: [String] = []
        for seg in path.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            let s = String(seg)
            if s.isEmpty || s == "." { continue }
            if s == ".." {
                if !stack.isEmpty { stack.removeLast() }
            } else {
                stack.append(s)
            }
        }
        return stack.joined(separator: "/")
    }

    // MARK: - XML Delegates

    private final class ContainerXmlDelegate: NSObject, XMLParserDelegate {
        var fullPath: String?
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
            let local = elementName.components(separatedBy: ":").last?.lowercased()
            if local == "rootfile", fullPath == nil, let raw = attributes["full-path"], !raw.isEmpty {
                fullPath = EpubParser.decodeHref(raw)
            }
        }
    }

    private final class OpfXmlDelegate: NSObject, XMLParserDelegate {
        var title: String?
        var author: String?
        var coverIdFromMeta: String?
        var manifest: [String: ManifestItem] = [:]
        var spineItemRefs: [String] = []

        private var activeElement: String?
        private var buffer = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
            let local = elementName.components(separatedBy: ":").last?.lowercased() ?? ""
            activeElement = local
            buffer = ""

            switch local {
            case "meta":
                if attributes["name"] == "cover", let c = attributes["content"], !c.isEmpty {
                    coverIdFromMeta = c
                }
            case "item":
                if let id = attributes["id"], !id.isEmpty, let rawHref = attributes["href"], !rawHref.isEmpty {
                    manifest[id] = ManifestItem(
                        id: id,
                        href: EpubParser.decodeHref(rawHref),
                        mediaType: attributes["media-type"] ?? "",
                        properties: attributes["properties"] ?? ""
                    )
                }
            case "itemref":
                if let idRef = attributes["idref"], !idRef.isEmpty {
                    spineItemRefs.append(idRef)
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            buffer += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let local = elementName.components(separatedBy: ":").last?.lowercased() ?? ""
            let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if local == "title", (title == nil || title?.isEmpty == true), !text.isEmpty {
                title = text
            } else if local == "creator", (author == nil || author?.isEmpty == true), !text.isEmpty {
                author = text
            }
            activeElement = nil
            buffer = ""
        }
    }

    private final class NavHtmlDelegate: NSObject, XMLParserDelegate {
        let baseDir: String
        let spinePathToIndex: [String: Int]
        var items: [TocItem] = []

        private var currentHref: String?
        private var labelBuf = ""

        init(baseDir: String, spinePathToIndex: [String: Int]) {
            self.baseDir = baseDir
            self.spinePathToIndex = spinePathToIndex
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
            let local = elementName.components(separatedBy: ":").last?.lowercased()
            if local == "a", let href = attributes["href"], !href.isEmpty {
                currentHref = EpubParser.decodeHref(href)
                labelBuf = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if currentHref != nil { labelBuf += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let local = elementName.components(separatedBy: ":").last?.lowercased()
            if local == "a", let rawHref = currentHref {
                let label = labelBuf.trimmingCharacters(in: .whitespacesAndNewlines)
                let clean = EpubParser.resolveRelativePath(baseDir: baseDir, href: rawHref)
                if !label.isEmpty, let idx = spinePathToIndex[clean] {
                    items.append(TocItem(title: label, unitIndex: idx, href: rawHref))
                }
                currentHref = nil
                labelBuf = ""
            }
        }
    }

    private final class NcxXmlDelegate: NSObject, XMLParserDelegate {
        let baseDir: String
        let spinePathToIndex: [String: Int]
        var items: [TocItem] { pendingItems.compactMap { $0 } }

        private var pendingItems: [TocItem?] = []
        private var slotStack: [Int] = []
        private var navDepth = 0
        private var labelStack: [String] = []
        private var srcStack: [String?] = []
        private var captureText = false
        private var textBuf = ""

        init(baseDir: String, spinePathToIndex: [String: Int]) {
            self.baseDir = baseDir
            self.spinePathToIndex = spinePathToIndex
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String]) {
            let local = elementName.components(separatedBy: ":").last?.lowercased()
            switch local {
            case "navpoint":
                navDepth += 1
                slotStack.append(pendingItems.count)
                pendingItems.append(nil)
                labelStack.append("")
                srcStack.append(nil)
            case "text" where navDepth > 0:
                captureText = true
                textBuf = ""
            case "content" where navDepth > 0:
                if let src = attributes["src"], !src.isEmpty, let lastIdx = srcStack.indices.last, srcStack[lastIdx] == nil {
                    srcStack[lastIdx] = EpubParser.decodeHref(src)
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if captureText { textBuf += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let local = elementName.components(separatedBy: ":").last?.lowercased()
            switch local {
            case "text" where captureText:
                let cleaned = textBuf.trimmingCharacters(in: .whitespacesAndNewlines)
                if let lastIdx = labelStack.indices.last, labelStack[lastIdx].isEmpty, !cleaned.isEmpty {
                    labelStack[lastIdx] = cleaned
                }
                captureText = false
                textBuf = ""
            case "navpoint" where navDepth > 0:
                let slot = slotStack.removeLast()
                let label = labelStack.removeLast()
                let rawSrc = srcStack.removeLast()
                navDepth -= 1
                if !label.isEmpty, let src = rawSrc {
                    let resolved = EpubParser.resolveRelativePath(baseDir: baseDir, href: src)
                    if let idx = spinePathToIndex[resolved] {
                        pendingItems[slot] = TocItem(title: label, unitIndex: idx, href: src)
                    }
                }
            default:
                break
            }
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
