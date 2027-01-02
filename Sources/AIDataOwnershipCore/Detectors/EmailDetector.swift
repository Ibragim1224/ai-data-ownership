/// Finds email addresses in message text. Yellow ("caution"): an email
/// address is personal, but people often share it on purpose.
///
/// Written by hand (no `NSDataDetector`, no regex), so Linux and macOS give
/// the same results and the run time is always linear: for every "@" the
/// detector looks at most 64 characters to the left and 253 to the right.
/// Written-out addresses ("amy [at] …") are in WrittenOutEmails.swift.
///
/// What counts as an address: plain ASCII `local@domain.tld`
/// - local part: letters, digits and `. _ % + -`, at most 64 characters,
///   no dot at the start or end, no two dots in a row;
/// - domain: at least one dot, labels of letters, digits and "-", and a
///   last label of 2 to 24 letters only;
/// - the whole address only: it is not part of a longer word. Chinese, Japanese
///   and Korean have no spaces between words, so they may touch the address.
/// - italic marks on both sides (`_amy@…_`) do not belong to the address.
///
/// What is NOT reported (to avoid false alarms):
/// - placeholder domains: `example.com/.org/.net`, `*.test`, `*.invalid`,
///   `*.localhost`, `*.example`;
/// - SSH/git remotes like `git@host.com:team/repo.git` (and `host:port`);
/// - the password in `scheme://user:secret@host` URLs (and the user part
///   of `scheme://user@host`);
/// - file names like `icon@2x.png` (last label is a common file extension);
/// - version pins like `lodash@4.17.21` and scoped packages like `@scope/pkg`.
public struct EmailDetector: Detector {
    public init() {}

    static let maxLocalLength = 64
    static let maxDomainLength = 253
    /// How far back we look for "://" in front of a "user:secret@host".
    static let maxURLLookBack = 256

    /// Last labels that mean "this is a file name", not an address.
    static let fileExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "svg", "webp", "css", "js", "json", "txt", "pdf", "zip",
    ]
    /// Reserved placeholder domains (RFC 2606). Subdomains count too.
    static let placeholderDomains: Set<String> = ["example.com", "example.org", "example.net"]
    static let placeholderLastLabels: Set<String> = ["test", "invalid", "localhost", "example"]

    public func detect(in text: String) -> [DetectedMatch] {
        addresses(in: text, onlyNormalForms: false)
    }

    /// - Parameter onlyNormalForms: leave out the forms in `isAddedForm`.
    func addresses(in text: String, onlyNormalForms: Bool) -> [DetectedMatch] {
        let bytes = Array(text.utf8)
        var matches: [DetectedMatch] = []

        // Byte offsets are turned into String indices by walking forward from
        // the previous one. Matches come in text order, so this stays linear
        // even for strings that are not stored as UTF-8 (bridged on macOS).
        var cursor = text.utf8.startIndex
        var cursorOffset = 0
        func index(at offset: Int) -> String.Index {
            cursor = text.utf8.index(cursor, offsetBy: offset - cursorOffset)
            cursorOffset = offset
            return cursor
        }

        var position = 0
        while let at = Self.nextAtSign(from: position, in: bytes) {
            let address = onlyNormalForms ? Self.normalAddress(around: at, in: bytes) : Self.address(around: at, in: bytes)
            if let found = address, found.lowerBound >= cursorOffset {
                let lower = index(at: found.lowerBound)
                let upper = index(at: found.upperBound)
                matches.append(DetectedMatch(kind: .email, range: lower..<upper))
                position = found.upperBound
            } else {
                position = at.next
            }
        }
        return matches
    }

    // MARK: - One candidate

    /// The byte range of the address around `at`, or `nil`.
    static func address(around at: AtSign, in b: [UInt8]) -> Range<Int>? {
        // Brackets first: "amy@mail.fake [dot] com" is longer than "amy@mail.fake".
        if at.form != .word, let found = writtenOutAddress(around: at, allowsWords: false, in: b) { return found }
        if at.form == .symbol, let found = address(around: at.range.lowerBound, in: b) { return found }
        return writtenOutAddress(around: at, allowsWords: true, in: b)
    }

    /// The same for a normal address, with the "@" at `at`.
    static func address(around at: Int, in b: [UInt8]) -> Range<Int>? {
        // Local part: walk left over allowed characters (bounded).
        var start = at
        while start > 0, isLocalByte(b[start - 1]) {
            start -= 1
            if at - start > maxLocalLength { return nil }
        }
        // Domain: walk right over allowed characters (bounded).
        var end = at + 1
        while end < b.count, isDomainByte(b[end]) {
            end += 1
            if end - (at + 1) > maxDomainLength { return nil }
        }
        // Dots at the end are sentence punctuation: "write to jane@x.com."
        while end > at + 1, b[end - 1] == dot { end -= 1 }

        guard start < at, end > at + 1,
              let domain = validDomain(b[(at + 1)..<end]),
              !isPlaceholder(domain),
              let range = standingAlone(start..<end, at: at, in: b),
              range.lowerBound < at, isValidLocal(b[range.lowerBound..<at])
        else { return nil }
        return range
    }

    /// The address without italic marks ("_amy@…_"), or `nil` if it is a part
    /// of something longer: a word, a URL or a git remote.
    static func standingAlone(_ address: Range<Int>, at: Int, in b: [UInt8]) -> Range<Int>? {
        // One mark at the start for each mark at the end.
        var start = address.lowerBound
        var end = address.upperBound
        while b[start] == underscore, end < b.count, b[end] == underscore {
            start += 1
            end += 1
        }
        guard start < address.upperBound,
              !isGlued(endingAt: address.lowerBound, in: b),
              !isGlued(startingAt: end, in: b),
              !isURLUserInfo(at: at, in: b),
              !isFollowedByPathOrPort(end: end, in: b)
        else { return nil }
        return start..<address.upperBound
    }

    /// No dot at the start or end, no "..", and at least one letter or digit.
    static func isValidLocal(_ local: ArraySlice<UInt8>) -> Bool {
        guard let first = local.first, let last = local.last,
              first != dot, last != dot else { return false }
        var previous: UInt8 = 0
        var hasLetterOrDigit = false
        for byte in local {
            if byte == dot && previous == dot { return false }
            if isLetter(byte) || isDigit(byte) { hasLetterOrDigit = true }
            previous = byte
        }
        return hasLetterOrDigit
    }

    /// The domain in lowercase if it is valid, else `nil`.
    static func validDomain(_ bytes: ArraySlice<UInt8>) -> String? {
        let domain = String(decoding: bytes, as: UTF8.self).lowercased()
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return nil }
        for label in labels {
            // Empty label = leading, trailing or double dot.
            guard (1...63).contains(label.count), !label.hasPrefix("-"), !label.hasSuffix("-") else { return nil }
        }
        let last = labels[labels.count - 1]
        guard (2...24).contains(last.count),
              last.utf8.allSatisfy(isLetter),
              !fileExtensions.contains(String(last)) else { return nil }
        return domain
    }

    static func isPlaceholder(_ domain: String) -> Bool {
        if let last = domain.split(separator: ".").last, placeholderLastLabels.contains(String(last)) { return true }
        return placeholderDomains.contains { domain == $0 || domain.hasSuffix("." + $0) }
    }

    /// "scheme://user:secret@host" or "scheme://user@host": the part before
    /// "@" belongs to a URL, not an email address.
    ///
    /// A password can hold any character ("p!ss", "pa$$"), so we do not rely
    /// on the local part. Instead we look back from the "@" (at most
    /// `maxURLLookBack` bytes, same word only) for the "//" of a URL. The first
    /// "/" we meet decides it: "//" means the "@" is in the user part of a URL;
    /// a single "/" (or a "?" or "#") means the "@" is in the URL's path or
    /// query, so `https://site.com/?to=jane@x.com` still counts as an email.
    static func isURLUserInfo(at: Int, in b: [UInt8]) -> Bool {
        var i = at - 1
        let limit = max(0, at - maxURLLookBack)
        while i >= limit, !isSpace(b[i]) {
            switch b[i] {
            case slash: return i >= 1 && b[i - 1] == slash
            case UInt8(ascii: "?"), UInt8(ascii: "#"): return false
            // {"url":"redis://:River22x@localhost","to":"amy@…"}: a new text starts here.
            case let byte where byte != UInt8(ascii: "<") && PhoneNumberDetector.startsNewText(b, at: i): return false
            default: i -= 1
            }
        }
        return false
    }

    /// "git@host.com:team/repo.git" or "host.com:8080": a ":" right after the
    /// domain that is followed by more text (not a space) means it's not an email.
    static func isFollowedByPathOrPort(end: Int, in b: [UInt8]) -> Bool {
        guard end < b.count, b[end] == colon else { return false }
        return end + 1 < b.count && !isSpace(b[end + 1])
    }

    // MARK: - Word boundaries

    /// A word character directly before `offset`, but not a Chinese, Japanese or
    /// Korean one: "邮箱是amy@…". Other detectors use `isWordCharacter`, without this exception.
    static func isGlued(endingAt offset: Int, in b: [UInt8]) -> Bool {
        isWordCharacter(endingAt: offset, in: b)
            && !isChineseJapaneseOrKorean(String(decoding: b[max(0, offset - 4)..<offset], as: UTF8.self).unicodeScalars.last)
    }

    /// Same check for the character that starts at `offset`.
    static func isGlued(startingAt offset: Int, in b: [UInt8]) -> Bool {
        isWordCharacter(startingAt: offset, in: b)
            && !isChineseJapaneseOrKorean(String(decoding: b[offset..<min(offset + 4, b.count)], as: UTF8.self).unicodeScalars.first)
    }

    private static func isChineseJapaneseOrKorean(_ scalar: Unicode.Scalar?) -> Bool {
        switch scalar?.value ?? 0 {
        case 0x3005...0x3007, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF,   // Chinese characters
             0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F,                                       // Japanese
             0x3100...0x312F, 0x31A0...0x31BF,                                                        // Bopomofo
             0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7FF, 0xFFA0...0xFFDC:     // Korean
            return true
        default:
            return false
        }
    }

    /// True when the character just before `offset` makes the address part
    /// of a longer word: a letter, digit or mark in any script, "_" or "@".
    static func isWordCharacter(endingAt offset: Int, in b: [UInt8]) -> Bool {
        guard offset > 0 else { return false }
        let byte = b[offset - 1]
        if byte < 0x80 { return isASCIIWordByte(byte) }
        // Walk back over UTF-8 continuation bytes (at most 3) to the lead byte.
        var lead = offset - 1
        while lead > 0, offset - lead < 4, b[lead] & 0xC0 == 0x80 { lead -= 1 }
        return isWordScalar(b[lead..<offset])
    }

    /// Same check for the character that starts at `offset`.
    static func isWordCharacter(startingAt offset: Int, in b: [UInt8]) -> Bool {
        guard offset < b.count else { return false }
        let byte = b[offset]
        if byte < 0x80 { return isASCIIWordByte(byte) }
        var end = offset + 1
        while end < b.count, end - offset < 4, b[end] & 0xC0 == 0x80 { end += 1 }
        return isWordScalar(b[offset..<end])
    }

    private static func isASCIIWordByte(_ byte: UInt8) -> Bool {
        isLetter(byte) || isDigit(byte) || byte == underscore || byte == atSign
    }

    private static func isWordScalar(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard let scalar = String(decoding: bytes, as: UTF8.self).unicodeScalars.first else { return false }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    // MARK: - Bytes

    static let atSign = UInt8(ascii: "@")
    static let dot = UInt8(ascii: ".")
    static let colon = UInt8(ascii: ":")
    static let slash = UInt8(ascii: "/")
    static let underscore = UInt8(ascii: "_")

    static func isLetter(_ b: UInt8) -> Bool { (b >= 65 && b <= 90) || (b >= 97 && b <= 122) }
    static func isDigit(_ b: UInt8) -> Bool { b >= 48 && b <= 57 }
    static func isSpace(_ b: UInt8) -> Bool { b == 32 || (b >= 9 && b <= 13) }

    /// Letters, digits and `. _ % + -`
    static func isLocalByte(_ b: UInt8) -> Bool {
        isLetter(b) || isDigit(b) || b == dot || b == underscore
            || b == UInt8(ascii: "%") || b == UInt8(ascii: "+") || b == UInt8(ascii: "-")
    }

    /// Letters, digits, "." and "-"
    static func isDomainByte(_ b: UInt8) -> Bool {
        isLetter(b) || isDigit(b) || b == dot || b == UInt8(ascii: "-")
    }
}
