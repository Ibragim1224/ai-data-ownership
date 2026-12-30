import Foundation

// The second DeepSeek export layout: one `conversations.json` with a list of
// all chats. UNVERIFIED third-party knowledge, like the first layout (see the
// note at the top of DeepSeekExportParser.swift), so every field is optional.
//
// Expected shape:
//   [ { "id", "title", "inserted_at", "updated_at",
//       "mapping": { "<key>": { "id", "parent", "children",
//                               "message": { "model", "inserted_at",
//                                            "fragments": [ { "type", "content" } ] } } } } ]
//
// What is different from `chat_sessions/<id>.json`:
// - A message has no `role`. The fragment type tells who wrote the text:
//   REQUEST is the user; RESPONSE and TEMPLATE_RESPONSE are the assistant.
// - The messages are a dictionary, which has no order. The keys are sorted
//   (numbers as numbers), so the result is the same every time. The key is
//   the message id.
// - A FILE fragment can hold its names in a list: `files: [{ "file_name" }]`.
extension DeepSeekExportParser {

    /// One chat with its own counts, so a chat that is replaced by a newer
    /// copy takes its counts with it.
    struct ReadChat {
        var conversation: Conversation
        /// False when the file gives no `id` and we made one up. Such a chat
        /// can't be matched with other copies.
        var hasID = true
        /// Only the fragment counts and file names are used.
        var counts = DeepSeekExport()
    }

    /// Every chat of one `conversations.json`.
    struct SingleFile {
        var chats: [ReadChat] = []
        /// Chats that were skipped: no `id` and no text.
        var withoutIDCount = 0
    }

    /// Reads one `conversations.json`. Only one chat at a time is decoded.
    ///
    /// ChatGPT and Claude use the same file name, so the content decides:
    /// returns nil when no chat in the file is in DeepSeek's layout.
    /// Throws `.invalidJSON` when any part of the file is broken or cut off.
    static func parseSingleFile(data: Data) throws -> SingleFile? {
        let ranges: [Range<Data.Index>]
        do {
            ranges = try JSONArraySplitter.elementRanges(in: data)
        } catch JSONArraySplitter.SplitError.notAnArray {
            _ = try withObjectPool { try decode(data) } // throws when it is not JSON at all
            return nil
        } catch {
            throw DeepSeekExportError.invalidJSON
        }

        var file = SingleFile()
        var isDeepSeek = false
        for (index, range) in ranges.enumerated() {
            try withObjectPool {
                guard let chat = try decode(data[range]) as? [String: Any] else { return }
                let mapping = (chat["mapping"] as? [String: Any]) ?? [:]
                if !isDeepSeek { isDeepSeek = mapping.values.contains(where: isDeepSeekNode) }
                add(chat, mapping: mapping, index: index, to: &file)
            }
        }
        return isDeepSeek ? file : nil
    }

    /// True when the node's message has a `fragments` list. ChatGPT messages
    /// have an `author` and a `content` object instead.
    private static func isDeepSeekNode(_ node: Any) -> Bool {
        guard let message = (node as? [String: Any])?["message"] as? [String: Any] else { return false }
        return message["fragments"] is [Any]
            && !(message["author"] is [String: Any])
            && !(message["content"] is [String: Any])
    }

    /// Reads one chat, with every branch of its tree, and adds it to `file`.
    private static func add(_ chat: [String: Any], mapping: [String: Any], index: Int, to file: inout SingleFile) {
        var counts = DeepSeekExport()
        var nodes: [Node] = []
        for (position, key) in sortedKeys(mapping).enumerated() {
            guard let node = mapping[key] as? [String: Any] else { continue }
            nodes.append(parseNode(node, key: key, position: position, counts: &counts))
        }

        // A chat without an id is still read, so no text is missed.
        let id = idString(chat["id"])
        let conversation = conversation(id: id ?? "conversation-\(index)", session: chat, nodes: nodes)
        if id == nil && conversation.messages.isEmpty {
            file.withoutIDCount += 1
        } else {
            file.chats.append(ReadChat(conversation: conversation, hasID: id != nil, counts: counts))
        }
    }

    /// One entry of `mapping`. An entry without a message (`null`) is kept as
    /// an empty node, because it still links its replies to the tree.
    private static func parseNode(
        _ dict: [String: Any], key: String, position: Int, counts: inout DeepSeekExport
    ) -> Node {
        let message = (dict["message"] as? [String: Any]) ?? [:]
        let fragments = readFragments(message["fragments"], counts: &counts, fileNames: fileNames)
        func text(isRequest: Bool) -> String {
            fragments.text.filter { $0.isRequest == isRequest }.map(\.content).joined(separator: "\n")
        }
        let request = text(isRequest: true)
        let response = text(isRequest: false)
        let isUser = !isBlank(request)
        return Node(
            id: key,
            parentID: idString(dict["parent"]),
            role: isUser ? .user : .assistant,
            text: isUser ? request : response,
            reply: isUser ? response : "",
            thinking: fragments.thinking.joined(separator: "\n"),
            date: date(message["inserted_at"]),
            fileIndex: position
        )
    }

    /// The names in a FILE fragment: from its `files` list and from the
    /// fragment itself (once, when both are the same). Nothing else is kept.
    private static func fileNames(_ fragment: [String: Any]) -> [String] {
        let files = (fragment["files"] as? [Any]) ?? []
        var names = files.compactMap { ($0 as? [String: Any]).flatMap(fileName) }
        if let name = fileName(fragment), !names.contains(name) { names.append(name) }
        return names
    }

    /// The keys of `mapping` in a fixed order: whole numbers first, by value
    /// ("2" before "10"), then all other keys by their characters.
    static func sortedKeys(_ mapping: [String: Any]) -> [String] {
        // Digits without leading zeros: the longer one is the bigger number.
        // This also works for numbers that are too big for Int.
        let keys = mapping.keys.map { key -> (key: String, digits: Substring?) in
            let isNumber = !key.isEmpty && key.utf8.allSatisfy { (0x30...0x39).contains($0) }
            return (key, isNumber ? key.drop { $0 == "0" } : nil)
        }
        return keys.sorted { a, b in
            switch (a.digits, b.digits) {
            case let (x?, y?) where x != y: return (x.utf8.count, x) < (y.utf8.count, y)
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.key < b.key
            }
        }.map(\.key)
    }
}
