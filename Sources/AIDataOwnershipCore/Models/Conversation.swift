import Foundation

/// One chat: the messages from the visible thread, oldest first, plus the
/// messages that were replaced by an edit or a new answer.
public struct Conversation: Sendable, Equatable {
    public let id: String
    public let title: String
    /// `nil` when the export has no (or a null) timestamp.
    public let createdAt: Date?
    public let updatedAt: Date?
    public let messages: [Message]
    /// Messages the export still holds but the chat no longer shows, such as
    /// the text of a message before it was edited. They are scanned too, but
    /// never counted in the statistics. Empty when the reader doesn't support it.
    public let earlierMessages: [Message]

    public init(
        id: String,
        title: String,
        createdAt: Date?,
        updatedAt: Date?,
        messages: [Message],
        earlierMessages: [Message] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
        self.earlierMessages = earlierMessages
    }
}
