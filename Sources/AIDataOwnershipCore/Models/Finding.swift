/// One piece of sensitive data found in a message.
///
/// A `Finding` never holds the full secret: only `maskedValue`
/// (for example `***-**-6789`) and the position of the match.
public struct Finding: Sendable, Equatable {
    public let kind: FindingKind
    public let severity: Severity
    public let conversationId: String
    public let messageId: String
    public let role: Role
    /// A safe-to-show version of the match. Never the full value.
    public let maskedValue: String
    /// Where the match is inside the message's `text`.
    /// Only valid for that exact string (`Message.text`).
    public let range: Range<String.Index>
    /// True when the message is one of `Conversation.earlierMessages`, so the
    /// chat no longer shows it.
    public let fromEarlierVersion: Bool
    /// One-way fingerprint of the full value, set by the `Scanner`. Used by
    /// `ScanReport` to count the same value once and different values
    /// separately. Internal on purpose: it is never shown, stored or exported.
    /// `nil` for findings made with the public initializer.
    let valueFingerprint: ValueFingerprint?

    public init(
        kind: FindingKind,
        severity: Severity,
        conversationId: String,
        messageId: String,
        role: Role,
        maskedValue: String,
        range: Range<String.Index>,
        fromEarlierVersion: Bool = false
    ) {
        self.kind = kind
        self.severity = severity
        self.conversationId = conversationId
        self.messageId = messageId
        self.role = role
        self.maskedValue = maskedValue
        self.range = range
        self.fromEarlierVersion = fromEarlierVersion
        self.valueFingerprint = nil
    }

    /// Used by the `Scanner`, which has the full value for a moment.
    init(
        kind: FindingKind,
        severity: Severity,
        conversationId: String,
        messageId: String,
        role: Role,
        maskedValue: String,
        range: Range<String.Index>,
        fromEarlierVersion: Bool,
        valueFingerprint: ValueFingerprint
    ) {
        self.kind = kind
        self.severity = severity
        self.conversationId = conversationId
        self.messageId = messageId
        self.role = role
        self.maskedValue = maskedValue
        self.range = range
        self.fromEarlierVersion = fromEarlierVersion
        self.valueFingerprint = valueFingerprint
    }
}
