/// A one-way "fingerprint" of a sensitive value, used only to tell whether
/// two findings are the **same** value (the same password pasted into 4 chats)
/// or **different** values that happen to have the same mask (two passwords
/// both shown as `********`).
///
/// Privacy rules:
/// - It is made with Swift's `Hasher`, which uses a random secret key that
///   changes every time the app starts. So the fingerprint can't be turned back
///   into the value, and it can't be compared with one from another run.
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
    /// Passwords are kept exactly as typed: "Sunny-2031" and "sunny2031"
    /// are different passwords.
    static func normalize(_ value: String, kind: FindingKind) -> String {
        switch kind {
        case .password:
            return value
        case .ssn, .creditCard, .apiKey, .privateKey, .bankAccount, .iban, .passport:
            return String(value.filter { $0.isLetter || $0.isNumber }).uppercased()
        }
    }
}

// Never show the numbers, not even in debug output or `dump()`.
extension ValueFingerprint: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "ValueFingerprint(hidden)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}
