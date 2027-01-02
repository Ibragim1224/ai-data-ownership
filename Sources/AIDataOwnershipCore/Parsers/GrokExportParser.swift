import Foundation

// IMPORTANT: the Grok export format is UNVERIFIED third-party knowledge.
// No official xAI schema was available. The layout and field names below come
// from third-party write-ups and a reconstructed sample, and may change at any
// time. That is why every field is optional, unknown keys are ignored, and
// the file is found by its name, not by its folder.

/// Errors thrown by `GrokExportParser` and `GrokExportReader`.
///
/// The text never includes names or content from the export.
public enum GrokExportError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The data is not valid JSON (or it is cut off, or empty).
    case invalidJSON
    /// The JSON is valid, but it is not a Grok export (no `conversations` list).
    case notAGrokExport
    /// The ZIP or folder has no `prod-grok-backend.json` file.
    case conversationFileNotFound
    /// Nothing exists at the given path (the file or folder is missing).
    case fileNotFound

    public var description: String {
        switch self {
        case .invalidJSON:
            "The file is not valid JSON or is cut off."
        case .notAGrokExport:
            "The file is JSON, but not a Grok export (no list of conversations)."
        case .conversationFileNotFound:
            "No prod-grok-backend.json was found. Pick the Grok export ZIP, its folder, or that file."
        case .fileNotFound:
            "The file or folder was not found. It may have been moved or deleted."
        }
    }
}

/// The result of reading a Grok export.
public struct GrokExport: Sendable, Equatable {
    /// Every conversation, in file order.
    public var conversations: [Conversation]
    /// How many messages are Grok's "thinking" (reasoning) text, see
    /// `GrokExportParser.isThinkingTrace(_:)`. Already included in `conversations`.
    public var thinkingTraceCount: Int
    /// How many other text fields (`steps`, web search results, cards) were
    /// skipped. Only a count, never the content.
    public var skippedFieldCount: Int
    /// How many asset files (images, PDFs, files without an extension, ...)
    /// were in the ZIP or folder. They are counted, never opened or scanned.
    public var assetFileCount: Int

    public init(conversations: [Conversation], thinkingTraceCount: Int = 0,
                skippedFieldCount: Int = 0, assetFileCount: Int = 0) {
        self.conversations = conversations
        self.thinkingTraceCount = thinkingTraceCount
        self.skippedFieldCount = skippedFieldCount
        self.assetFileCount = assetFileCount
    }
}

/// Reads `prod-grok-backend.json` from a Grok (xAI) data export.
///
/// **The format is unverified** (see the note at the top of this file), so
/// the parser is tolerant: missing, null, or odd fields never crash it. Only
/// data that is not JSON, or has no `conversations` list, throws.
///
/// Expected shape:
/// ```
/// { "conversations": [
///     { "conversation": { "id", "title", "create_time", "modify_time" },
///       "responses": [
///         { "response": { "_id", "message", "sender", "create_time",
///                         "parent_response_id", "thinking_trace", ... },
///           "share_link": ... } ] } ],
///   "projects": ..., "tasks": ..., "media_posts": ... }   <- ignored
/// ```
///
/// Rules:
/// - Sender: "human" or "user" (any letter case) is the user; anything else, or a
///   missing sender, is the assistant.
/// - Every response is kept, also branches and regenerated answers (they share
///   a parent), so nothing is missed by the scan. Parent links are not followed.
/// - Messages are ordered by time. Responses without a valid time go to the
///   end, in file order.
/// - Responses with an empty `message` (image generation, errors) are left out.
/// - `thinking_trace` (Grok's reasoning text) becomes its own assistant
///   message right after the answer, with the id `<response id>#thinking`.
///   We scan it (with the assistant messages) because it can repeat what the
///   user typed. Use `isThinkingTrace(_:)` to tell it apart.
/// - Other text fields (`steps`, `web_search_results`, `card_attachments_json`)
///   are mostly web content, not the user's own words: they are skipped and
///   counted (`GrokExport.skippedFieldCount`). All other keys are ignored.
/// - `share_link` and `user_id` are never read, so they never reach a report.
///
/// Dates: conversations use ISO 8601 strings; messages use
/// `{"$date": {"$numberLong": "<milliseconds>"}}`. Both forms are accepted
/// everywhere (`$numberLong` as a string or number, `$date` as an ISO string).
/// Missing or bad values give a nil date.
///
/// Memory: the file is memory-mapped and decoded one conversation at a time,
/// and inside a conversation **one response at a time**, so a huge export
/// never becomes one big tree of Foundation objects.
public enum GrokExportParser {

    /// The value used for `ScanReport.source`.
    public static let source = "grok"

    /// The name of the file with the chats, inside the export.
    public static let conversationFileName = "prod-grok-backend.json"

    /// The suffix added to a response id for its thinking-trace message.
    public static let thinkingTraceSuffix = "#thinking"

    /// Text fields we know about but skip (see the rules above).
    static let skippedFieldKeys = ["steps", "web_search_results", "card_attachments_json"]

    /// True when `message` is Grok's thinking text, not a normal answer.
    public static func isThinkingTrace(_ message: Message) -> Bool {
        message.id.hasSuffix(thinkingTraceSuffix)
    }

    /// Parses the whole export.
    public static func parse(data: Data) throws -> GrokExport {
        var export = GrokExport(conversations: [])
        var conversations: [Conversation] = []
        try forEachConversation(in: data, counts: &export) { conversations.append($0) }
        export.conversations = conversations
        return export
    }

    /// Parses an export file (memory-mapped, not copied into RAM).
    /// Throws `GrokExportError.fileNotFound` if there is no file at `url`.
    public static func parse(contentsOf url: URL) throws -> GrokExport {
        guard FileManager.default.fileExists(atPath: url.path) else { throw GrokExportError.fileNotFound }
        return try parse(data: Data(contentsOf: url, options: .alwaysMapped))
    }

    /// Calls `body` once per conversation, in file order, and adds the
    /// thinking/skipped counts to `counts`.
    ///
    /// If the data is broken near the end, `body` may already have been called
    /// for the conversations before the broken part when the error is thrown.
    static func forEachConversation(
        in data: Data,
        counts: inout GrokExport,
        _ body: (Conversation) throws -> Void
    ) throws {
        // 1. The top level must be an object with a "conversations" list.
        let members: [(key: Range<Data.Index>, value: Range<Data.Index>)]
        do {
            members = try JSONArraySplitter.memberRanges(in: data)
        } catch JSONArraySplitter.SplitError.notAnObject {
            // Tell "valid JSON, but another shape" apart from "not JSON at all".
            if (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil {
                throw GrokExportError.notAGrokExport
            }
            throw GrokExportError.invalidJSON
        } catch {
            throw GrokExportError.invalidJSON
        }

        // Other top-level keys (projects, tasks, media_posts, ...) are not decoded.
        var listRange: Range<Data.Index>?
        for member in members where try decodeKey(data[member.key]) == "conversations" {
            listRange = member.value
        }
        guard let listRange else { throw GrokExportError.notAGrokExport }

        // 2. Split the list without decoding it. `null` means no chats.
        let list = data[listRange]
        let ranges: [Range<Data.Index>]
        do {
            ranges = try JSONArraySplitter.elementRanges(in: list)
        } catch JSONArraySplitter.SplitError.notAnArray {
            guard try decode(list) is NSNull else { throw GrokExportError.notAGrokExport }
            ranges = []
        } catch {
            throw GrokExportError.invalidJSON
        }

        // 3. One conversation at a time.
        for (index, range) in ranges.enumerated() {
            let conversation = try withObjectPool {
                try parseConversation(list[range], fallbackID: "conversation-\(index)", counts: &counts)
            }
            if let conversation { try body(conversation) }
        }
    }

    // MARK: - Conversations

    /// Decodes one `{conversation, responses}` entry. Returns nil for list
    /// entries that are not objects (they are skipped).
    private static func parseConversation(
        _ bytes: Data, fallbackID: String, counts: inout GrokExport
    ) throws -> Conversation? {
        let members: [(key: Range<Data.Index>, value: Range<Data.Index>)]
        do {
            members = try JSONArraySplitter.memberRanges(in: bytes)
        } catch JSONArraySplitter.SplitError.notAnObject {
            _ = try decode(bytes) // still must be valid JSON
            return nil
        } catch {
            throw GrokExportError.invalidJSON
        }

        // The small "conversation" object is decoded whole; "responses" can be
        // huge, so it is split first. Other keys are ignored (but must be valid JSON).
        var info: [String: Any] = [:]
        var responsesRange: Range<Data.Index>?
        for member in members {
            switch try decodeKey(bytes[member.key]) {
            case "conversation":
                info = (try decode(bytes[member.value]) as? [String: Any]) ?? [:]
            case "responses":
                responsesRange = member.value
            default:
                _ = try decode(bytes[member.value])
            }
        }

        var messages: [Message] = []
        if let responsesRange {
            let list = bytes[responsesRange]
            let ranges: [Range<Data.Index>]
            do {
                ranges = try JSONArraySplitter.elementRanges(in: list)
            } catch JSONArraySplitter.SplitError.notAnArray {
                _ = try decode(list) // e.g. null: valid, but no responses
                ranges = []
            } catch {
                throw GrokExportError.invalidJSON
            }
            for (index, range) in ranges.enumerated() {
                // One response at a time, so a huge chat never sits in memory as one object tree.
                let parsed = try withObjectPool {
                    try parseResponse(list[range], fallbackID: "response-\(index)", counts: &counts)
                }
                messages.append(contentsOf: parsed)
            }
        }

        return Conversation(
            id: nonEmptyString(info["id"]) ?? fallbackID,
            title: (info["title"] as? String) ?? "",
            createdAt: date(info["create_time"]),
            updatedAt: date(info["modify_time"]),
            messages: sortedByTime(messages)
        )
    }

    // MARK: - Responses

    /// Turns one response into 0, 1 or 2 messages (the answer and its thinking text).
    private static func parseResponse(
        _ bytes: Data, fallbackID: String, counts: inout GrokExport
    ) throws -> [Message] {
        // `share_link` sits next to `response` and is never read.
        guard let entry = try decode(bytes) as? [String: Any],
              let response = entry["response"] as? [String: Any] else { return [] }

        let id = nonEmptyString(response["_id"]) ?? fallbackID
        let role = Self.role(response["sender"])
        let createdAt = date(response["create_time"])

        var messages: [Message] = []
        if let text = response["message"] as? String, !isBlank(text) {
            messages.append(Message(id: id, role: role, text: text, createdAt: createdAt))
        }
        if let thinking = response["thinking_trace"] as? String, !isBlank(thinking) {
            messages.append(Message(id: id + thinkingTraceSuffix, role: .assistant, text: thinking, createdAt: createdAt))
            counts.thinkingTraceCount += 1
        }
        for key in skippedFieldKeys where hasContent(response[key]) {
            counts.skippedFieldCount += 1
        }
        return messages
    }

    /// "human" (or "user") is the user, everything else is the AI.
    private static func role(_ value: Any?) -> Role {
        ["human", "user"].contains((value as? String)?.lowercased()) ? .user : .assistant
    }

    /// Oldest first. Messages without a date go to the end. Ties keep file
    /// order, so a thinking trace stays right after its answer.
    private static func sortedByTime(_ messages: [Message]) -> [Message] {
        messages.enumerated().sorted { a, b in
            switch (a.element.createdAt, b.element.createdAt) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.offset < b.offset
            }
        }.map(\.element)
    }

    // MARK: - Dates

    /// Accepts an ISO 8601 string, `{"$date": "<ISO string>"}`,
    /// `{"$date": {"$numberLong": "<ms>"}}` (string or number), or
    /// `{"$date": <ms number>}`. Anything else gives nil, also `true`/`false`
    /// (a boolean must not turn into a date in 1970).
    static func date(_ value: Any?) -> Date? {
        if let string = value as? String {
            return ClaudeExportParser.date(string)
        }
        guard let dict = value as? [String: Any], let inner = dict["$date"] else { return nil }
        if let string = inner as? String { return ClaudeExportParser.date(string) }
        if let long = inner as? [String: Any] { return milliseconds(long["$numberLong"]) }
        return milliseconds(inner)
    }

    /// Milliseconds since 1970 (a whole-number string, or a number) as a date.
    /// Values before 2000 or past the year 9999 give nil.
    private static func milliseconds(_ value: Any?) -> Date? {
        let ms: Double
        if let string = value as? String {
            guard string.utf8.count <= 20, let number = Int64(string) else { return nil }
            ms = Double(number)
        } else if let number = value as? NSNumber, !isJSONBoolean(number) {
            ms = number.doubleValue
        } else {
            return nil
        }
        guard ms.isFinite, abs(ms) <= 253_402_300_799_000 else { return nil }
        return ChatDate.real(Date(timeIntervalSince1970: ms / 1000))
    }

    /// True when a number from `JSONSerialization` was really `true` or `false`.
    /// JSON booleans come back as NSNumber (1 or 0); their type code is "c"
    /// (a C char) on Apple platforms and on Linux. JSON numbers never use "c".
    static func isJSONBoolean(_ number: NSNumber) -> Bool {
        String(cString: number.objCType) == "c"
    }

    // MARK: - Helpers

    private static func decode(_ bytes: Data) throws -> Any {
        do {
            return try LenientJSON.object(with: bytes)
        } catch {
            throw GrokExportError.invalidJSON
        }
    }

    private static func decodeKey(_ bytes: Data) throws -> String {
        guard let key = try? LenientJSON.name(with: bytes) else { throw GrokExportError.invalidJSON }
        return key
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        return string
    }

    private static func isBlank(_ text: String) -> Bool {
        text.allSatisfy(\.isWhitespace)
    }

    /// True for a non-empty string, list or object.
    private static func hasContent(_ value: Any?) -> Bool {
        switch value {
        case let string as String: !isBlank(string)
        case let list as [Any]: !list.isEmpty
        case let dict as [String: Any]: !dict.isEmpty
        default: false
        }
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
