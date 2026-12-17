import Foundation

/// One chat, with only the messages from the visible thread, oldest first.
public struct Conversation: Sendable, Equatable {
    public let id: String
    public let title: String
    /// `nil` when the export has no (or a null) timestamp.
    public let createdAt: Date?
    public let updatedAt: Date?
    public let messages: [Message]

    public init(id: String, title: String, createdAt: Date?, updatedAt: Date?, messages: [Message]) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
    }
}
