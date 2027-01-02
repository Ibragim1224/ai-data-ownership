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
            // sk-...a1b2 (the prefix only tells you which service the key is for),
            // or ****a1b2 for a key without such a prefix.
            let chars = Array(value)
            guard chars.count >= 12 else { return fullyHidden }
            guard APIKeyDetector.hasPublicPrefix(value) else { return "****" + String(chars.suffix(4)) }
            return String(chars.prefix(3)) + "..." + String(chars.suffix(4))
        case .password, .privateKey:
            // Even part of a password or key is too much. Fixed length so the
            // mask doesn't reveal how long the secret is.
            return fullyHidden
        case .bankAccount, .iban, .passport:
            // ****1234 (only letters and digits count, so "0130-00" gives "3000")
            let chars = Array(value.filter { $0.isLetter || $0.isNumber })
            guard chars.count >= 8 else { return fullyHidden }
            return "****" + String(chars.suffix(4))
        case .email:
            // ***@fakemail-demo.com: the whole name part is hidden, the
            // domain is kept (in lowercase) so the user knows which address it is.
            // "amy [at] fake-mail [dot] com" gets the same mask.
            let address = EmailDetector.plainAddress(value)
            guard let at = address.lastIndex(of: "@") else { return fullyHidden }
            let domain = address[address.index(after: at)...]
            guard !domain.isEmpty else { return fullyHidden }
            return "***@" + domain.lowercased()
        case .phone:
            // *** *** 0143: only the last 4 digits, whatever the format.
            return "*** *** " + lastDigits(value, count: 4)
        }
    }

    /// Masks every sensitive value that `detectors` find inside `text` and
    /// keeps the rest of the text as it is.
    ///
    /// Used for chat titles, which can contain private data too, e.g.
    /// `"my SSN 123-45-6789"` becomes `"my SSN ***-**-6789"`.
    /// Overlapping matches are resolved the same way as in the `Scanner`.
    public static func maskSensitiveValues(in text: String, detectors: [any Detector]) -> String {
        let matches = Scanner.matches(of: detectors, in: text)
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
    /// Always uses `titleBaselineDetectors` (every detector in
    /// `AIDataOwnershipCore.defaultDetectors`; SSNs without a context word)
    /// together with the `detectors` you pass. So title masking can't be
    /// switched off: even an empty `detectors` list still masks SSNs, cards,
    /// secrets, IBANs, routing/account numbers, passport numbers, emails and phone numbers.
    public static func maskTitle(_ title: String, detectors: [any Detector]) -> String {
        maskSensitiveValues(in: title, detectors: titleBaselineDetectors + detectors)
    }

    /// The detectors every chat title is masked with, no matter what is passed in.
    ///
    /// Built from `AIDataOwnershipCore.defaultDetectors` (the same list the app's
    /// `DetectorRegistry` uses), so a newly merged detector masks titles too
    /// and the two lists can't drift apart.
    ///
    /// One rule is relaxed for titles: titles are short, so an SSN-shaped
    /// number is masked even without a context word like "SSN". The routing,
    /// account and passport detectors keep their context words ("routing",
    /// "account number", "passport"): without them every 9-digit number in a
    /// title would be hidden. Message text always keeps the normal rules.
    public static var titleBaselineDetectors: [any Detector] {
        AIDataOwnershipCore.defaultDetectors.map { (detector: any Detector) -> any Detector in
            detector is SSNDetector ? SSNDetector(requiresContextWord: false) : detector
        }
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
