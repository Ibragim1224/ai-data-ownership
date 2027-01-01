import Foundation

// Passport numbers in more ways of writing (#104): "K1234567", "AB 1234567",
// "k1234567", "a12345678" and "ab1234567".
//
// The rules in BankAndIdentityDetectors.swift and
// BankAndPassportSpanishRussian.swift run first and are not changed. The code
// here only adds numbers that no detector reported.
extension PassportDetector {

    // MARK: Shapes

    /// The shapes, from left to right:
    /// - one capital letter + 7 digits;
    /// - one lowercase letter + 7 or 8 digits;
    /// - two lowercase letters + 7 digits;
    /// - two capital letters, one space (see `gap`), 7 digits.
    /// Groups 1 and 2 are the two letters of the last two shapes.
    private static let letterForms = try! NSRegularExpression(
        pattern: standsAloneBefore
            + "(?:(?:[A-Z][0-9]{7}|[a-z][0-9]{7,8}|([a-z]{2})[0-9]{7})"
            + #"|(?<![0-9]\#(gap))([A-Z]{2})\#(gap)[0-9]{7}(?!\#(moreDigitsAfterSpace)))"#
            + standsAloneAfter
    )

    /// One space, no-break space or narrow no-break space.
    private static let gap = #"[ \u00A0\u202F]"#
    private static let letterOrDigit = #"[\p{L}\p{M}\p{N}]"#
    /// Signs that join the parts of a code, an email address or a path.
    private static let joiner = #"[_/\\+~%&\u2010\u2011-]"#

    /// Not in the middle of a word, a code ("X-K1234567"), an email address or
    /// a file name ("scan.k1234567"). "no." and "nr." are labels, so the number
    /// may follow them directly: "passport no.K1234567".
    private static let standsAloneBefore =
        #"(?<![\p{L}\p{M}\p{N}@])(?<!\#(letterOrDigit)\#(joiner))(?<![0-9][.\u2013])(?:(?<=\b(?i:no|nr)\.)|(?<!\p{Ll}\.))"#

    /// The same after the number: not "K1234567-1", "K1234567.5",
    /// "k1234567.jpg" or "k1234567@fake-mail.com". A capital letter after a dot
    /// starts a new sentence.
    private static let standsAloneAfter =
        #"(?![\p{L}\p{M}\p{N}@])(?!\#(joiner)\#(letterOrDigit))(?![.:\u2013][0-9])(?!\.\p{Ll})"#

    /// "AB 1234567 890" is a longer number. But a date ("AB 1234567 12.03.2030",
    /// "AB 1234567 12/2030") and a small number with its own word ("AB 1234567 2 weeks ago") are not
    /// a part of it.
    private static let moreDigitsAfterSpace: String = {
        let dayOrMonth = "(?:0?[1-9]|[12][0-9]|3[01])"
        let year = "(?:19|20)[0-9]{2}"
        let date = "(?:(?:\(dayOrMonth)[./-])?\(dayOrMonth)[./-]\(year)|\(year)-\(dayOrMonth)-\(dayOrMonth))(?![0-9])"
        return #"\#(gap)(?!\#(date)|[0-9]{1,2} \p{Ll})[0-9]"#
    }()

    // MARK: Two letters that are a word

    /// These are labels, never the letters of a passport number:
    /// "PASSPORT NO 1234567", "passport id1234567".
    private static let labels: Set<String> = ["NO", "NR", "ID", "IS", "ES", "SN", "PN"]

    /// Words in a text that is all in capitals: "CALL ME AT 1234567". Some of
    /// them are also real letters of passport numbers ("AT"), so they count
    /// when they stand directly after the passport word.
    private static let ordinaryWords: Set<String> = [
        "AS", "AT", "BY", "IN", "ME", "OF", "ON", "OR", "TO", "US",
        "AL", "DE", "EL", "EN", "LA", "MI", "SU", "PH", "PO",
    ]

    /// What may stand between the passport word and its number.
    private static let onlyLabelSigns = try! NSRegularExpression(
        pattern: #"^(?:[\s:#№=.(*_`"'“”‘’«»-]|(?:is|es|no|nr|number|n\#(Piece.u)mero|номер)\#(Piece.end))*+$"#,
        options: [.caseInsensitive]
    )

    // MARK: Links

    /// A link, from "://" or ".com/" up to the next space or quote.
    private static let link = try! NSRegularExpression(
        pattern: #"(?:://|(?<=\#(letterOrDigit))\.\p{L}{2,24}[/?])[^\s<>"|]*+"#,
        options: [.caseInsensitive]
    )

    // MARK: Search

    /// The numbers in the shapes above with a passport word (English, Spanish
    /// or Russian) within `contextWindow` characters. They never overlap the
    /// older forms, because every form has to stand alone.
    func passportsInLetterForms(in text: String) -> [DetectedMatch] {
        let words = TextPositions(matchRanges(Self.anyWord, in: text))
        guard !words.isEmpty else { return [] }

        let nsText = text as NSString
        // Both are only made when a number gets that far, and once per text.
        lazy var links = TextPositions(matchRanges(Self.link, in: text))
        // Without the SSN detector: an SSN has 9 digits, so it is never one of
        // these numbers. And it asks this detector, so that would never end.
        lazy var otherFindings = TextPositions(
            Scanner.matches(of: AIDataOwnershipCore.defaultDetectors.filter {
                !($0 is PassportDetector) && !($0 is SSNDetector)
            }, in: text), in: text
        )

        /// The two letters are a word, so the digits after them stand alone.
        func startsWithWord(_ match: NSTextCheckingResult) -> Bool {
            let group = [1, 2].map { match.range(at: $0) }.first { $0.location != NSNotFound }
            guard let group else { return false }   // only one letter
            let letters = nsText.substring(with: group).uppercased()
            if Self.labels.contains(letters) { return true }
            guard Self.ordinaryWords.contains(letters) else { return false }
            guard let between = words.gap(before: match.range, window: contextWindow) else { return true }
            return matchRanges(Self.onlyLabelSigns, in: nsText.substring(with: between)).isEmpty
        }

        return Self.letterForms.matches(in: text, range: NSRange(location: 0, length: nsText.length)).compactMap { match in
            let range = match.range
            guard words.isNear(range, window: contextWindow), !startsWithWord(match),
                  !links.overlaps(range), !otherFindings.overlaps(range) else { return nil }
            return Range(range, in: text).map { DetectedMatch(kind: .passport, range: $0) }
        }
    }
}
