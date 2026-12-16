import Foundation

/// Finds the wake phrase "OK Mac" in a running speech transcript and returns
/// what was said after it. Pure text matching, so it is tested offline.
///
/// Speech recognizers spell the phrase many ways ("OK Mac", "okay Mac",
/// "Ô kê Mác" in Vietnamese, "OK Max"), so the transcript is folded to plain
/// lowercase ASCII before matching.
public enum WakePhrase {
    /// First words: the many spellings of "OK".
    static let ok = ["ok", "okay", "okey", "oke", "okê", "o k", "o ke", "o kay", "ô kê", "ô ke", "o kê", "ôkê", "ok e"]
    /// Second word: "Mac" and what recognizers hear for it.
    static let mac = ["mac", "mác", "mạc", "mắc", "mát", "mack", "mach", "max", "mak", "macbook", "mặc",
                      // What Apple's Vietnamese recognizer writes for "Mac" (seen in wake.log).
                      "mark", "mar", "marc", "bac", "back", "mart", "mat", "matt", "mặt", "mách", "match", "mak", "macs"]

    /// Lowercase, no diacritics, punctuation turned into spaces, single spaces.
    public static func fold(_ s: String) -> String {
        let plain = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "đ", with: "d")
        let spaced = plain.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(spaced).split(separator: " ").joined(separator: " ")
    }

    static let pattern: NSRegularExpression = {
        let oks = Set(ok.map(fold)).sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern(for:))
        let macs = Set(mac.map(fold)).sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern(for:))
        return try! NSRegularExpression(pattern: "(?:^| )(?:\(oks.joined(separator: "|"))) ?(?:\(macs.joined(separator: "|")))(?= |$)")
    }()

    /// Spoken controls that need no "OK Mac": each is one word said twice.
    public enum Control: String, Sendable {
        /// "Hide Hide": hide the on-screen companion.
        case hide
        /// "Quit Quit": quit Freefall.
        case quit
    }

    static let controls: [(Control, NSRegularExpression)] = [
        (.hide, try! NSRegularExpression(pattern: "(?:^| )(?:hide|hyde) (?:hide|hyde)(?= |$)")),
        (.quit, try! NSRegularExpression(pattern: "(?:^| )quit quit(?= |$)")),
    ]

    /// The spoken control in the transcript, if any ("Hide, hide." counts).
    public static func control(in transcript: String) -> Control? {
        let folded = fold(transcript)
        let range = NSRange(folded.startIndex..., in: folded)
        return controls.first { $0.1.firstMatch(in: folded, range: range) != nil }?.0
    }

    /// nil when the transcript has no wake phrase. Otherwise the words spoken
    /// after the last wake phrase, as the recognizer wrote them (with their
    /// accents), trimmed; empty when nothing was said after it yet.
    public static func command(in transcript: String) -> String? {
        let folded = fold(transcript)
        let range = NSRange(folded.startIndex..., in: folded)
        guard let last = pattern.matches(in: folded, range: range).last,
              let end = Range(last.range, in: folded)?.upperBound else { return nil }
        // Words after the phrase in the folded text, mapped back to the
        // original words: folding keeps the word count.
        let wordsBefore = folded[..<end].split(separator: " ").count
        let original = transcript.split(whereSeparator: { $0.isWhitespace })
        let foldedWords = original.map { fold(String($0)) }
        // Original words can fold to zero or several words (punctuation): walk
        // until the folded word count passes the phrase.
        var count = 0
        var index = 0
        while index < original.count && count < wordsBefore {
            count += foldedWords[index].split(separator: " ").count
            index += 1
        }
        let rest = original[index...].joined(separator: " ")
        return rest.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
    }
}
