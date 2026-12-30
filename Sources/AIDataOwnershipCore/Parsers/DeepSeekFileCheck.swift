import Foundation

/// Spots a DeepSeek `conversations.json` that was given to another parser.
///
/// Some DeepSeek exports use the same file name and the same `mapping` tree
/// as ChatGPT, but store the text in `fragments`. The ChatGPT and Claude
/// parsers find no text there, so without this check the user would see empty
/// chats instead of an error. The format is unverified third-party knowledge.
enum DeepSeekFileCheck {

    /// True only on positive proof: at least one `mapping.*.message` has a
    /// `fragments` list and has neither an `author` nor a `content` key.
    ///
    /// Everything else gives false: no mapping, no messages, missing fields.
    /// A key with the value null counts as present, so when in doubt the
    /// file is read as before.
    static func isDeepSeekChat(_ chat: [String: Any]) -> Bool {
        guard let mapping = chat["mapping"] as? [String: Any] else { return false }
        return mapping.values.contains { node in
            guard let message = (node as? [String: Any])?["message"] as? [String: Any] else { return false }
            return message["fragments"] is [Any]
                && message["author"] == nil
                && message["content"] == nil
        }
    }
}
