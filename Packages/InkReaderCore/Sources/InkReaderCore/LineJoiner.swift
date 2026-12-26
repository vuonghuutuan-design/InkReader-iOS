import Foundation

/// Unwraps hard line breaks imported from plain/AZW3/scanned EPUB prose while keeping
/// intentional paragraph breaks and dialogue dashes intact.
public enum LineJoiner {

    private static let trailingSentencePunctuation = CharacterSet(charactersIn: ".!?…:;\"'”’»)")
    private static let leadingDialogueOrBullet = CharacterSet(charactersIn: "-–—•*\"“«")

    public static func unwrapHardNewlines(_ text: String) -> String {
        if !text.contains("\n") { return text }

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
        var result = ""
        for idx in lines.indices {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !result.hasSuffix("\n\n") && !result.isEmpty {
                    result += "\n\n"
                }
                continue
            }
            if result.isEmpty {
                result += trimmed
                continue
            }
            if result.hasSuffix("\n") {
                result += trimmed
                continue
            }

            let endsWithBreakPunct = result.unicodeScalars.last.map { trailingSentencePunctuation.contains($0) } ?? false
            let nextStartsDialogue = trimmed.unicodeScalars.first.map { leadingDialogueOrBullet.contains($0) } ?? false

            if endsWithBreakPunct || nextStartsDialogue {
                result += "\n" + trimmed
            } else {
                result += " " + trimmed
            }
        }
        return result
    }
}
