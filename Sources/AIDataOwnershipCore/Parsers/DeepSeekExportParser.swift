import Foundation

// IMPORTANT: the DeepSeek export format is UNVERIFIED third-party knowledge.
// DeepSeek has published no schema. The folder layout, file names, fragment
// types and field names below come from small third-party tools and a
// reconstructed fake sample, and may be out of date. Value types (number or
// string ids, the timestamp format) are guesses. That is why every field is
// optional, unknown keys and fragment types are ignored, and files are found
// by name.

/// Errors thrown by `DeepSeekExportParser` and `DeepSeekExportReader`.
///
/// The text never includes names or content from the export.
public enum DeepSeekExportError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The data is not valid JSON (or it is cut off or empty).
    /// `DeepSeekExportReader` also throws it when at least one file (a session
    /// file or a `conversations.json`) was unreadable and no chat could be read.
    case invalidJSON
    /// The JSON is valid, but it is not one chat session (not an object).
    case notAChatSession
    /// The ZIP or folder has no `chat_sessions/*.json` files, and there is no
    /// `conversations.json` with DeepSeek chats in it either.
    case noChatSessions

    public var description: String {
        switch self {
        case .invalidJSON:
            "The file is not valid JSON or is cut off."
        case .notAChatSession:
            "The file is JSON, but not a DeepSeek chat session."
        case .noChatSessions:
            "No chat sessions were found. Pick the DeepSeek export ZIP, its unzipped folder, or its conversations.json file."
        }
    }
}

/// The result of reading a DeepSeek export.
public struct DeepSeekExport: Sendable, Equatable {
    /// Every conversation that could be read, in file order.
    public var conversations: [Conversation]
    /// How many THINK (reasoning) fragments were found. Their text is already
    /// in `conversations`, as messages tagged by `DeepSeekExportParser.isThinking(_:)`.
    public var thinkingFragmentCount: Int
    /// How many fragments were skipped: search results, tool calls, and
    /// unknown types. Only a count, never the content.
    public var skippedFragmentCount: Int
    /// Names of attached files (FILE fragments). The attachments themselves
    /// are never opened or scanned.
    public var attachmentFileNames: [String]
    /// How many sessions were skipped because they have no `id`. In the
    /// single-file layout, only chats that also have no text are skipped.
    public var sessionsWithoutIDCount: Int
    /// How many files could not be read: session files and `conversations.json`
    /// files (bad JSON, wrong shape). A `conversations.json` that
    /// breaks a ZIP safety limit also counts here if session files were read.
    /// They are skipped; the rest of the export is still scanned.
    /// If this is at least 1 and no chat could be read, `DeepSeekExportReader`
    /// throws instead.
    public var unreadableFileCount: Int

    public init(conversations: [Conversation] = [], thinkingFragmentCount: Int = 0,
                skippedFragmentCount: Int = 0, attachmentFileNames: [String] = [],
                sessionsWithoutIDCount: Int = 0, unreadableFileCount: Int = 0) {
        self.conversations = conversations
        self.thinkingFragmentCount = thinkingFragmentCount
        self.skippedFragmentCount = skippedFragmentCount
        self.attachmentFileNames = attachmentFileNames
        self.sessionsWithoutIDCount = sessionsWithoutIDCount
        self.unreadableFileCount = unreadableFileCount
    }
}

/// Reads one `chat_sessions/<id>.json` file from a DeepSeek data export.
/// One file is one conversation. `DeepSeekExportReader` finds the files.
/// The other layout, one `conversations.json` with all chats, is read by
/// `parseSingleFile(data:)` in DeepSeekSingleFileParser.swift.
///
/// **The format is unverified** (see the note at the top of this file), so
/// the parser is tolerant: missing, null, or odd fields never crash it.
///
/// Expected shape:
/// ```
/// { "id", "title", "inserted_at", "updated_at", "current_message_id",
///   "messages": [
///     { "id", "parent_id", "role": "USER" | "ASSISTANT", "status", "inserted_at",
///       "fragments": [ { "type": "REQUEST" | "RESPONSE" | "THINK" | "FILE" | ...,
///                        "content": "..." } ] } ] }
/// ```
///
/// Rules:
/// - Ids can be numbers or strings; both become strings. A session without
///   an `id` is skipped and counted.
/// - Role: "USER" (any letter case) is the user; anything else is the assistant.
///   Without a role, a message with only REQUEST fragments is the user's.
/// - Text = the `content` of REQUEST, RESPONSE and TEMPLATE_RESPONSE fragments.
/// - THINK fragments (the model's reasoning) become their own assistant
///   message, with the id `<message id>#thinking`, right after the answer.
/// - FILE fragments: only the file name is kept (`attachmentFileNames`).
/// - Every other fragment type (search results, tool calls, unknown) is
///   skipped and counted.
/// - **All** messages are kept, also regenerated answers (siblings with the
///   same `parent_id`), so nothing is missed by the scan.
/// - Order: the message tree is walked from the roots, oldest sibling first,
///   with a loop (no recursion, so 1,000+ turn chats are fine) and a guard
///   against cycles. Messages the walk can't reach (cycles) are added at the
///   end by `inserted_at`. `current_message_id` is not needed for this and is
///   ignored, so a wrong value can't break anything.
/// - A repeated message id gets a suffix (`#2`, `#3`, ...) so ids stay unique.
/// - Dates: ISO 8601 with or without a time zone (no zone = UTC), or a
///   number of seconds / milliseconds. Bad values give a nil date.
public enum DeepSeekExportParser {

    /// The value used for `ScanReport.source`.
    public static let source = "deepseek"

    /// The suffix added to a message id for its THINK (reasoning) message.
    public static let thinkingSuffix = "#thinking"

    /// The suffix added to a message id for `Node.reply`.
    static let replySuffix = "#response"

    /// Fragment types whose `content` is chat text.
    static let textFragmentTypes: Set<String> = ["REQUEST", "RESPONSE", "TEMPLATE_RESPONSE"]

    /// True when `message` holds DeepSeek's reasoning text, not a normal answer.
    public static func isThinking(_ message: Message) -> Bool {
        message.id.hasSuffix(thinkingSuffix)
    }

    /// Parses one session file. Returns nil (and counts it) when the session
    /// has no `id`. Adds fragment counts and file names to `counts`.
    /// Throws `.invalidJSON` or `.notAChatSession`.
    public static func parseSession(data: Data, counts: inout DeepSeekExport) throws -> Conversation? {
        try withObjectPool {
            guard let session = try decode(data) as? [String: Any] else {
                throw DeepSeekExportError.notAChatSession
            }
            return parseSession(session, counts: &counts)
        }
    }

    /// Parses one session file (memory-mapped, not copied into RAM).
    public static func parseSession(contentsOf url: URL, counts: inout DeepSeekExport) throws -> Conversation? {
        try parseSession(data: Data(contentsOf: url, options: .alwaysMapped), counts: &counts)
    }

    // MARK: - Sessions

    private static func parseSession(_ session: [String: Any], counts: inout DeepSeekExport) -> Conversation? {
        guard let id = idString(session["id"]) else {
            counts.sessionsWithoutIDCount += 1
            return nil
        }

        // Read every message into a flat list of nodes.
        var nodes: [Node] = []
        for (index, item) in ((session["messages"] as? [Any]) ?? []).enumerated() {
            guard let dict = item as? [String: Any] else { continue }
            nodes.append(parseNode(dict, fallbackID: "message-\(index)", fileIndex: index, counts: &counts))
        }

        return conversation(id: id, session: session, nodes: nodes)
    }

    /// Puts the nodes in tree order, turns them into messages, and adds the
    /// title and dates of `session`. Shared by both export layouts.
    static func conversation(id: String, session: [String: Any], nodes: [Node]) -> Conversation {
        var messages: [Message] = []
        var usedIDs: [String: Int] = [:]
        for node in treeOrder(nodes) {
            // Keep ids unique: a repeated id gets "#2", "#3", ...
            let count = (usedIDs[node.id] ?? 0) + 1
            usedIDs[node.id] = count
            let messageID = count == 1 ? node.id : "\(node.id)#\(count)"

            if !isBlank(node.text) {
                messages.append(Message(id: messageID, role: node.role, text: node.text, createdAt: node.date))
            }
            if !isBlank(node.reply) {
                messages.append(Message(id: messageID + replySuffix, role: .assistant,
                                        text: node.reply, createdAt: node.date))
            }
            if !isBlank(node.thinking) {
                messages.append(Message(id: messageID + thinkingSuffix, role: .assistant,
                                        text: node.thinking, createdAt: node.date))
            }
        }

        return Conversation(
            id: id,
            title: (session["title"] as? String) ?? "",
            createdAt: date(session["inserted_at"]),
            updatedAt: date(session["updated_at"]),
            messages: messages
        )
    }

    // MARK: - Messages

    /// One message before ordering.
    struct Node {
        var id: String
        var parentID: String?
        var role: Role
        var text: String
        /// The assistant's text when `text` in the same node is the user's.
        /// Only the single-file layout can have this.
        var reply = ""
        var thinking: String
        var date: Date?
        var fileIndex: Int
    }

    /// The text found in the `fragments` of one message.
    struct Fragments {
        /// REQUEST (user) and RESPONSE / TEMPLATE_RESPONSE (assistant) text, in file order.
        var text: [(isRequest: Bool, content: String)] = []
        var thinking: [String] = []
    }

    private static func parseNode(
        _ dict: [String: Any], fallbackID: String, fileIndex: Int, counts: inout DeepSeekExport
    ) -> Node {
        let fragments = readFragments(dict["fragments"], counts: &counts) { fileName($0).map { [$0] } ?? [] }
        // A REQUEST is the user's text, also when the role is missing. With an answer in the same message it is unclear.
        let isUser = (dict["role"] as? String).map { $0.uppercased() == "USER" }
            ?? (!fragments.text.isEmpty && fragments.text.allSatisfy(\.isRequest))
        return Node(
            id: idString(dict["id"]) ?? fallbackID,
            parentID: idString(dict["parent_id"]),
            role: isUser ? .user : .assistant,
            text: fragments.text.map(\.content).joined(separator: "\n"),
            thinking: fragments.thinking.joined(separator: "\n"),
            date: date(dict["inserted_at"]),
            fileIndex: fileIndex
        )
    }

    /// Sorts the fragments of one message by type. Adds the number of skipped
    /// and THINK fragments, and the names of attached files, to `counts`.
    /// `fileNames` finds the names in a FILE fragment (the layouts differ).
    static func readFragments(
        _ value: Any?, counts: inout DeepSeekExport, fileNames: ([String: Any]) -> [String]
    ) -> Fragments {
        var result = Fragments()
        for item in (value as? [Any]) ?? [] {
            guard let fragment = item as? [String: Any] else { counts.skippedFragmentCount += 1; continue }
            let type = ((fragment["type"] as? String) ?? "").uppercased()
            let content = fragment["content"] as? String
            if textFragmentTypes.contains(type) {
                if let content { result.text.append((type == "REQUEST", content)) }
            } else if type == "THINK" {
                if let content, !isBlank(content) {
                    result.thinking.append(content)
                    counts.thinkingFragmentCount += 1
                }
            } else if type == "FILE" {
                // Only the name. The file's content can hold personal text and is never read.
                counts.attachmentFileNames += fileNames(fragment)
            } else {
                counts.skippedFragmentCount += 1 // SEARCH, tool calls, unknown types
            }
        }
        return result
    }

    /// The file name of a FILE fragment. The field name is a guess, so a few are tried.
    static func fileName(_ fragment: [String: Any]) -> String? {
        for key in ["file_name", "filename", "name"] {
            if let name = fragment[key] as? String, !isBlank(name) { return name }
        }
        return nil
    }

    /// Orders the messages as a tree walk: roots first, then each message's
    /// replies, oldest sibling first. Uses an explicit stack (no recursion)
    /// and a `visited` list, so deep chats and parent cycles are safe.
    static func treeOrder(_ nodes: [Node]) -> [Node] {
        // Oldest first; no date goes last; ties keep file order.
        func comesFirst(_ a: Int, _ b: Int) -> Bool {
            switch (nodes[a].date, nodes[b].date) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return nodes[a].fileIndex < nodes[b].fileIndex
            }
        }

        // The first message with an id wins when ids repeat.
        var indexByID: [String: Int] = [:]
        for (index, node) in nodes.enumerated() where indexByID[node.id] == nil {
            indexByID[node.id] = index
        }

        var roots: [Int] = []
        var children: [Int: [Int]] = [:]
        for (index, node) in nodes.enumerated() {
            if let parentID = node.parentID, let parent = indexByID[parentID], parent != index {
                children[parent, default: []].append(index)
            } else {
                roots.append(index) // no parent, or a parent that isn't in the file
            }
        }

        var visited = [Bool](repeating: false, count: nodes.count)
        var order: [Int] = []
        order.reserveCapacity(nodes.count)
        // Pushed in reverse, so the oldest is popped (and listed) first.
        var stack = Array(roots.sorted(by: comesFirst).reversed())
        while let index = stack.popLast() {
            if visited[index] { continue }
            visited[index] = true
            order.append(index)
            stack.append(contentsOf: (children[index] ?? []).sorted(by: comesFirst).reversed())
        }

        // Messages only reachable through a cycle: add them by date.
        let rest = nodes.indices.filter { !visited[$0] }.sorted(by: comesFirst)
        return (order + rest).map { nodes[$0] }
    }

    // MARK: - Dates

    /// Accepts ISO 8601 strings with or without a time zone (no zone = UTC),
    /// with "T" or a space between date and time, with or without fractions.
    /// Also accepts a number: seconds, or milliseconds when it is very large.
    /// Anything else, or a year before 2000 or past 9999, gives nil.
    static func date(_ value: Any?) -> Date? {
        if let string = value as? String {
            var text = string.trimmingCharacters(in: .whitespaces)
            guard text.count >= 19, text.utf8.count <= 64 else { return nil }
            // "2025-01-02 10:00:00" -> "2025-01-02T10:00:00"
            let tenth = text.index(text.startIndex, offsetBy: 10)
            if text[tenth] == " " { text.replaceSubrange(tenth...tenth, with: "T") }
            if !hasTimeZone(text) { text += "Z" }
            return ClaudeExportParser.date(text)
        }
        guard let number = numberValue(value), number.isFinite else { return nil }
        // 100 billion seconds is far in the future, so bigger numbers are milliseconds.
        let seconds = abs(number) >= 100_000_000_000 ? number / 1000 : number
        guard abs(seconds) <= 253_402_300_799 else { return nil }
        return ChatDate.real(Date(timeIntervalSince1970: seconds))
    }

    /// True when the time part ends with "Z" or has a "+hh:mm" / "-hh:mm" offset.
    private static func hasTimeZone(_ text: String) -> Bool {
        guard let t = text.firstIndex(of: "T") else { return false }
        let time = text[text.index(after: t)...]
        return time.hasSuffix("Z") || time.hasSuffix("z") || time.contains("+") || time.contains("-")
    }

    // MARK: - Helpers

    /// A non-empty string id, or a whole number written as a string. Else nil.
    static func idString(_ value: Any?) -> String? {
        if let string = value as? String { return string.isEmpty ? nil : string }
        guard let number = numberValue(value), number.isFinite,
              number == number.rounded(), abs(number) < 9_007_199_254_740_992 else { return nil }
        return String(Int64(number))
    }

    /// A JSON number as a Double (JSONSerialization gives different number
    /// types on Apple platforms and Linux). Strings give nil.
    private static func numberValue(_ value: Any?) -> Double? {
        switch value {
        case let int as Int: return Double(int)
        case let int64 as Int64: return Double(int64)
        case let double as Double: return double
        case let number as NSNumber: return number.doubleValue
        default: return nil
        }
    }

    /// Decodes JSON. A UTF-8 byte order mark at the start is skipped.
    static func decode(_ data: Data) throws -> Any {
        let body = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        do {
            return try LenientJSON.object(with: body)
        } catch {
            throw DeepSeekExportError.invalidJSON
        }
    }

    static func isBlank(_ text: String) -> Bool {
        text.allSatisfy(\.isWhitespace)
    }

    /// See `ChatGPTExportParser`: drains Foundation objects per item on Apple platforms.
    static func withObjectPool<T>(_ work: () throws -> T) throws -> T {
        #if canImport(ObjectiveC)
        return try autoreleasepool(invoking: work)
        #else
        return try work()
        #endif
    }
}
