import Foundation

/// Errors thrown by `ClaudeExportParser` and `ClaudeExportReader`.
///
/// The text never includes names or content from the export.
public enum ClaudeExportParserError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The data is not valid JSON (or it is cut off).
    case invalidJSON
    /// The JSON is valid, but it is not a list of Claude conversations: the top
    /// level is not a list, or a chat in it is from DeepSeek (`DeepSeekFileCheck`).
    case notAConversationList
    /// The file is the small "download list" (a manifest with `data_files` /
    /// `export_url`), not the export itself. Links in it are never opened.
    case manifestInsteadOfData

    public var description: String {
        switch self {
        case .invalidJSON: "The file is not valid JSON or is cut off."
        case .notAConversationList: "The file is JSON, but not a list of Claude conversations."
        case .manifestInsteadOfData: "This is the download list, not the data. Download the export ZIP and pick that file instead."
        }
    }
}

/// The result of reading a Claude export.
public struct ClaudeExport: Sendable, Equatable {
    /// Every conversation, in file order (de-duplicated by `ClaudeExportReader`).
    public var conversations: [Conversation]
    /// How many message blocks were not text (thinking, tool calls, images,
    /// unknown types, ...) and were skipped. Only a count, never the content.
    public var skippedBlockCount: Int

    public init(conversations: [Conversation], skippedBlockCount: Int) {
        self.conversations = conversations
        self.skippedBlockCount = skippedBlockCount
    }
}

/// Reads `conversations.json` from the official Claude data export.
///
/// The format is not documented as a stable API (what we know comes from
/// third-party write-ups), so the parser is tolerant: missing, null, or odd
/// fields never crash it. Only data that is not JSON, not a list, or clearly a
/// DeepSeek export (`DeepSeekFileCheck`) throws.
///
/// Format: a top-level array of conversations
/// `{ uuid, name, created_at, updated_at, chat_messages: [...] }`. Each message is
/// `{ uuid, sender: "human" | "assistant", text, content: [blocks], attachments, created_at }`.
///
/// Rules:
/// - Message text = the `text` blocks of `content`, in order. If there are none,
///   the plain `text` field is used. Pasted text from attachments
///   (`extracted_content`) is added unless the message already contains it.
/// - Other block types are skipped and counted (`ClaudeExport.skippedBlockCount`).
/// - Edits and retries are stored as sibling messages. All of them are kept,
///   in array order, so nothing is missed by the scan. Parent links are ignored.
/// - Messages with no text at all are left out (like the ChatGPT parser).
///
/// Memory: like `ChatGPTExportParser`, files are memory-mapped and decoded one
/// conversation at a time. Inside a conversation, `chat_messages` is split
/// and decoded **one message at a time**, so even a 60 MB conversation never
/// becomes one big tree of Foundation objects. Nothing is skipped for being big.
public enum ClaudeExportParser {

    /// The value used for `ScanReport.source`.
    public static let source = "claude"

    /// Parses the whole export.
    public static func parse(data: Data) throws -> ClaudeExport {
        var conversations: [Conversation] = []
        let skipped = try forEachConversation(in: data) { conversations.append($0) }
        return ClaudeExport(conversations: conversations, skippedBlockCount: skipped)
    }

    /// Parses an export file (memory-mapped, not copied into RAM).
    public static func parse(contentsOf url: URL) throws -> ClaudeExport {
        var conversations: [Conversation] = []
        let skipped = try forEachConversation(contentsOf: url) { conversations.append($0) }
        return ClaudeExport(conversations: conversations, skippedBlockCount: skipped)
    }

    /// Calls `body` once per conversation, in file order. Returns the number of
    /// skipped (non-text) blocks.
    @discardableResult
    public static func forEachConversation(
        contentsOf url: URL,
        _ body: (Conversation) throws -> Void
    ) throws -> Int {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        return try forEachConversation(in: data, body)
    }

    /// Calls `body` once per conversation, in file order. Returns the number of
    /// skipped (non-text) blocks.
    ///
    /// Chats without an id are called "conversation-0", "conversation-1", … in every
    /// file. `ClaudeExportReader` gives them a new number when it reads several files.
    ///
    /// If the data is broken near the end, or a later chat turns out to be from
    /// DeepSeek, `body` may already have been called for the conversations
    /// before it when the error is thrown.
    @discardableResult
    public static func forEachConversation(
        in data: Data,
        _ body: (Conversation) throws -> Void
    ) throws -> Int {
        let elementRanges: [Range<Data.Index>]
        do {
            elementRanges = try JSONArraySplitter.elementRanges(in: data)
        } catch JSONArraySplitter.SplitError.notAnArray {
            if isManifest(data) { throw ClaudeExportParserError.manifestInsteadOfData }
            // Tell "valid JSON, but not a list" apart from "not JSON at all".
            if (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil {
                throw ClaudeExportParserError.notAConversationList
            }
            throw ClaudeExportParserError.invalidJSON
        } catch {
            throw ClaudeExportParserError.invalidJSON
        }

        var skipped = 0
        var number = 0
        for range in elementRanges {
            let conversation = try withObjectPool {
                try parseConversation(data[range], fallbackID: "conversation-\(number)", skipped: &skipped)
            }
            if let conversation {
                number += 1
                try body(conversation)
            }
        }
        return skipped
    }

    // MARK: - Conversations

    /// Decodes one conversation. Returns nil for array entries that are not
    /// objects (they are skipped, like in the ChatGPT parser).
    private static func parseConversation(_ bytes: Data, fallbackID: String, skipped: inout Int) throws -> Conversation? {
        let members: [(key: Range<Data.Index>, value: Range<Data.Index>)]
        do {
            members = try JSONArraySplitter.memberRanges(in: bytes)
        } catch JSONArraySplitter.SplitError.notAnObject {
            _ = try decode(bytes) // still must be valid JSON
            return nil
        } catch {
            throw ClaudeExportParserError.invalidJSON
        }

        // Decode every field except the message list, which can be huge.
        var fields: [String: Any] = [:]
        var messagesRange: Range<Data.Index>?
        for member in members {
            let key = try decodeKey(bytes[member.key])
            if key == "chat_messages" {
                messagesRange = member.value
            } else {
                fields[key] = try decode(bytes[member.value])
            }
        }

        // A chat with a `chat_messages` key is always read as a Claude chat.
        if messagesRange == nil, DeepSeekFileCheck.isDeepSeekChat(fields) {
            throw ClaudeExportParserError.notAConversationList
        }

        // Chats without an id get their own one. Else they would all be one chat in the report.
        let id = (fields["uuid"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackID
        var messages: [Message] = []
        var hasUser = false
        if let messagesRange {
            let list = bytes[messagesRange]
            let ranges: [Range<Data.Index>]
            do {
                ranges = try JSONArraySplitter.elementRanges(in: list)
            } catch JSONArraySplitter.SplitError.notAnArray {
                _ = try decode(list) // e.g. null: valid, but no messages
                ranges = []
            } catch {
                throw ClaudeExportParserError.invalidJSON
            }
            for (index, range) in ranges.enumerated() {
                // One message at a time, so a huge chat never sits in memory as one object tree.
                let message: Message? = try withObjectPool {
                    guard let dict = try decode(list[range]) as? [String: Any] else { return nil }
                    if role(dict["sender"]) == .user { hasUser = true }   // also when it has no text
                    return parseMessage(dict, fallbackID: "message-\(index)", skipped: &skipped)
                }
                if let message { messages.append(message) }
            }
        }

        return Conversation(
            id: id,
            title: (fields["name"] as? String) ?? "",
            createdAt: date(fields["created_at"]),
            updatedAt: date(fields["updated_at"]),
            messages: messages,
            hasUser: hasUser
        )
    }

    // MARK: - Messages

    private static func parseMessage(_ dict: [String: Any], fallbackID: String, skipped: inout Int) -> Message? {
        // 1. Text blocks, in order. Everything else is skipped and counted.
        var parts: [String] = []
        for block in (dict["content"] as? [Any]) ?? [] {
            guard let block = block as? [String: Any], (block["type"] as? String) == "text" else {
                skipped += 1 // thinking, tool_use, tool_result, image, document, unknown, ...
                continue
            }
            if let text = block["text"] as? String { parts.append(text) }
        }
        var text = parts.joined(separator: "\n")

        // 2. No text blocks (or only empty ones): use the plain "text" field.
        if isBlank(text) { text = (dict["text"] as? String) ?? "" }

        // 3. Pasted text from attachments, unless it is already in the message.
        for attachment in (dict["attachments"] as? [Any]) ?? [] {
            guard let pasted = (attachment as? [String: Any])?["extracted_content"] as? String else { continue }
            let trimmed = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || TextSearch.contains(trimmed, in: text) { continue }
            text = text.isEmpty ? trimmed : text + "\n" + trimmed
        }

        if isBlank(text) { return nil } // e.g. only tool calls or images

        return Message(
            id: (dict["uuid"] as? String) ?? fallbackID,
            role: role(dict["sender"]),
            text: text,
            createdAt: date(dict["created_at"])
        )
    }

    /// "human" -> user, the other known senders (any letter case) -> themselves; anything else is unknown.
    private static func role(_ value: Any?) -> Role {
        switch (value as? String)?.lowercased() {
        case "human", "user": .user
        case "assistant": .assistant
        case "system": .system
        case "tool": .tool
        default: .unknown
        }
    }

    // MARK: - Helpers

    /// True when the data is a top-level object with `data_files` or `export_url`.
    /// Only the keys are read; links are never opened.
    private static func isManifest(_ data: Data) -> Bool {
        guard let members = try? JSONArraySplitter.memberRanges(in: data) else { return false }
        return members.contains { member in
            let key = try? decodeKey(data[member.key])
            return key == "data_files" || key == "export_url"
        }
    }

    private static func decode(_ bytes: Data) throws -> Any {
        do {
            return try LenientJSON.object(with: bytes)
        } catch {
            throw ClaudeExportParserError.invalidJSON
        }
    }

    private static func decodeKey(_ bytes: Data) throws -> String {
        guard let key = try? LenientJSON.name(with: bytes) else { throw ClaudeExportParserError.invalidJSON }
        return key
    }

    private static func isBlank(_ text: String) -> Bool {
        text.allSatisfy(\.isWhitespace)
    }

    /// ISO 8601 without fractional seconds, e.g. "2025-03-01T10:00:00Z" or "+02:00".
    /// ISO8601DateFormatter is thread-safe; it is only configured here, once.
    nonisolated(unsafe) private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// Parses dates like "2025-03-01T10:00:00.123456Z". The fraction (any
    /// number of digits) is cut off and added back by hand, because date
    /// formatters differ between platforms on more than 3 digits.
    /// Missing, null, or bad values give nil, and so do years before 2000.
    static func date(_ value: Any?) -> Date? {
        guard let string = value as? String, !string.isEmpty, string.utf8.count <= 64 else { return nil }
        var base = Substring(string)
        var fraction = 0.0
        if let t = string.firstIndex(of: "T"), let dot = string[t...].firstIndex(of: ".") {
            let digitsStart = string.index(after: dot)
            let digitsEnd = string[digitsStart...].firstIndex { !($0.isASCII && $0.isNumber) } ?? string.endIndex
            guard digitsStart < digitsEnd, let value = Double("0." + string[digitsStart..<digitsEnd]) else { return nil }
            fraction = value
            base = string[..<dot] + string[digitsEnd...]
        }
        return ChatDate.real(isoFormatter.date(from: String(base))?.addingTimeInterval(fraction))
    }

    /// See `ChatGPTExportParser`: drains Foundation objects per item on Apple platforms.
    private static func withObjectPool<T>(_ work: () throws -> T) throws -> T {
        #if canImport(ObjectiveC)
        return try autoreleasepool(invoking: work)
        #else
        return try work()
        #endif
    }
}
