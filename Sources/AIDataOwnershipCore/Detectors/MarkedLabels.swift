import Foundation

// Labels in bold, italics or code: "**Password:** River#22", "__SSN:__ …",
// "`password`: River#22". AI chats write labels like this all the time.
//
// The detectors read normal text: a mark between the label and the value stops
// them. So a text with such a label is read twice: as it is, and once more
// with spaces in place of the marks around the label.
//
//     **Password:** River#22
//       Password:   River#22
//
// Every other character stays in its place, so a position in the second text
// is the same position in the first one.

/// A text in which spaces replace the marks around its labels.
struct TextWithPlainLabels {
    /// As long as the original text, byte for byte.
    let text: String
    /// Where the marks were, in UTF-8 bytes and in text order.
    private let labels: [(opening: Range<Int>, closing: Range<Int>)]

    /// `nil` when the text has no marked label, which is the usual case.
    init?(_ original: String) {
        guard original.utf8.contains(where: { $0 == UInt8(ascii: "*") || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: "`") })
        else { return nil }
        var text = original
        var labels: [(opening: Range<Int>, closing: Range<Int>)] = []
        // Twice, for marks inside marks: "**`password`**: River#22".
        for _ in 0..<2 {
            let new = Self.labels(in: text)
            if new.isEmpty { break }
            var bytes = Array(text.utf8)
            for offset in new.flatMap({ [$0.opening, $0.closing] }).joined() { bytes[offset] = UInt8(ascii: " ") }
            text = String(decoding: bytes, as: UTF8.self)
            labels += new
        }
        guard !labels.isEmpty else { return nil }
        self.text = text
        self.labels = labels.sorted { $0.closing.lowerBound < $1.closing.lowerBound }
    }

    // MARK: Finding labels

    /// Text between the same marks on one line. Group 1 = the opening marks,
    /// group 3 = the text, group 4 = the closing marks.
    /// - No letter or digit stands before the opening marks, and a space, the
    ///   end of a sentence or a ":" or "=" comes after the closing ones. So
    ///   "my_password_hash" and "ab*c*d9" have no marked text.
    /// - "_" may stand inside a name: "__DB_PASSWORD:__". The rule for it is
    ///   only for text between "_" marks. Between other marks the first rule
    ///   already reads "_", and a second way would double the time with every "_".
    /// - The parts that look ahead never step back ("*+") or are short
    ///   ("{0,20}+"), so a long row of marks is read in linear time.
    private static let markedText = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{M}\p{N}\\*_`])(([*_`])\2{0,2})(?![*_`]*+\s)(?!\2)"#
            + #"((?:(?!\2)[^\r\n]|(?<=[\p{L}\p{N}])(?=\2)_(?=[\p{L}\p{N}])){1,80}?)"#
            + #"(\1)(?!\2)(?=[.,;!?)\]}»”"'|*_`]{0,20}+(?:\s|\z)|[ \t*_`]{0,20}+[:=：])"#
    )

    /// The words before a number. Only "_" hides them: for a regular
    /// expression it is a letter, so "_SSN_" is one word.
    private static let numberWord = try! NSRegularExpression(
        pattern: #"\b(?:ssns?|s\.s\.n|ss[ \t]?#|social|soc\.?[ \t]*sec|itins?|tins?|tax|taxpayer|"#
            + #"accounts?|acct|acc|a/c|checking|savings|routing|aba|rtn|passports?)(?![\p{L}\p{N}_])"#,
        options: [.caseInsensitive]
    )

    /// A marked word between the label and the value: "my social __is__ …".
    private static let betweenWord = try! NSRegularExpression(
        pattern: #"^(?:is|es|это|number|no\.?)[ \t]*:?$"#, options: [.caseInsensitive])

    /// A ticket or a step: "**Day pass:** $15.00", "**Second pass:** MergeSort".
    /// "Last pass" and "one pass" are not here: people write the names of
    /// password managers that way. "Initial pass" can be the first password.
    private static let ticketOrStep = try! NSRegularExpression(
        pattern: #"\b(?:day|weekend|weekly|monthly|annual|season|boarding|ski|lift|bus|train|rail|metro|transit|city|museum|hall|battle|"#
            + #"first|second|third|fourth|1st|2nd|3rd|4th|final|single|two|forward|backward)[ \t-]pass\b"#,
        options: [.caseInsensitive]
    )

    private static func labels(in text: String) -> [(opening: Range<Int>, closing: Range<Int>)] {
        let nsText = text as NSString
        let found = markedText.matches(in: text, range: NSRange(location: 0, length: nsText.length)).filter { match in
            let content = nsText.substring(with: match.range(at: 3))
            let whole = NSRange(location: 0, length: (content as NSString).length)
            func has(_ pattern: NSRegularExpression) -> Bool { pattern.firstMatch(in: content, range: whole) != nil }
            // "Day pass password" has another password word, so it is a label.
            let passwordWords = PasswordDetector.wordPattern.numberOfMatches(in: content, range: whole)
            return passwordWords > (has(ticketOrStep) ? 1 : 0) || has(betweenWord)
                || (nsText.substring(with: match.range(at: 2)) == "_" && has(numberWord))
        }
        // From UTF-16 to UTF-8, walking through the text once.
        var offset = 0
        var index = text.startIndex
        func bytes(_ range: NSRange) -> Range<Int>? {
            guard let range = Range(range, in: text) else { return nil }
            offset += text.utf8.distance(from: index, to: range.lowerBound)
            index = range.lowerBound
            return offset..<offset + text.utf8.distance(from: range.lowerBound, to: range.upperBound)
        }
        return found.compactMap { match in
            guard let opening = bytes(match.range(at: 1)), let closing = bytes(match.range(at: 4)) else { return nil }
            return (opening, closing)
        }
    }

    // MARK: Joining both results

    /// The findings of the original text and the ones that only the plain
    /// labels show, in text order and without overlaps.
    ///
    /// What was found in the original text stays, with one exception: a value
    /// that runs into the closing marks of a label ("River#22**" in
    /// "**Password: River#22**"). It is replaced by the value without marks,
    /// or dropped when it is itself a label ("reset:**" in "**Password reset:**")
    /// or an ordinary word ("manager**" in "**Use a password manager**").
    ///
    /// But it is not dropped when it goes on behind the marks, because the
    /// password can be there: "new**:River#22" in "**Password new**:River#22"
    /// stays as it is.
    func join(_ original: [DetectedMatch], with plain: [DetectedMatch], in originalText: String) -> [DetectedMatch] {
        let before = Self.bytes(of: original, in: originalText)
        let after = Self.bytes(of: plain, in: text)
        var result: [(kind: FindingKind, bytes: Range<Int>)] = []
        var isTaken = [Bool](repeating: false, count: plain.count)

        var label = 0
        var first = 0   // the first plain finding that can still overlap
        for (match, range) in zip(original, before) {
            while label < labels.count, labels[label].closing.upperBound <= range.lowerBound { label += 1 }
            while first < after.count, after[first].upperBound <= range.lowerBound { first += 1 }
            let overlapping = (first..<after.count).prefix { after[$0].lowerBound < range.upperBound }
            overlapping.forEach { isTaken[$0] = true }

            if match.kind == .password, label < labels.count {
                let (opening, closing) = labels[label]
                if closing.lowerBound < range.upperBound, opening.lowerBound < range.lowerBound {
                    let end = originalText.utf8.index(match.range.lowerBound, offsetBy: max(0, closing.lowerBound - range.lowerBound))
                    let value = originalText[match.range.lowerBound..<end]
                    let goesOn = Self.goesOn(behind: closing, in: match.range, of: originalText, at: range)
                    // It must start at the same place. "`Pass:Blue77`!" is one
                    // password, and "Blue77" would be only a part of it.
                    // "again=" in "**Password again=**=River#22" is no value.
                    let replacements = overlapping.filter { plain[$0].kind == .password }
                    if let start = replacements.first, let end = replacements.last,
                       after[start].lowerBound == range.lowerBound, after[end].upperBound <= range.upperBound,
                       !(goesOn && value.last.map(":：=".contains) ?? false) {
                        result += replacements.map { (plain[$0].kind, after[$0]) }
                        continue
                    }
                    let isLabel = value.last.map(":：".contains) ?? false
                    if !goesOn, isLabel || PasswordDetector.isWordAfterPassword(value, in: originalText) { continue }
                }
            }
            result.append((match.kind, range))
        }
        for index in plain.indices where !isTaken[index] {
            if plain[index].kind == .password, !PasswordDetector.isClearAfterMarkedLabel(text[plain[index].range]) { continue }
            result.append((plain[index].kind, after[index]))
        }
        result.sort { $0.bytes.lowerBound < $1.bytes.lowerBound }
        return zip(result, KnownValueDetector.stringRanges(result.map(\.bytes), in: originalText))
            .map { DetectedMatch(kind: $0.kind, range: $1) }
    }

    /// Whether a value that runs into the closing marks has something behind
    /// them that is long enough for a password: "River#22" in "new**:River#22",
    /// but not "weak" in "strength**:weak". `bytes` is where the value stands.
    private static func goesOn(behind closing: Range<Int>, in value: Range<String.Index>, of text: String, at bytes: Range<Int>) -> Bool {
        guard closing.upperBound < bytes.upperBound else { return false }
        let start = text.utf8.index(value.lowerBound, offsetBy: max(0, closing.upperBound - bytes.lowerBound))
        return PasswordDetector.trimmed(start..<value.upperBound, in: text, alsoTrimming: [":", "：", "=", "*", "_", "`"]) != nil
    }

    /// Positions in UTF-8 bytes, for matches in text order.
    private static func bytes(of matches: [DetectedMatch], in text: String) -> [Range<Int>] {
        var offset = 0
        var index = text.startIndex
        return matches.map { match in
            offset += text.utf8.distance(from: index, to: match.range.lowerBound)
            index = match.range.lowerBound
            return offset..<offset + text.utf8.distance(from: match.range.lowerBound, to: match.range.upperBound)
        }
    }
}

// MARK: - Running all detectors

extension Scanner {
    /// Everything that `detectors` find in one text, in text order and without
    /// overlaps. Messages, AI answers and chat titles all use this.
    static func matches(of detectors: [any Detector], in text: String) -> [DetectedMatch] {
        let found = removeOverlaps(detectors.flatMap { $0.detect(in: text) }, in: text)
        guard let plain = TextWithPlainLabels(text) else { return found }
        let more = removeOverlaps(detectors.flatMap { $0.detect(in: plain.text) }, in: plain.text)
        return plain.join(found, with: more, in: text)
    }
}

// MARK: - Password rules after a marked label

extension PasswordDetector {
    /// Values that describe a password: "12-character", "8-20-character",
    /// "8-значный", "12-128", "90-day", "SHA-256", "VARCHAR(255", "98.50%",
    /// "10/12". And prices: "$15.00", "$1,200", "$10-$15", "€120/year", "15,00€".
    /// - "$123456" has no cents, so it can be a password. "$2024/summer" too:
    ///   a longer number is a price only in "$1500/year" and "$1000-$1500".
    /// - "Max$12.05" can be a password: before the "$" only "~" and the names of
    ///   money that is written with a "$" can stand ("US$15.00", "MX$150.00").
    private static let description = try! NSRegularExpression(
        pattern: #"^(?:(?:[0-9]{1,2}[-–])?[0-9]{1,3}\+?[-–+]?(?:char(?:acter)?s?|digits?|letters?|symbols?|words?|bits?|days?|hours?|min(?:ute)?s?|months?|bytes?|factor|step"#
            + #"|caracteres|d[ií]gitos|letras|значн\p{L}{2,3}|символ\p{L}{0,6}|цифр\p{L}{0,4}|букв\p{L}{0,6})"#
            + #"|[0-9]{1,2}[-–][0-9]{2,3}\+?"#
            + #"|(?:~|(?-i:(?:US|CA|AU|NZ|HK|SG)D?|MXN?|Mex|Can|CO[LP]?|CLP?|ARS?|NT|RD|TT|BZ|EC|FJ|MOP|[ABCJNRSTZ])(?=[$]))?[$€£¥₽₴₹]"#
            + #"(?:[0-9]+(?:[.,][0-9]+)+|[0-9]{1,3}(?=[-–/])|[0-9]{4,6}(?=[-–][$€£¥₽₴₹][0-9]|/(?:year|yr|month|mo|week|day|person|user)$))"#
            + #"(?:[-–](?:[$€£¥₽₴₹][0-9]{1,6}|[0-9]{1,3})(?:[.,][0-9]+)*)?\+?(?:/[a-z]{1,10})?"#
            + #"|[0-9]+(?:[.,][0-9]+)+[$€£¥₽₴₹]"#
            + #"|(?:sha|aes|md|argon|pbkdf|2fa|mfa|bcrypt|scrypt)-?[0-9]*(?:-?[a-z]{1,8}(?:-[a-z0-9]{1,8}){0,2})?"#
            + #"|(?:n?varchar2?|n?char|character|varbinary|binary|string|text)\([0-9]+(?:,[0-9]+)?\)?"#
            + #"|[0-9.,]+(?:%|/[0-9.,]+))$"#,
        options: [.caseInsensitive]
    )

    /// A password word and only spaces, at the end of a text.
    private static let wordAndSpaces = try! NSRegularExpression(pattern: words + #"[ \t]+$"#, options: [.caseInsensitive])

    /// "manager" in "Use a password manager": an ordinary word with only spaces
    /// between it and "password" is no password, with and without marks.
    static func isWordAfterPassword(_ value: Substring, in text: String) -> Bool {
        var word = value
        while let last = word.last, trailingTrim.contains(last) { word.removeLast() }
        guard isPlainWord(word) else { return false }
        let before = String(text[..<value.startIndex].suffix(40))
        return wordAndSpaces.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) != nil
    }

    /// The rule for a value after a label in bold. AI answers also explain
    /// passwords this way ("**Password:** Choose a strong one"), so it needs a
    /// digit, a symbol or mixed letters ("RiverSide"), and must not be the name
    /// of something or a description.
    ///
    /// Marks around the value itself say nothing about it. "*Required*" is an
    /// ordinary word, and "**Notes:**" is the next label of an empty form.
    static func isClearAfterMarkedLabel(_ marked: Substring) -> Bool {
        let marks: Set<Character> = ["*", "_", "`"]
        // The detector leaves out marks and a ":" at the end, so look there too:
        // "`API_KEY:`" and "`User_Name`:" are labels.
        let isEnd = { (character: Character) in marks.contains(character) || ":：".contains(character) }
        let end = marked.base[marked.endIndex...].prefix(while: isEnd).endIndex
        let tail = marked.base[marked.startIndex..<end].reversed().prefix(while: isEnd)
        if let mark = tail.firstIndex(where: marks.contains), let colon = tail.lastIndex(where: { !marks.contains($0) }) {
            // Outside the marks, only after a name ("**Username/Email**:"):
            // "`River#22`:" is a value.
            if mark < colon || marked.allSatisfy({ $0.isLetter || "_-/&".contains($0) || isEnd($0) }) { return false }
        }
        let text = String(marked)
        guard let range = trimmed(text.startIndex..<text.endIndex, in: text, alsoTrimming: marks) else { return false }
        let value = text[range]
        guard hasDigitOrSymbol(value) || (value.allSatisfy(\.isLetter) && !isPlainWord(value)) else { return false }
        if value.contains("://") || value.contains("](") || Set(value).count == 1 || isStateWord(value) { return false }
        let string = String(value)
        let whole = NSRange(location: 0, length: (string as NSString).length)
        if description.firstMatch(in: string, range: whole) != nil { return false }
        // "hashed_password", "$PASSWORD", "[YOUR_PASSWORD]": a name, no value.
        let isName = value.allSatisfy { $0.isLetter || "_-.$%{}[]:=".contains($0) }
        return !(isName && wordPattern.firstMatch(in: string, range: whole) != nil)
    }
}
