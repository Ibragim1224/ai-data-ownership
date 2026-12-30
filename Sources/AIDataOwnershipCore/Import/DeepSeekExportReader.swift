import Foundation

/// Reads a DeepSeek data export fully on the device: the export ZIP, the
/// unzipped export folder, or a single `conversations.json` file. **The format
/// is unverified** (see `DeepSeekExportParser`).
///
/// There are two layouts. An export can have one of them or both:
/// - **Single file:** one `conversations.json` with a list of all chats.
///   ChatGPT and Claude use the same file name, so the content decides
///   (`DeepSeekExportParser.parseSingleFile`). Files are tried from the top-most
///   folder down, and only the first one with DeepSeek chats is read, so a
///   backup copy is not counted twice.
/// - **One file per chat:** the `chat_sessions/*.json` files,
///   found by folder and file name anywhere in the ZIP or folder (it may sit
///   one level down). If `chat_sessions` folders appear in several places
///   (for example a backup copy), only the top-most one is read, so chats are
///   not counted twice.
/// - **Both:** a chat that is in both is counted once. The copy with the newer
///   `updated_at` wins; on a tie or a missing date the `chat_sessions` file wins.
///   `chat_sessions` files are never merged with each other.
///
/// Rules for both layouts:
/// - `__MACOSX` folders, hidden files, symlinks and unsafe ZIP paths
///   (absolute, ".."): never read.
/// - ZIPs: files are unpacked **one at a time** into a private temp
///   file with a random name, parsed, and deleted right away, so memory stays
///   small on iPhone. `ZipExtractor`'s safety checks apply (size caps shared
///   across the whole ZIP, zip-bomb ratio, no "zip slip", CRC check).
/// - A file that can't be read (bad JSON, not UTF-8) is skipped and counted
///   in `DeepSeekExport.unreadableFileCount`; the scan goes on.
///   If there are such files and no chat could be read at all, the export is
///   damaged: `DeepSeekExportError.invalidJSON` is thrown. A broken
///   `conversations.json` is skipped as a whole.
/// - `chat_session_index.json`, next to `chat_sessions`, is an optional hint:
///   it only fills in a missing title or date. If it is missing, broken, or
///   does not match the session files, that is fine.
/// - **Never read:** `user.json` (account details: email, phone) and
///   `manifest.json`. No path written inside the export (such as
///   `export_path`) is ever followed.
/// No network calls and no logging.
public enum DeepSeekExportReader {

    /// The folder that holds one JSON file per chat.
    public static let sessionFolderName = "chat_sessions"

    /// The optional list of chats next to `chat_sessions`.
    public static let indexFileName = "chat_session_index.json"

    /// The file with all chats, in the single-file layout.
    public static let singleFileName = "conversations.json"

    /// Reads one export: a ZIP, an unzipped folder, or a `conversations.json`.
    /// Throws `DeepSeekExportError.noChatSessions` (also for a ChatGPT or Claude
    /// file), `DeepSeekExportError.invalidJSON` (at least one file was
    /// unreadable and no chat could be read), or
    /// a `ZipError` (`.notAZip` for a file that is not a ZIP or is cut off).
    public static func read(
        _ url: URL,
        tempDirectory: URL = ExportZipReader.defaultTempDirectory,
        limits: ZipLimits = .default
    ) throws -> DeepSeekExport {
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
            return try readFolder(url, limits: limits)
        }
        if looksLikeSingleFile(url) {
            return try readSingleFile(url, limits: limits)
        }
        return try readZip(url, tempDirectory: tempDirectory, limits: limits)
    }

    // MARK: - Single file

    /// True for a file that starts with "[" (a JSON list, whatever its name),
    /// or that is named `conversations.json` and is not a ZIP. Only the first
    /// bytes are read. Everything else goes to the ZIP reader.
    private static func looksLikeSingleFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4096) ?? Data() else { return false }
        if head.starts(with: Data("PK".utf8)) { return false }
        if isSingleFileName(url.lastPathComponent) { return true }

        let text = head.starts(with: [0xEF, 0xBB, 0xBF]) ? head.dropFirst(3) : head // byte order mark
        return text.first { ![0x20, 0x09, 0x0A, 0x0D].contains($0) } == UInt8(ascii: "[")
    }

    private static func readSingleFile(_ url: URL, limits: ZipLimits) throws -> DeepSeekExport {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        // Same size limits as for a ZIP.
        if UInt64(data.count) > min(limits.maxEntryBytes, limits.maxTotalBytes) { throw ZipError.tooLarge }

        var collector = Collector()
        collector.addSingleFile(data)
        return try collector.finish()
    }

    // MARK: - ZIP

    private static func readZip(_ zipURL: URL, tempDirectory: URL, limits: ZipLimits) throws -> DeepSeekExport {
        let handle = try ZipExtractor.open(zipURL)
        defer { try? handle.close() }
        let entries = try ZipExtractor.readCentralDirectory(handle, limits: limits)
            .filter { ZipExtractor.isUsable($0) && !isMacMetadata($0.path) }

        let sessions = sessionFiles(entries, path: \.path)
        let singleFiles = singleFiles(entries, path: \.path)
        guard !sessions.isEmpty || !singleFiles.isEmpty else { throw DeepSeekExportError.noChatSessions }
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        var budget = limits.maxTotalBytes   // shared by every file we unpack
        var collector = Collector()

        // The index is only a hint: any problem with it is ignored.
        if let indexPath = sessions.first.map({ indexPath(for: $0.path) }),
           let index = entries.first(where: { $0.path.lowercased() == indexPath.lowercased() }) {
            collector.hints = (try? withUnpacked(index, from: handle, tempDirectory: tempDirectory, limits: limits,
                                                 budget: &budget, Self.hints(from:))) ?? [:]
        }

        for entry in sessions {
            try withUnpacked(entry, from: handle, tempDirectory: tempDirectory, limits: limits, budget: &budget) {
                collector.addSession($0)
            }
        }
        try collector.addFirstSingleFile(of: singleFiles) { entry, collector in
            try withUnpacked(entry, from: handle, tempDirectory: tempDirectory, limits: limits, budget: &budget) {
                collector.addSingleFile($0)
            }
        }
        return try collector.finish()
    }

    /// Unpacks one entry to a temp file with our own random name (never the
    /// path from the ZIP), hands its memory-mapped bytes to `body`, and always
    /// deletes the temp file afterwards: on success, on error and on cancellation.
    private static func withUnpacked<T>(
        _ entry: ZipExtractor.Entry,
        from handle: FileHandle,
        tempDirectory: URL,
        limits: ZipLimits,
        budget: inout UInt64,
        _ body: (Data) throws -> T
    ) throws -> T {
        let destination = tempDirectory.appendingPathComponent("\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: destination) }
        _ = try ZipExtractor.extract(entry, from: handle, to: destination, limits: limits, totalBudget: &budget)
        return try body(Data(contentsOf: destination, options: .alwaysMapped))
    }

    // MARK: - Folder

    private static func readFolder(_ folder: URL, limits: ZipLimits) throws -> DeepSeekExport {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else {
            throw DeepSeekExportError.noChatSessions
        }
        let rootDepth = folder.standardizedFileURL.pathComponents.count

        var files: [(url: URL, path: String, size: Int)] = []
        var seen: UInt64 = 0
        for case let url as URL in walker {
            // Bounded, like the ZIP entry limit, so a huge folder can't hang the import.
            seen += 1
            if seen > limits.maxEntryCount { throw ZipError.tooManyEntries }

            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true { continue } // never follow links out of the folder
            guard values?.isRegularFile == true else { continue }
            let relative = url.standardizedFileURL.pathComponents.dropFirst(rootDepth).joined(separator: "/")
            if isMacMetadata(relative) { continue }
            files.append((url, relative, values?.fileSize ?? 0))
        }

        let sessions = sessionFiles(files, path: \.path)
        let singleFiles = singleFiles(files, path: \.path)
        guard !sessions.isEmpty || !singleFiles.isEmpty else { throw DeepSeekExportError.noChatSessions }
        var collector = Collector()

        // Same size limits as for a ZIP.
        var budget = limits.maxTotalBytes
        func checkSize(_ size: Int) throws {
            let size = UInt64(max(size, 0))
            if size > limits.maxEntryBytes || size > budget { throw ZipError.tooLarge }
            budget -= size
        }

        if let indexPath = sessions.first.map({ indexPath(for: $0.path) }),
           let index = files.first(where: { $0.path.lowercased() == indexPath.lowercased() }),
           (try? checkSize(index.size)) != nil,
           let data = try? Data(contentsOf: index.url, options: .alwaysMapped) {
            collector.hints = Self.hints(from: data)
        }

        // `try?`: a file that can't be opened (e.g. no permission) is counted as unreadable.
        for file in sessions {
            try checkSize(file.size)
            collector.addSession(try? Data(contentsOf: file.url, options: .alwaysMapped))
        }
        try collector.addFirstSingleFile(of: singleFiles) { file, collector in
            try checkSize(file.size)
            collector.addSingleFile(try? Data(contentsOf: file.url, options: .alwaysMapped))
        }
        return try collector.finish()
    }

    // MARK: - Picking files

    /// The session files to read, sorted by path: `.json` files directly
    /// inside a `chat_sessions` folder (any letter case), from the top-most
    /// such folder only. `user.json` and hidden files are never picked.
    static func sessionFiles<T>(_ items: [T], path: (T) -> String) -> [T] {
        var byFolder: [String: [(item: T, path: String)]] = [:]
        for item in items {
            let parts = split(path(item))
            guard parts.count >= 2, parts[parts.count - 2].lowercased() == sessionFolderName else { continue }
            let name = parts[parts.count - 1].lowercased()
            guard name.hasSuffix(".json"), !name.hasPrefix("."), name != "user.json" else { continue }
            byFolder[parts.dropLast().joined(separator: "/"), default: []].append((item, path(item)))
        }
        // Fewest folder levels first; ties: shorter path, then alphabetical.
        guard let top = byFolder.keys.min(by: {
            (split($0).count, $0.count, $0) < (split($1).count, $1.count, $1)
        }) else { return [] }

        var seenPaths = Set<String>()
        return byFolder[top, default: []]
            .sorted { $0.path < $1.path }
            .filter { seenPaths.insert($0.path).inserted } // a ZIP can list a path twice
            .map(\.item)
    }

    /// Every `conversations.json` (any letter case), top-most folder first;
    /// ties: shorter path, then alphabetical. One directly inside a
    /// `chat_sessions` folder is a session file, so it is left out here.
    static func singleFiles<T>(_ items: [T], path: (T) -> String) -> [T] {
        var seenPaths = Set<String>()
        return items
            .map { (item: $0, path: path($0), parts: split(path($0))) }
            .filter { isSingleFileName($0.parts.last ?? "") && $0.parts.dropLast().last?.lowercased() != sessionFolderName }
            .sorted { ($0.parts.count, $0.path.count, $0.path) < ($1.parts.count, $1.path.count, $1.path) }
            .filter { seenPaths.insert($0.path).inserted } // a ZIP can list a path twice
            .map(\.item)
    }

    private static func isSingleFileName(_ name: String) -> Bool {
        name.lowercased() == singleFileName
    }

    /// Where the index file would be: next to the `chat_sessions` folder
    /// that holds `sessionPath`.
    static func indexPath(for sessionPath: String) -> String {
        (split(sessionPath).dropLast(2) + [indexFileName]).joined(separator: "/")
    }

    /// True for anything inside a macOS "__MACOSX" metadata folder.
    static func isMacMetadata(_ path: String) -> Bool {
        split(path).contains("__MACOSX")
    }

    private static func split(_ path: String) -> [String] {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
    }

    // MARK: - Index hints

    /// Title and dates from `chat_session_index.json`, by session id.
    struct Hint {
        var title: String?
        var createdAt: Date?
        var updatedAt: Date?
    }

    /// Reads the index loosely: a list of `{id, title, inserted_at, updated_at}`,
    /// or an object holding such lists. Anything else gives no hints.
    static func hints(from data: Data) -> [String: Hint] {
        let body = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        guard let json = try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed) else { return [:] }
        var lists: [[Any]] = []
        if let list = json as? [Any] {
            lists = [list]
        } else if let object = json as? [String: Any] {
            lists = object.values.compactMap { $0 as? [Any] }
        }

        var hints: [String: Hint] = [:]
        for case let item as [String: Any] in lists.joined() {
            guard let id = DeepSeekExportParser.idString(item["id"]), hints[id] == nil else { continue }
            let title = item["title"] as? String
            hints[id] = Hint(title: title?.isEmpty == false ? title : nil,
                             createdAt: DeepSeekExportParser.date(item["inserted_at"]),
                             updatedAt: DeepSeekExportParser.date(item["updated_at"]))
        }
        return hints
    }

    // MARK: - Collecting chats

    /// Parses files one by one and keeps the chats and the counts.
    private struct Collector {
        typealias ReadChat = DeepSeekExportParser.ReadChat

        /// Only used for session files, which the index belongs to.
        var hints: [String: Hint] = [:]
        private var unreadableFileCount = 0
        /// True once a `conversations.json` with DeepSeek chats was read.
        private var foundSingleFile = false
        private var foundSession = false
        private var withoutIDCount = 0
        private var sessions: [ReadChat] = []
        private var singleFileChats: [ReadChat] = []

        /// Adds one `chat_sessions/<id>.json` file (nil = it could not be opened).
        mutating func addSession(_ data: Data?) {
            guard let data else { unreadableFileCount += 1; return }
            do {
                var counts = DeepSeekExport()
                let conversation = try DeepSeekExportParser.parseSession(data: data, counts: &counts)
                foundSession = true
                if let conversation {
                    sessions.append(ReadChat(conversation: filled(conversation), counts: counts))
                } else {
                    withoutIDCount += 1
                }
            } catch {
                unreadableFileCount += 1 // bad JSON, not UTF-8, wrong shape
            }
        }

        /// Goes through the `conversations.json` files and stops at the first
        /// one with DeepSeek chats. `read` opens one file and adds it.
        ///
        /// A file that breaks a safety rule (too large, zip bomb, ...) is never
        /// read. That stops the import, unless session files were already read:
        /// then it only counts as one unreadable file, and no more are tried.
        mutating func addFirstSingleFile<File>(
            of files: [File], read: (File, inout Collector) throws -> Void
        ) throws {
            do {
                for file in files where !foundSingleFile { try read(file, &self) }
            } catch let error as ZipError {
                if sessions.isEmpty { throw error }
                unreadableFileCount += 1
            }
        }

        /// Adds one `conversations.json` (nil = it could not be opened). A
        /// file from another app is ignored.
        mutating func addSingleFile(_ data: Data?) {
            guard let data else { unreadableFileCount += 1; return }
            do {
                guard let file = try DeepSeekExportParser.parseSingleFile(data: data) else { return }
                foundSingleFile = true
                singleFileChats = file.chats
                withoutIDCount += file.withoutIDCount
            } catch {
                unreadableFileCount += 1
            }
        }

        /// The result, once every file was added. Throws when no chat was
        /// read and a file was unreadable, or when no file had the right
        /// layout: an empty result would look as if the user had no messages.
        /// A valid chat with no messages counts as read.
        func finish() throws -> DeepSeekExport {
            let chats = mergedChats()
            if chats.isEmpty && unreadableFileCount > 0 { throw DeepSeekExportError.invalidJSON }
            guard foundSession || foundSingleFile else { throw DeepSeekExportError.noChatSessions }

            var export = DeepSeekExport(sessionsWithoutIDCount: withoutIDCount, unreadableFileCount: unreadableFileCount)
            for chat in chats {
                export.conversations.append(chat.conversation)
                export.thinkingFragmentCount += chat.counts.thinkingFragmentCount
                export.skippedFragmentCount += chat.counts.skippedFragmentCount
                export.attachmentFileNames += chat.counts.attachmentFileNames
            }
            return export
        }

        /// Session files first, then the chats that are only in
        /// `conversations.json`. Session files are never merged with each
        /// other, also when two have the same id. A chat from
        /// `conversations.json` whose id is already there is left out, or takes
        /// the place of that copy when both have a date and it is newer.
        private func mergedChats() -> [ReadChat] {
            var result = sessions
            // The newest copy of each id. A copy without a date can't be replaced.
            var newest: [String: (index: Int, date: Date)] = [:]
            for (index, chat) in sessions.enumerated() {
                let date = chat.conversation.updatedAt ?? .distantFuture
                if let known = newest[chat.conversation.id], known.date >= date { continue }
                newest[chat.conversation.id] = (index, date)
            }

            for chat in singleFileChats {
                guard chat.hasID else { result.append(chat); continue }
                let id = chat.conversation.id
                if let known = newest[id] {
                    guard let date = chat.conversation.updatedAt, date > known.date else { continue }
                    result[known.index] = chat
                    newest[id] = (known.index, date)
                } else {
                    newest[id] = (result.count, chat.conversation.updatedAt ?? .distantFuture)
                    result.append(chat)
                }
            }
            return result
        }

        /// Fills a missing title or date from the index.
        private func filled(_ conversation: Conversation) -> Conversation {
            guard let hint = hints[conversation.id] else { return conversation }
            return Conversation(
                id: conversation.id,
                title: conversation.title.isEmpty ? (hint.title ?? "") : conversation.title,
                createdAt: conversation.createdAt ?? hint.createdAt,
                updatedAt: conversation.updatedAt ?? hint.updatedAt,
                messages: conversation.messages
            )
        }
    }
}

// MARK: - One call from export to report

extension AIDataOwnershipCore {

    /// Reads a DeepSeek export (ZIP, unzipped folder, or `conversations.json`), scans it with
    /// `detectors` and builds a `ScanReport` with `source` "deepseek".
    ///
    /// THINK (reasoning) text is an assistant message (see
    /// `DeepSeekExportParser`), so it is only scanned when
    /// `includeAssistantMessages` is true. Use `DeepSeekExportReader` directly
    /// for the skipped and unreadable counts.
    /// Throws `DeepSeekExportError` or `ZipError` if the export can't be read.
    public static func scanDeepSeekExport(
        contentsOf url: URL,
        detectors: [any Detector] = defaultDetectors,
        includeAssistantMessages: Bool = false,
        calendar: Calendar = ScanReport.utcCalendar,
        tempDirectory: URL = ExportZipReader.defaultTempDirectory
    ) throws -> ScanReport {
        let export = try DeepSeekExportReader.read(url, tempDirectory: tempDirectory)
        let scanner = Scanner(detectors: detectors, includeAssistantMessages: includeAssistantMessages)
        return ScanReport(
            conversations: export.conversations,
            findings: scanner.scan(export.conversations),
            source: DeepSeekExportParser.source,
            includesAssistantMessages: includeAssistantMessages,
            calendar: calendar,
            // Mask titles with the same detectors that scanned the messages.
            titleDetectors: detectors
        )
    }
}
