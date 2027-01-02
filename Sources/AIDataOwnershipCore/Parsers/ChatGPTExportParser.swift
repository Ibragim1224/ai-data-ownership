import Foundation

/// Errors thrown by `ChatGPTExportParser`.
public enum ChatGPTExportParserError: Error, Equatable {
    /// The data is not valid JSON.
    case invalidJSON
    /// The JSON is valid, but it is not a list of ChatGPT conversations: the top
    /// level is not an array, or a chat in it is from DeepSeek (`DeepSeekFileCheck`).
    case notAConversationList
}

/// Reads the official ChatGPT data export (`conversations.json`).
///
/// The format is not documented as a stable API, so the parser is tolerant:
/// missing, null, or unexpected fields are skipped instead of crashing.
/// Only data that is not JSON at all, not a list, or clearly a DeepSeek
/// export (`DeepSeekFileCheck`) throws an error.
///
/// How the export stores a chat: `mapping` is a tree of nodes
/// (`{ id, message?, parent?, children[] }`). Editing a message creates a new
/// branch. The visible thread is found by starting at `current_node` and
/// walking `parent` links back to the root, then reversing. Messages on the
/// other branches go into `Conversation.earlierMessages`.
///
/// Memory: exports can be hundreds of MB. Instead of turning the whole file
/// into Foundation objects at once, the parser finds where each conversation
/// starts and ends (`JSONArraySplitter`) and decodes **one conversation at a
/// time**, so only one conversation's objects are in memory at once.
/// For files, use `forEachConversation(contentsOf:)`: the file is memory-mapped
/// instead of copied into RAM.
public enum ChatGPTExportParser {

    /// Parses the whole export and returns every conversation.
    public static func parse(data: Data) throws -> [Conversation] {
        var conversations: [Conversation] = []
        try forEachConversation(in: data) { conversations.append($0) }
        return conversations
    }

    /// Parses an export file and returns every conversation.
    public static func parse(contentsOf url: URL) throws -> [Conversation] {
        var conversations: [Conversation] = []
        try forEachConversation(contentsOf: url) { conversations.append($0) }
        return conversations
    }

    /// Calls `body` once per conversation, in file order, without keeping
    /// earlier conversations around. Use this for very large exports.
    ///
    /// The file is memory-mapped, so its bytes are read from disk as needed
    /// instead of being copied into RAM. Errors reading the file are rethrown.
    public static func forEachConversation(
        contentsOf url: URL,
        firstNumber: Int = 0,
        _ body: (Conversation) throws -> Void
    ) throws {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        try forEachConversation(in: data, firstNumber: firstNumber, body)
    }

    /// Calls `body` once per conversation, in file order.
    ///
    /// `firstNumber`: chats without an id are called "conversation-0", "conversation-1", …
    /// For an export of several files, pass how many chats the files before this one had.
    ///
    /// Note: if the file is broken near the end, or a later chat turns out to be
    /// from DeepSeek, `body` may already have been called for the conversations
    /// before it when `ChatGPTExportParserError` is thrown.
    public static func forEachConversation(
        in data: Data,
        firstNumber: Int = 0,
        _ body: (Conversation) throws -> Void
    ) throws {
        let elementRanges: [Range<Data.Index>]
        do {
            elementRanges = try JSONArraySplitter.elementRanges(in: data)
        } catch JSONArraySplitter.SplitError.notAnArray {
            // Tell "valid JSON, but not a list" apart from "not JSON at all".
            if (try? JSONSerialization.jsonObject(with: data)) != nil {
                throw ChatGPTExportParserError.notAConversationList
            }
            throw ChatGPTExportParserError.invalidJSON
        } catch {
            throw ChatGPTExportParserError.invalidJSON
        }

        var number = firstNumber
        for range in elementRanges {
            let conversation: Conversation? = try withObjectPool {
                let element: Any
                do {
                    element = try LenientJSON.object(with: data[range])
                } catch {
                    throw ChatGPTExportParserError.invalidJSON
                }
                // Skip entries that are not objects instead of failing the whole file.
                guard let chat = element as? [String: Any] else { return nil }
                if DeepSeekFileCheck.isDeepSeekChat(chat) {
                    throw ChatGPTExportParserError.notAConversationList
                }
                return parseConversation(chat, fallbackID: "conversation-\(number)")
            }
            if let conversation {
                number += 1
                try body(conversation)
            }
        }
    }

    /// On Apple platforms, Foundation objects can stay alive until the
    /// surrounding autorelease pool is drained. Draining a pool per
    /// conversation keeps memory flat. Linux has no autorelease pools.
    private static func withObjectPool<T>(_ work: () throws -> T) throws -> T {
        #if canImport(ObjectiveC)
        return try autoreleasepool(invoking: work)
        #else
        return try work()
        #endif
    }

    // MARK: - Conversations

    private static func parseConversation(_ dict: [String: Any], fallbackID: String) -> Conversation {
        // Chats without an id get their own one. Else they would all be one chat in the report.
        let id = [dict["id"], dict["conversation_id"]].lazy.compactMap { $0 as? String }.first { !$0.isEmpty } ?? fallbackID
        let mapping = (dict["mapping"] as? [String: Any]) ?? [:]
        let nodeIDs = visibleThread(mapping: mapping, currentNode: dict["current_node"] as? String)

        let messages = nodeIDs.compactMap { message(nodeID: $0, mapping: mapping) }

        return Conversation(
            id: id,
            title: (dict["title"] as? String) ?? "",
            createdAt: date(dict["create_time"]),
            updatedAt: date(dict["update_time"]),
            messages: messages,
            earlierMessages: earlierMessages(mapping: mapping, visible: Set(nodeIDs)),
            uploads: uploads(mapping: mapping),
            hasUser: mapping.values.contains { node in
                ((node as? [String: Any])?["message"] as? [String: Any]).map { role($0) == .user } ?? false
            }
        )
    }

    /// The message of one node, or nil for nodes without a readable message (e.g. the root).
    private static func message(nodeID: String, mapping: [String: Any]) -> Message? {
        guard let node = mapping[nodeID] as? [String: Any],
              let message = node["message"] as? [String: Any] else { return nil }
        return parseMessage(message, fallbackID: nodeID)
    }

    /// Every message that is not on the visible thread, read with the same
    /// rules. The order is always the same: by date (undated first), then node id.
    ///
    /// Goes through the nodes as a flat list and never follows links, so
    /// loops and missing parents can't cause trouble.
    private static func earlierMessages(mapping: [String: Any], visible: Set<String>) -> [Message] {
        mapping.keys
            .filter { !visible.contains($0) }
            .compactMap { id in message(nodeID: id, mapping: mapping).map { (nodeID: id, message: $0) } }
            .sorted { a, b in
                let dateA = a.message.createdAt ?? .distantPast
                let dateB = b.message.createdAt ?? .distantPast
                return dateA != dateB ? dateA < dateB : a.nodeID < b.nodeID
            }
            .map(\.message)
    }

    /// Returns the node IDs of the visible thread, root first.
    private static func visibleThread(mapping: [String: Any], currentNode: String?) -> [String] {
        func node(_ id: String) -> [String: Any]? { mapping[id] as? [String: Any] }

        // Normal case: walk from current_node up to the root.
        if let start = currentNode, node(start) != nil {
            var path: [String] = []
            var visited = Set<String>() // protects against broken files with loops
            var cursor: String? = start
            while let id = cursor, let current = node(id), !visited.contains(id) {
                visited.insert(id)
                path.append(id)
                cursor = current["parent"] as? String
            }
            return path.reversed()
        }

        // Fallback when current_node is missing: start at a root (a node with
        // no parent) and keep following the newest child (see `newestChild`).
        let roots = mapping.keys.sorted().filter { id in
            guard let parent = node(id)?["parent"] as? String else { return true }
            return node(parent) == nil
        }
        guard let root = roots.first else { return [] }
        var path: [String] = []
        var visited = Set<String>()
        var cursor: String? = root
        while let id = cursor, let current = node(id), !visited.contains(id) {
            visited.insert(id)
            path.append(id)
            cursor = newestChild(of: current, mapping: mapping)
        }
        return path
    }

    /// The child whose message has the highest `create_time` (the latest edit).
    /// Children without a time count as oldest. On a tie, the one listed last wins.
    private static func newestChild(of node: [String: Any], mapping: [String: Any]) -> String? {
        let childIDs = ((node["children"] as? [Any]) ?? []).compactMap { $0 as? String }
        var best: String?
        var bestTime = -Double.infinity
        for id in childIDs {
            guard let child = mapping[id] as? [String: Any] else { continue }
            let message = child["message"] as? [String: Any]
            let time = date(message?["create_time"])?.timeIntervalSince1970 ?? -Double.infinity
            if best == nil || time >= bestTime {
                best = id
                bestTime = time
            }
        }
        return best
    }

    // MARK: - Messages

    private static func parseMessage(_ dict: [String: Any], fallbackID: String) -> Message? {
        if isHidden(dict) {
            return nil // hidden helper messages (e.g. system prompts) are not part of the chat
        }

        let text = extractText(dict["content"] as? [String: Any])
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil // empty messages, or messages with only images
        }

        return Message(
            id: (dict["id"] as? String) ?? fallbackID,
            role: role(dict),
            text: text,
            createdAt: date(dict["create_time"])
        )
    }

    /// The sender of a message, in any letter case.
    private static func role(_ message: [String: Any]) -> Role {
        ((message["author"] as? [String: Any])?["role"] as? String).flatMap { Role(rawValue: $0.lowercased()) } ?? .unknown
    }

    private static func isHidden(_ message: [String: Any]) -> Bool {
        let metadata = message["metadata"] as? [String: Any]
        return (metadata?["is_visually_hidden_from_conversation"] as? Bool) == true
    }

    /// Joins the text parts of a message, in order, one per line.
    ///
    /// A part is read when it is:
    /// - a plain string (typed text), or
    /// - an object with `content_type` "audio_transcription" and a string
    ///   `text` (words spoken in a voice chat).
    /// Every other part (images, audio file pointers, unknown objects) is
    /// ignored, even if it has a `text` key. Audio files are never read.
    private static func extractText(_ content: [String: Any]?) -> String {
        guard let content else { return "" }
        if let parts = content["parts"] as? [Any] {
            return parts.compactMap(partText).joined(separator: "\n")
        }
        // Some content types (e.g. "code") store a single "text" field instead.
        return (content["text"] as? String) ?? ""
    }

    /// The content type of a spoken-text part inside `parts`.
    static let transcriptionContentType = "audio_transcription"

    /// The text of one entry in `parts`, or nil if it holds no readable text.
    private static func partText(_ part: Any) -> String? {
        if let text = part as? String { return text }
        guard let object = part as? [String: Any],
              object["content_type"] as? String == transcriptionContentType,
              let text = object["text"] as? String,
              // Skip empty or blank transcriptions so they add no empty lines.
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return text
    }

    // MARK: - Uploads

    /// The photos and files in every user message of the chat, visible or not.
    /// Works on the raw messages, so a message with only a photo (which has no
    /// text and is skipped as a message) is included. Hidden messages are not.
    private static func uploads(mapping: [String: Any]) -> [Upload] {
        // Sorted, so the same export always gives the same list.
        mapping.keys.sorted().flatMap { nodeID -> [Upload] in
            guard let node = mapping[nodeID] as? [String: Any],
                  let message = node["message"] as? [String: Any],
                  role(message) == .user, !isHidden(message) else { return [] }
            let content = message["content"] as? [String: Any]
            let metadata = message["metadata"] as? [String: Any]
            let parts = (content?["parts"] as? [Any]) ?? []
            let attachments = (metadata?["attachments"] as? [Any]) ?? []
            return parts.compactMap(photo(part:)) + attachments.compactMap(upload(attachment:))
        }
    }

    /// The photo in one entry of `parts`, or nil for text, voice chat audio
    /// and everything else. `"sediment://file_1"` has the id `"file_1"`.
    private static func photo(part: Any) -> Upload? {
        guard let object = part as? [String: Any],
              object["content_type"] as? String == "image_asset_pointer" else { return nil }
        var id: String?
        if let pointer = object["asset_pointer"] as? String, let separator = pointer.range(of: "://") {
            id = String(pointer[separator.upperBound...])
        }
        return Upload(id: usableID(id), kind: .photo)
    }

    /// One entry of `metadata.attachments`, or nil if it is not an object.
    private static func upload(attachment: Any) -> Upload? {
        guard let object = attachment as? [String: Any] else { return nil }
        let isImage = (object["mime_type"] as? String)?.lowercased().hasPrefix("image/") ?? false
        return Upload(id: usableID(object["id"]), kind: isImage ? .photo : .file)
    }

    /// The id if it is a non-blank text, otherwise nil ("no id").
    private static func usableID(_ value: Any?) -> String? {
        guard let id = value as? String,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return id
    }

    // MARK: - Helpers

    /// 2000-01-01 00:00:00 UTC, in Unix seconds. Earlier times are not real chat dates.
    static let earliestSeconds: Double = 946_684_800
    /// 10000-01-01 00:00:00 UTC, in Unix seconds: the first moment that is too late.
    static let tooLateSeconds: Double = 253_402_300_800
    /// Whole numbers from here up are milliseconds (as seconds they would be in the year 5138 or later).
    static let firstMilliseconds: Double = 100_000_000_000
    /// The last millisecond of the year 9999.
    static let lastMilliseconds: Double = 253_402_300_799_999

    /// Converts a Unix time to a Date.
    /// - Seconds, whole or fractional (`1700000000.5`).
    /// - Whole numbers from 100000000000 to 253402300799999 are milliseconds.
    /// Null, missing, non-number, boolean, NaN, infinite, negative values and
    /// dates before the year 2000 or after 9999 become nil. A nil date never
    /// drops the message; the report just doesn't place it in a month.
    static func date(_ value: Any?) -> Date? {
        // JSON true/false also arrive as NSNumber (1/0): never treat them as times.
        guard let number = value as? NSNumber, !GrokExportParser.isJSONBoolean(number) else { return nil }
        var seconds = number.doubleValue
        guard seconds.isFinite, seconds >= 0 else { return nil }
        if seconds.rounded() == seconds, seconds >= firstMilliseconds, seconds <= lastMilliseconds {
            seconds /= 1000
        }
        guard seconds >= earliestSeconds, seconds < tooLateSeconds else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}
