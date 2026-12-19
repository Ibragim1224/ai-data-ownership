import Foundation

// Red-level detectors for bank and identity numbers: IBAN, US routing
// numbers, US bank account numbers, and passport numbers.
//
// Routing, account and passport numbers look like any other number, so those
// detectors only fire when a context word ("routing", "account number",
// "passport", ...) is close by. IBANs have a built-in checksum, so they
// don't need one.

/// Looks for a context word within `window` characters before or after `range`.
///
/// Only the small piece of text around the candidate is copied and searched.
/// (Passing the whole text converted all of it again for every candidate,
/// which made long messages slow: length × number of candidates.)
private func hasContextWord(_ pattern: NSRegularExpression, near range: NSRange, in text: NSString, window: Int) -> Bool {
    let start = max(0, range.location - window)
    let end = min(text.length, range.location + range.length + window)
    let piece = text.substring(with: NSRange(location: start, length: end - start))
    return pattern.firstMatch(in: piece, range: NSRange(location: 0, length: (piece as NSString).length)) != nil
}

/// All matches of `pattern` in `text`, as NSRanges.
private func matchRanges(_ pattern: NSRegularExpression, in text: String) -> [NSRange] {
    pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
}

// MARK: - IBAN

/// Finds International Bank Account Numbers (IBANs), e.g.
/// `DE89 3704 0044 0532 0130 00` or `GB82WEST12345698765432`.
///
/// Rules:
/// - 2-letter country code + 2 check digits + the account part, in capitals.
///   Single spaces between characters are allowed (usually groups of 4).
/// - The total length must match the official length for that country
///   (`IBANDetector.lengths`). Unknown country codes are ignored.
/// - It must pass the ISO 13616 mod-97 check: move the first 4 characters to
///   the end, turn letters into numbers (A=10 … Z=35), and the result
///   divided by 97 must leave 1.
public struct IBANDetector: Detector {
    public init() {}

    // Candidate: CC + 2 digits + 11-30 more capitals/digits, single spaces allowed.
    // The whole candidate sits inside a lookahead `(?=( … ))`, so each match
    // is zero-width and only marks a possible START; group 1 holds the
    // longest candidate from there. Because the matches don't use up any
    // text, candidates may overlap: an IBAN that follows another one (or
    // follows a candidate that failed the checks) still gets its own match.
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])(?=([A-Z]{2}[0-9]{2}(?: ?[A-Z0-9]){11,30})(?![A-Za-z0-9]))"#
    )

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        var results: [DetectedMatch] = []
        var nextFree = 0   // UTF-16 offset where the last accepted IBAN ended

        for match in Self.pattern.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let candidate = match.range(at: 1)
            // Skip starts inside an IBAN we already accepted. If a candidate
            // fails, nothing is skipped, so the next start is tried as well.
            guard candidate.location >= nextFree,
                  let length = Self.acceptedLength(nsText.substring(with: candidate)),
                  let range = Range(NSRange(location: candidate.location, length: length), in: text)
            else { continue }
            results.append(DetectedMatch(kind: .iban, range: range))
            nextFree = candidate.location + length
        }
        return results
    }

    /// How many characters at the start of `candidate` form a valid IBAN,
    /// or nil if they don't.
    ///
    /// The candidate may run on into a following word in capitals
    /// ("… 0130 00 OK") or a second IBAN, so it is cut at the country's
    /// official length. The candidate is plain ASCII (A-Z, 0-9, space), so
    /// 1 character = 1 UTF-16 unit.
    static func acceptedLength(_ candidate: String) -> Int? {
        let chars = Array(candidate)
        guard let length = lengths[String(chars.prefix(2))] else { return nil }

        // Take characters until we have `length` letters/digits (spaces don't count).
        var compact = ""
        var end = 0
        for char in chars where compact.count < length {
            if char != " " { compact.append(char) }
            end += 1
        }
        // Must have the full length, and must end at a group boundary
        // (end of candidate or a space), not in the middle of a group.
        guard compact.count == length, end == chars.count || chars[end] == " ",
              passesMod97(compact) else { return nil }
        return end
    }

    /// ISO 13616 / ISO 7064 mod-97-10 check on a compact IBAN (no spaces).
    static func passesMod97(_ iban: String) -> Bool {
        let rearranged = iban.dropFirst(4) + iban.prefix(4)
        var remainder = 0
        for char in rearranged {
            guard let value = char.isNumber ? char.wholeNumberValue
                    : char.isUppercase && char.isASCII ? Int(char.asciiValue! - 55) : nil
            else { return false }
            // Add 1 or 2 digits to the running remainder, then reduce mod 97
            // (this keeps the number small instead of building a huge integer).
            remainder = (remainder * (value < 10 ? 10 : 100) + value) % 97
        }
        return remainder == 1
    }

    /// Official IBAN lengths by country (SWIFT IBAN registry).
    static let lengths: [String: Int] = [
        "AD": 24, "AE": 23, "AL": 28, "AT": 20, "AZ": 28, "BA": 20, "BE": 16, "BG": 22,
        "BH": 22, "BI": 27, "BR": 29, "BY": 28, "CH": 21, "CR": 22, "CY": 28, "CZ": 24,
        "DE": 22, "DJ": 27, "DK": 18, "DO": 28, "EE": 20, "EG": 29, "ES": 24, "FI": 18,
        "FK": 18, "FO": 18, "FR": 27, "GB": 22, "GE": 22, "GI": 23, "GL": 18, "GR": 27,
        "GT": 28, "HR": 21, "HU": 28, "IE": 22, "IL": 23, "IQ": 23, "IS": 26, "IT": 27,
        "JO": 30, "KW": 30, "KZ": 20, "LB": 28, "LC": 32, "LI": 21, "LT": 20, "LU": 20,
        "LV": 21, "LY": 25, "MC": 27, "MD": 24, "ME": 22, "MK": 19, "MN": 20, "MR": 27,
        "MT": 31, "MU": 30, "NI": 28, "NL": 18, "NO": 15, "OM": 23, "PK": 24, "PL": 28,
        "PS": 29, "PT": 25, "QA": 29, "RO": 24, "RS": 22, "RU": 33, "SA": 24, "SC": 31,
        "SD": 18, "SE": 24, "SI": 19, "SK": 24, "SM": 27, "SO": 23, "ST": 25, "SV": 28,
        "TL": 23, "TN": 24, "TR": 26, "UA": 29, "VA": 22, "VG": 24, "XK": 20, "YE": 30,
    ]
}

// MARK: - US routing number

/// Finds US bank routing numbers (ABA / RTN): 9 digits that pass the ABA
/// checksum, only when "routing", "ABA", or "RTN" is within 40 characters.
///
/// Reported as `.bankAccount` (bank details). There is no separate
/// "routing number" kind yet, and adding one would need app UI changes.
///
/// ABA checksum: 3×(d1+d4+d7) + 7×(d2+d5+d8) + (d3+d6+d9) must end in 0.
public struct RoutingNumberDetector: Detector {
    public let contextWindow: Int
    public init(contextWindow: Int = 40) { self.contextWindow = contextWindow }

    private static let pattern = try! NSRegularExpression(pattern: #"(?<![0-9])(?<![0-9]-)[0-9]{9}(?![0-9])(?!-[0-9])"#)
    // Not private: BankAccountDetector uses it too (see there).
    static let context = try! NSRegularExpression(pattern: #"\b(routing|aba|rtn)\b"#, options: [.caseInsensitive])

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        return matchRanges(Self.pattern, in: text).compactMap { range in
            guard Self.passesABAChecksum(nsText.substring(with: range)),
                  hasContextWord(Self.context, near: range, in: nsText, window: contextWindow) else { return nil }
            return Range(range, in: text).map { DetectedMatch(kind: .bankAccount, range: $0) }
        }
    }

    static func passesABAChecksum(_ digits: String) -> Bool {
        let d = digits.compactMap(\.wholeNumberValue)
        guard d.count == 9 else { return false }
        let sum = 3 * (d[0] + d[3] + d[6]) + 7 * (d[1] + d[4] + d[7]) + (d[2] + d[5] + d[8])
        return sum % 10 == 0
    }
}

// MARK: - US bank account number

/// Finds US bank account numbers: 6 to 17 digits, only when "account
/// number", "acct", "checking", or "savings" is within 40 characters.
/// There is no checksum for account numbers, so the context word is required.
public struct BankAccountDetector: Detector {
    public let contextWindow: Int
    public init(contextWindow: Int = 40) { self.contextWindow = contextWindow }

    private static let pattern = try! NSRegularExpression(pattern: #"(?<![0-9])(?<![0-9]-)[0-9]{6,17}(?![0-9])(?!-[0-9])"#)
    private static let context = try! NSRegularExpression(
        pattern: #"\b(account\s*(number|num|no\b|#)|acct|checking|savings)"#,
        options: [.caseInsensitive]
    )

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        return matchRanges(Self.pattern, in: text).compactMap { range in
            guard hasContextWord(Self.context, near: range, in: nsText, window: contextWindow),
                  !isRoutingNumber(range, in: nsText) else { return nil }
            return Range(range, in: text).map { DetectedMatch(kind: .bankAccount, range: $0) }
        }
    }

    /// True for a valid 9-digit routing number with "routing"/"ABA"/"RTN"
    /// nearby. `RoutingNumberDetector` already reports those, so skipping
    /// them here avoids a duplicate finding for "routing 021000021, checking …".
    private func isRoutingNumber(_ range: NSRange, in text: NSString) -> Bool {
        range.length == 9
            && RoutingNumberDetector.passesABAChecksum(text.substring(with: range))
            && hasContextWord(RoutingNumberDetector.context, near: range, in: text, window: contextWindow)
    }
}

// MARK: - Passport number

/// Finds passport numbers in the US format: 9 capital letters/digits with at
/// least one digit (e.g. `123456789` or `A12345678`), only when "passport"
/// is within 40 characters.
public struct PassportDetector: Detector {
    public let contextWindow: Int
    public init(contextWindow: Int = 40) { self.contextWindow = contextWindow }

    // 9 capitals/digits, containing at least one digit, not glued to other characters.
    private static let pattern = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9])(?=[A-Z]*[0-9])[A-Z0-9]{9}(?![A-Za-z0-9])"#)
    private static let context = try! NSRegularExpression(pattern: #"\bpassports?\b"#, options: [.caseInsensitive])

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        return matchRanges(Self.pattern, in: text).compactMap { range in
            guard hasContextWord(Self.context, near: range, in: nsText, window: contextWindow) else { return nil }
            return Range(range, in: text).map { DetectedMatch(kind: .passport, range: $0) }
        }
    }
}
