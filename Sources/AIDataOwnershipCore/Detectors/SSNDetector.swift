import Foundation

/// Finds US Social Security Numbers (red level).
///
/// A number is reported only when **all** of these are true:
/// 1. It looks like `123-45-6789`, `123 45 6789`, or `123456789`
///    (the same separator between all three parts).
/// 2. It is not part of a longer number: no digit directly before or after
///    it, and no digit group joined to it with a dash (like `1-123-45-6789`).
///    A digit after a *space* is fine ("SSN 123-45-6789 2 times").
/// 3. A context word ("SSN", "social security", "soc sec") appears within
///    `contextWindow` characters before or after it. Nine random digits are
///    very common, so the context word keeps false alarms down.
/// 4. It follows the SSA rules: area is not 000, 666, or 900-999; group is
///    not 00; serial is not 0000.
/// 5. It is not a famous published example (like the "Woolworth" 078-05-1120).
///
/// Rule 3 can be turned off with `requiresContextWord: false`. Chat titles
/// use that mode: a title is short ("123-45-6789 tax form"), so there is often
/// no room for a context word, and hiding a few digits too many in a title is
/// harmless. Message text always keeps the context-word rule.
public struct SSNDetector: Detector {

    /// How far (in characters) to look for a context word around a number.
    public let contextWindow: Int
    /// When `false`, any valid SSN-shaped number is reported (rules 1, 2, 4
    /// and 5 still apply). Only meant for short text like chat titles.
    public let requiresContextWord: Bool

    public init(contextWindow: Int = 40, requiresContextWord: Bool = true) {
        self.contextWindow = contextWindow
        self.requiresContextWord = requiresContextWord
    }

    /// Well-known example numbers printed in ads and on sample cards.
    static let knownFakes: Set<String> = ["078051120", "219099999"]

    // 3 digits, optional separator, 2 digits, the SAME separator, 4 digits.
    // The lookarounds stop matches inside longer numbers such as
    // "1234567890" (extra digit) or "1-123-45-6789" (dash-joined group).
    // Only a dash counts as "joined": a space followed by a digit is a new word.
    private static let numberPattern = try! NSRegularExpression(
        pattern: #"(?<!\d)(?<!\d-)(\d{3})([- ]?)(\d{2})\2(\d{4})(?!\d)(?!-\d)"#
    )

    // Context words, as whole words, any case: SSN / SSNs, social security, soc sec / soc. sec.
    private static let contextPattern = try! NSRegularExpression(
        pattern: #"\b(ssns?|social\s+security|soc\.?\s*sec)\b"#,
        options: [.caseInsensitive]
    )

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        return Self.numberPattern.matches(in: text, range: fullRange).compactMap { match in
            let area = nsText.substring(with: match.range(at: 1))
            let group = nsText.substring(with: match.range(at: 3))
            let serial = nsText.substring(with: match.range(at: 4))

            guard Self.isValid(area: area, group: group, serial: serial),
                  !requiresContextWord || hasContextWord(near: match.range, in: nsText),
                  let range = Range(match.range, in: text) else {
                return nil
            }
            return DetectedMatch(kind: .ssn, range: range)
        }
    }

    /// SSA rules plus the list of famous fake numbers.
    static func isValid(area: String, group: String, serial: String) -> Bool {
        guard let areaNumber = Int(area) else { return false }
        if areaNumber == 0 || areaNumber == 666 || areaNumber >= 900 { return false }
        if group == "00" || serial == "0000" { return false }
        return !knownFakes.contains(area + group + serial)
    }

    /// True if a context word is within `contextWindow` characters of `range`.
    private func hasContextWord(near range: NSRange, in text: NSString) -> Bool {
        let start = max(0, range.location - contextWindow)
        let end = min(text.length, range.location + range.length + contextWindow)
        let window = NSRange(location: start, length: end - start)
        return Self.contextPattern.firstMatch(in: text as String, range: window) != nil
    }
}
