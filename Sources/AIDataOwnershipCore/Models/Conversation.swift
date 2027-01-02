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
    /// Photos and files the user added, in visible and earlier messages.
    /// The same upload can be listed more than once; `ScanReport` counts it once.
    /// `nil` when the reader doesn't look for uploads, empty when there are none.
    public let uploads: [Upload]?
    /// True when the export has a message of the user in this chat, also one
    /// without text (only a photo), which is not in `messages`.
    public let hasUser: Bool

    public init(
        id: String,
        title: String,
        createdAt: Date?,
        updatedAt: Date?,
        messages: [Message],
        earlierMessages: [Message] = [],
        uploads: [Upload]? = nil,
        hasUser: Bool = false
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
        self.earlierMessages = earlierMessages
        self.uploads = uploads
        self.hasUser = hasUser || messages.contains { $0.role == .user } || earlierMessages.contains { $0.role == .user }
    }

    /// Which messages of this chat the scanner looks at. The report counts
    /// with the same rule.
    ///
    /// A message with an unknown sender counts only in a chat without any
    /// message of the user: if a service renames its senders one day, the
    /// report must not say that everything is clean.
    func isScanned(includingAssistant: Bool) -> (Message) -> Bool {
        { [hasUser] message in
            switch message.role {
            case .user: true
            case .assistant: includingAssistant
            case .unknown: !hasUser
            case .system, .tool: false
            }
        }
    }
}
