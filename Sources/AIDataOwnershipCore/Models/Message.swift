import Foundation

/// Who wrote a message.
public enum Role: String, Sendable, Equatable, Codable {
    case user
    case assistant
    case system
    case tool
    /// Missing or unrecognised author role in the export.
    case unknown
}

/// One message in a conversation, with its text already extracted.
public struct Message: Sendable, Equatable {
    public let id: String
    public let role: Role
    public let text: String
    /// `nil` when the export has no (or a null) timestamp.
    public let createdAt: Date?

    public init(id: String, role: Role, text: String, createdAt: Date?) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
    }
}
