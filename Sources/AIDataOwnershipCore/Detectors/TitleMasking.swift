/// Masks chat titles with the detectors **and** with values that were already
/// found in messages.
extension Masker {

    /// Like `maskTitle(_:detectors:)`, and also hides every place where one of
    /// `knownValues` stands ("River#22 login" becomes "******** login").
    ///
    /// A known value only ever hides more. It never replaces a match of the
    /// detectors with a shorter one: when the password "doe1990" is known,
    /// "john.doe1990@fakemail-demo.com" is still masked as a whole address.
    ///
    /// A long title can be cut in the middle of a value ("my card is 4111 1111
    /// 1111 1…"). No detector knows that piece, so it is added here.
    static func maskTitle(_ title: String, detectors: [any Detector], knownValues: KnownValueDetector) -> String {
        let known = knownValues.detect(in: title) + (knownValues.cutValue(in: title).map { [$0] } ?? [])
        guard !known.isEmpty else { return maskTitle(title, detectors: detectors) }

        // First the same matches as without known values, then the known ones.
        let detected = Scanner.matches(of: titleBaselineDetectors + detectors, in: title)
        // In text order. Matches with the same start keep the order from above.
        let sorted = (detected + known).enumerated().sorted { a, b in
            let (first, second) = (a.element.range.lowerBound, b.element.range.lowerBound)
            return first != second ? first < second : a.offset < b.offset
        }.map(\.element)

        // Matches that overlap are masked together, as one piece of text.
        var result = ""
        var position = title.startIndex
        var start = 0
        while start < sorted.count {
            var end = start + 1
            var upperBound = sorted[start].range.upperBound
            while end < sorted.count, sorted[end].range.lowerBound < upperBound {
                upperBound = max(upperBound, sorted[end].range.upperBound)
                end += 1
            }
            let range = sorted[start].range.lowerBound..<upperBound
            result += title[position..<range.lowerBound]
            result += mask(sorted[start..<end], covering: range, in: title)
            position = upperBound
            start = end
        }
        return result + title[position...]
    }

    /// One mask for matches that overlap. If one match covers all of the text,
    /// its own mask is used ("***@fakemail-demo.com"), but only when that mask
    /// shows nothing of the other values. Otherwise everything is hidden.
    private static func mask(
        _ matches: ArraySlice<DetectedMatch>, covering range: Range<String.Index>, in title: String
    ) -> String {
        guard let widest = matches.first(where: { $0.range == range }),
              matches.allSatisfy({ hides($0, inMaskOf: widest, in: title) }) else { return fullyHidden }
        return mask(String(title[range]), kind: widest.kind)
    }

    /// Is `match` still hidden when `widest`, which covers it, is masked?
    private static func hides(_ match: DetectedMatch, inMaskOf widest: DetectedMatch, in title: String) -> Bool {
        if match.kind == widest.kind { return true }
        switch widest.kind {
        case .password, .privateKey:
            return true   // shows nothing
        case .email:
            // Shows the part after "@".
            return title[widest.range].lastIndex(of: "@").map { match.range.upperBound <= $0 } ?? false
        case .ssn, .creditCard, .bankAccount, .iban, .passport, .phone, .apiKey:
            // Shows the last 4 characters. That is fine for another number,
            // but no part of a password or a key may be shown.
            return ![.password, .apiKey, .privateKey].contains(match.kind)
        }
    }
}
