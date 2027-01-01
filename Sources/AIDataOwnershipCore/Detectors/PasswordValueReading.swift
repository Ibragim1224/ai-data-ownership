import Foundation

// Reads the value after "password:" and similar (#78). A regular expression in
// `PasswordDetector` finds the word and the separator; the code here decides
// where the value ends and whether it is really the name of another value.
extension PasswordDetector {

    /// The text of a value before quotes and punctuation are trimmed.
    struct RawValue {
        var range: Range<String.Index>
        var isQuoted: Bool
    }

    /// Longest text that is read inside quotes. A missing closing quote can't
    /// make each password word read to the end of a very long line.
    private static let maxQuotedLength = 200

    // MARK: Where the value ends

    /// Reads the value that starts at `start`: the text in quotes, or else
    /// everything up to the next space.
    static func rawValue(at start: String.Index, in text: String) -> RawValue {
        quotedValue(at: start, in: text) ?? word(at: start, in: text.unicodeScalars)
    }

    /// The text in quotes, or `nil` when `start` is no quote or the quote is
    /// never closed. It reads only a short piece of the text. `word` can read up
    /// to the end, so a caller that looks at the same text many times uses this.
    static func quotedValue(at start: String.Index, in text: String) -> RawValue? {
        let scalars = text.unicodeScalars
        guard scalars[start] == "\"" || scalars[start] == "'" else { return nil }

        // First read `\"` as a part of the value. If that ends at a quote that
        // opens the next value, the "\" was the last character of this one:
        // `password: "Fake\", user: "amy"`.
        var close = closingQuote(from: start, in: scalars, skippingEscapes: true)
        if close == nil || opensNextValue(close!, after: start, in: text) {
            close = closingQuote(from: start, in: scalars, skippingEscapes: false)
        }
        guard let close else { return nil }

        if opensNextValue(close, after: start, in: text) {
            return RawValue(range: start..<endOfUnclosedValue(from: start, to: close, in: text), isQuoted: true)
        }
        return RawValue(range: start..<endWithGluedText(from: start, close: close, in: text), isQuoted: true)
    }

    /// Everything up to the next space.
    private static func word(at start: String.Index, in scalars: String.UnicodeScalarView) -> RawValue {
        var end = start
        while end < scalars.endIndex, !scalars[end].properties.isWhitespace { end = scalars.index(after: end) }
        return RawValue(range: start..<end, isQuoted: false)
    }

    /// The closing quote on the same line, or nil. Empty quotes don't count.
    private static func closingQuote(
        from start: String.Index, in scalars: String.UnicodeScalarView, skippingEscapes: Bool
    ) -> String.Index? {
        let quote = scalars[start]
        var index = scalars.index(after: start)
        var length = 0
        while index < scalars.endIndex, length <= maxQuotedLength {
            if scalars[index] == quote { return length > 0 ? index : nil }
            if skippingEscapes, scalars[index] == "\\" {
                index = scalars.index(after: index)
                guard index < scalars.endIndex else { return nil }
            }
            if scalars[index] == "\n" || scalars[index] == "\r" { return nil }
            index = scalars.index(after: index)
            length += 1
        }
        return nil
    }

    /// The name of the next value: `user:`, `"user" =`.
    private static let nextName = #"["']?[\p{L}_][\p{L}\p{M}\p{N}_\-]{0,40}["']?[ \t]*[:=]"#
    private static let nextNameAfterComma = try! NSRegularExpression(pattern: #"[,;][ \t]*"# + nextName)
    private static let nextNameAtEnd = try! NSRegularExpression(pattern: #"[\s,;]"# + nextName + #"[ \t]*$"#)

    /// True when the quote at `close` starts another value instead of ending
    /// this one, because this one was never closed:
    /// `password: "FakePass1, user: "amy"`.
    private static func opensNextValue(_ close: String.Index, after start: String.Index, in text: String) -> Bool {
        let scalars = text.unicodeScalars
        let next = scalars.index(after: close)
        guard next < scalars.endIndex, !scalars[next].properties.isWhitespace else { return false }
        // A space before the quote and a word right after it: an opening quote.
        if scalars[scalars.index(before: close)].properties.isWhitespace, isWordCharacter(scalars[next]) { return true }
        guard !",;.)}]".unicodeScalars.contains(scalars[next]) else { return false }
        return firstMatch(of: nextNameAtEnd, in: text[start..<close]) != nil
    }

    /// Where a value without a closing quote ends: before the next name if
    /// there is one, and without the spaces at its end.
    private static func endOfUnclosedValue(
        from start: String.Index, to close: String.Index, in text: String
    ) -> String.Index {
        let content = text[start..<close]
        let name = firstMatch(of: nextNameAfterComma, in: content) ?? firstMatch(of: nextNameAtEnd, in: content)
        var end = name?.lowerBound ?? close
        while end > start {
            let last = text.unicodeScalars.index(before: end)
            guard text.unicodeScalars[last].properties.isWhitespace else { break }
            end = last
        }
        return end
    }

    /// Text glued to the closing quote is a part of the password only when the
    /// quoted part is too short to be one (`"Ab1!"xyz789`). It is not when:
    /// - it has another quote or "=" (the next value: `"Ab1!"id="x"`),
    /// - it has another password word (`"abc"passcode: Str0ng99`, also a Spanish
    ///   or Russian one),
    /// - the "quote" is an apostrophe inside a word (`'doesn't work'`).
    /// It ends before the name of a next value: `"Ab1!"xyz789,user:amy`.
    private static func endWithGluedText(
        from start: String.Index, close: String.Index, in text: String
    ) -> String.Index {
        let scalars = text.unicodeScalars
        let afterQuote = scalars.index(after: close)
        guard scalars.distance(from: start, to: close) - 1 < minimumLength,
              afterQuote < scalars.endIndex, isWordCharacter(scalars[afterQuote]) else { return afterQuote }
        var end = afterQuote
        var length = 0
        while end < scalars.endIndex, !scalars[end].properties.isWhitespace {
            guard length < maxQuotedLength, !"\"'=<>".unicodeScalars.contains(scalars[end]) else { return afterQuote }
            end = scalars.index(after: end)
            length += 1
        }
        if let next = firstMatch(of: nextNameAfterComma, in: text[afterQuote..<end]) { end = next.lowerBound }

        let glued = text[afterQuote..<end]
        let isApostrophe = scalars[close] == "'"
            && scalars[scalars.index(before: close)].properties.isAlphabetic
            && !glued.unicodeScalars.contains { $0.properties.numericType != nil }
        if isApostrophe || firstMatch(of: wordPattern, in: glued) != nil { return afterQuote }
        return end
    }

    private static func isWordCharacter(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }

    private static func firstMatch(of pattern: NSRegularExpression, in part: Substring) -> Range<String.Index>? {
        let string = String(part)
        let whole = NSRange(location: 0, length: (string as NSString).length)
        guard let match = pattern.firstMatch(in: string, range: whole) else { return nil }
        // `string` is a copy, so its positions are counted again in `part`.
        let units = part.utf16
        let lower = units.index(units.startIndex, offsetBy: match.range.location)
        return lower..<units.index(lower, offsetBy: match.range.length)
    }

    // MARK: The name of another value

    /// A password word with `:` or `=` after it, at the start of a value:
    /// `Passcode:`, `DB_PASSWORD=…`, `{"password": …`, `--password=…`.
    ///
    /// A name before the word must be all capitals, or all small letters and a
    /// long password word, so `Blue_pass:Fake99` stays one password. The short
    /// words (`Pass:word2024`) and words with a capital first letter
    /// (`Password:Secret99`) can be the start of a real password. They are a key
    /// only after "--", or with a space or a quote next to the separator
    /// (`pass: …`, `"Password":…`). A name never starts with a digit. `::`, `==`
    /// and `://` are not separators.
    private static let keyAtStart = keyExpression(longWord: "(?-i:passcode|passwords?|passwd|PASSCODE|PASSWORDS?|PASSWD)")

    /// The same, but `Password:Secret99` is always a key.
    private static let keyAtStartAnyCase = keyExpression(longWord: "(?:passcode|passwords?|passwd)")

    private static func keyExpression(longWord: String) -> NSRegularExpression {
        let smallName = #"(?-i:(?:[a-z0-9]{1,20}[_\-]){0,4})"#
        return try! NSRegularExpression(
            pattern: #"^(?:[{\[(]{0,2}["'`]|[$(]|--?)?(?![0-9])"#
                + #"(?:(?-i:(?:[A-Z0-9]{1,20}[_\-]){1,4})"# + words
                + "|" + smallName + longWord
                + #"|(?<=--)"# + words
                + "|(?:" + smallName + #"(?:passcode|passwords?|passwd)|pwd|pass|pw)(?=["'` \t]|[:=][ \t"'`]))"#
                + #"\b["'`]?[ \t]*[:=](?![:=]|//)[ \t]*["'`(]*"#,
            options: [.caseInsensitive]
        )
    }

    /// If the text at `start` is the name of another password value: where that
    /// value starts. Otherwise nil.
    static func valueStart(afterKeyAt start: String.Index, in text: String, anyCase: Bool = false) -> String.Index? {
        // The longest name is about 100 characters.
        let head = Substring(text[start...].unicodeScalars.prefix(150))
        return firstMatch(of: anyCase ? keyAtStartAnyCase : keyAtStart, in: head)?.upperBound
    }

    /// A value that ends with a password word, like the "pw:" in
    /// "password: pw: x". Group 1 = what stands before the word.
    private static let wordAtEnd = try! NSRegularExpression(
        pattern: #"^((?:.*[^a-z])?)"# + words + #"["']?(?::|=|->|-)?$"#, options: [.caseInsensitive]
    )

    /// `plain`: the value is only the word, also after a quote or a bracket
    /// (`pw:`, `(password`). `withName`: there is more before it (`DB_PASSWORD`,
    /// `$PASSWORD`, `River#22pw:`), so it may be a real password.
    enum WordAsValue { case plain, withName }

    /// Tells if the value ends with a password word. That word can be the one
    /// before the real value: "password: pw: Password is FakePass1".
    static func passwordWord(in range: Range<String.Index>, of text: String) -> WordAsValue? {
        let value = String(text[range].unicodeScalars.prefix(151))
        let whole = NSRange(location: 0, length: (value as NSString).length)
        guard whole.length <= 150, let match = wordAtEnd.firstMatch(in: value, range: whole) else { return nil }
        let before = (value as NSString).substring(with: match.range(at: 1))
        return before.allSatisfy { "\"'`([{*“”„‘’«»".contains($0) } ? .plain : .withName
    }

    // MARK: Overlaps

    /// Drops a value like `DB_PASSWORD=River#22` when the value after the name
    /// (`River#22`) was found too. A value in quotes is kept as it is.
    /// Any case counts here: in "my password is Password:Secret99" the value is
    /// read in one piece, so `Secret99` was not found and nothing is dropped.
    static func withoutKeyNames(_ values: [RawValue], in text: String) -> [Range<String.Index>] {
        let sorted = values.sorted { $0.range.lowerBound < $1.range.lowerBound }
        return sorted.indices.filter { index in
            let value = sorted[index]
            // The next value that starts later. Only a few forms find the same start.
            guard !value.isQuoted,
                  let inner = sorted[(index + 1)...].first(where: { $0.range.lowerBound > value.range.lowerBound }),
                  let innerStart = valueStart(afterKeyAt: value.range.lowerBound, in: text, anyCase: true)
            else { return true }
            // The inner value can also stand after a space: "DB_PASSWORD = x".
            return inner.range.lowerBound >= value.range.upperBound && inner.range.lowerBound > innerStart
        }.map { sorted[$0].range }
    }
}
