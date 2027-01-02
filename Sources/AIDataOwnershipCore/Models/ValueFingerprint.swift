/// A one-way "fingerprint" of a sensitive value, used only to tell whether
/// two findings are the **same** value (the same password pasted into 4 chats)
/// or **different** values that happen to have the same mask (two passwords
/// both shown as `********`).
///
/// What it is (and is not):
/// - It is a randomly seeded, in-memory hash made with Swift's `Hasher`.
///   It is NOT a cryptographic hash (not SHA-256) and must never be used as
///   one, e.g. for storing, sending or proving anything about a value.
/// - The random seed changes every time the app starts, so a fingerprint
///   can't be compared with one from another run.
///
/// Privacy rules:
/// - It lives only in memory during a scan. It is `internal`, not `Codable`,
///   and prints as `ValueFingerprint(hidden)`, so it can't end up in the
///   report, a cache file, or a log.
struct ValueFingerprint: Hashable, Sendable {
    // Two 64-bit hashes (128 bits together), so two different values
    // practically never get the same fingerprint.
    private let first: Int
    private let second: Int

    init(_ value: String, kind: FindingKind) {
        let normalized = Self.normalize(value, kind: kind)
        var a = Hasher()
        a.combine(1 as UInt8)
        a.combine(normalized)
        var b = Hasher()
        b.combine(2 as UInt8)
        b.combine(normalized)
        first = a.finalize()
        second = b.finalize()
    }

    /// Makes different ways of writing the same number match:
    /// "123-45-6789" and "123 45 6789" are the same SSN, and
    /// "4111 1111 1111 1111" and "4111-1111-1111-1111" are the same card.
    ///
    /// Secrets are case-sensitive, so they are never uppercased:
    /// - Passwords and API keys are kept exactly as typed ("Sunny-2031" and
    ///   "sunny2031" are different passwords; two keys that differ only in
    ///   case are different keys).
    /// Email addresses are compared without case ("Jane@X.com" = "jane@x.com").
    /// Phone numbers are compared by their digits, without the US/Canada
    /// country code: "(202) 555-0143" = "+1 202 555 0143". In Russia people
    /// write 8 instead of +7: "8 900 555 01 43" = "+7 900 555 01 43".
    ///
    /// - Private keys only lose their whitespace, because the same key block
    ///   is often pasted with different line breaks or indentation.
    static func normalize(_ value: String, kind: FindingKind) -> String {
        switch kind {
        case .password, .apiKey:
            return value
        case .privateKey:
            return String(value.filter { !$0.isWhitespace })
        case .ssn, .creditCard, .bankAccount, .iban, .passport:
            return String(value.filter { $0.isLetter || $0.isNumber }).uppercased()
        case .email:
            // "Jane@X.com" and "jane@x.com" are the same address.
            return value.lowercased()
        case .phone:
            let digits = String(value.filter(\.isNumber))
            // "12025550143" (with country code 1) is the same as "2025550143".
            if digits.count == 11, digits.hasPrefix("1") { return String(digits.dropFirst()) }
            // "+84 ..." is another country, so only without a plus sign.
            if digits.count == 11, digits.hasPrefix("8"), !value.hasPrefix("+") { return "7" + digits.dropFirst() }
            return digits
        }
    }
}

// Never show the numbers, not even in debug output or `dump()`.
extension ValueFingerprint: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "ValueFingerprint(hidden)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}
