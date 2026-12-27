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
///   "TIN", "W-2", "W-4", "W-9", "1040", "1099". The last two must stand
///   alone: the digits 1040 inside a card, IBAN, account or phone number, in
///   a price ("$1099") or in a password ("Falcon#1040!") are not a tax form.
/// - The word "social" counts too, but only right before the number
///   ("my social: 123-45-6789", "social # 123-45-6789"): at most 20
///   characters before it, with only "is", "number", "no", "#", ":" or
///   spaces in between. So "social media 123-45-6789" is not reported.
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
    // tax ID, taxpayer ID / identification, TIN, W-2 / W-4 / W-9, and
    // 1040 / 1099 right after "form", "IRS" or "tax" ("form#1040").
    // Without such a word, 1040 / 1099 go through `isTaxForm`.
    // Every part is a fixed word or uses a single "\s*" (no nested repeats),
    // so the search stays fast on long text.
    private static let contextPattern = try! NSRegularExpression(
        // ("SS#" ends with "#", so it has no "\b" after it.)
        pattern: #"\b(?:ssns?|s\.s\.n|social\s+security|soc\.?\s*sec|itins?|tax\s*ids?|taxpayer\s+(?:ids?|identification)|tins?|w-[249]|(?:forms?|irs|tax)(?:[ \t]#?|#)(?:1040|1099))\b|\bss[ \t]?#"#,
        options: [.caseInsensitive]
    )

    /// The two tax forms whose names are plain numbers.
    private static let taxFormPattern = try! NSRegularExpression(pattern: #"\b(?:1040|1099)\b"#)

    // "social" directly before the number, with only "is", "number", "no",
    // "#", ":" or spaces in between ("my social: ", "social # ").
    // Run only on the 20 characters before a number, so it is always cheap.
    private static let socialPattern = try! NSRegularExpression(
        pattern: #"\bsocial(?:\s|:|#|\bis\b|\bnumber\b|\bno\b\.?)*\z"#,
        options: [.caseInsensitive]
    )

    /// How far before the number "social" may start.
    static let socialWindow = 20

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        let numbers = Self.numberPattern.matches(in: text, range: fullRange)
        // Where the SSN-shaped numbers start and end. `isTaxForm` stops there:
        // "1040 123-45-6789" is a form and then a number, not one long number.
        let starts = Set(numbers.map(\.range.location))
        let ends = Set(numbers.map { NSMaxRange($0.range) })

        return numbers.compactMap { match in
            let area = nsText.substring(with: match.range(at: 1))
            let separator = nsText.substring(with: match.range(at: 2))
            let group = nsText.substring(with: match.range(at: 3))
            let serial = nsText.substring(with: match.range(at: 4))

            guard let kind = Self.numberKind(area: area, group: group, serial: serial) else {
                return nil
            }
            // Title mode skips the context word only for plain SSNs.
            let needsContext = requiresContextWord
                || kind == .itin
                || Self.contextOnlySeparators.contains(separator)
            guard !needsContext || hasContextWord(near: match.range, in: nsText, starts: starts, ends: ends),
                  let range = Range(match.range, in: text) else {
                return nil
            }
            return DetectedMatch(kind: .ssn, range: range)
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
    private func hasContextWord(near range: NSRange, in text: NSString, starts: Set<Int>, ends: Set<Int>) -> Bool {
        let start = max(0, range.location - contextWindow)
        let end = min(text.length, range.location + range.length + contextWindow)
        let before = NSRange(location: start, length: range.location - start)
        let after = NSRange(location: range.location + range.length, length: end - range.location - range.length)

        if Self.matches(Self.contextPattern, in: text, range: before)
            || Self.matches(Self.contextPattern, in: text, range: after) {
            return true
        }
        for side in [before, after] {
            for form in Self.ranges(of: Self.taxFormPattern, in: text, range: side)
            where Self.isTaxForm(form, in: text, starts: starts, ends: ends) {
                return true
            }
        }
        let socialStart = max(0, range.location - Self.socialWindow)
        let socialRange = NSRange(location: socialStart, length: range.location - socialStart)
        return Self.matches(Self.socialPattern, in: text, range: socialRange)
    }

    /// True if the "1040" or "1099" at `form` can be the name of a tax form.
    /// False if it is part of something else:
    /// - a price: "$1099";
    /// - a password: a symbol joins it to a letter or digit ("Falcon#1040!");
    /// - a longer number: 5 or more other digits are joined to it by spaces
    ///   ("4111 1111 1099 1111"), or 3 or more by a plain dash or dot
    ///   ("555-1040"). Years and form numbers don't count ("2023 1040"), unless
    ///   there are 3 or more other groups and one is something else
    ///   ("4111 2023 1040 1999"). One short group is fine ("1040 2 copies").
    static func isTaxForm(_ form: NSRange, in text: NSString, starts: Set<Int>, ends: Set<Int>) -> Bool {
        func character(_ index: Int) -> unichar? {
            index >= 0 && index < text.length ? text.character(at: index) : nil
        }
        let left = form.location - 1, right = NSMaxRange(form)
        if let symbol = character(left), currencySymbols.contains(symbol) { return false }
        // (An SSN-shaped number on the other side of the symbol is not a password: "1040#123-45-6789".)
        if let symbol = character(left), passwordSymbols.contains(symbol),
           isLetterOrDigit(character(left - 1)), !ends.contains(left) { return false }
        if let symbol = character(right), passwordSymbols.contains(symbol),
           isLetterOrDigit(character(right + 1)), !starts.contains(right + 1) { return false }

        // Count the other digits of the same number, to the right and to the left.
        // At most 4 groups on each side: a card has 4 or 5 groups in total.
        var otherDigits = 0, otherGroups = 0
        for step in [1, -1] {
            var edge = step == 1 ? right : left     // first character outside the last group
            for _ in 0..<4 {
                guard let next = nextGroup(from: edge, step: step, character: character) else { break }
                // Stop at an SSN-shaped number (`ends` is one past its last digit).
                if step == 1 ? starts.contains(next.digits.lowerBound) : ends.contains(next.digits.upperBound) { break }
                let digits = text.substring(with: NSRange(next.digits))
                if !isYearOrForm(digits) { otherDigits += digits.count }
                otherGroups += 1
                if otherDigits >= (next.isDashOrDot ? 3 : 5) { return false }
                if otherGroups >= 3 && otherDigits > 0 { return false }
                edge = step == 1 ? next.digits.upperBound : next.digits.lowerBound - 1
            }
        }
        return true
    }

    /// The digit group after the separator at `edge`, walking right (`step` 1)
    /// or left (`step` -1). Separators: one or two spaces, a no-break or thin
    /// space, a dash, a dot, or space-dash-space. Reads at most 20 digits.
    /// `isDashOrDot`: the separator is one dash or dot, without spaces.
    private static func nextGroup(
        from edge: Int, step: Int, character: (Int) -> unichar?
    ) -> (digits: Range<Int>, isDashOrDot: Bool)? {
        var i = edge, separator: [unichar] = []
        while let c = character(i), separatorCharacters.contains(c), separator.count < 4 {
            separator.append(c)
            i += step
        }
        let isAllowed = separator.count == 1 || separator == [0x20, 0x20] || separator == [0x20, 0x2D, 0x20]
        guard isAllowed else { return nil }
        let first = i
        while let c = character(i), isDigit(c), abs(i - first) < 20 { i += step }
        if i == first { return nil }
        return (step == 1 ? first..<i : (i + 1)..<(first + 1),
                separator.count == 1 && dashesAndDot.contains(separator[0]))
    }

    /// A year from 1900 to 2099, or another tax form number.
    private static func isYearOrForm(_ digits: String) -> Bool {
        digits == "1040" || digits == "1099"
            || digits.count == 4 && (digits.hasPrefix("19") || digits.hasPrefix("20"))
    }

    private static let currencySymbols = Set("$€£¥".utf16)
    private static let passwordSymbols = Set("#@!$%^*?~".utf16)
    /// Space, dash, dot, no-break space, thin space, narrow no-break space, en dash, em dash.
    private static let separatorCharacters = Set(" -.\u{00A0}\u{2009}\u{202F}\u{2013}\u{2014}".utf16)

    private static let dashesAndDot = Set("-.\u{2013}\u{2014}".utf16)

    private static func isDigit(_ c: unichar) -> Bool { (0x30...0x39).contains(c) }

    private static func isLetterOrDigit(_ c: unichar?) -> Bool {
        guard let c, let scalar = Unicode.Scalar(c) else { return false }
        return CharacterSet.alphanumerics.contains(scalar)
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
