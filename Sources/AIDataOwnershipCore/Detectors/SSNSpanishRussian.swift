import Foundation

// Social Security numbers next to Spanish or Russian words (#103), for example
// "mi número de seguro social es 123-45-6789" or
// "номер соцстрахования: 123 45 6789".
//
// The English rules in SSNDetector.swift run first and are not changed. The
// code here only adds numbers that they did not report.
extension SSNDetector {

    /// "seguro social", "seguridad social", "социальное страхование",
    /// "социальное обеспечение" (both in all case forms), "соцстрах…" and
    /// "соцобеспечени…". "seguro" (also "sure") and "социальный" alone never count.
    private static let spanishOrRussianWord = Piece.pattern([
        "segur(?:o|idad)\(Piece.space)social\(Piece.end)",
        "социальн(?:ое|ого|ому|ым|ом)\(Piece.space)(?:страховани|обеспечени)(?:ем|е|я|ю|и)\(Piece.end)",
        #"соц(?:страх|обеспечени)\p{L}*+"#,
    ])

    /// What may stand between the word and a number without separators:
    /// "seguro social es: **123456789**", "соцстрахование — это № 123456789".
    private static let onlyLabelSigns = try! NSRegularExpression(
        pattern: #"^(?:[\s:#№*_`"'“”„‘’‚«»‹›\u2010-\u2015-]|es|это|номер|n\#(Piece.u)mero)*+$"#,
        options: [.caseInsensitive]
    )

    /// The candidates that count because of a Spanish or Russian word:
    /// - with separators ("123-45-6789"), if the word is within
    ///   `contextWindow` characters before or after the number;
    /// - without separators ("123456789"), only if the word stands directly
    ///   before it. Bank codes and order numbers have 9 digits too.
    ///
    /// A number that another detector reports keeps its kind. Amounts and tax
    /// numbers don't count (see `SpanishRussianRules`).
    func spanishAndRussianNumbers(
        in text: String, candidates: [Candidate], foundAlready: [DetectedMatch]
    ) -> [DetectedMatch] {
        guard !candidates.isEmpty else { return [] }
        let words = TextPositions(matchRanges(Self.spanishOrRussianWord, in: text))
        guard !words.isEmpty else { return [] }

        let nsText = text as NSString
        let known = TextPositions(foundAlready, in: text)
        var rules = SpanishRussianRules(text: text)
        // Only made when a number gets that far, and once per text.
        lazy var otherFindings = TextPositions(
            Scanner.matches(
                of: AIDataOwnershipCore.defaultDetectors.filter { !($0 is SSNDetector) }.map(\.clearForms), in: text
            ), in: text
        )

        return candidates.compactMap { candidate in
            let range = candidate.range
            guard words.isNear(range, window: contextWindow), !known.overlaps(range) else { return nil }
            if candidate.separator.isEmpty {
                guard let gap = words.gap(before: range, window: contextWindow),
                      !matchRanges(Self.onlyLabelSigns, in: nsText.substring(with: gap)).isEmpty else { return nil }
            }
            guard rules.allow(range), !otherFindings.overlaps(range) else { return nil }
            return Range(range, in: text).map { DetectedMatch(kind: .ssn, range: $0) }
        }
    }
}
