import Foundation

/// A sensitive value found in one place, prepared to be looked for in another:
/// from an AI answer in the user's messages, or from a message in chat titles.
///
/// It holds the full value, so it must stay in memory during a scan and never
/// go into a report, a file or a log.
struct KnownValue {
    /// How the value is compared with other text.
    enum Form {
        /// Passwords and keys: every character, with the same capitals.
        case exact
        /// Email addresses.
        case ignoringCase
        /// Letters and digits only: "123-45-6789" is the same as "123 45 6789".
        case number
    }

    /// Shorter values are ordinary words or small numbers.
    static let minLength = 6
    /// The keys that need a name in front ("my secret: q7Wm2…") are at least this long.
    private static let minKeyLength = 16
    /// The longest number we look for (an IBAN has at most 33 characters).
    static let maxNumberLength = 40

    let kind: FindingKind
    let text: String
    let form: Form
    /// The texts to look for. One, or two for a phone number: with and
    /// without the US/Canada country code 1.
    let searchTexts: [String]
    /// For the part inside a longer value (see `values`): the names of that value.
    private var namesOfWhole: [String] = []

    /// `nil` when the value is too short or too ordinary to be looked for.
    init?(kind: FindingKind, range: Range<String.Index>, in text: String) {
        switch kind {
        case .ssn, .creditCard, .bankAccount, .iban, .passport, .phone:
            let value = String(text[range])
            let numbers = Self.numberForms(of: value, kind: kind)
            guard (Self.minLength...Self.maxNumberLength).contains(numbers[0].count) else { return nil }
            self.init(kind: kind, text: value, form: .number, searchTexts: numbers)
        case .email:
            let value = String(text[range])
            self.init(kind: kind, text: value, form: .ignoringCase, searchTexts: [value.lowercased()])
        case .apiKey, .privateKey:
            let value = String(text[range])
            self.init(kind: kind, text: value, form: .exact, searchTexts: [value])
        case .password:
            guard let range = Self.withoutMarks(range, in: text),
                  PasswordDetector.hasDigitOrSymbol(text[range]) else { return nil }
            let value = String(text[range])
            // A password with only digits is a number too: it must not be cut
            // out of a longer number. It still has to be written the same way.
            let number = Self.compact(value)
            let isNumber = number.count <= Self.maxNumberLength
                && value.unicodeScalars.allSatisfy { Self.isDigit($0) || Self.separator($0) != nil }
            self.init(kind: kind, text: value, form: isNumber ? .number : .exact, searchTexts: [isNumber ? number : value])
        }
        guard text[range].count >= Self.minLength else { return nil }
    }

    private init(kind: FindingKind, text: String, form: Form, searchTexts: [String]) {
        self.kind = kind
        self.text = text
        self.form = form
        self.searchTexts = searchTexts
    }

    /// AI answers often write a value in bold or in curly quotes:
    /// "Your password **River#22** is too short". The password detector reads
    /// the marks as a part of the value, so they are removed here, always the
    /// same mark on both sides. `nil` when no password is left.
    private static func withoutMarks(_ range: Range<String.Index>, in text: String) -> Range<String.Index>? {
        let closing: [Character: Character] = ["*": "*", "_": "_", "“": "”"]
        var (lower, upper) = (range.lowerBound, range.upperBound)
        // Moves only the two ends. `count` or a new substring here would read
        // the whole value again for every mark.
        while lower < upper {
            let last = text.index(before: upper)
            guard lower < last, closing[text[lower]] == text[last] else { break }
            lower = text.index(after: lower)
            upper = last
        }
        // Checks the length and the placeholder words again.
        return PasswordDetector.trimmed(lower..<upper, in: text)
    }

    /// A closing mark, a "(" or an HTML tag in the middle of a value.
    private static let endOfPart = try! NSRegularExpression(pattern: #"\*\*|__|`|\(|</?[A-Za-z][A-Za-z0-9]{0,10}/?(?:>|$)"#)

    /// The value, and for a password with something right next to it also the
    /// password alone: ":River#22", "River#22**", "[River#22]", "River#22<br>",
    /// "River#22(old", "River#22!". Such a character may belong to the
    /// password or not, so these are different values, and all are looked for.
    /// The longest one comes first.
    static func values(kind: FindingKind, range: Range<String.Index>, in text: String) -> [KnownValue] {
        guard let value = KnownValue(kind: kind, range: range, in: text) else { return [] }
        guard kind == .password else { return [value] }
        return [value] + parts(of: value.text).compactMap { part in
            var inside = KnownValue(kind: kind, range: part.startIndex..<part.endIndex, in: part)
            inside?.namesOfWhole = value.names
            return inside
        }
    }

    /// The value without the marks at both ends, and then only up to the next
    /// mark: "Summer2024__Love" and "Summer2024" in "__Summer2024__Love!".
    /// Not a rest that is too short or that describes a password ("SHA-256<br>").
    private static func parts(of value: String) -> [String] {
        func withoutEnds(_ text: Substring) -> Substring {
            var text = text
            while let first = text.first, ":-*_`\"'“‘«([{<".contains(first) { text.removeFirst() }
            while let last = text.last, "*_`\"'”’»)]}>!?".contains(last) { text.removeLast() }
            return text
        }
        let inside = String(withoutEnds(value[...]))
        var parts = [inside]
        if let end = endOfPart.firstMatch(in: inside, range: NSRange(location: 0, length: (inside as NSString).length)) {
            parts.append(String(withoutEnds((inside as NSString).substring(to: end.range.location)[...])))
        }
        // The last rule also checks the length.
        return parts.filter {
            $0 != value && PasswordDetector.hasDigitOrSymbol($0[...]) && PasswordDetector.isClearAfterMarkedLabel($0[...])
        }
    }

    /// The pieces inside a password or a key that are a key on their own: "q7Wm2…" in
    /// "q7Wm2…!x" and in "q7Wm2….2FA". Only for chat titles, where the piece can stand
    /// alone. The same test as for a key behind a name, so "imap.fake-mail.com" and
    /// other names stay readable. A secret key of AWS always has 40 characters.
    var keysInside: [KnownValue] {
        guard kind == .password || kind == .apiKey else { return [] }
        var pieces: [Substring] = []
        for symbols in ["_-+/.~", "_-+/", "+/"] {
            for piece in text.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) && !symbols.contains($0) }) {
                let isSymbol = { (c: Character) in symbols.contains(c) }
                let inside = piece.drop(while: isSymbol)
                let key = inside[..<(inside.lastIndex { !isSymbol($0) }.map(inside.index(after:)) ?? inside.startIndex)]
                if key.utf8.count >= Self.minKeyLength, APIKeyDetector.looksRandom(key) { pieces.append(key) }
                if symbols == "+/", piece.utf8.count == 40, piece.contains(where: \.isNumber), piece.contains(where: \.isUppercase) { pieces.append(piece) }
            }
        }
        return pieces.filter { $0 != text }.map { KnownValue(kind: kind, text: String($0), form: .exact, searchTexts: [String($0)]) }
    }

    // MARK: Is it the same value?

    /// The names of this value in a set of values that are already reported.
    var names: [String] {
        searchTexts.map { form == .number ? "number " + $0 : "text " + $0 }
    }

    /// The part inside a value is the same password, so it is not reported again
    /// after the whole value. But "River#22" and "River#22__work" can be two
    /// passwords, so the whole value is still reported after its part.
    func isReported(in reported: Set<String>) -> Bool {
        !reported.isDisjoint(with: names) || !reported.isDisjoint(with: namesOfWhole)
    }

    /// Every name a reported value can have. The kind does not matter: when
    /// "12345678" is reported as an account number, it is not reported again
    /// as something else. A password also gets its name without bold marks and
    /// curly quotes: “River#22” and River#22 are the same password.
    static func names(ofReported range: Range<String.Index>, kind: FindingKind, in text: String) -> [String] {
        let value = String(text[range])
        return ["text " + (kind == .email ? value.lowercased() : value)]
            + numberForms(of: value, kind: kind).map { "number " + $0 }
            + (kind == .password ? KnownValue(kind: kind, range: range, in: text)?.names ?? [] : [])
    }

    private static func numberForms(of value: String, kind: FindingKind) -> [String] {
        let number = compact(value)
        guard kind == .phone else { return [number] }
        if number.count == 10 { return [number, "1" + number] }
        if number.count == 11, number.hasPrefix("1") { return [number, String(number.dropFirst())] }
        return [number]
    }

    // MARK: Characters

    /// Only the letters and digits, in capitals.
    static func compact(_ value: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in value.unicodeScalars where isLetterOrDigit(scalar) { result.append(capital(scalar)) }
        return String(result)
    }

    static func capital(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        ("a"..."z").contains(scalar) ? Unicode.Scalar(UInt8(scalar.value) - 32) : scalar
    }

    static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII ? ("0"..."9").contains(scalar) : scalar.properties.numericType == .decimal
    }

    /// Any script. Accents that are stored as their own scalar count as letters.
    static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII { return isDigit(scalar) || ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    /// " ", "-" or "." for every kind of space, dash or dot that is used
    /// inside numbers, `nil` for anything else.
    static func separator(_ scalar: Unicode.Scalar) -> Character? {
        switch scalar {
        case " ", "\u{00A0}", "\u{2009}", "\u{202F}": " "
        case "-", "\u{2010}"..."\u{2014}": "-"
        case ".": "."
        default: nil
        }
    }
}

/// Finds values that are already known. The text needs no context word
/// ("password", "SSN") next to them.
///
/// A value must stand alone: no letter or digit right before or after it. A
/// number must also not be joined to more digits by a space, a dot or a dash
/// ("12345678" is not found in "12345678-99").
///
/// All values are looked for in one pass over the text, so many values and a
/// long text stay fast together.
struct KnownValueDetector: Detector {

    /// One place where a value was found, in UTF-8 bytes.
    struct Match {
        /// Position in `values`.
        let value: Int
        let bytes: Range<Int>
    }

    /// The values without repeats. For the same value twice, the first one stays.
    let values: [KnownValue]
    /// Also find a number that is joined to more digits. Used for chat titles,
    /// where hiding too much is better than showing a private value.
    private let allowsJoinedDigits: Bool

    private var numbers: [String: [Int]] = [:]
    private var numberLengths: Set<Int> = []
    private var exactTexts = TextTable()
    private var lowercasedTexts = TextTable()
    /// The first bytes of every value as it is written, sorted. Only for titles.
    private var beginnings: [[UInt8]] = []
    private static let maxBeginning = 200

    init(_ candidates: [KnownValue], allowsJoinedDigits: Bool = false) {
        self.allowsJoinedDigits = allowsJoinedDigits
        var values: [KnownValue] = []
        var seen = Set<String>()
        for value in candidates {
            // A password made of digits is found only as it is written, so
            // "1234-5678" as a password and as an account number both stay.
            let writtenAs = value.kind == .password ? value.text : ""
            guard seen.insert(value.names[0] + "\n" + writtenAs).inserted else { continue }
            let index = values.count
            values.append(value)
            for text in value.searchTexts {
                switch value.form {
                case .exact: exactTexts.add(text, index: index)
                case .ignoringCase: lowercasedTexts.add(text, index: index)
                case .number:
                    numbers[text, default: []].append(index)
                    numberLengths.insert(text.utf8.count)
                }
            }
        }
        self.values = values
        if allowsJoinedDigits {
            beginnings = Set(candidates.map { Array($0.text.utf8.prefix(Self.maxBeginning)) }).sorted { $0.lexicographicallyPrecedes($1) }
        }
    }

    func detect(in text: String) -> [DetectedMatch] {
        let found = matches(in: text)
        let ranges = Self.stringRanges(found.map(\.bytes), in: text)
        return zip(found, ranges).map { DetectedMatch(kind: values[$0.value].kind, range: $1) }
    }

    /// The piece of a value right before the "…" of a cut title: "4111 1111 1111 1"
    /// in "my card is 4111 1111 1111 1…". It gets a kind that shows nothing.
    /// Three characters or a short word say too little ("info…", "My trip to Riv…").
    func cutValue(in title: String) -> DetectedMatch? {
        guard title.hasSuffix("…"), !beginnings.isEmpty else { return nil }
        let end = title.index(before: title.endIndex)
        var start = end, length = 0, found: DetectedMatch?
        while start > title.startIndex {
            let first = title.index(before: start)
            length += title.utf8.distance(from: first, to: start)
            guard length <= Self.maxBeginning else { break }
            start = first
            if start > title.startIndex, title[title.index(before: start)].isLetter || title[title.index(before: start)].isNumber { continue }
            let piece = title[start..<end]
            guard piece.count >= (piece.allSatisfy(\.isLetter) ? 8 : 4), isBeginning(Array(piece.utf8)) else { continue }
            found = DetectedMatch(kind: .password, range: start..<end)
        }
        return found
    }

    /// Does a value begin with these bytes and go on?
    private func isBeginning(_ bytes: [UInt8]) -> Bool {
        var (low, high) = (0, beginnings.count)
        while low < high {
            let middle = (low + high) / 2
            if beginnings[middle].lexicographicallyPrecedes(bytes) { low = middle + 1 } else { high = middle }
        }
        if low < beginnings.count, beginnings[low] == bytes { low += 1 }
        return low < beginnings.count && beginnings[low].starts(with: bytes)
    }

    /// Every place where a value stands alone. Different values can overlap.
    func matches(in text: String) -> [Match] {
        guard !values.isEmpty else { return [] }
        let bytes = Array(text.utf8)
        return numberMatches(in: text, bytes: bytes)
            + exactTexts.matches(in: bytes)
            + lowercasedTexts.matches(in: bytes, ignoringCase: true)
    }

    /// Turns byte positions into String ranges, in the same order. Walks
    /// through the text once, because a jump can be slow for some strings on macOS.
    static func stringRanges(_ ranges: [Range<Int>], in text: String) -> [Range<String.Index>] {
        var indices: [Int: String.Index] = [:]
        var index = text.utf8.startIndex
        var position = 0
        for offset in ranges.flatMap({ [$0.lowerBound, $0.upperBound] }).sorted() {
            index = text.utf8.index(index, offsetBy: offset - position)
            position = offset
            indices[offset] = index
        }
        return ranges.map { indices[$0.lowerBound]!..<indices[$0.upperBound]! }
    }

    // MARK: - Numbers

    /// Letters and digits with nothing in between: "4111 1111" has two groups.
    private struct Group {
        /// Where it is in the text.
        var bytes: Range<Int>
        /// Where it is in the text without spaces and symbols.
        var compact: Range<Int>
        let startsWithDigit: Bool
        var endsWithDigit: Bool
        /// Only a separator is between this group and the one before it.
        let isJoined: Bool
    }

    /// What can join two groups of one number. A dot and a space (". ") end a sentence.
    private static let joiners: Set<String> = [" ", "-", ".", "  ", " - "]

    /// Splits the text into groups and looks up every row of joined groups
    /// that is not longer than the longest number.
    private func numberMatches(in text: String, bytes: [UInt8]) -> [Match] {
        guard let longest = numberLengths.max() else { return [] }
        let (groups, compact) = Self.groups(in: text)
        var found: [Match] = []

        for first in groups.indices {
            let isCutOff = groups[first].isJoined && groups[first - 1].endsWithDigit
            if isCutOff && !allowsJoinedDigits { continue }

            var last = first
            while true {
                let row = groups[first].compact.lowerBound..<groups[last].compact.upperBound
                if row.count > longest { break }
                let next = last + 1 < groups.count && groups[last + 1].isJoined ? groups[last + 1] : nil
                let goesOn = next?.startsWithDigit ?? false
                if !goesOn || allowsJoinedDigits, numberLengths.contains(row.count),
                   let indices = numbers[String(decoding: compact[row], as: UTF8.self)] {
                    let place = groups[first].bytes.lowerBound..<groups[last].bytes.upperBound
                    for index in indices
                    where values[index].kind != .password || bytes[place].elementsEqual(values[index].text.utf8) {
                        found.append(Match(value: index, bytes: place))
                    }
                }
                if next == nil { break }
                last += 1
            }
        }
        return found
    }

    private static func groups(in text: String) -> (groups: [Group], compact: [UInt8]) {
        var groups: [Group] = []
        var compact: [UInt8] = []
        var offset = 0
        var gap = ""   // what is between two groups, cut after 4 characters
        for scalar in text.unicodeScalars {
            let start = offset
            offset += UTF8.width(scalar)
            guard KnownValue.isLetterOrDigit(scalar) else {
                if gap.utf8.count < 4 { gap.append(KnownValue.separator(scalar) ?? "x") }
                continue
            }
            let isDigit = KnownValue.isDigit(scalar)
            if groups.isEmpty || !gap.isEmpty {
                groups.append(Group(bytes: start..<start, compact: compact.count..<compact.count, startsWithDigit: isDigit,
                                    endsWithDigit: isDigit, isJoined: !groups.isEmpty && joiners.contains(gap)))
                gap = ""
            }
            compact.append(contentsOf: UTF8.encode(KnownValue.capital(scalar))!)
            let current = groups.count - 1
            groups[current].bytes = groups[current].bytes.lowerBound..<offset
            groups[current].compact = groups[current].compact.lowerBound..<compact.count
            groups[current].endsWithDigit = isDigit
        }
        return (groups, compact)
    }
}

// MARK: - Exact texts

/// Many texts that are looked for at the same time.
///
/// Texts with the same first 6 bytes share a bucket, so at most places in the
/// message one lookup says "nothing starts here". The rest is compared with a
/// rolling hash: the hash of any part of the message is known without reading
/// that part again. Only when the hash is equal are the bytes compared.
private struct TextTable {
    private struct Bucket {
        /// Text length, and the hash factor for that length.
        var factors: [Int: UInt64] = [:]
        /// Texts by hash: the bytes and the index of the value.
        var texts: [UInt64: [(bytes: [UInt8], index: Int)]] = [:]
    }

    private var buckets: [UInt64: Bucket] = [:]
    private static let startLength = 6
    private static let base: UInt64 = 0x9E37_79B9_7F4A_7C15

    mutating func add(_ text: String, index: Int) {
        let bytes = Array(text.utf8)
        guard bytes.count >= Self.startLength else { return }
        let hash = bytes.reduce(0, Self.nextHash)
        let start = Self.start(at: 0, in: bytes)
        buckets[start, default: Bucket()].texts[hash, default: []].append((bytes, index))
        if buckets[start]?.factors[bytes.count] == nil {
            buckets[start]?.factors[bytes.count] = bytes.reduce(1) { factor, _ in factor &* Self.base }
        }
    }

    /// Every place where a text stands alone. The places of one text never overlap.
    func matches(in original: [UInt8], ignoringCase: Bool = false) -> [KnownValueDetector.Match] {
        guard !buckets.isEmpty, original.count >= Self.startLength else { return [] }
        let bytes = ignoringCase ? original.map { (65...90).contains($0) ? $0 + 32 : $0 } : original

        // hashes[n] = hash of the first n bytes.
        var hashes: [UInt64] = [0]
        hashes.reserveCapacity(bytes.count + 1)
        for byte in bytes { hashes.append(Self.nextHash(hashes[hashes.count - 1], byte)) }

        var found: [KnownValueDetector.Match] = []
        var lastEnd: [Int: Int] = [:]   // value -> where its last match ends
        for start in 0...(bytes.count - Self.startLength) {
            guard let bucket = buckets[Self.start(at: start, in: bytes)],
                  !Self.isLetterOrDigit(before: start, in: bytes) else { continue }
            for (length, factor) in bucket.factors {
                let end = start + length
                guard end <= bytes.count, !Self.isLetterOrDigit(after: end, in: bytes),
                      let texts = bucket.texts[hashes[end] &- hashes[start] &* factor] else { continue }
                for text in texts where start >= lastEnd[text.index, default: 0]
                    && text.bytes.count == length && bytes[start..<end].elementsEqual(text.bytes) {
                    lastEnd[text.index] = end
                    found.append(KnownValueDetector.Match(value: text.index, bytes: start..<end))
                }
            }
        }
        return found
    }

    private static func nextHash(_ hash: UInt64, _ byte: UInt8) -> UInt64 {
        hash &* base &+ UInt64(byte) &+ 1
    }

    /// The first 6 bytes as one number.
    private static func start(at offset: Int, in bytes: [UInt8]) -> UInt64 {
        var result: UInt64 = 0
        for i in offset..<offset + startLength { result = result << 8 | UInt64(bytes[i]) }
        return result
    }

    private static func isLetterOrDigit(before offset: Int, in bytes: [UInt8]) -> Bool {
        guard offset > 0 else { return false }
        var first = offset - 1
        while first > 0, bytes[first] & 0xC0 == 0x80 { first -= 1 }   // back to the start of the character
        return isLetterOrDigit(bytes[first..<offset])
    }

    private static func isLetterOrDigit(after offset: Int, in bytes: [UInt8]) -> Bool {
        isLetterOrDigit(bytes[offset..<min(offset + 4, bytes.count)])
    }

    private static func isLetterOrDigit(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard let first = bytes.first else { return false }
        if first < 0x80 { return KnownValue.isLetterOrDigit(Unicode.Scalar(first)) }
        return String(decoding: bytes, as: UTF8.self).unicodeScalars.first.map(KnownValue.isLetterOrDigit) ?? false
    }
}
