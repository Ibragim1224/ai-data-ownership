/// Finds phone numbers in message text. Yellow ("caution"): a phone number
/// is personal, but people often share it on purpose.
///
/// Written by hand (no `NSDataDetector`, no regex), so Linux and macOS give
/// the same results. The run time is linear: the text is split into digit
/// groups once, and each try looks at no more than 15 digits and a
/// 30-character window before the number.
///
/// What counts as a phone number:
/// - US/Canada: `(202) 555-0143`, `202-555-0143`, `202.555.0143`,
///   `202 555 0143`, `+1 202 555 0143`, `1-202-555-0143`. The area code and
///   the exchange start with 2-9, and the area code is not N11 (like 911).
/// - International with a plus sign: `+44 20 7946 0958`. 8 to 15 digits,
///   separated by single spaces, dashes, dots or parentheses.
///   (`+1` numbers must also be valid US/Canada numbers.)
/// - A bare run of digits (`2025550143`) only with a context word in the same
///   sentence, at most 30 characters before it: phone, telephone, cellphone,
///   smartphone, call, cell, mobile, tel, text me, whatsapp, my number.
///   Context words count only as whole words ("tell" is not "tel"), and not when
///   "call function", "call id" or "call method" stands directly before it.
///   The words may also come right after it: "2025550143 is my cell" (or my
///   phone, my number, my mobile).
/// - With such a word, also with spaces around the dashes: `202 - 555 - 0143`.
/// - Spanish and Russian words and forms, and "Tel. 2025550143" with a dot: see
///   PhoneSpanishRussian.swift.
/// - Markdown marks around a number are fine: bold `**202-555-0143**` or
///   inline code (a number between backticks).
/// - The whole number only: not part of a longer digit run or word.
///
/// What is NOT reported (to avoid false alarms): dates, times, IP addresses,
/// version numbers, decimals, long ID/order/tracking numbers, Unix
/// timestamps, numbers inside URLs, card numbers, IBANs, routing numbers and
/// SSN-shaped numbers. None of them has a phone shape, and a digit run that
/// goes on with "-", "." or "/" plus more digits is never cut into a phone.
public struct PhoneNumberDetector: Detector {
    public init() {}

    static let minInternationalDigits = 8
    static let maxInternationalDigits = 15
    /// How far back (in bytes) we look for a context word before a bare number.
    static let contextWindow = 30
    static let contextWords: [[UInt8]] = [
        "phone", "telephone", "cellphone", "smartphone",
        "call", "cell", "mobile", "tel", "text me", "whatsapp", "my number",
    ].map { Array($0.utf8) }

    /// One run of digits in the text (byte offsets).
    struct Group {
        let start: Int
        let end: Int
        /// True when the run is inside a word that contains "://" or "www.".
        let inURL: Bool
        var length: Int { end - start }
    }

    /// What is between two digit groups.
    enum Gap: Equatable {
        case plain   // one space, dash or dot: "202-555"
        case open    // "(" or " (": "+1 (202"
        case close   // ")" or ") " or ")-": "(202) 555"
        case none    // anything else: the number stops here
    }

    public func detect(in text: String) -> [DetectedMatch] {
        adding(spanishAndRussianNumbers(in: text), to: englishNumbers(in: text, alsoWeakForms: true), in: text)
    }

    /// Everything except the rules in PhoneSpanishRussian.swift.
    ///
    /// Other rules ask this detector whether a number is a phone number and not
    /// a password or an account number. They leave out the weak forms: in
    /// "contraseña: 2025550143 is my cell" the number is a password.
    func englishNumbers(in text: String, alsoWeakForms: Bool = false) -> [DetectedMatch] {
        let bytes = Array(text.utf8)
        let groups = Self.digitGroups(in: bytes)
        var matches: [DetectedMatch] = []

        // Byte offsets are turned into String indices by walking forward from
        // the previous one. Matches come in text order, so this stays linear.
        var cursor = text.utf8.startIndex
        var cursorOffset = 0
        func index(at offset: Int) -> String.Index {
            cursor = text.utf8.index(cursor, offsetBy: offset - cursorOffset)
            cursorOffset = offset
            return cursor
        }

        var g = 0
        while g < groups.count {
            if let found = Self.number(at: g, groups: groups, in: bytes)
                ?? (alsoWeakForms ? Self.weakForm(at: g, groups: groups, in: bytes) : nil) {
                let lower = index(at: found.range.lowerBound)
                let upper = index(at: found.range.upperBound)
                matches.append(DetectedMatch(kind: .phone, range: lower..<upper))
                g = found.lastGroup + 1
            } else {
                g += 1
            }
        }
        return matches
    }

    // MARK: - Splitting the text

    /// Every run of ASCII digits, in text order, in one pass.
    static func digitGroups(in b: [UInt8]) -> [Group] {
        var groups: [Group] = []
        var i = 0
        var wordHasURL = false   // the current word (no spaces) contains "://" or "www."
        while i < b.count {
            let byte = b[i]
            if isSpace(byte) {
                wordHasURL = false
            } else if wordHasURL, startsNewText(b, at: i) {
                wordHasURL = false
            } else if byte == colon, i + 2 < b.count, b[i + 1] == slash, b[i + 2] == slash {
                wordHasURL = true
            } else if (byte | 0x20) == UInt8(ascii: "w"), i + 3 < b.count,
                      (b[i + 1] | 0x20) == UInt8(ascii: "w"), (b[i + 2] | 0x20) == UInt8(ascii: "w"), b[i + 3] == dot {
                wordHasURL = true
            } else if isDigit(byte) {
                let start = i
                while i < b.count, isDigit(b[i]) { i += 1 }
                groups.append(Group(start: start, end: i, inURL: wordHasURL))
                continue
            }
            i += 1
        }
        return groups
    }

    static func gap(between left: Group, and right: Group, in b: [UInt8]) -> Gap {
        let from = left.end
        switch right.start - from {
        case 1:
            switch b[from] {
            case space, dash, dot: return .plain
            case openParen: return .open
            case closeParen: return .close
            default: return .none
            }
        case 2:
            if b[from] == closeParen, b[from + 1] == space || b[from + 1] == dash { return .close }
            if b[from] == space, b[from + 1] == openParen { return .open }
            return .none
        default:
            return .none
        }
    }

    // MARK: - One candidate

    /// The phone number that starts with digit group `g`, or `nil`.
    static func number(at g: Int, groups: [Group], in b: [UInt8]) -> (range: Range<Int>, lastGroup: Int)? {
        let first = groups[g]
        guard !first.inURL else { return nil }
        let before: UInt8? = first.start > 0 ? b[first.start - 1] : nil

        // "+44 20 7946 0958": the plus sign belongs to the number.
        if before == plus {
            guard isCleanStart(first.start - 1, in: b),
                  let last = international(from: g, groups: groups, in: b) else { return nil }
            return (first.start - 1..<groups[last].end, last)
        }

        // "1-202-555-0143" or "1 (202) 555-0143": country code 1 first.
        if first.length == 1, b[first.start] == one, g + 1 < groups.count, isCleanStart(first.start, in: b) {
            let gap = gap(between: first, and: groups[g + 1], in: b)
            if gap == .plain || gap == .open,
               let last = northAmerican(at: g + 1, opened: gap == .open, groups: groups, in: b),
               isCleanEnd(groups[last].end, in: b) {
                return (first.start..<groups[last].end, last)
            }
        }

        // "(202) 555-0143"
        if before == openParen, isCleanStart(first.start - 1, in: b),
           let last = northAmerican(at: g, opened: true, groups: groups, in: b),
           isCleanEnd(groups[last].end, in: b) {
            return (first.start - 1..<groups[last].end, last)
        }

        guard isCleanStart(first.start, in: b) else { return nil }

        // "202-555-0143"
        if let last = northAmerican(at: g, opened: false, groups: groups, in: b), isCleanEnd(groups[last].end, in: b) {
            return (first.start..<groups[last].end, last)
        }

        // "call me at 2025550143": only with a context word.
        if isBareNorthAmerican(b[first.start..<first.end]), isCleanEnd(first.end, in: b),
           hasContextWord(before: first.start, in: b) {
            return (first.start..<first.end, g)
        }
        return nil
    }

    /// The weak forms: "2025550143 is my cell", "phone: 202 - 555 - 0143" and
    /// "phone: (202) 555 - 0143". With spaces around the dashes it is often a calculation, so that form
    /// needs a context word, and no "=" after it.
    static func weakForm(at g: Int, groups: [Group], in b: [UInt8]) -> (range: Range<Int>, lastGroup: Int)? {
        let first = groups[g]
        guard !first.inURL else { return nil }
        if isBareNorthAmerican(b[first.start..<first.end]) {
            let counts = isCleanStart(first.start, in: b) && isCleanEnd(first.end, in: b) && hasPhoneWord(after: first.end, in: b)
            return counts ? (first.start..<first.end, g) : nil
        }
        guard first.length == 3 else { return nil }
        let opened = first.start > 0 && b[first.start - 1] == openParen
        let start = opened ? first.start - 1 : first.start
        guard isCleanStart(start, in: b), !(start >= 4 && isSpacedDash(from: start - 3, in: b) && isDigit(b[start - 4])),
              let last = northAmerican(at: g, opened: opened, spacedDashes: true, groups: groups, in: b) else { return nil }
        let end = groups[last].end
        guard isCleanEnd(end, in: b), !(isSpacedDash(from: end, in: b) && end + 3 < b.count && isDigit(b[end + 3])),
              b[end...].first(where: { $0 != space }) != UInt8(ascii: "="),
              hasContextWord(before: start, in: b) || hasPhoneWord(after: end, in: b) else { return nil }
        return (start..<end, last)
    }

    /// True when " - " starts at `offset`.
    static func isSpacedDash(from offset: Int, in b: [UInt8]) -> Bool {
        offset + 2 < b.count && b[offset] == space && b[offset + 1] == dash && b[offset + 2] == space
    }

    /// Area code, exchange and line ("202", "555", "0143") starting at group
    /// `k`. `opened`: the area code is inside "(...)". `spacedDashes`: " - " may
    /// stand between the groups too. Returns the last group.
    static func northAmerican(
        at k: Int, opened: Bool, spacedDashes: Bool = false, groups: [Group], in b: [UInt8]
    ) -> Int? {
        guard k + 2 < groups.count else { return nil }
        let area = groups[k], exchange = groups[k + 1], line = groups[k + 2]
        /// " - " between two groups, if that is allowed.
        func isSpaced(_ left: Group, _ right: Group) -> Bool {
            spacedDashes && right.start - left.end == 3 && isSpacedDash(from: left.end, in: b)
        }
        guard area.length == 3, exchange.length == 3, line.length == 4,
              gap(between: area, and: exchange, in: b) == (opened ? .close : .plain) || (!opened && isSpaced(area, exchange)),
              gap(between: exchange, and: line, in: b) == .plain || isSpaced(exchange, line),
              isValidNorthAmerican(b[area.start..<exchange.end].filter(isDigit))
        else { return nil }
        return k + 2
    }

    /// The last group of an international number after a "+", or `nil`.
    /// Takes as many groups as possible, but at most 15 digits; if the digits
    /// go on past 15 it is a long ID, not a phone number.
    static func international(from g: Int, groups: [Group], in b: [UInt8]) -> Int? {
        guard b[groups[g].start] != zero else { return nil }   // no country code starts with 0
        var digits: [UInt8] = []
        var best: Int?
        var k = g
        while true {
            let group = groups[k]
            digits += b[group.start..<group.end]
            if digits.count > maxInternationalDigits { return nil }
            if isValidInternational(digits), isCleanEnd(group.end, in: b) { best = k }
            guard k + 1 < groups.count, gap(between: group, and: groups[k + 1], in: b) != .none else { break }
            k += 1
        }
        return best
    }

    static func isValidInternational(_ digits: [UInt8]) -> Bool {
        // +1 is the US/Canada code: the rest must be a valid 10-digit number.
        if digits.first == one { return digits.count == 11 && isValidNorthAmerican(Array(digits.dropFirst())) }
        return digits.count >= minInternationalDigits
    }

    /// 10 digits ("2025550143"), or 11 starting with 1, that make a valid number.
    static func isBareNorthAmerican(_ digits: ArraySlice<UInt8>) -> Bool {
        if digits.count == 11, digits.first == one { return isValidNorthAmerican(Array(digits.dropFirst())) }
        return digits.count == 10 && isValidNorthAmerican(Array(digits))
    }

    /// Area code + exchange (+ line): area and exchange start with 2-9,
    /// and the area code is not N11 (911, 411, ...).
    static func isValidNorthAmerican(_ d: [UInt8]) -> Bool {
        guard d.count >= 6 else { return false }
        let areaOK = d[0] >= two && !(d[1] == one && d[2] == one)
        return areaOK && d[3] >= two
    }

    // MARK: - Boundaries

    /// The number may start at `start`: it is not glued to a word, a longer
    /// number ("99-202-...", "10.202...") or a URL-like part ("/", "=", "#").
    static func isCleanStart(_ start: Int, in b: [UInt8]) -> Bool {
        guard start > 0 else { return true }
        if EmailDetector.isWordCharacter(endingAt: start, in: b) { return false }
        let previous = b[start - 1]
        if gluedBefore.contains(previous) { return false }
        if joiners.contains(previous), start >= 2, isDigit(b[start - 2]) { return false }
        return true
    }

    /// The number may end at `end`: no word, longer number ("...0143-77",
    /// "...0143.5") or percent sign follows.
    static func isCleanEnd(_ end: Int, in b: [UInt8]) -> Bool {
        guard end < b.count else { return true }
        if EmailDetector.isWordCharacter(startingAt: end, in: b) { return false }
        let next = b[end]
        if next == UInt8(ascii: "%") { return false }
        if joiners.contains(next), end + 1 < b.count, isDigit(b[end + 1]) { return false }
        return true
    }

    /// Characters right before a number that mean it is part of something
    /// else: a path, a query, an anchor, an amount. Markdown marks ("*" for
    /// bold, "`" for code) are NOT in this list: `**202-555-0143**` is a phone.
    static let gluedBefore: Set<UInt8> = Set("/=?&#$%^\\+".utf8)
    /// Characters that join two digit runs into one longer number.
    static let joiners: Set<UInt8> = Set("-.,:/+".utf8)

    // MARK: - Context words

    /// True when `word` (lowercase ASCII) ends at `end` and is a whole word.
    static func isWord(_ word: String, endingAt end: Int, in b: [UInt8]) -> Bool {
        let start = end - word.utf8.count
        guard start >= 0, start == 0 || !isLetterOrDigit(b[start - 1]) else { return false }
        return b[start..<end].elementsEqual(word.utf8) { $0 | 0x20 == $1 }
    }

    /// What may stand between "call id" and its number. Marks and quotes
    /// too: `"call_id": "2025550143"`.
    static let signsAfterTechnicalCall: Set<UInt8> = Set(" :=(#*`\"'".utf8)

    /// True when "call function", "call id" or "call method" stands directly
    /// before the number. They are about computer code. With other words in
    /// between it can be a phone number: "call ID theft hotline 2025550143".
    static func isAfterTechnicalCall(_ start: Int, in b: [UInt8]) -> Bool {
        var end = start
        while end > 0, start - end < contextWindow, signsAfterTechnicalCall.contains(b[end - 1]) { end -= 1 }
        return ["function", "method", "id"].contains { word in
            let sign = end - word.utf8.count - 1   // the space, "-" or "_" before the word
            return sign > 0 && isWord(word, endingAt: end, in: b)
                && [space, dash, UInt8(ascii: "_")].contains(b[sign]) && isWord("call", endingAt: sign, in: b)
        }
    }

    /// True when a context word ("call", "phone", ...) is in the same sentence,
    /// at most `contextWindow` bytes before `start`.
    static func hasContextWord(before start: Int, in b: [UInt8]) -> Bool {
        // "phone call id 2025550143": "phone" says nothing about this number.
        if isAfterTechnicalCall(start, in: b) { return false }
        var lower = max(0, start - contextWindow)
        // Stop at the end of the previous sentence.
        var i = start - 1
        while i >= lower {
            let byte = b[i]
            if byte == UInt8(ascii: "!") || byte == UInt8(ascii: "?") || byte == UInt8(ascii: "\n")
                || (byte == dot && i + 1 < b.count && isSpace(b[i + 1])) {
                lower = i + 1
                break
            }
            i -= 1
        }
        // ASCII lowercase copy of the window (at most 30 bytes).
        let window = b[lower..<start].map { isUpper($0) ? $0 | 0x20 : $0 }
        for word in contextWords where word.count <= window.count {
            for at in 0...(window.count - word.count) where Array(window[at..<(at + word.count)]) == word {
                // Whole words only: "recall" is not "call", "tell" is not "tel".
                // We check the full text (not just the window), so a word cut
                // off at the window's left edge does not count either.
                let wordStart = lower + at, wordEnd = wordStart + word.count
                let startsWord = wordStart == 0 || !isLetterOrDigit(b[wordStart - 1])
                let endsWord = wordEnd >= b.count || !isLetterOrDigit(b[wordEnd])
                if startsWord && endsWord { return true }
            }
        }
        return false
    }

    /// A quote that opens the next text, or the start or end of an HTML tag: the link is over.
    /// {"url":"https://…","phone":"212-555-0187"} and <a href="https://…">212-555-0187</a>
    static func startsNewText(_ b: [UInt8], at i: Int) -> Bool {
        guard i > 0 else { return false }
        let quotes = UInt8(ascii: "\""), quote = UInt8(ascii: "'")
        switch b[i] {
        case UInt8(ascii: "<"): return true
        case UInt8(ascii: ">"): return b[i - 1] == quotes || b[i - 1] == quote
        case quotes, quote, UInt8(ascii: "`"):
            return [colon, UInt8(ascii: ","), UInt8(ascii: "["), UInt8(ascii: "=")].contains(b[i - 1])
        default: return false
        }
    }

    // MARK: - Bytes

    static let space = UInt8(ascii: " ")
    static let dash = UInt8(ascii: "-")
    static let dot = UInt8(ascii: ".")
    static let colon = UInt8(ascii: ":")
    static let slash = UInt8(ascii: "/")
    static let plus = UInt8(ascii: "+")
    static let openParen = UInt8(ascii: "(")
    static let closeParen = UInt8(ascii: ")")
    static let zero = UInt8(ascii: "0")
    static let one = UInt8(ascii: "1")
    static let two = UInt8(ascii: "2")

    static func isDigit(_ b: UInt8) -> Bool { b >= 48 && b <= 57 }
    static func isUpper(_ b: UInt8) -> Bool { b >= 65 && b <= 90 }
    static func isLetter(_ b: UInt8) -> Bool { isUpper(b) || (b >= 97 && b <= 122) }
    static func isLetterOrDigit(_ b: UInt8) -> Bool { isLetter(b) || isDigit(b) }
    static func isSpace(_ b: UInt8) -> Bool { b == 32 || (b >= 9 && b <= 13) }
}
