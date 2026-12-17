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
