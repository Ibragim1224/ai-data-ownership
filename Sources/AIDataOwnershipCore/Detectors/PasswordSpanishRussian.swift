import Foundation

// Passwords written with Spanish or Russian words (#72), for example
// "la contraseña es Gato#Falso91" or "пароль: Kot!Fake91".
//
// How it works: a regular expression finds the password word. A small reader
// then goes through the text after it, from left to right:
//
//     contraseña   de Netflix   :           Palomitas!77
//     word         purpose      connector   value
//
// Swift compares text by meaning, so "ñ", "ó" and "й" are equal whether they
// are stored as one character or two. Only the regular expression has to list
// both ways.
extension PasswordDetector {

    // MARK: Words

    /// Finds the password words. Group 1 is set for the English words, which
    /// only count here together with "es" or "это".
    ///
    /// - "код-пароль" needs no entry: "пароль" is found after the "-".
    /// - "clave" alone has too many meanings. It counts only in the fixed
    ///   phrases, or when "de/del (la) wifi" comes next.
    private static let wordPattern: NSRegularExpression = {
        let space = #"[ \t\u00A0]++"#
        let n = #"(?:\u00F1|n\u0303?)"#          // ñ or n
        let o = #"(?:\u00F3|o\u0301?)"#          // ó or o
        let end = #"(?![\p{L}\p{M}\p{N}_])"#     // the word must end here
        let alternatives = [
            words,
            "contrase\(n)as?",
            "clave\(space)(?:de\(space)acceso|secreta)",
            "clave(?=\(space)(?:del?|de\(space)la)\(space)wi-?fi\(end))",
            "c\(o)digo\(space)de\(space)(?:acceso|desbloqueo)",
            #"парол(?:ями|ям|ях|ем|е(?:\u0439|\u0438\u0306)|е|ь|я|ю|и)"#,
            "код(?:ами|ам|ах|ом|ов|а|у|е|ы)?\(space)доступа",
            "пин-?код",
            "пасс?ворд",
        ]
        return try! NSRegularExpression(
            pattern: #"(?<![\p{L}\p{M}])(?:"# + alternatives.joined(separator: "|") + ")" + end,
            options: [.caseInsensitive]
        )
    }()

    private static let connectorWords: Set<String> =
        ["es", "son", "era", "será", "это", "такой", "будет", "вот", "is"]
    /// The connectors that also work after an English password word.
    private static let connectorsForEnglish: Set<String> = ["es", "это"]

    private static let wifiWords: Set<String> = ["wifi", "wi-fi", "вайфай"]
    private static let prepositions: Set<String> = ["de", "del", "para", "от", "для", "к", "на"]
    private static let articles: Set<String> = ["el", "la"]
    /// The word after one of these is the name of the network ("red Casa_5G").
    private static let networkWords: Set<String> = ["router", "red", "роутера", "сети"]

    // MARK: Finding values

    /// The values written after a Spanish or Russian password word, or after
    /// an English one with "es" or "это".
    ///
    /// Speed: each password word reads only a few words after it, but the
    /// spaces between those can be long. Several password words may read the
    /// same spaces ("contraseña de contraseña de   …"), but never more than the
    /// few that stand shortly before them, so the time grows linearly.
    static func spanishAndRussianValues(in text: String) -> [Range<String.Index>] {
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        let others = OtherFindings(text: text)
        return wordPattern.matches(in: text, range: fullRange).compactMap { match in
            guard let word = Range(match.range, in: text) else { return nil }
            let isEnglish = match.range(at: 1).location != NSNotFound
            var reader = TextReader(text: text, position: word.upperBound)
            reader.others = others
            reader.skipClosingQuote()                     // a key like "contraseña": …
            let hasPurpose = skipPurpose(&reader)
            guard let connector = readConnector(&reader) else { return nil }
            if isEnglish && connector.words.isDisjoint(with: connectorsForEnglish) { return nil }
            return value(at: reader, after: connector, hasPurpose: hasPurpose)
        }
    }

    // MARK: Purpose ("de Netflix", "от wifi")

    /// Skips what the password is for. These words are never the value.
    /// Returns true if there was something to skip.
    private static func skipPurpose(_ reader: inout TextReader) -> Bool {
        var found = false
        // Up to three phrases: "de mi cuenta | de Gmail | para la tele".
        for _ in 0..<3 {
            var ahead = reader
            guard ahead.skipSpaces(), let word = ahead.readWord() else { break }
            if networkWords.contains(word) {
                skipNetworkName(&ahead)
            } else if prepositions.contains(word) {
                skipThing(&ahead)
            } else if !wifiWords.contains(word) || !ahead.isAtWordEnd {
                break                                     // also "Wifi#2030!", a password
            }
            reader = ahead
            found = true
        }
        if found { reader.skipClosingQuote() }            // "contraseña wifi": …
        return found
    }

    /// Skips up to three words after a preposition. The first word is always
    /// skipped. The next ones are not when they already look like the
    /// password ("de Netflix Palomitas!77").
    private static func skipThing(_ reader: inout TextReader) {
        var ahead = reader
        if ahead.skipSpaces(), let word = ahead.readWord(), articles.contains(word) { reader = ahead }

        for count in 0..<3 {
            var ahead = reader
            guard ahead.skipSpaces(), let word = ahead.readName() else { return }
            if count > 0 {
                if connectorWords.contains(word) || prepositions.contains(word) { return }
                if value(at: reader, after: Connector(), hasPurpose: true) != nil { return }
            }
            reader = ahead
            if networkWords.contains(word) { skipNetworkName(&reader) }
        }
    }

    /// Skips the network name after "red" or "сети", also in "red wifi Casa_5G".
    private static func skipNetworkName(_ reader: inout TextReader) {
        for _ in 0..<2 {
            var ahead = reader
            guard ahead.skipSpaces(), let word = ahead.readName(),
                  !connectorWords.contains(word), !prepositions.contains(word) else { return }
            reader = ahead
            if !wifiWords.contains(word) { return }
        }
    }

    // MARK: Connector (":", "es", "— это")

    /// What stands between the word and the value. Empty means only spaces.
    private struct Connector {
        var words: Set<String> = []
        var lastSymbol: Character?
        var isOnlySpaces: Bool { words.isEmpty && lastSymbol == nil }
    }

    /// Reads up to four connector parts, for example "— это:" or "es". Returns
    /// nil for "==" and ":=", which are code.
    private static func readConnector(_ reader: inout TextReader) -> Connector? {
        var connector = Connector()
        var afterSymbol = false
        for _ in 0..<4 {
            var ahead = reader
            let afterSpace = ahead.skipSpaces()
            if !afterSymbol, let symbol = ahead.readConnectorSymbol(afterSpace: afterSpace) {
                if symbol == ":" || symbol == "=", ahead.next == "=" { return nil }
                connector.lastSymbol = symbol
                afterSymbol = true
            } else if afterSpace || afterSymbol, let word = ahead.readWord(), connectorWords.contains(word) {
                connector.words.insert(word)
                connector.lastSymbol = nil
                afterSymbol = false
            } else {
                break
            }
            reader = ahead
        }
        return connector
    }

    // MARK: Value

    /// Quotes that may hold a value with spaces, and how each one closes.
    private static let closingQuotes: [Character: Character] = ["\"": "\"", "'": "'", "«": "»", "“": "”"]
    /// Trimmed from both ends, in addition to what the English forms trim.
    private static let extraTrim: Set<Character> = ["«", "»", "“", "”", "¿", "¡"]

    /// Reads the value at the reader's position and checks it.
    private static func value(
        at start: TextReader, after connector: Connector, hasPurpose: Bool
    ) -> Range<String.Index>? {
        var reader = start
        let afterSpace = reader.skipSpaces()
        guard afterSpace || !connector.isOnlySpaces else { return nil }

        let raw: Range<String.Index>
        var isQuoted = false
        if connector.lastSymbol == ":" || connector.lastSymbol == "：", reader.skipLineBreak() {
            // The value is on the next line, and must be the only thing there.
            reader.skipSpaces()
            guard let token = reader.readToken() else { return nil }
            reader.skipSpaces()
            guard reader.isAtLineEnd else { return nil }
            raw = token
        } else if let first = reader.next, let close = closingQuotes[first], let quoted = reader.range(upTo: close) {
            raw = quoted
            isQuoted = true
        } else {
            // "<nueva contraseña>" is a placeholder, even with a space in it.
            if reader.next == "<", reader.range(upTo: ">") != nil { return nil }
            if reader.next == "{", reader.range(upTo: "}") != nil { return nil }
            guard let token = reader.readToken() else { return nil }
            raw = token
        }

        guard let range = trimmed(raw, in: reader.text, alsoTrimming: extraTrim) else { return nil }
        let value = reader.text[range]
        if value.contains("://") { return nil }                              // a link
        if !value.contains(where: \.isNumber), Set(value).count == 1 { return nil }   // "________"
        // Accents are removed first, so "obtener_contraseña()" is seen as code too.
        if !isQuoted, looksLikeCode(Substring(value.folding(options: .diacriticInsensitive, locale: nil))) { return nil }
        if isContactOrIBAN(value, others: reader.others) { return nil }      // another detector's job
        if startsWithKey(value, in: reader.text) { return nil }              // "DB_PASSWORD = …"

        // Bold and italic marks are not symbols of the password: "es
        // **incorrecta**". The marked text can go on after the value ("*mínimo
        // 8 letras*"): only the part inside the value counts.
        var content = value
        if let marked = TextReader(text: reader.text, position: range.lowerBound).markedText() {
            content = marked.prefix(upTo: min(marked.endIndex, range.upperBound))
        }
        if placeholders.contains(withoutEnding(content).lowercased()) { return nil }
        // "la contraseña es SHA256"
        if !connector.words.isEmpty, isStateWord(withoutEnding(content)) { return nil }
        guard hasPasswordPart(content) else { return nil }
        if connector.isOnlySpaces, !isClearWithoutConnector(content, hasPurpose: hasPurpose) { return nil }
        return range
    }

    /// "tu_contraseña", "ваш_пароль": the same idea as "your_password" in
    /// `isPlaceholder`, which has only English words.
    private static let placeholders: Set<String> = Set(["tu", "su", "ваш", "твой"].flatMap { owner in
        ["contraseña", "contrasena", "clave", "пароль", "password"].map { "\(owner)_\($0)" }
    })

    /// True when the whole value is an email address, a phone number or an
    /// IBAN, as in "Recuperar contraseña: ayuda@…". It may also be a link:
    /// "mailto:ayuda@…", "tel:+44…" or "[ayuda@…](mailto:ayuda@…)".
    private static func isContactOrIBAN(_ value: Substring, others: OtherFindings?) -> Bool {
        var target = withoutEnding(value, characters: ["!", "?", "…", "*"]).drop { $0 == "*" }
        if target.first == "[", let middle = target.range(of: "](") {
            // The text of the link must not be a password: "[Kot!Fake91](mailto:…)".
            let linkText = target[..<middle.lowerBound].dropFirst()
            guard !hasDigitOrSymbol(linkText) || isContactOrIBAN(linkText, others: others) else { return false }
            target = target[middle.upperBound...]
        }
        let scheme = ["mailto:", "tel:"].first { target.lowercased().hasPrefix($0) }
        if let scheme { target = target.dropFirst(scheme.count).prefix { $0 != "?" } }   // without "?subject=…"

        if scheme == "tel:", !target.isEmpty, target.allSatisfy({ "0123456789+-.()".contains($0) }) { return true }
        return isEmailAddress(target) || isRussianPhoneNumber(target) || others?.cover(target) == true
    }

    /// True for every valid address, also for "support@fake.invalid", which
    /// EmailDetector ignores on purpose. "Kot@Fake91" is not an address: its
    /// domain has no dot.
    private static func isEmailAddress(_ value: Substring) -> Bool {
        let bytes = Array(value.utf8)
        guard let at = bytes.firstIndex(of: EmailDetector.atSign) else { return false }
        let local = bytes[..<at]
        let domain = bytes[(at + 1)...]
        return local.count <= EmailDetector.maxLocalLength
            && local.allSatisfy(EmailDetector.isLocalByte) && EmailDetector.isValidLocal(local)
            && domain.allSatisfy(EmailDetector.isDomainByte) && EmailDetector.validDomain(domain) != nil
    }

    /// "8-495-123-45-67" or "8(495)123 45 67": the Russian form with 8 instead
    /// of +7. PhoneNumberDetector does not know it, so it gives no finding at
    /// all. Without separators ("84951234567") it can be a password.
    private static let russianPhonePattern: NSRegularExpression = {
        let gap = #"[ \u00A0.–-]"#
        let area = "[3-9][0-9]{2}"
        return try! NSRegularExpression(
            pattern: "^8(?:\(gap)?\\(\(area)\\)\(gap)?|\(gap)\(area)\(gap))"
                + "[0-9]{3}\(gap)?[0-9]{2}\(gap)?[0-9]{2}(?![0-9])")
    }()

    /// True when the value is such a number, or the start of one with spaces.
    private static func isRussianPhoneNumber(_ value: Substring) -> Bool {
        guard value.first == "8" else { return false }
        // 24 characters: a little more than the longest form.
        let window = String(value.base[value.startIndex...].prefix(24))
        let range = NSRange(location: 0, length: (window as NSString).length)
        guard let match = russianPhonePattern.firstMatch(in: window, range: range) else { return false }
        return match.range.length >= value.utf16.count
    }

    /// What may stand before a key: `{"password": …`, `$DB_PASSWORD = …`.
    private static let keyOpeners: Set<Character> = ["{", "[", "(", "\"", "'", "`", "$"]

    /// True when the value starts with the name of another value: a name that
    /// ends with a password word, then ":" or "=". In "contraseña: DB_PASSWORD
    /// = River#22" only "River#22" is a password, and it is found by itself.
    private static func startsWithKey(_ value: Substring, in text: String) -> Bool {
        let name = value.drop { keyOpeners.contains($0) }
            .prefix { $0.isLetter || $0.isNumber || "_-.".contains($0) }
        var reader = TextReader(text: text, position: name.endIndex)
        reader.skipClosingQuote()
        reader.skipSpaces()
        guard let sign = reader.next, ":：=".contains(sign) else { return false }

        let string = String(name)
        let length = (string as NSString).length
        let lastWord = wordPattern.matches(in: string, range: NSRange(location: 0, length: length)).last
        return lastWord.map { $0.range.location + $0.range.length == length } ?? false
    }

    /// True when at least one word of the value has a digit or a symbol and is
    /// not a date or a time. "pendiente!" and "15.01.2030" have no such word.
    private static func hasPasswordPart(_ value: Substring) -> Bool {
        value.split(whereSeparator: \.isWhitespace).contains { part in
            let core = withoutEnding(part)
            return hasDigitOrSymbol(core) && !isDateOrTime(core)
        }
    }

    /// Symbols that are common in names: "wifi_5G", "ana_91@fake.com".
    private static let nameSymbols: Set<Character> = ["_", ".", "@", "/"]

    /// The rule for a value after only spaces: only digits, or a digit and a
    /// symbol. An ending "?" or "…" is not the symbol ("contraseñas 1Password?").
    /// After a purpose, or when it starts with "wifi", the word may still be a
    /// name ("contraseña wifi_5G"), so `nameSymbols` don't count.
    private static func isClearWithoutConnector(_ value: Substring, hasPurpose: Bool) -> Bool {
        let core = withoutEnding(value, characters: ["?", "…"])
        if core.allSatisfy(\.isNumber) { return true }
        let lower = core.lowercased()
        let mayBeName = hasPurpose || wifiWords.contains { lower.hasPrefix($0) }
        return core.contains(where: \.isNumber)
            && core.contains { isSecretSymbol($0) && !(mayBeName && nameSymbols.contains($0)) }
    }

    /// The text without quotes and sentence punctuation at its end.
    private static func withoutEnding(
        _ text: Substring, characters: Set<Character> = ["!", "?", "…"]
    ) -> Substring {
        var text = text
        while let last = text.last, characters.contains(last) || trailingTrim.contains(last) || extraTrim.contains(last) {
            text.removeLast()
        }
        return text
    }

    /// "15.01.2030", "2030-01-15", "10:30", "10:30pm", "10:00-18:00".
    private static let dateOrTimePattern: NSRegularExpression = {
        let day = "(?:0?[1-9]|[12][0-9]|3[01])"      // also used for the month
        let date = "(?:\(day)[./-]\(day)[./-](?:[0-9]{4}|[0-9]{2})г?|[0-9]{4}[./-]\(day)[./-]\(day))"
        let time = "(?:[01]?[0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9])?(?:am|pm|hs?|ч)?"
        return try! NSRegularExpression(
            pattern: "^(?:\(date)(?:T\(time)Z?)?|\(time)(?:[-–]\(time))?)$", options: [.caseInsensitive])
    }()

    private static func isDateOrTime(_ value: Substring) -> Bool {
        guard value.count <= 40 else { return false }
        let string = String(value)
        return dateOrTimePattern.firstMatch(
            in: string, range: NSRange(location: 0, length: (string as NSString).length)) != nil
    }
}

// MARK: - Other detectors

/// The phone numbers and IBANs in the whole message, found by their own
/// detectors. A value that one of them reports keeps that type. The detectors
/// must see the whole message: "WhatsApp" before a number can make it a phone.
/// They run once per message, and only when there is a value to check.
/// (Email addresses are checked by their form, see `isEmailAddress`.)
private final class OtherFindings {
    private let text: String
    init(text: String) { self.text = text }

    /// One list per detector. Each is in text order, without overlaps.
    private lazy var lists: [[Range<String.Index>]] = {
        let detectors: [any Detector] = [PhoneNumberDetector(), IBANDetector()]
        return detectors.map { $0.detect(in: text).map(\.range) }
    }()

    /// True when one finding covers all of `part`. It may be longer: "+442079"
    /// can be the start of "+442079 460958".
    func cover(_ part: Substring) -> Bool {
        lists.contains { ranges in
            // Binary search for the first finding that ends at or after the end of `part`.
            var low = 0, high = ranges.count
            while low < high {
                let middle = (low + high) / 2
                if ranges[middle].upperBound < part.endIndex { low = middle + 1 } else { high = middle }
            }
            return low < ranges.count && ranges[low].lowerBound <= part.startIndex
        }
    }
}

// MARK: - Reader

/// Reads a text from left to right. Reading a word, a name or a value is
/// limited in length; skipping spaces is not. A copy can be used to look ahead
/// without moving the original.
private struct TextReader {
    let text: String
    var position: String.Index
    /// Set by `spanishAndRussianValues`; the short-lived readers don't need it.
    var others: OtherFindings?

    /// Longest value or name. Longer runs without a space are not passwords.
    static let maxLength = 200

    var next: Character? { position < text.endIndex ? text[position] : nil }
    var isAtLineEnd: Bool { next?.isNewline ?? true }

    /// True before a space, a closing quote, a connector or the end of the text.
    var isAtWordEnd: Bool {
        guard let c = next else { return true }
        var ahead = self
        return c.isWhitespace || "\"'»”".contains(c) || ahead.readConnectorSymbol(afterSpace: false) != nil
    }

    private func character(after index: String.Index) -> Character? {
        let following = text.index(after: index)
        return following < text.endIndex ? text[following] : nil
    }

    private mutating func advance() { position = text.index(after: position) }

    /// Skips spaces on this line. Returns true if there was at least one.
    @discardableResult
    mutating func skipSpaces() -> Bool {
        let start = position
        while let c = next, c.isWhitespace, !c.isNewline { advance() }
        return position > start
    }

    mutating func skipLineBreak() -> Bool {
        guard next?.isNewline == true else { return false }
        advance()                                          // "\r\n" is one Character
        return true
    }

    mutating func skipClosingQuote() {
        if let c = next, "\"'»”".contains(c) { advance() }
    }

    /// Reads a plain word in lowercase: letters, digits, "_", and "-" inside it.
    mutating func readWord() -> String? {
        let start = position
        var length = 0
        while let c = next, length < 40 {
            let isInnerDash = c == "-" && position > start
                && (character(after: position).map { $0.isLetter || $0.isNumber } ?? false)
            guard c.isLetter || c.isNumber || c == "_" || isInnerDash else { break }
            advance()
            length += 1
        }
        return position > start ? text[start..<position].lowercased() : nil
    }

    /// Reads everything up to the next space, or nil if that is nothing or
    /// longer than `maxLength`.
    mutating func readToken() -> Range<String.Index>? {
        let start = position
        var length = 0
        while let c = next, !c.isWhitespace {
            guard length < Self.maxLength else { return nil }
            advance()
            length += 1
        }
        return position > start ? start..<position : nil
    }

    /// Reads a name like "Netflix", "Casa_5G" or a link, in lowercase. It stops
    /// before a connector ("Netflix:") and before ending punctuation, so a
    /// name at the end of a sentence has no space after it and nothing
    /// more is read.
    mutating func readName() -> String? {
        let start = position
        guard let token = readToken() else { return nil }
        var name = text[token]
        if !name.contains("://") {
            if let cut = name.firstIndex(where: { ":：=–—".contains($0) }) { name = name[..<cut] }
            if let arrow = name.range(of: "->") { name = name[..<arrow.lowerBound] }
        }
        while let last = name.last, ".,;:?!…".contains(last) { name.removeLast() }
        guard let first = name.first, first != "-" else { position = start; return nil }
        position = name.endIndex
        return name.lowercased()
    }

    /// Reads one of ": ： = – — ->", or "-" with a space on at least one side
    /// (a dash joined to both words is not a connector).
    mutating func readConnectorSymbol(afterSpace: Bool) -> Character? {
        guard let symbol = next else { return nil }
        if ":：=–—".contains(symbol) { advance(); return symbol }
        guard symbol == "-" else { return nil }
        let following = character(after: position)
        if following == ">" { advance(); advance(); return symbol }
        let isSeparate = (following?.isWhitespace ?? true) || (afterSpace && following != "-")
        guard isSeparate else { return nil }
        advance()
        return symbol
    }

    /// The text inside bold or italic marks that open here ("**muy débil**",
    /// "*…*", "__…__" or "***…***"), or nil. The closing marks must end the
    /// word, so "**Gato**Falso" is not marked text.
    func markedText() -> Substring? {
        guard let mark = next, mark == "*" || mark == "_" else { return nil }
        let line = text[position...].prefix(Self.maxLength).prefix { !$0.isNewline }
        let marks = line.prefix { $0 == mark }
        guard marks.count <= 3 else { return nil }
        let rest = line[marks.endIndex...]
        guard let close = rest.range(of: marks) else { return nil }
        let after = rest[close.upperBound...].prefix { !$0.isWhitespace }
        guard after.allSatisfy({ ".,;:!?…)\"'»”".contains($0) }) else { return nil }
        return rest[..<close.lowerBound]
    }

    /// The range from the opening character here to `close`, both included,
    /// if it is on this line and not too far away.
    func range(upTo close: Character) -> Range<String.Index>? {
        guard next != nil else { return nil }
        var index = text.index(after: position)
        var length = 0
        while index < text.endIndex, length <= Self.maxLength, !text[index].isNewline {
            if text[index] == close { return length > 0 ? position..<text.index(after: index) : nil }
            index = text.index(after: index)
            length += 1
        }
        return nil
    }
}
