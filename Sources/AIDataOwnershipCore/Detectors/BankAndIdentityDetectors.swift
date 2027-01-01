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
func matchRanges(_ pattern: NSRegularExpression, in text: String) -> [NSRange] {
    pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
}

// MARK: - IBAN

/// Finds International Bank Account Numbers (IBANs), e.g.
/// `DE89 3704 0044 0532 0130 00` or `GB82WEST12345698765432`.
///
/// Rules for every form:
/// - 2-letter country code + 2 check digits + the account part. The letters
///   are all capitals or all lowercase, not mixed.
/// - Written without separators, or with ONE kind of separator: a space, a
///   no-break space (U+00A0), a narrow no-break space (U+202F) or a dash.
/// - The total length must match the official length for that country
///   (`IBANDetector.lengths`). Unknown country codes are ignored.
/// - It must pass the ISO 13616 mod-97 check: move the first 4 characters to
///   the end, turn letters into numbers (A=10 … Z=35), and the result
///   divided by 97 must leave 1.
///
/// Lowercase letters and dashes are also common in ordinary words, UUIDs,
/// hashes and order codes, and 1 of 97 such texts passes the check by chance.
/// So those two forms have extra rules:
/// - Separators must split the number into groups of 4 (the last group may
///   be shorter), as IBANs are printed.
/// - The account part must look like that country's accounts
///   (see `looksLikeAccount`).
/// - With dashes, no digit group may be joined to the front or the end with
///   another dash: that is a longer code.
public struct IBANDetector: Detector {
    public init() {}

    private static let dash = UInt16(UInt8(ascii: "-"))
    /// Space, no-break space, narrow no-break space, dash.
    private static let separators: Set<UInt16> = [0x20, 0xA0, 0x202F, dash]

    public func detect(in text: String) -> [DetectedMatch] {
        // UTF-16 units, so the offsets fit NSRange.
        let units = Array(text.utf16)
        var results: [DetectedMatch] = []
        var i = 0
        // Every possible start is tried. One try reads at most one IBAN
        // (33 characters + separators), so the time grows with the text.
        while i < units.count {
            if Self.canStart(at: i, in: units),
               let end = Self.end(ofIBANAt: i, in: units),
               let range = Range(NSRange(location: i, length: end - i), in: text) {
                results.append(DetectedMatch(kind: .iban, range: range))
                i = end
            } else {
                i += 1
            }
        }
        return results
    }

    /// True if 2 letters + 2 digits start here, not in the middle of a word.
    private static func canStart(at i: Int, in units: [UInt16]) -> Bool {
        i + 4 <= units.count
            && isLetter(units[i]) && isLetter(units[i + 1]) && isDigit(units[i + 2]) && isDigit(units[i + 3])
            && (i == 0 || !isLetterOrDigit(units[i - 1]))
    }

    /// Where the IBAN that starts at `start` ends, or nil if there is none.
    ///
    /// Reads exactly as many letters and digits as the country's IBANs have,
    /// so a following word ("… 0130 00 ok") or a second IBAN is never included.
    private static func end(ofIBANAt start: Int, in units: [UInt16]) -> Int? {
        let country = String(decoding: units[start..<start + 2], as: UTF16.self).uppercased()
        guard let length = lengths[country] else { return nil }

        let lowercase = isLowercase(units[start])
        var compact = ""                 // the IBAN in capitals, without separators
        var separator: UInt16?           // the separator this number uses
        var separatorsBetweenGroups = 0  // separators after 4, 8, 12, ... characters
        var separatorsInsideGroups = 0   // separators anywhere else
        var i = start
        while compact.utf8.count < length {
            guard i < units.count else { return nil }
            if !isLetterOrDigit(units[i]) {
                // Must be a single separator, the same one as before.
                guard separators.contains(units[i]), separator == nil || separator == units[i],
                      i + 1 < units.count, isLetterOrDigit(units[i + 1]) else { return nil }
                separator = units[i]
                if compact.utf8.count % 4 == 0 { separatorsBetweenGroups += 1 } else { separatorsInsideGroups += 1 }
                i += 1
            }
            if isLetter(units[i]), isLowercase(units[i]) != lowercase { return nil }
            let unit = UInt8(units[i])   // safe: letters and digits are ASCII here
            compact.unicodeScalars.append(Unicode.Scalar(isLowercase(units[i]) ? unit - 32 : unit))
            i += 1
        }
        // Must end at the end of a group, not in the middle.
        guard i == units.count || !isLetterOrDigit(units[i]) else { return nil }

        // The extra rules for the forms that look like ordinary text or codes.
        if lowercase || separator == dash {
            let inGroupsOfFour = separatorsInsideGroups == 0 && separatorsBetweenGroups == (length - 1) / 4
            guard separator == nil || inGroupsOfFour, looksLikeAccount(compact, country: country) else { return nil }
        }
        if separator == dash {
            let digitsBefore = start >= 2 && units[start - 1] == dash && isDigit(units[start - 2])
            let digitsAfter = i + 1 < units.count && units[i] == dash && isDigit(units[i + 1])
            if digitsBefore || digitsAfter { return nil }
        }
        return passesMod97(compact) ? i : nil
    }

    /// Stops words and hex codes. In many countries the account part has only
    /// digits (`digitsOnlyCountries`). In the others, at least half of the
    /// whole IBAN must be digits, which is true for the published examples.
    private static func looksLikeAccount(_ compact: String, country: String) -> Bool {
        let digits = compact.utf8.filter { $0 >= 48 && $0 <= 57 }.count
        if digitsOnlyCountries.contains(country) { return digits == compact.utf8.count - 2 }
        return digits * 2 >= compact.utf8.count
    }

    // ASCII checks on one UTF-16 unit.
    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 48 && unit <= 57 }
    private static func isLowercase(_ unit: UInt16) -> Bool { unit >= 97 && unit <= 122 }
    private static func isLetter(_ unit: UInt16) -> Bool { isLowercase(unit) || (unit >= 65 && unit <= 90) }
    private static func isLetterOrDigit(_ unit: UInt16) -> Bool { isLetter(unit) || isDigit(unit) }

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

    /// Countries whose account part has only digits (SWIFT IBAN registry).
    static let digitsOnlyCountries: Set<String> = [
        "AE", "AT", "BA", "BE", "BI", "CR", "CZ", "DE", "DJ", "DK", "EE", "EG", "ES", "FI", "FO", "GL",
        "HR", "HU", "IL", "IS", "LT", "LY", "ME", "MN", "MR", "NO", "PL", "PT", "RS", "SD", "SE", "SI",
        "SK", "SO", "ST", "TL", "TN", "VA", "XK",
    ]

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
/// A number right after the word "passport" is left to `PassportDetector`.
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
                  hasContextWord(Self.context, near: range, in: nsText, window: contextWindow),
                  !PassportDetector.isLabeled(range, in: nsText) else { return nil }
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

/// Finds US bank account numbers: 6 to 17 digits, only with a context word.
/// There is no checksum for account numbers, so the context word is required.
/// These are the rules for English words. For Spanish and Russian words see
/// `spanishAndRussianAccounts`.
///
/// Rules:
/// - Strong words count anywhere within 40 characters before or after the
///   number: "bank account", "account number/num/no/#", "acct",
///   "acc number/num/no/#" and "A/C".
/// - "checking" and "savings" are weaker: they are also used for money
///   ("I saved 1500000 in my savings"). They count only when the number
///   comes right after them, with nothing in between except the words
///   account, acct, acc, number, num, no, is, "#", ":", quotes or bold marks
///   ("checking account 12345678", "savings account: **12345678**").
/// - The number may be written in groups of 4+ digits joined by a single
///   dash or space ("1234-5678-9012", "1234 5678 9012"), 6 to 17 digits in total.
/// - If the first group already has 6 or more digits and a space comes after
///   it, it is a full account number on its own and the next number belongs
///   to the sentence: "account number: 12345678 1500" reports only "12345678",
///   and "account number 12345678 5000 dollars" still reports "12345678".
/// - A number followed by a unit ("1000000 rows", "250000 dollars") or with a
///   currency sign in front ("$250000") is an amount or a count, not an account.
/// - A 9-digit number right after the word "passport" is left to `PassportDetector`.
public struct BankAccountDetector: Detector {
    public let contextWindow: Int
    public init(contextWindow: Int = 40) { self.contextWindow = contextWindow }

    // Either groups of 4+ digits joined by single dashes/spaces, or one run
    // of 6 to 17 digits, or of 20 digits (a Russian or Spanish account; it
    // never counts with an English word). Not glued to other digits
    // ("1-12345678" is skipped).
    // A grouped number may not start right after "digit + space", so it
    // doesn't start in the middle of a longer group chain such as an IBAN.
    static let pattern = try! NSRegularExpression(
        pattern: #"(?<![0-9])(?<![0-9]-)(?:(?<![0-9] )[0-9]{4,}(?:[ -][0-9]{4,})+|[0-9]{6,17}|[0-9]{20})(?![0-9])(?!-[0-9])"#
    )

    // Strong context words, searched within `contextWindow` before and after.
    private static let context = try! NSRegularExpression(
        pattern: #"\b(bank\s+account|account\s*(number|num|no\b|#)|acct|acc\s*(number|num|no\b|#)|a/c\b)"#,
        options: [.caseInsensitive]
    )

    // "checking"/"savings" directly before the number, with only the allowed
    // words, quotes or bold marks in between. Used on a short piece that ends
    // where the number starts, so "$" means "right before the number".
    // "_" counts as a letter for "\b", so the bold marks of "__Savings:__"
    // are named; "my_savings" is still no word of its own.
    // Possessive `*+` stops the regex from trying many ways to split a long
    // run of spaces.
    private static let weakContextBefore = try! NSRegularExpression(
        pattern: #"(?:\b|(?<![\p{L}\p{N}_])_{1,3})(checking|savings)(?:[\s*_`"'“”‘’«»]*+(?:account|acct|acc|number|num|no\.?|is|#|:))*+[\s*_`"'“”‘’«»]*+$"#,
        options: [.caseInsensitive]
    )

    // A unit straight after the number, on the same line: it is a count or an
    // amount. ("account number 254489023", next line "Files below" is not.)
    private static let unitAfter = try! NSRegularExpression(
        pattern: #"^[^\S\r\n]?(rows|files|items|times|dollars|usd|bucks|points|miles)\b"#,
        options: [.caseInsensitive]
    )

    // For a number that is itself in quotes or bold: cents, a unit after the
    // closing marks, or a currency sign that does not start another amount
    // ("savings: **250000.00**", "**250000** dollars", "**250000** €").
    private static let amountInMarks = try! NSRegularExpression(
        pattern: #"^(?:[.,][0-9]{2}(?![0-9])|[*_`"'”’»]{1,3}[^\S\r\n]?[*_`"'“‘«]{0,3}(?:rows|files|items|times|dollars|usd|eur|euros?|bucks|points|miles)\b|[*_`"'”’»]{0,3}[^\S\r\n]?[$€£¥₹](?![^\S\r\n]?[0-9]))"#,
        options: [.caseInsensitive]
    )
    private static let marks = CharacterSet(charactersIn: "*_`\"'“”‘’«»")

    // A currency sign straight before the number: it is an amount.
    private static let currencyBefore = try! NSRegularExpression(pattern: #"[$€£¥₹]\s?$"#)

    public func detect(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        let english: [DetectedMatch] = matchRanges(Self.pattern, in: text).compactMap { match in
            let range = Self.firstGroupIfFullAccount(match, in: nsText) ?? match
            guard Self.digitCount(nsText.substring(with: range)) <= 17,
                  !isAmountOrCount(range, in: nsText),
                  hasContextWord(Self.context, near: range, in: nsText, window: contextWindow)
                    || hasWeakWordRightBefore(range, in: nsText),
                  !isRoutingNumber(range, in: nsText),
                  !PassportDetector.isLabeled(range, in: nsText) else { return nil }
            return Range(range, in: text).map { DetectedMatch(kind: .bankAccount, range: $0) }
        }
        return english + spanishAndRussianAccounts(in: text, foundAlready: english)
    }

    /// For a grouped match like "12345678 1500": the first group alone, if it
    /// has 6+ digits (a full account number by itself) and a space comes after
    /// it. Otherwise nil, and the whole match is used ("1234 5678 9012",
    /// "12345678-9012"). This way a separate number after the account number
    /// can't hide it ("12345678 5000 dollars") or become part of it.
    static func firstGroupIfFullAccount(_ match: NSRange, in text: NSString) -> NSRange? {
        var length = 0
        while length < match.length {
            let unit = text.character(at: match.location + length)
            guard unit >= 48 && unit <= 57 else { break }   // stop at the first non-digit
            length += 1
        }
        guard length < match.length, length >= 6,
              text.character(at: match.location + length) == 32   // " "
        else { return nil }
        return NSRange(location: match.location, length: length)
    }

    /// Digits in a candidate (the grouped form also has dashes or spaces).
    /// The regex already makes sure there are at least 6.
    static func digitCount(_ candidate: String) -> Int {
        candidate.utf16.filter { $0 >= 48 && $0 <= 57 }.count
    }

    /// True for "250000 dollars", "1000000 rows" or "$250000".
    /// Only a few characters around the number are looked at.
    func isAmountOrCount(_ range: NSRange, in text: NSString) -> Bool {
        let afterStart = range.location + range.length
        let after = text.substring(with: NSRange(location: afterStart, length: min(12, text.length - afterStart)))
        let beforeStart = max(0, range.location - 2)
        let before = text.substring(with: NSRange(location: beforeStart, length: range.location - beforeStart))
        return Self.unitAfter.firstMatch(in: after, range: NSRange(location: 0, length: (after as NSString).length)) != nil
            || Self.currencyBefore.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) != nil
    }

    /// True if "checking" or "savings" comes right before the number, with
    /// only the allowed words in between (see `weakContextBefore`), and the
    /// number is not an amount in quotes or bold. Marks around the whole text
    /// ("**Savings: 254489023** Files attached") say nothing about the number.
    private func hasWeakWordRightBefore(_ range: NSRange, in text: NSString) -> Bool {
        if range.location > 0, let mark = Unicode.Scalar(text.character(at: range.location - 1)), Self.marks.contains(mark) {
            let after = text.substring(with: NSRange(location: NSMaxRange(range), length: min(20, text.length - NSMaxRange(range))))
            if Self.amountInMarks.firstMatch(in: after, range: NSRange(location: 0, length: (after as NSString).length)) != nil {
                return false
            }
        }
        let start = max(0, range.location - contextWindow)
        let piece = text.substring(with: NSRange(location: start, length: range.location - start))
        return Self.weakContextBefore.firstMatch(in: piece, range: NSRange(location: 0, length: (piece as NSString).length)) != nil
    }

    /// True for a valid 9-digit routing number with "routing"/"ABA"/"RTN"
    /// nearby. `RoutingNumberDetector` already reports those, so skipping
    /// them here avoids a duplicate finding for "routing 021000021, checking …".
    func isRoutingNumber(_ range: NSRange, in text: NSString) -> Bool {
        range.length == 9
            && RoutingNumberDetector.passesABAChecksum(text.substring(with: range))
            && hasContextWord(RoutingNumberDetector.context, near: range, in: text, window: contextWindow)
    }
}

// MARK: - Passport number

/// Finds passport numbers in the US format: 9 capital letters/digits with at
/// least one digit (e.g. `123456789` or `A12345678`), only when "passport"
/// is within 40 characters.
///
/// Also with Spanish and Russian words, and in the Russian printed forms: see
/// `spanishAndRussianPassports`. Numbers like `K1234567`, `AB 1234567` and
/// `k1234567`: see `passportsInLetterForms`.
public struct PassportDetector: Detector {
    public let contextWindow: Int
    public init(contextWindow: Int = 40) { self.contextWindow = contextWindow }

    // 9 capitals/digits, containing at least one digit, not glued to other characters.
    static let pattern = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9])(?=[A-Z]*[0-9])[A-Z0-9]{9}(?![A-Za-z0-9])"#)
    private static let context = try! NSRegularExpression(pattern: #"\bpassports?\b"#, options: [.caseInsensitive])

    // "passport" and a 9-digit number at the end of a short piece of text,
    // with only "is", "number", "no", "#", ":", spaces, quotes or bold marks
    // in between. One more character may follow the number.
    private static let labelBefore = try! NSRegularExpression(
        pattern: #"\bpassports?\b(?:[\s:#*_`"'“”‘’«»]|\bis\b|\bnumber\b|\bno\b\.?)*+(?<![A-Za-z0-9])[0-9]{9}(?![A-Za-z0-9])(?s:.?)\z"#,
        options: [.caseInsensitive]
    )

    /// True if `range` is a 9-digit number right after the word "passport".
    ///
    /// Such a number can also be near a word like "account" or "SSN" that
    /// belongs to the next number ("passport 335805741, account number ...").
    /// The other detectors use this check to leave it to this detector, which
    /// always finds it: "passport" is at most 30 characters away.
    static func isLabeled(_ range: NSRange, in text: NSString) -> Bool {
        guard range.length == 9 else { return false }   // only saves time: the pattern needs 9 digits
        let start = max(0, range.location - 30)
        let end = min(text.length, NSMaxRange(range) + 1)
        // One more character in front lets "\b" see it: a cut inside
        // "ePassport" must not make "Passport" look like a word.
        let before = min(1, start)
        let piece = text.substring(with: NSRange(location: start - before, length: end - start + before))
        return labelBefore.firstMatch(in: piece, options: .withTransparentBounds,
                                      range: NSRange(location: before, length: (piece as NSString).length - before)) != nil
    }

    public func detect(in text: String) -> [DetectedMatch] {
        passportsWithoutLetterForms(in: text) + passportsInLetterForms(in: text)
    }

    /// Everything except the forms that only count when no other detector
    /// reports the number. `BankAccountDetector` uses this to compare.
    func passportsWithoutLetterForms(in text: String) -> [DetectedMatch] {
        let english = englishPassports(in: text)
        return english + spanishAndRussianPassports(in: text, foundAlready: english)
    }

    /// The numbers that count because of the English word.
    func englishPassports(in text: String) -> [DetectedMatch] {
        let nsText = text as NSString
        return matchRanges(Self.pattern, in: text).compactMap { range in
            guard hasContextWord(Self.context, near: range, in: nsText, window: contextWindow) else { return nil }
            return Range(range, in: text).map { DetectedMatch(kind: .passport, range: $0) }
        }
    }
}
