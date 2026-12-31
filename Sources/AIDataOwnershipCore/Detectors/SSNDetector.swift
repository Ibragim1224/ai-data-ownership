import Foundation

/// Finds US Social Security Numbers and tax ID numbers (ITINs), red level.
///
/// A number is reported only when **all** of these are true:
/// 1. It looks like `123-45-6789`, `123 45 6789`, `123456789`, `123.45.6789`,
///    `123–45–6789` (en dash), `123—45—6789` (em dash) or uses a no-break
///    space. The same separator must be used between all three parts.
/// 2. It is not part of a longer number: no digit directly before or after
///    it, and no digit group joined to it with a dash or dot (like
///    `1-123-45-6789` or the version string `1.123.45.6789`).
///    A digit after a *space* is fine ("SSN 123-45-6789 2 times").
/// 3. A context word appears near it (see "Context words" below). Nine
///    random digits are very common, so the context word keeps false alarms down.
/// 4. It follows the SSA rules: area is not 000, 666, or 900-999; group is
///    not 00; serial is not 0000. One exception: an ITIN (a tax number the
///    IRS gives to people without an SSN) starts with 9 and has 70-88, 90-92
///    or 94-99 as the middle two digits.
/// 5. It is not a famous published example (like the "Woolworth" 078-05-1120).
///
/// Context words, as whole words in any case, within `contextWindow`
/// characters before or after the number:
/// - SSN words: "SSN", "S.S.N.", "SS#", "social security", "soc sec", "ITIN".
/// - Tax form words: "tax ID", "taxpayer ID", "taxpayer identification",
///   "TIN", "W-2", "W-4", "W-9", "1040", "1099". The last two do not count
///   as a price ("$1099") or inside a card number or an IBAN
///   ("4111 1111 1099 1117").
/// - The word "social" counts too, but only right before the number
///   ("my social: 123-45-6789", "social # 123-45-6789"): at most 20
///   characters before it, with only "is", "number", "no", "#", ":",
///   spaces, quotes, brackets or bold marks ("my social **123-45-6789**") in
///   between. So "social media 123-45-6789" is not reported.
/// - Spanish and Russian words ("seguro social", "соцстрахование") have their
///   own, stricter rules: see `spanishAndRussianNumbers`.
///
/// A number right after the word "passport" ("Passport no. 123456789") is
/// left to `PassportDetector`, also if a context word is near it.
///
/// Rule 3 can be turned off with `requiresContextWord: false`. Chat titles
/// use that mode: a title is short ("123-45-6789 tax form"), so there is often
/// no room for a context word, and hiding a few digits too many in a title is
/// harmless. Two kinds of numbers still need a context word in that mode:
/// numbers with dots or long dashes (they look like version numbers and
/// dates) and ITINs (most 9xx numbers are not tax IDs).
/// Message text always keeps the context-word rule.
public struct SSNDetector: Detector {

    /// How far (in characters) to look for a context word around a number.
    public let contextWindow: Int
    /// When `false`, plain SSN-shaped numbers (dash, space, no-break space or
    /// no separator) are reported without a context word. Rules 1, 2, 4 and 5
    /// still apply. Only meant for short text like chat titles.
    public let requiresContextWord: Bool

    public init(contextWindow: Int = 40, requiresContextWord: Bool = true) {
        self.contextWindow = contextWindow
        self.requiresContextWord = requiresContextWord
    }

    /// Well-known example numbers printed in ads and on sample cards.
    static let knownFakes: Set<String> = ["078051120", "219099999"]

    /// Separators that always need a context word, also in title mode:
    /// dot, en dash (U+2013) and em dash (U+2014).
    static let contextOnlySeparators: Set<String> = [".", "\u{2013}", "\u{2014}"]

    // 3 digits, optional separator, 2 digits, the SAME separator, 4 digits.
    // Separators: dash, space, dot, en dash, em dash, no-break space.
    // The lookarounds stop matches inside longer numbers such as
    // "1234567890" (extra digit), "1-123-45-6789" (dash-joined group) or
    // "1.123.45.6789" (version string). Only a dash or dot counts as "joined":
    // a space followed by a digit is a new word.
    private static let numberPattern = try! NSRegularExpression(
        pattern: #"(?<!\d)(?<!\d[-.\u2013\u2014])(\d{3})([- .\u2013\u2014\u00A0]?)(\d{2})\2(\d{4})(?!\d)(?![-.\u2013\u2014]\d)"#
    )

    // Context words, as whole words, any case:
    // SSN / SSNs, S.S.N., SS# / SS #, social security, soc sec / soc. sec., ITIN,
    // tax ID, taxpayer ID / identification, TIN, W-2 / W-4 / W-9.
    // Every part is a fixed word or uses a single "\s*" (no nested repeats),
    // so the search stays fast on long text.
    private static let contextPattern = try! NSRegularExpression(
        // ("SS#" ends with "#", so it has no "\b" after it.)
        pattern: #"\b(?:ssns?|s\.s\.n|social\s+security|soc\.?\s*sec|itins?|tax\s*ids?|taxpayer\s+(?:ids?|identification)|tins?|w-[249])\b|\bss[ \t]?#"#,
        options: [.caseInsensitive]
    )

    // The tax forms 1040 and 1099. Their names are plain numbers, so
    // `hasTaxForm` also checks that they are not part of a longer number.
    private static let taxFormPattern = try! NSRegularExpression(pattern: #"(?<![$€£¥])\b(?:1040|1099)\b"#)

    /// Detectors for longer numbers that can contain 1040 or 1099.
    /// Only the ones with a checksum: an account number, a phone number or a
    /// password is a guess, and a wrong guess here would hide a real SSN
    /// ("bank account 1099 2024, 123-45-6789").
    private static let longNumberDetectors: [any Detector] = [CreditCardDetector(), IBANDetector()]

    // "social" directly before the number, with only "is", "number", "no",
    // "#", ":", spaces, bold marks, quotes or brackets in between
    // ("my social: ", "social # ", "**Social:** ", "__Social:__ ").
    // Run only on the 20 characters before a number, so it is always cheap.
    private static let socialPattern = try! NSRegularExpression(
        pattern: #"(?:\b|(?<![\p{L}\p{N}_])_{1,3})social(?:[\s:#*_`"'“”‘’«»(\[]|\bis\b|\bnumber\b|\bno\b\.?)*\z"#,
        options: [.caseInsensitive]
    )

    /// How far before the number "social" may start.
    static let socialWindow = 20

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        let candidates = Self.candidates(in: nsText)
        // Searched at most once per text, and only if 1040 or 1099 is the
        // only context word near a number.
        lazy var longNumbers = Self.longNumbers(in: text)

        let english: [DetectedMatch] = candidates.compactMap { candidate in
            // Title mode skips the context word only for plain SSNs.
            let needsContext = requiresContextWord
                || candidate.kind == .itin
                || Self.contextOnlySeparators.contains(candidate.separator)
            // Titles are only masked, so the kind doesn't matter there.
            if requiresContextWord, PassportDetector.isLabeled(candidate.range, in: nsText) { return nil }
            guard !needsContext
                    || hasContextWord(near: candidate.range, in: nsText)
                    || hasTaxForm(near: candidate.range, in: nsText, longNumbers: { longNumbers }),
                  let range = Range(candidate.range, in: text) else {
                return nil
            }
            return DetectedMatch(kind: .ssn, range: range)
        }
        // The title mode keeps its own rule. Titles are also masked with the
        // detectors for messages, so the new words help there too.
        guard requiresContextWord else { return english }
        return english + spanishAndRussianNumbers(in: text, candidates: candidates, foundAlready: english)
    }

    /// A number that passes every rule except the context word.
    struct Candidate {
        let range: NSRange
        /// The sign between the three parts, or "" for `123456789`.
        let separator: String
        let kind: NumberKind
    }

    private static func candidates(in text: NSString) -> [Candidate] {
        let fullRange = NSRange(location: 0, length: text.length)
        return numberPattern.matches(in: text as String, range: fullRange).compactMap { match in
            let part = { text.substring(with: match.range(at: $0)) }
            guard let kind = numberKind(area: part(1), group: part(3), serial: part(4)) else { return nil }
            return Candidate(range: match.range, separator: part(2), kind: kind)
        }
    }

    /// What a valid 9-digit number is. ITINs are reported as SSNs too
    /// (same kind, same mask); they only differ in needing a context word.
    enum NumberKind { case ssn, itin }

    /// SSA rules, the ITIN rule and the list of famous fake numbers.
    /// Returns `nil` for a number that can't be a real SSN or ITIN.
    static func numberKind(area: String, group: String, serial: String) -> NumberKind? {
        guard let areaNumber = Int(area), let groupNumber = Int(group) else { return nil }
        if serial == "0000" || knownFakes.contains(area + group + serial) { return nil }
        if areaNumber >= 900 {
            // ITIN: 9xx area and a middle part of 70-88, 90-92 or 94-99.
            let itinGroup = (70...88).contains(groupNumber)
                || (90...92).contains(groupNumber)
                || (94...99).contains(groupNumber)
            return itinGroup ? .itin : nil
        }
        if areaNumber == 0 || areaNumber == 666 || groupNumber == 0 { return nil }
        return .ssn
    }

    /// True if a context word is within `contextWindow` characters of `range`,
    /// or "social" is directly before it.
    ///
    /// The text before and after the number is searched separately, so the
    /// digits of the number itself never count as a context word
    /// (e.g. "1040" in 123-45-1040). Only a small piece of text around the
    /// number is searched, so long messages stay fast.
    private func hasContextWord(near range: NSRange, in text: NSString) -> Bool {
        if windows(around: range, in: text).contains(where: { Self.matches(Self.contextPattern, in: text, range: $0) }) {
            return true
        }
        let socialStart = max(0, range.location - Self.socialWindow)
        let socialRange = NSRange(location: socialStart, length: range.location - socialStart)
        return Self.matches(Self.socialPattern, in: text, range: socialRange)
    }

    /// The text up to `contextWindow` characters before and after `range`.
    private func windows(around range: NSRange, in text: NSString) -> [NSRange] {
        let start = max(0, range.location - contextWindow)
        let end = min(text.length, NSMaxRange(range) + contextWindow)
        return [NSRange(location: start, length: range.location - start),
                NSRange(location: NSMaxRange(range), length: end - NSMaxRange(range))]
    }

    /// True if "1040" or "1099" is near `range` as the name of a tax form, not
    /// as a part of a card number or an IBAN.
    private func hasTaxForm(near range: NSRange, in text: NSString, longNumbers: () -> IndexSet) -> Bool {
        windows(around: range, in: text).contains { window in
            Self.ranges(of: Self.taxFormPattern, in: text, range: window).contains { form in
                !longNumbers().contains(integersIn: form.lowerBound..<form.upperBound)
            }
        }
    }

    /// All positions (UTF-16) that are inside a card number or an IBAN.
    private static func longNumbers(in text: String) -> IndexSet {
        var positions = IndexSet()
        for match in longNumberDetectors.flatMap({ $0.detect(in: text) }) {
            let range = NSRange(match.range, in: text)
            positions.insert(integersIn: range.lowerBound..<range.upperBound)
        }
        return positions
    }

    private static func matches(_ pattern: NSRegularExpression, in text: NSString, range: NSRange) -> Bool {
        !ranges(of: pattern, in: text, range: range).isEmpty
    }

    /// Runs `pattern` on a small piece of `text`. One extra character on each
    /// side is copied too, so "\b" can see the letter next to the piece
    /// ("xssn" cut to "ssn" must not count as "SSN").
    private static func ranges(of pattern: NSRegularExpression, in text: NSString, range: NSRange) -> [NSRange] {
        guard range.length > 0 else { return [] }
        let pieceStart = max(0, range.location - 1)
        let pieceEnd = min(text.length, range.location + range.length + 1)
        let piece = text.substring(with: NSRange(location: pieceStart, length: pieceEnd - pieceStart))
        let inner = NSRange(location: range.location - pieceStart, length: range.length)
        return pattern.matches(in: piece, options: [.withTransparentBounds], range: inner).map {
            NSRange(location: pieceStart + $0.range.location, length: $0.range.length)
        }
    }
}
