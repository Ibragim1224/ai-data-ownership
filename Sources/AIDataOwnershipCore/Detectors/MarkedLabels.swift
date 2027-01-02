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
    /// What stands right behind such a label can be the password: "River#22" in
    /// "**Password new**:River#22". The rules for a value after a label in bold
    /// decide that. When the original text already has one value with the end of
    /// the label in it ("new)**:River#22"), it is only split when nothing gets
    /// lost: "**Password (new)**:help@…/River#22" is an email address and a
    /// password, but "(new)**:sunshine,help@…" stays one value. Without brackets
    /// only the clear parts are reported, and "sunshine" is not clear.
    func join(_ original: [DetectedMatch], with plain: [DetectedMatch], in originalText: String) -> [DetectedMatch] {
        let before = Self.bytes(of: original, in: originalText)
        let after = Self.bytes(of: plain, in: text)
        var result: [(kind: FindingKind, bytes: Range<Int>)] = []
        var isTaken = [Bool](repeating: false, count: plain.count)

        var label = 0
        var first = 0   // the first plain finding that can still overlap
        var passwordEnd = 0
        for (match, range) in zip(original, before) {
            while label < labels.count, labels[label].closing.upperBound <= range.lowerBound { label += 1 }
            while first < after.count, after[first].upperBound <= range.lowerBound { first += 1 }
            let overlapping = (first..<after.count).prefix { after[$0].lowerBound < range.upperBound }
            overlapping.forEach { isTaken[$0] = true }

            // "**contraseña del token:** q7Wm2…": with the marks only "token" is
            // read as a name. A password is hidden completely, so it wins.
            if range.lowerBound < passwordEnd {
                // "token=q7Wm2…&card=4111" and the whole card "4111 1111 1111 1111":
                // the card goes on behind the password, so the password ends before it.
                if range.upperBound > passwordEnd, let password = result.popLast() {
                    result.append((.password, password.bytes.lowerBound..<range.lowerBound))
                    result.append((match.kind, range))
                    passwordEnd = range.upperBound
                }
                continue
            }
            if match.kind == .apiKey, let password = overlapping.first(where: {
                plain[$0].kind == .password && after[$0].lowerBound <= range.lowerBound && after[$0].upperBound >= range.upperBound
            }) {
                // It can also cover an email address in front of the key.
                while let last = result.last, last.bytes.upperBound > after[password].lowerBound { result.removeLast() }
                result.append((.password, after[password]))
                passwordEnd = after[password].upperBound
                continue
            }

            if match.kind == .password, label < labels.count {
                let (opening, closing) = labels[label]
                if closing.lowerBound < range.upperBound, opening.lowerBound < range.lowerBound {
                    let end = originalText.utf8.index(match.range.lowerBound, offsetBy: max(0, closing.lowerBound - range.lowerBound))
                    let value = originalText[match.range.lowerBound..<end]
                    // "new" and "again=" belong to the label, "Sun4River=" does not.
                    var word = value
                    while let last = word.last, ":：=".contains(last) { word.removeLast() }

                    // "Blue!44" in "**Password new**:passcode=Blue!44". A finding with
                    // the ":" of the label in it is the value behind the marks.
                    let allBehind = overlapping.filter {
                        after[$0].lowerBound >= closing.upperBound && !":：=".contains(text[plain[$0].range.lowerBound])
                    }
                    let clear = allBehind.filter { plain[$0].kind != .password || PasswordDetector.isValueAfterMarkedLabel(text[plain[$0].range]) }
                    let behind = Self.valueBehind(closing, around: allBehind.map { after[$0] }, in: match.range, at: range, after: word, of: originalText)
                    // "reset:**" and "manager**" are no value.
                    let isNoValue = value.last.map(":：".contains) ?? false || PasswordDetector.isWordAfterPassword(value, in: originalText)

                    /// Reports what stands behind the marks and not the label.
                    func useWhatIsBehind() -> Bool {
                        var passwords = behind?.passwords ?? [], findings = clear
                        if behind?.isComplete != true || clear.count < allBehind.count {
                            if let whole = behind?.whole, behind?.isOneValue == true || !isNoValue {
                                (passwords, findings) = ([whole], [])
                            } else if !isNoValue {
                                return false
                            }
                        }
                        result += passwords.map { (.password, $0) }
                        findings.forEach { isTaken[$0] = false }
                        return !passwords.isEmpty || !findings.isEmpty
                    }

                    if PasswordDetector.isWordOfALabel(word, in: originalText), useWhatIsBehind() { continue }
                    // It must start at the same place. "`Pass:Blue77`!" is one
                    // password, and "Blue77" would be only a part of it.
                    let replacements = overlapping.filter { plain[$0].kind == .password }
                    if let start = replacements.first, let end = replacements.last,
                       after[start].lowerBound == range.lowerBound, after[end].upperBound <= range.upperBound {
                        result += replacements.map { (plain[$0].kind, after[$0]) }
                        continue
                    }
                    if isNoValue {
                        _ = useWhatIsBehind()
                        continue
                    }
                }
            }
            result.append((match.kind, range))
        }
        for index in plain.indices where !isTaken[index] {
            if plain[index].kind == .password, !PasswordDetector.isValueAfterMarkedLabel(text[plain[index].range]) { continue }
            result.append((plain[index].kind, after[index]))
        }
        result.sort { $0.bytes.lowerBound < $1.bytes.lowerBound }
        return zip(result, KnownValueDetector.stringRanges(result.map(\.bytes), in: originalText))
            .map { DetectedMatch(kind: $0.kind, range: $1) }
    }

    /// What stands right behind the closing marks of a label, in UTF-8 bytes.
    private struct ValueBehind {
        /// All of it as one password, if it looks like one.
        var whole: Range<Int>?
        /// The passwords before, between and behind the other findings: "River#22"
        /// in "**Password new**:River#22,help@…".
        var passwords: [Range<Int>] = []
        /// Everything is in a password, in a finding, a name or a separator.
        var isComplete = true
        /// No separator before or behind a finding: "River#22help@…".
        var isOneValue = false
    }

    private static func valueBehind(
        _ closing: Range<Int>, around findings: [Range<Int>], in value: Range<String.Index>, at bytes: Range<Int>, after word: Substring, of text: String
    ) -> ValueBehind? {
        guard closing.upperBound < bytes.upperBound else { return nil }
        func index(_ byte: Int) -> String.Index {
            text.utf8.index(value.lowerBound, offsetBy: min(max(0, byte - bytes.lowerBound), bytes.count))
        }
        // More marks can stand before the ":": "**`password new`**:River#22".
        var rest = text[index(closing.upperBound)..<value.upperBound].drop { "*_`".contains($0) }
        guard let separator = rest.first, ":：=".contains(separator) else { return nil }
        rest = rest.drop { ":：=".contains($0) }

        func password(in part: Substring) -> Range<Int>? {
            guard let range = PasswordDetector.trimmed(part.startIndex..<part.endIndex, in: text), isValue(text[range], after: word) else { return nil }
            let lower = bytes.lowerBound + text.utf8.distance(from: value.lowerBound, to: range.lowerBound)
            return lower..<lower + text.utf8.distance(from: range.lowerBound, to: range.upperBound)
        }
        func isBetweenValues(_ c: Character) -> Bool { ",;|/".contains(c) || c.isWhitespace }
        func isSeparator(_ c: Character) -> Bool { ":：=*_`".contains(c) || isBetweenValues(c) }

        var behind = ValueBehind(whole: password(in: rest))
        /// The text before a finding, or behind the last one.
        func read(_ text: Substring, isFirst: Bool, isLast: Bool) {
            var part = text
            if !isLast {
                if let last = part.last, ":：=".contains(last) { part = withoutTheNextName(part.dropLast()) }
                while let last = part.last, isBetweenValues(last) { part.removeLast() }
            }
            if part.allSatisfy(isSeparator) { return }
            if !isFirst, let first = part.first, !isSeparator(first) { behind.isOneValue = true }
            if !isLast, let last = text.last, !isSeparator(last) { behind.isOneValue = true }
            if !isFirst { part = part.drop { isBetweenValues($0) || ":：=".contains($0) } }
            if let password = password(in: part) { behind.passwords.append(password) } else { behind.isComplete = false }
        }
        var position = rest.startIndex
        for (number, finding) in findings.enumerated() {
            read(text[position..<max(position, index(finding.lowerBound))], isFirst: number == 0, isLast: false)
            position = max(position, index(finding.upperBound))
        }
        read(text[position..<rest.endIndex], isFirst: findings.isEmpty, isLast: true)
        if behind.isOneValue { behind.isComplete = false }
        return behind
    }

    /// The name of the next finding: "DB_PASSWORD" in "River#22,DB_PASSWORD=…" and
    /// "email" in "River#22:email:help@…". It stands behind a separator, "**", "__" or
    /// "`", or it is the whole text. "river" in "Tiger!river:help@…" belongs to the password.
    /// Behind one "_" only a long word is a name: "482913_password=" has a password
    /// before it, but "Tiger_mail:help@…" is one.
    private static let nextName: NSRegularExpression = {
        let password = "password|passcode|passwd|pwd|contrase[nñ]a|пароль"
        let name = "(?:" + password + #"|passwords|pass|pw|clave|api[_\-]?key|(?:e-?mail|mail|login|user|phone|tel|mobile|card|ssn|account|iban|passport|token|key|secret"#
            + #"|correo|usuario|tel[eé]fono|tarjeta|cuenta|почта|логин|телефон|тел|карта|сч[её]т|паспорт)(?:[_\-.]?(?:name|number|address))?)"#
        return try! NSRegularExpression(
            pattern: #"(?:(?:[,;|/&:：=\s][*_`"']*(?:[\p{L}0-9]{1,20}[_\-.]){0,3}|(?:\*\*|__|`)[*_`]*|^(?:(?:db|wi-?fi|new|old|my|app|user|admin|root|login|web|test)[_\-.]){0,2})"#
                + name + "|_(?:" + password + #"))[*_`"']*$"#,
            options: [.caseInsensitive]
        )
    }()

    private static func withoutTheNextName(_ part: Substring) -> Substring {
        let end = String(part.suffix(80))
        guard let match = nextName.firstMatch(in: end, range: NSRange(location: 0, length: (end as NSString).length)),
              let name = Range(match.range, in: end) else { return part }
        return part.dropLast(end[name].count)
    }

    /// Second words of a label before the name of an app: "**Password manager**:LastPass".
    private static let appWords: Set<String> = ["manager", "managers", "app", "apps", "vault", "tool", "generator", "keeper", "менеджер"]
    /// Before a date: "**Password updated**:2024-03-15". Not "set" and "reset":
    /// behind "**Password reset**:" people write the new password, and it can be a birthday.
    private static let dateWords: Set<String> = [
        "updated", "changed", "expires", "expired", "expiry", "expiration", "created", "modified", "rotated", "issued",
    ]
    private static let date = try! NSRegularExpression(pattern: #"^(?:[0-9]{4}[-./][0-9]{1,2}[-./][0-9]{1,2}|[0-9]{1,2}[-./][0-9]{1,2}[-./](?:[0-9]{2}){1,2})(?:T[0-9:.]{4,12}Z?)?$"#)
    /// Before a standard or the place of a file: "**Password policy**:NIST-800-63B",
    /// "**Password file**:/etc/passwd".
    private static let ruleWords: Set<String> = ["policy", "policies", "rule", "rules", "requirement", "requirements", "standard", "standards", "guideline", "guidelines"]
    private static let standard = try! NSRegularExpression(pattern: #"^(?:NIST|ISO|IEC|SP|PCI|DSS|OWASP|ASVS|CIS|BSI|FIPS|SOC|HIPAA)(?=[^\-/]*[\-/])[\-/.,0-9][A-Zv0-9\-/.,]*$"#)
    private static let fileWords: Set<String> = ["file", "files", "path", "folder", "location"]
    private static let file = try! NSRegularExpression(pattern: #"^(?:/[^/]+/|~/|\.{1,2}/|[A-Za-z]:[\\/])"#)

    /// Is `value` behind a label a password? `word` is the last word of the label.
    private static func isValue(_ value: Substring, after word: Substring) -> Bool {
        // Marks say nothing about the value: "**LastPass**" is a name too.
        let plain = value.trimmingCharacters(in: CharacterSet(charactersIn: "*_`"))
        guard PasswordDetector.isValueAfterMarkedLabel(value), !["1password", "1password.com"].contains(plain.lowercased()) else { return false }
        let label = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
        // Names of apps have only letters ("LastPass", "KeePassXC", "Bitwarden.com,LastPass").
        if appWords.contains(label) { return !plain.allSatisfy { $0.isLetter || ".,/".contains($0) } }
        // Not with brackets: "(updated)**:2024-03-15" would be found as one longer value.
        for (words, pattern) in [(dateWords, date), (ruleWords, standard), (fileWords, file)] where words.contains(word.lowercased()) {
            return pattern.firstMatch(in: plain, range: NSRange(location: 0, length: (plain as NSString).length)) == nil
        }
        return true
    }

    /// "**Password:** _Kot91@…_" is a password, as without the bold marks. So an
    /// address in one of the added forms (see `EmailDetector.isAddedForm`) is
    /// left out where the plain labels show something red.
    func withoutAddedEmails(_ original: [DetectedMatch], under plain: [DetectedMatch], in originalText: String) -> [DetectedMatch] {
        let red = plain.filter {
            $0.kind.severity == .danger && ($0.kind != .password || PasswordDetector.isValueAfterMarkedLabel(text[$0.range]))
        }
        guard !red.isEmpty, original.contains(where: { $0.kind == .email }) else { return original }
        let redBytes = Self.bytes(of: red, in: text)
        let textBytes = Array(originalText.utf8)
        var next = 0   // both lists are in text order
        return zip(original, Self.bytes(of: original, in: originalText)).filter { match, range in
            while next < redBytes.count, redBytes[next].upperBound <= range.lowerBound { next += 1 }
            return match.kind != .email || next == redBytes.count || redBytes[next].lowerBound >= range.upperBound
                || !EmailDetector.isAddedForm(range, in: textBytes)
        }.map(\.0)
    }

    /// Positions in UTF-8 bytes, for matches in text order.
    static func bytes(of matches: [DetectedMatch], in text: String) -> [Range<Int>] {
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
        return plain.join(plain.withoutAddedEmails(found, under: more, in: text), with: more, in: text)
    }
}

// MARK: - Password rules after a marked label

extension PasswordDetector {
    private static let dollarNames = "(?:US|CA|AU|NZ|HK|SG)D?|MXN?|COL?|CLP?|ARS?|NT|RD|TT|BZ|EC|FJ|MOP|[ABCJNRSZ]"

    /// Values that describe a password: "12-character", "8-20-character",
    /// "8-значный", "12-128", "90-day", "SHA-256", "VARCHAR(255", "98.50%",
    /// "10/12". And prices: "$15.00", "$1,200", "$10-$15", "€120/year", "15,00€".
    /// "$123456" has no cents, so it can be a password, and "Max$12.05" too:
    /// before the "$" only "~" and the names of money that is written with a
    /// "$" can stand ("US$15.00", "S$15.00", "MX$150.00", "R$15.00").
    private static let description = try! NSRegularExpression(
        pattern: #"^(?:(?:[0-9]{1,2}[-–])?[0-9]{1,3}\+?[-–+]?(?:char(?:acter)?s?|digits?|letters?|symbols?|words?|bits?|days?|hours?|min(?:ute)?s?|months?|bytes?|factor|step"#
            + #"|caracteres|d[ií]gitos|letras|значн\p{L}{2,3}|символ\p{L}{0,6}|цифр\p{L}{0,4}|букв\p{L}{0,6})"#
            + #"|[0-9]{1,2}[-–][0-9]{2,3}\+?"#
            + #"|(?:~|(?-i:\#(dollarNames))(?=[$]))?[$€£¥₽₴₹](?:[0-9]+(?:[.,][0-9]+)+|[0-9]{1,3}(?=[-–/]))(?:[-–][$€£¥₽₴₹]?[0-9]{1,3}(?:[.,][0-9]+)*)?\+?(?:/[a-z]{1,10})?"#
            + #"|[0-9]+(?:[.,][0-9]+)+[$€£¥₽₴₹]"#
            + #"|(?:sha|aes|md|argon|pbkdf|2fa|mfa|bcrypt|scrypt)-?[0-9]*(?:-?[a-z]{1,8}(?:-[a-z0-9]{1,8}){0,2})?"#
            + #"|(?:n?varchar2?|n?char|character|varbinary|binary|string|text)\([0-9]+(?:,[0-9]+)?\)?"#
            + #"|[0-9.,]+(?:%|/[0-9.,]+))$"#,
        options: [.caseInsensitive]
    )

    /// More prices: "$1500/year", "$1000-$1500", "COP$45.000", "Mex$150.00".
    /// They look more like a password ("$2024/summer", "$2024-2025"), so this is
    /// only for a value after a label in bold, not for the parts of a password
    /// that was already found.
    private static let longPrice = try! NSRegularExpression(
        pattern: #"^(?:~|(?-i:\#(dollarNames)|COP|Mex|Can|T)(?=[$]))?[$€£¥₽₴₹](?:[0-9]+(?:[.,][0-9]+)+|[0-9]{1,6}(?=/(?:year|yr|month|mo|week|day|person|user)$|[-–][$€£¥₽₴₹]))"#
            + #"(?:[-–][$€£¥₽₴₹][0-9]{1,6}(?:[.,][0-9]+)*)?\+?(?:/[a-z]{1,10})?$"#,
        options: [.caseInsensitive]
    )

    /// The rule for a value after a label in bold: a clear password, no price.
    static func isValueAfterMarkedLabel(_ value: Substring) -> Bool {
        let string = value.trimmingCharacters(in: CharacterSet(charactersIn: "*_`"))
        return isClearAfterMarkedLabel(value)
            && longPrice.firstMatch(in: string, range: NSRange(location: 0, length: (string as NSString).length)) == nil
    }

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

    /// The same in all languages, for a label with a value behind it: "новый" in
    /// "**Пароль новый**:River#22". It can stand in brackets: "**Password (new)**:River#22".
    static func isWordOfALabel(_ value: Substring, in text: String) -> Bool {
        if isWordAfterPassword(value, in: text) { return true }
        var value = value
        var before = text[..<value.startIndex].suffix(40)
        if let last = value.last, ")]".contains(last) {
            value.removeLast()
            // The detector leaves out a "(" before a value, but not a "[".
            if value.first == "[" { value.removeFirst() } else if before.last == "(" { before.removeLast() }
        }
        guard isPlainWord(value) else { return false }
        guard let end = before.lastIndex(where: { !" \t".contains($0) }), before.index(after: end) < before.endIndex else { return false }
        let label = String(before[...end])
        let whole = NSRange(location: 0, length: (label as NSString).length)
        return wordPattern.matches(in: label, range: whole).last?.range.upperBound == whole.length
    }

    /// Whether a value is clearly a password. AI answers also explain
    /// passwords in bold ("**Password:** Choose a strong one"), so it needs a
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
