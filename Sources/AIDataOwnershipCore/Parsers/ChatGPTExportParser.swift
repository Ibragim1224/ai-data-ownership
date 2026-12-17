import Foundation

/// Errors thrown by `ChatGPTExportParser`.
public enum ChatGPTExportParserError: Error, Equatable {
    /// The data is not valid JSON.
    case invalidJSON
    /// The JSON is valid, but the top level is not an array of conversations.
    case notAConversationList
}

/// Reads the official ChatGPT data export (`conversations.json`).
///
/// The format is not documented as a stable API, so the parser is tolerant:
/// missing, null, or unexpected fields are skipped instead of crashing.
/// Only data that is not JSON at all (or not a list) throws an error.
///
/// How the export stores a chat: `mapping` is a tree of nodes
/// (`{ id, message?, parent?, children[] }`). Editing a message creates a new
/// branch. The visible thread is found by starting at `current_node` and
/// walking `parent` links back to the root, then reversing.
public enum ChatGPTExportParser {

    public static func parse(data: Data) throws -> [Conversation] {
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ChatGPTExportParserError.invalidJSON
        }
        guard let items = json as? [Any] else {
            throw ChatGPTExportParserError.notAConversationList
        }
        // Skip entries that are not objects instead of failing the whole file.
        return items.compactMap { item in
            (item as? [String: Any]).map(parseConversation)
        }
    }

    // MARK: - Conversations

    private static func parseConversation(_ dict: [String: Any]) -> Conversation {
        let id = (dict["id"] as? String) ?? (dict["conversation_id"] as? String) ?? ""
        let mapping = (dict["mapping"] as? [String: Any]) ?? [:]
        let nodeIDs = visibleThread(mapping: mapping, currentNode: dict["current_node"] as? String)

        let messages = nodeIDs.compactMap { nodeID -> Message? in
            guard let node = mapping[nodeID] as? [String: Any],
                  let message = node["message"] as? [String: Any] else {
                return nil // nodes without a message (e.g. the root) are skipped
            }
            return parseMessage(message, fallbackID: nodeID)
        }

        return Conversation(
            id: id,
            title: (dict["title"] as? String) ?? "",
            createdAt: date(dict["create_time"]),
            updatedAt: date(dict["update_time"]),
            messages: messages
        )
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
        // no parent) and keep following the newest (last) child.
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
            cursor = (current["children"] as? [Any])?.compactMap { $0 as? String }.last
        }
        return path
    }

    // MARK: - Messages

    private static func parseMessage(_ dict: [String: Any], fallbackID: String) -> Message? {
        let metadata = dict["metadata"] as? [String: Any]
        if (metadata?["is_visually_hidden_from_conversation"] as? Bool) == true {
            return nil // hidden helper messages (e.g. system prompts) are not part of the chat
        }

        let text = extractText(dict["content"] as? [String: Any])
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil // empty messages, or messages with only images
        }

        let author = dict["author"] as? [String: Any]
        let role = (author?["role"] as? String).flatMap(Role.init(rawValue:)) ?? .unknown

        return Message(
            id: (dict["id"] as? String) ?? fallbackID,
            role: role,
            text: text,
            createdAt: date(dict["create_time"])
        )
    }

    /// Joins the string parts of a message. Non-text parts (like images,
    /// which are stored as objects) are ignored.
    private static func extractText(_ content: [String: Any]?) -> String {
        guard let content else { return "" }
        if let parts = content["parts"] as? [Any] {
            return parts.compactMap { $0 as? String }.joined(separator: "\n")
        }
        // Some content types (e.g. "code") store a single "text" field instead.
        return (content["text"] as? String) ?? ""
    }

    // MARK: - Helpers

    /// Converts Unix seconds (whole or fractional) to a Date. Null, missing,
    /// or non-number values become nil.
    private static func date(_ value: Any?) -> Date? {
        guard let number = value as? NSNumber, !(value is Bool) else { return nil }
        return Date(timeIntervalSince1970: number.doubleValue)
    }
}
