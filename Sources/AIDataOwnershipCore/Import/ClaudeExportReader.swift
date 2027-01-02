import Foundation

/// Reads a Claude data export fully on the device: a `conversations.json`
/// file, a ZIP, or several of them (for example an export split into parts).
///
/// - ZIPs: every `conversations*.json` in any folder is unpacked, using
///   `ExportZipReader`'s safety checks (size caps, zip-bomb ratio, no
///   "zip slip", temp files always deleted). Other files such as `users.json`,
///   `projects.json` or memories are never unpacked or read.
/// - Several inputs (or several files in one ZIP) are merged and
///   de-duplicated by conversation `uuid`, so the same chat is never counted
///   twice. When a uuid repeats, the copy with the newer `updated_at` wins
///   (on a tie or a missing date the first copy stays), in the first copy's place.
///   Conversations without a uuid can't be matched and are all kept, each with
///   a number of its own as its id.
/// - A manifest file (the "download list" with links) gives
///   `ClaudeExportParserError.manifestInsteadOfData`. Links are never opened.
/// No network calls and no logging.
public enum ClaudeExportReader {

    /// True for names like "conversations.json" or "conversations-001.json"
    /// (any letter case): the name starts with "conversations" and ends with ".json".
    public static func isConversationFileName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("conversations") && lower.hasSuffix(".json")
    }

    /// Reads one file (JSON or ZIP).
    public static func read(
        _ url: URL,
        tempDirectory: URL = ExportZipReader.defaultTempDirectory,
        limits: ZipLimits = .default
    ) throws -> ClaudeExport {
        try read([url], tempDirectory: tempDirectory, limits: limits)
    }

    /// Reads several files (JSON or ZIP, in any mix) and merges them.
    /// `skippedBlockCount` counts every file read, before de-duplication.
    public static func read(
        _ urls: [URL],
        tempDirectory: URL = ExportZipReader.defaultTempDirectory,
        limits: ZipLimits = .default
    ) throws -> ClaudeExport {
        var merger = Merger()
        for url in urls {
            if try isZip(url) {
                try ExportZipReader.withFiles(from: url, tempDirectory: tempDirectory, limits: limits,
                                              pick: conversationEntries) { files in
                    for file in files {
                        merger.skipped += try ClaudeExportParser.forEachConversation(contentsOf: file) { merger.add($0) }
                    }
                }
            } else {
                merger.skipped += try ClaudeExportParser.forEachConversation(contentsOf: url) { merger.add($0) }
            }
        }
        return ClaudeExport(conversations: merger.conversations, skippedBlockCount: merger.skipped)
    }

    /// Merges conversation lists and removes repeats by uuid (rules above).
    public static func merge(_ lists: [[Conversation]]) -> [Conversation] {
        var merger = Merger()
        for list in lists { list.forEach { merger.add($0) } }
        return merger.conversations
    }

    // MARK: - Internals

    /// The conversation files to unpack from a ZIP: all matches in all
    /// folders (repeats are removed later by uuid), sorted by path.
    static func conversationEntries(in entries: [ZipExtractor.Entry]) -> [ZipExtractor.Entry] {
        var seenPaths = Set<String>()
        return entries
            .filter { ZipExtractor.isUsable($0) && isConversationFileName($0.fileName) }
            .sorted { $0.path < $1.path }
            .filter { seenPaths.insert($0.path).inserted } // a ZIP can list a path twice
    }

    /// Checks the first bytes for the ZIP signature ("PK" + 3,4 / 5,6 / 7,8).
    static func isZip(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = [UInt8](try handle.read(upToCount: 4) ?? Data())
        guard head.count == 4, head[0] == 0x50, head[1] == 0x4B else { return false }
        return (head[2], head[3]) == (3, 4) || (head[2], head[3]) == (5, 6) || (head[2], head[3]) == (7, 8)
    }

    /// Collects conversations and keeps one copy per uuid.
    private struct Merger {
        var conversations: [Conversation] = []
        var skipped = 0
        /// Chats from all files, with repeats. A chat without a uuid gets this number
        /// in its id, so it is never taken for a chat of another file or list.
        private var added = 0
        private var indexByID: [String: Int] = [:]

        /// "conversation-3": the name of `ClaudeExportParser` for a chat without a uuid.
        private func isOnlyNumber(_ id: String) -> Bool {
            id.isEmpty || id.hasPrefix("conversation-") && id.dropFirst("conversation-".count).allSatisfy(\.isNumber)
        }

        mutating func add(_ conversation: Conversation) {
            defer { added += 1 }
            guard !isOnlyNumber(conversation.id) else {
                conversations.append(Conversation(
                    id: "conversation-\(added)", title: conversation.title, createdAt: conversation.createdAt, updatedAt: conversation.updatedAt,
                    messages: conversation.messages, earlierMessages: conversation.earlierMessages, uploads: conversation.uploads, hasUser: conversation.hasUser))
                return
            }
            guard let index = indexByID[conversation.id] else {
                indexByID[conversation.id] = conversations.count
                conversations.append(conversation)
                return
            }
            // Same chat again: keep the newer copy.
            if let new = conversation.updatedAt, let old = conversations[index].updatedAt, new > old {
                conversations[index] = conversation
            } else if conversations[index].updatedAt == nil, conversation.updatedAt != nil {
                conversations[index] = conversation
            }
        }
    }
}
