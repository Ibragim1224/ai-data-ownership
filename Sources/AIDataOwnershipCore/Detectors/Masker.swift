/// Turns a sensitive value into a safe-to-show version.
///
/// Rule: the result never contains the full value. At most the last 4
/// characters (and, for API keys, a short public prefix) are kept.
public enum Masker {

    public static func mask(_ value: String, kind: FindingKind) -> String {
        switch kind {
        case .ssn:
            // ***-**-6789
            return "***-**-" + lastDigits(value, count: 4)
        case .creditCard:
            // **** **** **** 4242
            return "**** **** **** " + lastDigits(value, count: 4)
        case .apiKey:
            // sk-...a1b2 (the prefix only tells you which service the key is for)
            let chars = Array(value)
            guard chars.count >= 12 else { return fullyHidden }
            return String(chars.prefix(3)) + "..." + String(chars.suffix(4))
        case .password, .privateKey:
            // Even part of a password or key is too much. Fixed length so the
            // mask doesn't reveal how long the secret is.
            return fullyHidden
        case .bankAccount, .iban, .passport:
            // ****1234
            let chars = Array(value.filter { !$0.isWhitespace })
            guard chars.count >= 8 else { return fullyHidden }
            return "****" + String(chars.suffix(4))
        }
    }

    /// Masks every sensitive value that `detectors` find inside `text` and
    /// keeps the rest of the text as it is.
    ///
    /// Used for chat titles, which can contain private data too, e.g.
    /// `"my SSN 123-45-6789"` becomes `"my SSN ***-**-6789"`.
    /// Overlapping matches are resolved the same way as in the `Scanner`.
    public static func maskSensitiveValues(in text: String, detectors: [any Detector]) -> String {
        let matches = Scanner.removeOverlaps(detectors.flatMap { $0.detect(in: text) }, in: text)
        guard !matches.isEmpty else { return text }

        // Build the result from left to right: plain text, mask, plain text, ...
        // (`removeOverlaps` returns the matches in text order, with no overlaps.)
        var result = ""
        var position = text.startIndex
        for match in matches {
            result += text[position..<match.range.lowerBound]
            result += mask(String(text[match.range]), kind: match.kind)
            position = match.range.upperBound
        }
        result += text[position...]
        return result
    }

    /// Masks a chat title.
    ///
    /// Always uses `titleBaselineDetectors` (any valid SSN-shaped number,
    /// with or without a context word, plus card numbers) together with the
    /// `detectors` you pass. So title masking can't be switched off: even an
    /// empty `detectors` list still masks SSNs and cards.
    public static func maskTitle(_ title: String, detectors: [any Detector]) -> String {
        maskSensitiveValues(in: title, detectors: titleBaselineDetectors + detectors)
    }

    /// The detectors every chat title is masked with, no matter what is passed in.
    public static var titleBaselineDetectors: [any Detector] {
        [SSNDetector(requiresContextWord: false), CreditCardDetector()]
    }

    /// Used when we can't safely show any part of the value.
    static let fullyHidden = "********"

    /// The last `count` digits of `value`, or stars if there aren't enough
    /// digits to keep the rest hidden.
    private static func lastDigits(_ value: String, count: Int) -> String {
        let digits = value.filter(\.isNumber)
        guard digits.count > count else { return String(repeating: "*", count: count) }
        return String(digits.suffix(count))
    }
}
