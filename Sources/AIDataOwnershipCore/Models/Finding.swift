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

    public init(
        kind: FindingKind,
        severity: Severity,
        conversationId: String,
        messageId: String,
        role: Role,
        maskedValue: String,
        range: Range<String.Index>
    ) {
        self.kind = kind
        self.severity = severity
        self.conversationId = conversationId
        self.messageId = messageId
        self.role = role
        self.maskedValue = maskedValue
        self.range = range
    }
}
