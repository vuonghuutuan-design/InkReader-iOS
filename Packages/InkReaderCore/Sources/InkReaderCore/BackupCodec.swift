import Foundation

public struct BackupSnapshot: Equatable, Sendable {
    public var books: [Book]
    public var shelves: [Shelf]
    public var bookmarks: [Bookmark]
    public var highlights: [Highlight]
    public var replacements: [TextReplacement]
    public var preferences: ReadingPreferences?
    public var summary: String

    public init(
        books: [Book],
        shelves: [Shelf],
        bookmarks: [Bookmark],
        highlights: [Highlight],
        replacements: [TextReplacement],
        preferences: ReadingPreferences?,
        summary: String = ""
    ) {
        self.books = books
        self.shelves = shelves
        self.bookmarks = bookmarks
        self.highlights = highlights
        self.replacements = replacements
        self.preferences = preferences
        self.summary = summary
    }
}

/// Pure-Swift JSON backup encoder & decoder (v4 InkReader-iOS, backward-compatible with FoldReader v1–v3 & InkReader Android v4).
public enum BackupCodec {

    public static func exportJson(
        books allBooks: [Book],
        shelves: [Shelf],
        bookmarks allBookmarks: [Bookmark],
        highlights allHighlights: [Highlight],
        replacements: [TextReplacement],
        preferences: ReadingPreferences?,
        options: BackupOptions = BackupOptions(),
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> (json: String, bookCount: Int) {
        let books = options.includeTrash ? allBooks : allBooks.filter { $0.deletedAtMs == nil }
        let includedIds = Set(books.map(\.id))

        let filteredBookmarks = allBookmarks.filter { includedIds.contains($0.bookId) }
        let filteredHighlights = allHighlights.filter { includedIds.contains($0.bookId) }

        var root: [String: Any] = [
            "backupVersion": 4,
            "appName": "InkReader",
            "appVersion": "0.1.0",
            "platform": "iOS",
            "exportedAt": nowMs
        ]

        root["shelves"] = shelves.map { shelf in
            [
                "id": shelf.id,
                "name": shelf.name,
                "createdAt": shelf.createdAtMs
            ] as [String: Any]
        }

        if options.includeReplacements {
            root["replacements"] = replacements.map { rule in
                [
                    "sourcePattern": rule.sourcePattern,
                    "replacementText": rule.replacementText,
                    "caseSensitive": rule.caseSensitive,
                    "enabled": rule.enabled,
                    "createdAt": rule.createdAtMs
                ] as [String: Any]
            }
        }

        if options.includePreferences, let prefs = preferences {
            root["preferences"] = [
                "oledTheme": prefs.theme.rawValue,
                "einkTheme": mapThemeToAndroidInkReaderName(prefs.theme),
                "fontSizePt": prefs.fontSizePt,
                "fontSizeSp": prefs.fontSizePt,
                "lineHeight": prefs.lineHeight,
                "fontFamily": prefs.fontFamily.rawValue,
                "boldWeightBoost": prefs.boldWeightBoost,
                "marginHorizontalPt": prefs.marginHorizontalPt,
                "marginHorizontalDp": prefs.marginHorizontalPt,
                "marginVerticalPt": prefs.marginVerticalPt,
                "marginVerticalDp": prefs.marginVerticalPt,
                "paragraphSpacingPt": prefs.paragraphSpacingPt,
                "paragraphSpacingDp": prefs.paragraphSpacingPt,
                "textAlignMode": prefs.textAlignMode.rawValue,
                "autoJoinBrokenLines": prefs.autoJoinBrokenLines,
                "readingMode": prefs.readingMode.rawValue,
                "twoColumnsInLandscape": prefs.twoColumnsInLandscape,
                "pdfFitMode": prefs.pdfFitMode.rawValue,
                "autoCropPdfMargins": prefs.autoCropPdfMargins,
                "pdfNightInvertOnDarkTheme": prefs.pdfNightInvertOnDarkTheme,
                "showFooterStatus": prefs.showFooterStatus,
                "dimmerAlpha": prefs.dimmerAlpha,
                "readingRulerEnabled": prefs.readingRulerEnabled,
                "hapticsEnabled": prefs.hapticsEnabled,
                "orientationLock": prefs.orientationLock.rawValue,
                "autoOpenLastBook": prefs.autoOpenLastBook
            ] as [String: Any]
        }

        root["books"] = books.map { b -> [String: Any] in
            var obj: [String: Any] = [
                "id": b.id,
                "title": b.title,
                "author": b.author,
                "format": b.format.rawValue,
                "currentUnitIndex": b.currentUnitIndex,
                "progressInUnit": b.progressInUnit,
                "overallProgress": b.overallProgress,
                "readingStatus": b.readingStatus.rawValue,
                "isFavorite": b.isFavorite,
                "readingTimeMs": b.readingTimeMs,
                "fileSizeBytes": b.fileSizeBytes
            ]
            if let fp = b.sourceFingerprint, !fp.isEmpty { obj["sourceFingerprint"] = fp }
            if let driveId = b.driveFileId, !driveId.isEmpty { obj["driveFileId"] = driveId }
            if let driveUrl = b.driveSourceUrl, !driveUrl.isEmpty { obj["driveSourceUrl"] = driveUrl }
            if let lastRead = b.lastReadAtMs { obj["lastReadAt"] = lastRead }
            if let deletedAt = b.deletedAtMs { obj["deletedAt"] = deletedAt }
            return obj
        }

        var refs: [[String: Any]] = []
        for book in books {
            for shelfId in book.shelfIds {
                refs.append(["bookId": book.id, "shelfId": shelfId])
            }
        }
        root["bookShelves"] = refs

        root["bookmarks"] = filteredBookmarks.map { bm in
            [
                "bookId": bm.bookId,
                "unitIndex": bm.unitIndex,
                "progressInUnit": bm.progressInUnit,
                "label": bm.label,
                "createdAt": bm.createdAtMs
            ] as [String: Any]
        }

        root["highlights"] = filteredHighlights.map { hl in
            [
                "bookId": hl.bookId,
                "unitIndex": hl.unitIndex,
                "progressInUnit": hl.progressInUnit,
                "selectedText": hl.selectedText,
                "note": hl.note,
                "colorName": hl.color.rawValue,
                "createdAt": hl.createdAtMs
            ] as [String: Any]
        }

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        guard let json = String(data: data, encoding: .utf8) else {
            throw BookParseError.corruptedFile("Không thể mã hóa JSON sao lưu UTF-8")
        }
        return (json, books.count)
    }

    public static func importJson(
        _ rawJson: String,
        existingBooks: [Book],
        existingShelves: [Shelf],
        existingBookmarks: [Bookmark],
        existingHighlights: [Highlight],
        existingReplacements: [TextReplacement],
        currentPreferences: ReadingPreferences,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> BackupSnapshot {
        guard let data = rawJson.data(using: .utf8),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BookParseError.corruptedFile("Tệp sao lưu JSON không hợp lệ.")
        }

        // 1. Shelves
        var mergedShelves = existingShelves
        var shelfIndexById: [String: Int] = [:]
        for (i, s) in mergedShelves.enumerated() {
            shelfIndexById[s.id] = i
        }
        var shelfRestored = 0
        if let arr = root["shelves"] as? [[String: Any]] {
            for obj in arr {
                guard let id = obj["id"] as? String, !id.isEmpty,
                      let name = obj["name"] as? String else { continue }
                let created = int64Value(obj["createdAt"]) ?? nowMs
                let shelf = Shelf(id: id, name: name, createdAtMs: created)
                if let idx = shelfIndexById[id] {
                    mergedShelves[idx] = shelf
                } else {
                    shelfIndexById[id] = mergedShelves.count
                    mergedShelves.append(shelf)
                }
                shelfRestored += 1
            }
        }

        // 2. Text Replacements
        var mergedRules = existingReplacements
        var seenRuleKeys = Set(mergedRules.map { "\($0.sourcePattern)|\($0.replacementText)" })
        var ruleRestored = 0
        if let arr = root["replacements"] as? [[String: Any]] {
            for obj in arr {
                guard let src = obj["sourcePattern"] as? String, !src.isEmpty,
                      let dst = obj["replacementText"] as? String else { continue }
                if seenRuleKeys.insert("\(src)|\(dst)").inserted {
                    mergedRules.append(
                        TextReplacement(
                            sourcePattern: src,
                            replacementText: dst,
                            caseSensitive: boolValue(obj["caseSensitive"]) ?? false,
                            enabled: boolValue(obj["enabled"]) ?? true,
                            createdAtMs: int64Value(obj["createdAt"]) ?? nowMs
                        )
                    )
                    ruleRestored += 1
                }
            }
        }

        // 3. Preferences
        var restoredPrefs: ReadingPreferences?
        if let p = root["preferences"] as? [String: Any] {
            var updated = currentPreferences
            updated.theme = mapIncomingTheme(p: p, fallback: currentPreferences.theme)

            if let fs = intValue(p["fontSizePt"]) ?? intValue(p["fontSizeSp"]) {
                updated.fontSizePt = min(36, max(13, fs))
            }
            if let lh = doubleValue(p["lineHeight"]) {
                updated.lineHeight = min(2.2, max(1.15, lh))
            }
            if let ff = p["fontFamily"] as? String, let parsed = ReaderFontFamily(rawValue: ff) {
                updated.fontFamily = parsed
            }
            if let bw = intValue(p["boldWeightBoost"]) {
                updated.boldWeightBoost = min(2, max(0, bw))
            }
            if let mh = intValue(p["marginHorizontalPt"]) ?? intValue(p["marginHorizontalDp"]) {
                updated.marginHorizontalPt = min(48, max(6, mh))
            }
            if let mv = intValue(p["marginVerticalPt"]) ?? intValue(p["marginVerticalDp"]) {
                updated.marginVerticalPt = min(48, max(6, mv))
            }
            if let ps = intValue(p["paragraphSpacingPt"]) ?? intValue(p["paragraphSpacingDp"]) {
                updated.paragraphSpacingPt = min(28, max(2, ps))
            }
            if let ta = p["textAlignMode"] as? String, let parsed = TextAlignMode(rawValue: ta) {
                updated.textAlignMode = parsed
            }
            if let aj = boolValue(p["autoJoinBrokenLines"]) {
                updated.autoJoinBrokenLines = aj
            }
            if let rm = p["readingMode"] as? String, let parsed = ReadingMode(rawValue: rm) {
                updated.readingMode = parsed
            }
            if let tc = boolValue(p["twoColumnsInLandscape"]) {
                updated.twoColumnsInLandscape = tc
            }
            if let pf = p["pdfFitMode"] as? String, let parsed = PdfFitMode(rawValue: pf) {
                updated.pdfFitMode = parsed
            }
            if let ac = boolValue(p["autoCropPdfMargins"]) {
                updated.autoCropPdfMargins = ac
            }
            if let ni = boolValue(p["pdfNightInvertOnDarkTheme"]) {
                updated.pdfNightInvertOnDarkTheme = ni
            }
            if let sf = boolValue(p["showFooterStatus"]) {
                updated.showFooterStatus = sf
            }
            if let da = doubleValue(p["dimmerAlpha"]) {
                updated.dimmerAlpha = min(0.75, max(0.0, da))
            }
            if let rr = boolValue(p["readingRulerEnabled"]) {
                updated.readingRulerEnabled = rr
            }
            if let he = boolValue(p["hapticsEnabled"]) {
                updated.hapticsEnabled = he
            }
            if let ol = p["orientationLock"] as? String, let parsed = OrientationLock(rawValue: ol) {
                updated.orientationLock = parsed
            }
            if let ao = boolValue(p["autoOpenLastBook"]) {
                updated.autoOpenLastBook = ao
            }
            restoredPrefs = updated
        }

        // 4. Match & update existing local books
        var updatedBooks = existingBooks
        var idxById: [String: Int] = [:]
        var idxByDriveId: [String: Int] = [:]
        var idxByFingerprint: [String: Int] = [:]
        var idxByTitleAuthor: [String: Int] = [:]
        for (i, b) in updatedBooks.enumerated() {
            idxById[b.id] = i
            if let d = b.driveFileId, !d.isEmpty { idxByDriveId[d] = i }
            if let fp = b.sourceFingerprint, !fp.isEmpty { idxByFingerprint[fp] = i }
            idxByTitleAuthor["\(b.title.lowercased())|\(b.author.lowercased())"] = i
        }

        var idMap: [String: String] = [:]
        var matchedBooks = 0
        if let arr = root["books"] as? [[String: Any]] {
            for obj in arr {
                guard let oldId = obj["id"] as? String, !oldId.isEmpty else { continue }
                let driveId = (obj["driveFileId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let fp = (obj["sourceFingerprint"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = (obj["title"] as? String) ?? ""
                let author = (obj["author"] as? String) ?? ""
                let taKey = "\(title.lowercased())|\(author.lowercased())"

                let targetIdx = idxById[oldId]
                    ?? (driveId.flatMap { $0.isEmpty ? nil : idxByDriveId[$0] })
                    ?? (fp.flatMap { $0.isEmpty ? nil : idxByFingerprint[$0] })
                    ?? idxByTitleAuthor[taKey]

                guard let idx = targetIdx else { continue }
                idMap[oldId] = updatedBooks[idx].id

                if !title.isEmpty { updatedBooks[idx].title = title }
                if !author.isEmpty { updatedBooks[idx].author = author }
                if let u = intValue(obj["currentUnitIndex"]) {
                    updatedBooks[idx].currentUnitIndex = max(0, u)
                }
                if let pu = doubleValue(obj["progressInUnit"]) {
                    updatedBooks[idx].progressInUnit = min(1.0, max(0.0, pu))
                }
                if let op = doubleValue(obj["overallProgress"]) {
                    updatedBooks[idx].overallProgress = min(1.0, max(0.0, op))
                }
                if let statusRaw = obj["readingStatus"] as? String {
                    updatedBooks[idx].readingStatus = ReadingStatus.fromName(statusRaw)
                }
                if let fav = boolValue(obj["isFavorite"]) {
                    updatedBooks[idx].isFavorite = fav
                }
                if let lr = int64Value(obj["lastReadAt"]) {
                    updatedBooks[idx].lastReadAtMs = lr
                }
                if let rt = int64Value(obj["readingTimeMs"]), rt > updatedBooks[idx].readingTimeMs {
                    updatedBooks[idx].readingTimeMs = rt
                }
                matchedBooks += 1
            }
        }

        // 5. Book-Shelf memberships
        if let arr = root["bookShelves"] as? [[String: Any]] {
            var bookIdxByNewId: [String: Int] = [:]
            for (i, b) in updatedBooks.enumerated() { bookIdxByNewId[b.id] = i }

            for obj in arr {
                guard let oldBookId = obj["bookId"] as? String,
                      let mappedBookId = idMap[oldBookId],
                      let shelfId = obj["shelfId"] as? String,
                      let bIdx = bookIdxByNewId[mappedBookId] else { continue }
                if !updatedBooks[bIdx].shelfIds.contains(shelfId) {
                    updatedBooks[bIdx].shelfIds.append(shelfId)
                }
            }
        }

        // 6. Bookmarks
        var mergedBookmarks = existingBookmarks
        var seenBm = Set(mergedBookmarks.map { "\($0.bookId)|\($0.unitIndex)|\($0.label)" })
        var bookmarkRestored = 0
        if let arr = root["bookmarks"] as? [[String: Any]] {
            for obj in arr {
                guard let oldBookId = obj["bookId"] as? String,
                      let mappedId = idMap[oldBookId] else { continue }
                let unit = intValue(obj["unitIndex"]) ?? 0
                let label = (obj["label"] as? String) ?? ""
                if seenBm.insert("\(mappedId)|\(unit)|\(label)").inserted {
                    mergedBookmarks.append(
                        Bookmark(
                            bookId: mappedId,
                            unitIndex: unit,
                            progressInUnit: doubleValue(obj["progressInUnit"]) ?? 0.0,
                            label: label,
                            createdAtMs: int64Value(obj["createdAt"]) ?? nowMs
                        )
                    )
                    bookmarkRestored += 1
                }
            }
        }

        // 7. Highlights
        var mergedHighlights = existingHighlights
        var seenHl = Set(mergedHighlights.map { "\($0.bookId)|\($0.unitIndex)|\($0.selectedText)" })
        var highlightRestored = 0
        if let arr = root["highlights"] as? [[String: Any]] {
            for obj in arr {
                guard let oldBookId = obj["bookId"] as? String,
                      let mappedId = idMap[oldBookId] else { continue }
                let unit = intValue(obj["unitIndex"]) ?? 0
                let selected = (obj["selectedText"] as? String) ?? ""
                if seenHl.insert("\(mappedId)|\(unit)|\(selected)").inserted {
                    mergedHighlights.append(
                        Highlight(
                            bookId: mappedId,
                            unitIndex: unit,
                            progressInUnit: doubleValue(obj["progressInUnit"]) ?? 0.0,
                            selectedText: selected,
                            note: (obj["note"] as? String) ?? "",
                            color: HighlightColor.fromName((obj["colorName"] as? String) ?? "YELLOW"),
                            createdAtMs: int64Value(obj["createdAt"]) ?? nowMs
                        )
                    )
                    highlightRestored += 1
                }
            }
        }

        let prefsNote = restoredPrefs != nil ? ", đã áp dụng cài đặt hiển thị" : ""
        let summary = "Khôi phục: \(matchedBooks) sách, \(shelfRestored) kệ, \(bookmarkRestored) dấu, \(highlightRestored) ghi chú, \(ruleRestored) quy tắc\(prefsNote)"

        return BackupSnapshot(
            books: updatedBooks,
            shelves: mergedShelves,
            bookmarks: mergedBookmarks,
            highlights: mergedHighlights,
            replacements: mergedRules,
            preferences: restoredPrefs,
            summary: summary
        )
    }

    private static func mapThemeToAndroidInkReaderName(_ theme: OLEDReaderTheme) -> String {
        switch theme {
        case .systemLight: return "PURE_WHITE"
        case .sepia: return "WARM_PAPER"
        case .einkPaper: return "MINT"
        case .twilight, .oledPureBlack: return "EINK_NIGHT"
        }
    }

    private static func mapIncomingTheme(p: [String: Any], fallback: OLEDReaderTheme) -> OLEDReaderTheme {
        if let oled = p["oledTheme"] as? String, let exact = OLEDReaderTheme(rawValue: oled) {
            return exact
        }
        let einkOrFold = (p["einkTheme"] as? String) ?? (p["theme"] as? String) ?? ""
        switch einkOrFold {
        case "LIGHT", "PURE_WHITE": return .systemLight
        case "SEPIA", "WARM_PAPER", "WARM_NIGHT": return .sepia
        case "EINK", "MINT": return .einkPaper
        case "TWILIGHT": return .twilight
        case "AMOLED_DARK", "EINK_NIGHT": return .oledPureBlack
        default: return fallback
        }
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        return nil
    }

    private static func int64Value(_ any: Any?) -> Int64? {
        if let i = any as? Int64 { return i }
        if let i = any as? Int { return Int64(i) }
        if let n = any as? NSNumber { return n.int64Value }
        return nil
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func boolValue(_ any: Any?) -> Bool? {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.boolValue }
        return nil
    }
}
