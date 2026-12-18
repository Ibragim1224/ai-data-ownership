import Foundation

/// Finds payment card numbers (red level).
///
/// A number is reported only when **all** of these are true:
/// 1. It has 13 to 19 digits, written either without separators or in
///    groups split by single spaces **or** single dashes (not mixed),
///    e.g. `4111 1111 1111 1111` or `3782-822463-10005`. Each group has
///    3 to 6 digits, so a list like "1 2 3 4 ..." is not a card.
/// 2. It is not part of a longer number. Digit groups joined to it with a
///    dash count as the same number; a digit group after a *space* is fine
///    ("card 4111 1111 1111 1111 2 times").
/// 3. It starts with a known card network prefix and has a length that
///    network uses (see `CardNetwork`).
/// 4. It passes the Luhn checksum (the check digit every real card has).
public struct CreditCardDetector: Detector {

    public init() {}

    // A "chain" is digit groups joined by single spaces or dashes, e.g.
    // "4111 1111 1111 1111 2". Card numbers are searched inside each chain.
    private static let chainPattern = try! NSRegularExpression(pattern: #"\d+(?:[- ]\d+)*"#)

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var results: [DetectedMatch] = []

        for chain in Self.chainPattern.matches(in: text, range: fullRange) {
            for cardRange in Self.cardRanges(in: nsText.substring(with: chain.range)) {
                let nsRange = NSRange(location: chain.range.location + cardRange.location, length: cardRange.length)
                if let range = Range(nsRange, in: text) {
                    results.append(DetectedMatch(kind: .creditCard, range: range))
                }
            }
        }
        return results
    }

    /// Shortest and longest card numbers we look for.
    static let minCardDigits = 13
    static let maxCardDigits = 19
    /// Allowed digits per group when a card is written in groups.
    static let cardGroupSizes = 3...6

    /// One digit group inside a chain, and the separator that comes before it.
    private struct Group {
        let digits: String
        let location: Int        // UTF-16 offset inside the chain (all ASCII, so 1 char = 1 unit)
        let separatorBefore: Character?
    }

    /// Finds card numbers inside one chain. Returns ranges relative to the chain.
    static func cardRanges(in chain: String) -> [NSRange] {
        // Split the chain into groups, remembering where each starts.
        var groups: [Group] = []
        var current = ""
        var start = 0
        var separator: Character? = nil
        for (offset, char) in chain.enumerated() {
            if char.isNumber {
                if current.isEmpty { start = offset }
                current.append(char)
            } else {
                groups.append(Group(digits: current, location: start, separatorBefore: separator))
                current = ""
                separator = char
            }
        }
        groups.append(Group(digits: current, location: start, separatorBefore: separator))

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
            let matchedEnd = possibleEnds.reversed().first { isCard(groups: groups, from: i, to: $0) }
            if let j = matchedEnd {
                let end = groups[j].location + groups[j].digits.count
                found.append(NSRange(location: groups[i].location, length: end - groups[i].location))
                i = j + 1
            } else {
                i += 1
            }
        }
        return found
    }

    /// True if groups i...j form a valid card number on their own.
    private static func isCard(groups: [Group], from i: Int, to j: Int) -> Bool {
        // Neighbours joined with a dash belong to the same (longer) number.
        if groups[i].separatorBefore == "-" { return false }
        if j + 1 < groups.count, groups[j + 1].separatorBefore == "-" { return false }

        // Inside the span, use one kind of separator only.
        let separators = Set(groups[i...j].dropFirst().compactMap(\.separatorBefore))
        if separators.count > 1 { return false }

        // When a number is split into groups, each group must look like a
        // card group (3 to 6 digits: 4-4-4-4, 4-6-5, 4-4-4-4-3, ...).
        // This stops lists like "1 2 3 4 5 ..." from being read as a card.
        if i != j, groups[i...j].contains(where: { !cardGroupSizes.contains($0.digits.count) }) {
            return false
        }

        let digits = groups[i...j].map(\.digits).joined()
        return CardNetwork.matching(digits) != nil && passesLuhn(digits)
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
    case visa, mastercard, amex, discover, dinersClub, jcb, unionPay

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
        }
    }
}
