import Foundation

/// Applies user-defined reading-time text substitutions (name fixes, OCR typo cleanup, etc.)
/// while keeping UTF-16 [TextSpan] bold/italic indices synchronized.
public enum TextReplacer {

    public static func apply(
        text: String,
        spans: [TextSpan],
        rules: [TextReplacement]
    ) -> (text: String, spans: [TextSpan]) {
        let activeRules = rules.filter { $0.enabled && !$0.sourcePattern.isEmpty }
        guard !activeRules.isEmpty, !text.isEmpty else {
            return (text, spans)
        }

        var currentText = text
        var currentSpans = spans

        for rule in activeRules {
            let options: NSString.CompareOptions = rule.caseSensitive ? [] : [.caseInsensitive]
            let srcLen = (rule.sourcePattern as NSString).length
            let repLen = (rule.replacementText as NSString).length
            guard srcLen > 0 else { continue }

            var nsCur = currentText as NSString
            var searchStart = 0

            while searchStart < nsCur.length {
                let searchRange = NSRange(location: searchStart, length: nsCur.length - searchStart)
                let match = nsCur.range(of: rule.sourcePattern, options: options, range: searchRange)
                if match.location == NSNotFound { break }

                let rStart = match.location
                let rEnd = rStart + match.length
                let delta = repLen - match.length

                let mutable = NSMutableString(string: currentText)
                mutable.replaceCharacters(in: match, with: rule.replacementText)
                currentText = mutable as String
                nsCur = currentText as NSString

                if delta != 0 && !currentSpans.isEmpty {
                    currentSpans = currentSpans.compactMap { sp in
                        let newStart: Int
                        if sp.startUtf16 <= rStart {
                            newStart = sp.startUtf16
                        } else if sp.startUtf16 >= rEnd {
                            newStart = sp.startUtf16 + delta
                        } else {
                            newStart = rStart
                        }

                        let newEnd: Int
                        if sp.endUtf16 <= rStart {
                            newEnd = sp.endUtf16
                        } else if sp.endUtf16 >= rEnd {
                            newEnd = sp.endUtf16 + delta
                        } else {
                            newEnd = rStart + repLen
                        }

                        let clampedStart = max(0, min(newStart, nsCur.length))
                        let clampedEnd = max(clampedStart, min(newEnd, nsCur.length))
                        guard clampedEnd > clampedStart else { return nil }
                        return TextSpan(startUtf16: clampedStart, endUtf16: clampedEnd, type: sp.type)
                    }
                }

                let nextPos = rStart + repLen
                if nextPos <= searchStart {
                    searchStart += 1
                } else {
                    searchStart = nextPos
                }
            }
        }

        return (currentText, currentSpans)
    }

    public static func applySimple(text: String, rules: [TextReplacement]) -> String {
        apply(text: text, spans: [], rules: rules).text
    }

    public static func applyToBlocks(_ blocks: [ChapterBlock], rules: [TextReplacement]) -> [ChapterBlock] {
        let activeRules = rules.filter { $0.enabled && !$0.sourcePattern.isEmpty }
        guard !activeRules.isEmpty else { return blocks }

        return blocks.map { block in
            switch block {
            case .heading(let level, let text, let startChar, let endChar):
                let updated = applySimple(text: text, rules: activeRules)
                return .heading(level: level, text: updated, startChar: startChar, endChar: endChar)
            case .paragraph(let text, let spans, let isQuote, let isListItem, let startChar, let endChar):
                let res = apply(text: text, spans: spans, rules: activeRules)
                return .paragraph(
                    text: res.text,
                    spans: res.spans,
                    isQuote: isQuote,
                    isListItem: isListItem,
                    startChar: startChar,
                    endChar: endChar
                )
            case .image, .divider:
                return block
            }
        }
    }
}
