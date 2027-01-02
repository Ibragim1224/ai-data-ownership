import Foundation

// Passport and bank account numbers next to Spanish or Russian words (#84),
// for example "mi pasaporte es AAA000000" or "номер счёта 254489023".
//
// The English rules in BankAndIdentityDetectors.swift run first and are not
// changed. The code here adds numbers that they did not report. It changes the
// kind of a number in one case: "passport" is near it, but a Spanish or Russian
// bank word stands directly before it. Then it is a bank account.
// A number that counts only because of a word in this file must also pass
// `SpanishRussianRules` (no amounts, tax numbers, phone numbers or emails).

// MARK: - Words

/// The pieces the word patterns are built from.
///
/// A letter like "ó", "ё" or "й" can be stored as one character or as a letter
/// plus a separate mark, so both ways are listed. The mark is optional for the
/// letters that people often type without it.
///
/// Not private: SSNSpanishRussian.swift uses it too, and also
/// `SpanishRussianRules` and `TextPositions` below.
enum Piece {
    static let space = #"\s++"#
    static let o = #"(?:\u00F3|o\u0301?)"#            // ó or o
    static let u = #"(?:\u00FA|u\u0301?)"#            // ú or u
    static let yo = #"(?:\u0451|\u0435\u0308?)"#      // ё or е
    static let y = #"(?:\u0439|\u0438\u0306)"#        // й
    /// The word must start or end here.
    static let start = #"(?<![\p{L}\p{M}\p{N}])"#
    static let end = #"(?![\p{L}\p{M}\p{N}])"#

    static func pattern(_ alternatives: [String]) -> NSRegularExpression {
        try! NSRegularExpression(
            pattern: start + "(?:" + alternatives.joined(separator: "|") + ")",
            options: [.caseInsensitive]
        )
    }
}

extension PassportDetector {
    private static let englishWord = "passports?" + Piece.end
    private static let spanishWord = "pasaportes?" + Piece.end

    /// "паспорт" and "загранпаспорт" in all case forms, and "паспортные данные".
    /// The paper that comes with a product is also called "паспорт", so
    /// "паспорт изделия" does not count.
    private static let russianWord: String = {
        let productPaper = "(?!\(Piece.space)(?:изделия|товара|прибора|качества|безопасности|сделки)\(Piece.end))"
        return "(?:загран)?паспорт(?:ами|ам|ах|ов|ом|а|у|е)?\(Piece.end)\(productPaper)"
            + "|паспортны(?:е|х|ми|м)\(Piece.space)данны(?:е|х|ми|м)\(Piece.end)"
    }()

    /// Not private: PassportLetterForms.swift uses it too.
    static let anyWord = Piece.pattern([englishWord, spanishWord, russianWord])
    private static let spanishOrRussianWord = Piece.pattern([spanishWord, russianWord])
    private static let onlyRussianWord = Piece.pattern([russianWord])
}

extension BankAccountDetector {
    /// Bank words. "cuenta" and "счёт" alone never count: they also mean
    /// "bill", "score" and more.
    fileprivate static let spanishOrRussianWord: NSRegularExpression = {
        let (space, end, yo, y) = (Piece.space, Piece.end, Piece.yo, Piece.y)
        // "счёт" in all case forms. "счёт-фактура" is an invoice.
        let account = "сч\(yo)т(?:ами|ам|ах|ов|ом|а|у|е|ы)?\(end)(?![\\s\\u2010-\\u2013-]*+фактур)"
        // The endings of "расчётный" (after "ы" or "о") and "банковский" (after "и" or "о").
        let adjectiveEnd = "(?:\(y)|х|ми|м|е)"
        return Piece.pattern([
            // número / núm. / n.º / nº / n° / nro. / no. de cuenta
            "(?:n\(Piece.u)mero|n\(Piece.u)m\\.?|n\\.?\\s?[º°]\\.?|nro\\.?|no\\.)\\s*+de\(space)cuenta\(end)",
            "cuenta\(space)(?:bancaria|corriente|de\(space)(?:ahorros?|banco))\(end)",
            "cta\\.?\\s*+cte\(end)",
            // "CTA" in capitals is also "call to action" in English texts, so
            // there the number must come right after it. Only signs like ":",
            // "#", "№", "N°", "No." or "NRO." may be in between.
            "(?-i:cta|Cta)\\.",
            "(?-i:CTA)\\.(?=[\\s:#№]*+(?:n[°º]|no\\.|nro\\.)?[\\s:#№]*+[0-9])",
            // номер счёта, but not "номер счёта на оплату" (an invoice)
            "номер(?:ами|ам|ах|ов|ом|а|у|е)?\(space)\(account)(?!\(space)на\(space)оплату\(end))",
            "банковск(?:и\(adjectiveEnd)|о(?:го|му|м|\(y)))\(space)\(account)",
            "расч\(yo)тн(?:ы\(adjectiveEnd)|о(?:го|му|м|\(y)))\(space)\(account)",
            // A digit may follow directly: "р/с40817…"
            "р/сч?(?![\\p{L}\\p{M}])",
        ])
    }()

    /// The same English words as `context` in BankAndIdentityDetectors.swift.
    /// Keep the two lists equal. "checking" and "savings" are not needed: they
    /// count only directly before an account number, so never before the "75"
    /// of "75 1234567", and "savings 4510 123456" is an account without help.
    fileprivate static let englishWord = try! NSRegularExpression(
        pattern: #"\b(bank\s+account|account\s*(number|num|no\b|#)|acct|acc\s*(number|num|no\b|#)|a/c\b)"#,
        options: [.caseInsensitive]
    )
}

// MARK: - Passport numbers

extension PassportDetector {
    // The Russian printed forms: 4510 123456, 45 10 123456 and 75 1234567.
    // They may not be part of a longer chain of digits (see chainEnd for what
    // may follow).
    private static let spacedForms = try! NSRegularExpression(
        pattern: chainStart + "(?:[0-9]{2}\(gap)?[0-9]{2}\(gap)[0-9]{6}|[0-9]{2}\(gap)[0-9]{7})" + chainEnd
    )

    // "серия 4510 номер 123456". Group 1 is the series, group 2 the number.
    private static let seriesAndNumber = try! NSRegularExpression(
        pattern: Piece.start + #"сери(?:я|и|ю|е\#(Piece.y))\s*+:?\s*+"# + "([0-9]{2}\(gap)?[0-9]{2})"
            + #"\s*+,?\s*+номер(?:ом)?\s*+:?\s*+([0-9]{6})"# + chainEnd,
        options: [.caseInsensitive]
    )

    /// One space, no-break space or narrow no-break space.
    private static let gap = #"[ \u00A0\u202F]"#

    private static let chainStart = #"(?<![\p{L}\p{N}])(?<![0-9][ \u00A0\u202F./-])"#
    /// No more digits may follow, except the details that people copy from the
    /// same passport page (#91, #102):
    /// - one or two full dates: "4510 123456 12.03.2015 12.03.2025";
    /// - the department code "770-001";
    /// - one full date and then the department code.
    /// They are only looked at, they do not become part of the match. More
    /// digits after them make the whole chain something else.
    private static let chainEnd: String = {
        let departmentCode = "[0-9]{3}-[0-9]{3}"
        let details = "(?:\(fullDate)(?:\(gap)(?:\(fullDate)|\(departmentCode)))?|\(departmentCode))"
        return #"(?![\p{L}\p{N}])(?:(?!\#(moreDigits))|(?=\#(gap)\#(details)(?![0-9])(?!\#(moreDigits))))"#
    }()
    private static let moreDigits = #"[ \u00A0\u202F./-][0-9]"#

    /// 12.03.2015, 12/03/2015 or 2015-03-12, with a real day and month and a
    /// year from 1900 to 2099.
    private static let fullDate: String = {
        let (day, month, year) = ("(?:0[1-9]|[12][0-9]|3[01])", "(?:0[1-9]|1[0-2])", "(?:19|20)[0-9]{2}")
        return #"(?:\#(day)\.\#(month)\.\#(year)|\#(day)/\#(month)/\#(year)|\#(year)-\#(month)-\#(day))"#
    }()

    /// True if a date or a department code follows a match of `spacedForms`.
    /// A space and a digit are enough to know it: `chainEnd` lets nothing else
    /// through.
    private static func detailsFollow(_ range: NSRange, in text: NSString) -> Bool {
        let end = NSMaxRange(range)
        guard end + 1 < text.length else { return false }
        let digits: ClosedRange<unichar> = 48...57
        return [0x20, 0xA0, 0x202F].contains(text.character(at: end)) && digits.contains(text.character(at: end + 1))
    }

    /// The passport numbers that count because of a Spanish or Russian word
    /// within `contextWindow` characters:
    /// - 9 capital letters/digits, the same shape as with the English word;
    /// - only with a Russian word, the Russian printed forms. After
    ///   "серия … номер …" the series and the number are two findings.
    func spanishAndRussianPassports(in text: String, foundAlready: [DetectedMatch]) -> [DetectedMatch] {
        let words = TextPositions(matchRanges(Self.spanishOrRussianWord, in: text))
        guard !words.isEmpty else { return [] }

        var rules = SpanishRussianRules(text: text)
        let known = TextPositions(foundAlready, in: text)
        var results: [NSRange] = matchRanges(Self.pattern, in: text).filter {
            words.isNear($0, window: contextWindow) && !known.overlaps($0) && rules.allow($0)
        }

        let russianWords = TextPositions(matchRanges(Self.onlyRussianWord, in: text))
        if !russianWords.isEmpty {
            let nsText = text as NSString
            let bankWords = TextPositions(
                matchRanges(BankAccountDetector.spanishOrRussianWord, in: text)
                    + matchRanges(BankAccountDetector.englishWord, in: text)
            )
            /// "номер счёта 75 1234567 12.03.2015, паспорт …": with a date or
            /// department code after it, a number that belongs to a bank word
            /// stays a bank account. The account is only "1234567", so the bank
            /// word must be near that part. If it is not, the number would not
            /// be found at all.
            func belongsToBankWord(_ range: NSRange) -> Bool {
                guard Self.detailsFollow(range, in: nsText),
                      let account = matchRanges(BankAccountDetector.pattern, in: nsText.substring(with: range)).first
                else { return false }
                let accountRange = NSRange(location: range.location + account.location, length: account.length)
                return bankWords.isNear(accountRange, window: contextWindow)
                    && !russianWords.isCloser(than: bankWords, to: range, window: contextWindow)
            }
            results += matchRanges(Self.spacedForms, in: text).filter {
                russianWords.isNear($0, window: contextWindow) && !belongsToBankWord($0) && rules.allow($0)
            }
            let fullRange = NSRange(location: 0, length: nsText.length)
            for match in Self.seriesAndNumber.matches(in: text, range: fullRange)
            where russianWords.isNear(match.range, window: contextWindow) && rules.allow(match.range) {
                results += [match.range(at: 1), match.range(at: 2)]
            }
        }
        return results.compactMap { range in
            Range(range, in: text).map { DetectedMatch(kind: .passport, range: $0) }
        }
    }
}

// MARK: - Bank account numbers

extension BankAccountDetector {
    /// What may stand between a bank word and the number it labels directly:
    /// "cuenta bancaria: 254489023", "mi cuenta bancaria es 254489023".
    private static let onlyLabelSigns = try! NSRegularExpression(
        pattern: #"^(?:[\s:#№]|(?:es|is)(?![\p{L}\p{N}]))*+$"#, options: [.caseInsensitive]
    )

    /// The account numbers that count because of a Spanish or Russian word
    /// within `contextWindow` characters. The number is written as with the
    /// English words, or as one run of exactly 20 digits.
    func spanishAndRussianAccounts(in text: String, foundAlready: [DetectedMatch]) -> [DetectedMatch] {
        let words = TextPositions(matchRanges(Self.spanishOrRussianWord, in: text))
        guard !words.isEmpty else { return [] }

        let nsText = text as NSString
        var rules = SpanishRussianRules(text: text)
        let known = TextPositions(foundAlready, in: text)
        // Only made when a number gets that far.
        lazy var englishPassports = TextPositions(
            PassportDetector(contextWindow: contextWindow).englishPassports(in: text), in: text
        )
        lazy var passports = TextPositions(
            PassportDetector(contextWindow: contextWindow).passportsWithoutLetterForms(in: text), in: text
        )
        lazy var passportWords = TextPositions(matchRanges(PassportDetector.anyWord, in: text))

        return matchRanges(Self.pattern, in: text).compactMap { match in
            let range = Self.firstGroupIfFullAccount(match, in: nsText) ?? match
            let digits = Self.digitCount(nsText.substring(with: range))
            guard digits <= 17 || (digits == 20 && range.length == 20),
                  words.isNear(range, window: contextWindow),
                  !known.overlaps(range),
                  !isAmountOrCount(range, in: nsText),
                  !isRoutingNumber(range, in: nsText),
                  rules.allow(range) else { return nil }
            // "My passport (for the cuenta bancaria) is 335805741": the English
            // rule found a passport number. It stays one, unless the bank word
            // is the label of the number.
            if englishPassports.overlaps(range) {
                guard let gap = words.gap(before: range, window: contextWindow),
                      !matchRanges(Self.onlyLabelSigns, in: nsText.substring(with: gap)).isEmpty else { return nil }
            }
            // "паспорт 4510 123456, номер счёта …": the first number is a
            // passport number, although a bank word is near it too.
            if passports.overlaps(range), passportWords.isCloser(than: words, to: range, window: contextWindow) { return nil }
            return Range(range, in: text).map { DetectedMatch(kind: .bankAccount, range: $0) }
        }
    }
}

// MARK: - Rules for the new words

/// Numbers that never count because of a Spanish or Russian word.
struct SpanishRussianRules {
    private let text: String
    private let nsText: NSString
    /// Phone numbers and email addresses keep their own kind. Only made when
    /// it is needed. Their weak forms don't count here (see `HasWeakForms`).
    private lazy var contacts = TextPositions(
        PhoneNumberDetector().clearForms.detect(in: text) + EmailDetector().clearForms.detect(in: text), in: text
    )

    init(text: String) {
        self.text = text
        nsText = text as NSString
    }

    /// "mi celular: 5555550143, cuenta bancaria ...": a Spanish or Russian phone
    /// word is the label of the number.
    private lazy var labeledPhones = TextPositions(
        PhoneNumberDetector().spanishAndRussianNumbers(in: text).filter(\.isLabeled).map(\.range)
    )

    // Money: "1500000 pesos", "1500000,50 рублей", "**1500000** €".
    private static let currencyAfter = try! NSRegularExpression(
        pattern: #"^(?:[.,][0-9]{1,2})?[*_]{0,3}\s{0,2}(?:[₽€]|(?:pesos?|euros?|d\#(Piece.o)lares|soles|руб(?:л\p{L}++)?|доллар\p{L}*+|евро)\#(Piece.end))"#,
        options: [.caseInsensitive]
    )

    // A bank code, tax number or phone directly before the number. For
    // "ИНН/КПП 7701234567/770101001" the first number may be in between.
    private static let otherLabelBefore = try! NSRegularExpression(
        pattern: Piece.start
            + #"(?:бик|инн|кпп|огрн|тел(?:ефон)?|nit|ruc|cuit|tel(?:\u00E9fono|e\u0301?fono)?)"#
            + #"(?:[\s.:№#*_\u2013\u2014-]|n(?:ro|o)?[.º°]++)*+(?:(?<![0-9])[0-9]{6,15}\s?/\s?)?$"#,
        options: [.caseInsensitive]
    )

    /// Only a few characters around the number are read.
    mutating func allow(_ range: NSRange) -> Bool {
        let afterStart = NSMaxRange(range)
        let after = NSRange(location: afterStart, length: min(20, nsText.length - afterStart))
        let beforeStart = max(0, range.location - 40)
        let before = NSRange(location: beforeStart, length: range.location - beforeStart)
        return !matches(Self.currencyAfter, after) && !matches(Self.otherLabelBefore, before)
            && !contacts.overlaps(range) && !labeledPhones.overlaps(range)
    }

    /// True when a currency follows: "600 000 000 pesos".
    static func isMoney(_ range: NSRange, in text: NSString) -> Bool {
        let start = NSMaxRange(range)
        let after = text.substring(with: NSRange(location: start, length: min(20, text.length - start)))
        return !matchRanges(currencyAfter, in: after).isEmpty
    }

    private func matches(_ pattern: NSRegularExpression, _ range: NSRange) -> Bool {
        !matchRanges(pattern, in: nsText.substring(with: range)).isEmpty
    }
}

/// Positions in a text, in order and not overlapping. Looking one up is a
/// binary search, so many numbers next to many words stay fast.
struct TextPositions {
    private let ranges: [NSRange]
    var isEmpty: Bool { ranges.isEmpty }

    init(_ ranges: [NSRange]) {
        self.ranges = ranges.sorted { $0.location < $1.location }
    }

    init(_ matches: [DetectedMatch], in text: String) {
        self.init(matches.map { NSRange($0.range, in: text) })
    }

    /// The first position that ends after `offset`.
    private func index(endingAfter offset: Int) -> Int {
        var low = 0
        var high = ranges.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(ranges[middle]) > offset { high = middle } else { low = middle + 1 }
        }
        return low
    }

    func overlaps(_ range: NSRange) -> Bool {
        let next = index(endingAfter: range.location)
        return next < ranges.count && ranges[next].location < NSMaxRange(range)
    }

    /// True if every position that overlaps the range is completely inside it.
    func isCovered(by range: NSRange) -> Bool {
        var next = index(endingAfter: range.location)
        while next < ranges.count, ranges[next].location < NSMaxRange(range) {
            guard ranges[next].location >= range.location, NSMaxRange(ranges[next]) <= NSMaxRange(range) else { return false }
            next += 1
        }
        return true
    }

    /// The nearest position before the range and the nearest one after it.
    /// Only positions that are completely within `window` characters count.
    private func neighbors(of range: NSRange, window: Int) -> (before: NSRange?, after: NSRange?) {
        let next = index(endingAfter: range.location)
        var before = next > 0 ? ranges[next - 1] : nil
        var after = next < ranges.count ? ranges[next] : nil
        if let word = before, word.location < range.location - window { before = nil }
        if let word = after, NSMaxRange(word) > NSMaxRange(range) + window { after = nil }
        return (before, after)
    }

    func isNear(_ range: NSRange, window: Int) -> Bool {
        let (before, after) = neighbors(of: range, window: window)
        return before != nil || after != nil
    }

    /// The text between the nearest position before the range and the range.
    func gap(before range: NSRange, window: Int) -> NSRange? {
        guard let before = neighbors(of: range, window: window).before else { return nil }
        return NSRange(location: NSMaxRange(before), length: range.location - NSMaxRange(before))
    }

    /// True if the number belongs to one of these words and not to one of
    /// `others`. The nearest word before the number decides. If there is no
    /// word before it, the nearest one after it does.
    func isCloser(than others: TextPositions, to range: NSRange, window: Int) -> Bool {
        let (before, after) = neighbors(of: range, window: window)
        let (otherBefore, otherAfter) = others.neighbors(of: range, window: window)
        if before != nil || otherBefore != nil {
            return (before?.location ?? -1) > (otherBefore?.location ?? -1)
        }
        return (after?.location ?? .max) < (otherAfter?.location ?? .max)
    }
}
