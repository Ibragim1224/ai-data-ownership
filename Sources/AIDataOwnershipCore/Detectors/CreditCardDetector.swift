import Foundation

/// Finds payment card numbers (red level).
///
/// A number is reported only when **all** of these are true:
/// 1. It has 13 to 19 digits, written either without separators or in
///    groups split by ONE kind of separator (not mixed). Allowed separators:
///    one space, two spaces, a dash, space-dash-space, a dot, a no-break
///    space (U+00A0) or a thin space (U+2009), e.g. `4111 1111 1111 1111`,
///    `4111.1111.1111.1111` or `3782-822463-10005`. Each group has 3 to 6
///    digits, so a list like "1 2 3 4 ..." is not a card. Groups that count
///    up by one ("2019 2020 2021 2022") are a list too, not a card.
/// 2. Or it is written one group per line: exactly four lines of four digits,
///    each line holding only those digits, the lines right after each other.
///    One more line of only digits before or after them makes it a list of
///    numbers. A line like "12/27" (the expiry date) does not.
/// 3. It is not part of a longer number. Digit groups joined to the front of
///    it with a dash, space-dash-space or a dot count as the same number. After
///    it, a group continues the number only if it uses the card's own separator
///    ("4111-1111-1111-1111-22") or, for a card without separators, a plain dash.
///    A different separator starts a new number, so a security code or expiry
///    date written after the card is fine ("4111 1111 1111 1111 - 123",
///    "4111 1111 1111 1111.50"), and so is a digit group after a *space* or a
///    line break ("card 4111 1111 1111 1111 2 times").
/// 4. It starts with a known card network prefix and has a length that
///    network uses (see `CardNetwork`).
/// 5. It passes the Luhn checksum (the check digit every real card has).
/// 6. No part of it is inside a computer code: a UUID, or a word of 24 or more
///    letters and digits that are all hex (0-9, a-f), like a git commit or a
///    SHA-256 hash. Long digit runs in such codes pass the checksum by chance.
///    Shorter words still count, so "card4111111111111111" is found. Magnetic
///    stripe data (number, "D", more digits) looks like hex but holds a card.
public struct CreditCardDetector: Detector {

    public init() {}

    // A "chain" is digit groups joined by allowed separators, e.g.
    // "4111 1111 1111 1111 2". Card numbers are searched inside each chain.
    // Every separator choice has a fixed length, so the pattern stays linear.
    private static let chainPattern = try! NSRegularExpression(
        pattern: #"\d+(?:(?: - |  |[- .\u00A0\u2009])\d+)*"#
    )

    // Four lines of four digits (rule 2). "(?<![^\n])" is the start of a line.
    // The line before and the line after may not hold only digits. A lookbehind
    // needs a limit, so a line that ends with 20 digits counts as one of them.
    private static let fourLinesPattern = try! NSRegularExpression(
        pattern: #"(?<![^\n])(?<!(?<![^\n])[0-9]{1,19}\r?\n)(?<![0-9]{20}\r?\n)[0-9]{4}(?:\r?\n[0-9]{4}){3}(?=\z|\r(?!\n)|\r?\n(?![0-9]++(?:[\r\n]|\z)))"#
    )

    // Computer codes: a UUID, or a whole word of 24 or more hex characters
    // (MongoDB ids have 24, MD5 32, SHA-1 40, SHA-256 64), with or without
    // "0x". Not a code: stripe data, "4111111111111111D2512201..." with an
    // optional "F" at the end. A word can only start after a character that
    // is not a letter or digit and is never given back ("++"), so the search
    // stays linear.
    private static let codePattern = try! NSRegularExpression(
        pattern: #"(?<![0-9A-Za-z])(?:[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}|(?!(?:0[xX])?[0-9]{13,19}+[Dd][0-9]++[Ff]?(?![0-9A-Za-z]))(?:0[xX])?[0-9A-Fa-f]{24,}+)(?![0-9A-Za-z])"#
    )

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var results: [DetectedMatch] = []
        // Codes are only searched when a possible card was found.
        // Both lists are in text order, so one index walks through the codes.
        lazy var codes = Self.codePattern.matches(in: text, range: fullRange).map(\.range)
        var nextCode = 0

        for chain in Self.chainPattern.matches(in: text, range: fullRange) {
            let before = chain.range.location
            let after = chain.range.location + chain.range.length
            let chainText = nsText.substring(with: chain.range)
            var cardRanges = Self.cardRanges(in: chainText)
            if cardRanges.isEmpty { continue }

            // Search again without the digit groups that belong to a code.
            while nextCode < codes.count, NSMaxRange(codes[nextCode]) <= before { nextCode += 1 }
            var chainCodes: [NSRange] = []
            var k = nextCode
            while k < codes.count, codes[k].location < after {
                chainCodes.append(NSRange(location: codes[k].location - before, length: codes[k].length))
                k += 1
            }
            if !chainCodes.isEmpty {
                cardRanges = Self.cardRanges(in: chainText, codes: chainCodes)
            }

            for cardRange in cardRanges {
                let nsRange = NSRange(location: chain.range.location + cardRange.location, length: cardRange.length)
                if let range = Range(nsRange, in: text) {
                    results.append(DetectedMatch(kind: .creditCard, range: range))
                }
            }
        }

        // The one-group-per-line form.
        for match in Self.fourLinesPattern.matches(in: text, range: fullRange) {
            let groups = nsText.substring(with: match.range).split(whereSeparator: \.isNewline).map(String.init)
            if Self.isCardNumber(groups), let range = Range(match.range, in: text) {
                results.append(DetectedMatch(kind: .creditCard, range: range))
            }
        }
        return results.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// Shortest and longest card numbers we look for.
    static let minCardDigits = 13
    static let maxCardDigits = 19
    /// Allowed digits per group when a card is written in groups.
    static let cardGroupSizes = 3...6

    /// One digit group inside a chain, and the separator that comes before it.
    private struct Group {
        let digits: String
        let location: Int          // UTF-16 offset inside the chain
        let length: Int            // UTF-16 length of the digits
        let separatorBefore: String?
        var isInCode = false       // part of a UUID, a hash or another long hex code
    }

    /// Characters that can appear between digit groups in a chain.
    private static let separatorScalars: Set<Unicode.Scalar> = [" ", "-", ".", "\u{00A0}", "\u{2009}"]

    /// Finds card numbers inside one chain. Returns ranges relative to the chain.
    /// `codes`: where computer codes are, in text order and relative to the
    /// chain. A code can start before the chain or end after it.
    static func cardRanges(in chain: String, codes: [NSRange] = []) -> [NSRange] {
        // Split the chain into groups, remembering where each starts.
        // Offsets are counted in UTF-16 units, like NSString / NSRange.
        var groups: [Group] = []
        var digits = ""
        var separator = ""
        var start = 0
        var offset = 0
        var previousSeparator: String? = nil
        for scalar in chain.unicodeScalars {
            if separatorScalars.contains(scalar) {
                if !digits.isEmpty {
                    groups.append(Group(digits: digits, location: start, length: offset - start, separatorBefore: previousSeparator))
                    digits = ""
                }
                separator.unicodeScalars.append(scalar)
            } else {
                if digits.isEmpty {
                    start = offset
                    if !separator.isEmpty {
                        previousSeparator = separator
                        separator = ""
                    }
                }
                digits.unicodeScalars.append(scalar)
            }
            offset += scalar.utf16.count
        }
        if !digits.isEmpty {
            groups.append(Group(digits: digits, location: start, length: offset - start, separatorBefore: previousSeparator))
        }

        // Mark the groups that belong to a code (both lists are in text order).
        var c = 0
        for g in groups.indices {
            while c < codes.count, NSMaxRange(codes[c]) <= groups[g].location { c += 1 }
            if c < codes.count, codes[c].location < groups[g].location + groups[g].length {
                groups[g].isInCode = true
            }
        }

        // Try spans of whole groups, longest first, left to right.
        // A card has at most 19 digits, so a span stops growing as soon as it
        // passes 19 digits. That keeps the work linear even for a very long
        // run like "1 2 3 4 ... 5000" (each start tries at most 19 groups).
        var found: [NSRange] = []
        var i = 0
        while i < groups.count {
            // Possible end groups for a span starting at group i.
            var possibleEnds: [Int] = []
            var digitCount = 0
            var j = i
            while j < groups.count {
                digitCount += groups[j].digits.count
                if digitCount > maxCardDigits { break }
                if digitCount >= minCardDigits { possibleEnds.append(j) }
                j += 1
            }
            let matchedEnd = possibleEnds.reversed().first {
                isCard(groups: groups, from: i, to: $0)
            }
            if let j = matchedEnd {
                let end = groups[j].location + groups[j].length
                found.append(NSRange(location: groups[i].location, length: end - groups[i].location))
                i = j + 1
            } else {
                i += 1
            }
        }
        return found
    }

    /// True if a separator glues two digit groups into one longer number
    /// ("99-4111...", "1.4111...", "4111 ... 1111 - 22"): a dash,
    /// space-dash-space or a dot.
    private static func joinsNumbers(_ separator: String?) -> Bool {
        guard let separator else { return false }
        return separator.contains("-") || separator == "."
    }

    /// True if groups i...j form a valid card number on their own.
    private static func isCard(groups: [Group], from i: Int, to j: Int) -> Bool {
        // Digits of a UUID, a hash or another long hex code are not a card.
        if groups[i...j].contains(where: \.isInCode) { return false }

        // Inside the span, use one kind of separator only.
        let separators = Set(groups[i...j].dropFirst().compactMap(\.separatorBefore))
        if separators.count > 1 { return false }

        // A group joined to the front with a dash, space-dash-space or a dot
        // belongs to the same (longer) number: "99-4111...", "1.4111...".
        if joinsNumbers(groups[i].separatorBefore) { return false }
        // A group after the span continues the number only if it is joined the
        // same way as the card's own groups ("4111-1111-1111-1111-22"), or with
        // a plain dash when the card has no separators ("4111111111111111-22").
        // Any other separator starts a new number, like a security code or an
        // expiry date: "4111 1111 1111 1111 - 123", "4111111111111111.50".
        if j + 1 < groups.count, let next = groups[j + 1].separatorBefore, joinsNumbers(next) {
            let ownSeparator = separators.first ?? "-"
            if next == ownSeparator { return false }
        }

        if i != j, groups[i...j].contains(where: { !cardGroupSizes.contains($0.digits.count) }) {
            // When a number is split into groups, each group must look like a
            // card group (3 to 6 digits: 4-4-4-4, 4-6-5, 4-4-4-4-3, ...).
            // This stops lists like "1 2 3 4 5 ..." from being read as a card.
            return false
        }

        return isCardNumber(groups[i...j].map(\.digits))
    }

    /// True if the digit groups together have a card network's prefix and
    /// length and pass the Luhn checksum.
    private static func isCardNumber(_ groups: [String]) -> Bool {
        // Groups that count up by one ("2019 2020 2021 2022", "4110 4111 4112 4113")
        // are a list of years or counts, not a card.
        if groups.count > 2, isCountingUp(groups) { return false }

        let digits = groups.joined()
        return CardNetwork.matching(digits) != nil && passesLuhn(digits)
    }

    /// True if every group is the previous group plus one.
    private static func isCountingUp(_ groups: [String]) -> Bool {
        let numbers = groups.map { Int($0) }
        return zip(numbers, numbers.dropFirst()).allSatisfy { previous, next in
            guard let previous, let next else { return false }
            return next == previous + 1
        }
    }

    /// The Luhn checksum: double every second digit from the right, add
    /// everything up, and the total must end in 0.
    static func passesLuhn(_ digits: String) -> Bool {
        var sum = 0
        for (index, char) in digits.reversed().enumerated() {
            guard var digit = char.wholeNumberValue else { return false }
            if index % 2 == 1 {
                digit *= 2
                if digit > 9 { digit -= 9 }
            }
            sum += digit
        }
        return !digits.isEmpty && sum % 10 == 0
    }
}

/// Card networks we recognise, with their number prefixes and lengths.
public enum CardNetwork: String, Sendable, CaseIterable {
    case visa, mastercard, amex, discover, dinersClub, jcb, unionPay, mir

    /// The network for a digits-only card number, or nil if no network matches
    /// both the prefix and the length.
    public static func matching(_ digits: String) -> CardNetwork? {
        allCases.first { network in
            network.lengths.contains(digits.count) && network.prefixes.contains { range in
                let width = String(range.lowerBound).count
                guard let prefix = Int(digits.prefix(width)) else { return false }
                return range.contains(prefix)
            }
        }
    }

    /// Prefix ranges (inclusive). A single prefix like 4 is written 4...4.
    var prefixes: [ClosedRange<Int>] {
        switch self {
        case .visa: [4...4]
        case .mastercard: [51...55, 2221...2720]
        case .amex: [34...34, 37...37]
        case .discover: [6011...6011, 644...649, 65...65]
        case .dinersClub: [300...305, 36...36, 38...39]
        case .jcb: [3528...3589]
        case .unionPay: [62...62]
        case .mir: [2200...2204]   // Russian Mir cards
        }
    }

    /// Allowed total digit counts.
    var lengths: Set<Int> {
        switch self {
        case .visa: [13, 16, 19]
        case .mastercard: [16]
        case .amex: [15]
        case .discover: [16, 17, 18, 19]
        case .dinersClub: [14, 15, 16, 17, 18, 19]
        case .jcb: [16, 17, 18, 19]
        case .unionPay: [16, 17, 18, 19]
        case .mir: [16, 17, 18, 19]
        }
    }
}
