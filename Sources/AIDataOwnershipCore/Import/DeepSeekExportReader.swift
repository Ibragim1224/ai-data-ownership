import Foundation

/// Reads a DeepSeek data export fully on the device: the export ZIP or the
/// unzipped export folder. **The format is unverified** (see
/// `DeepSeekExportParser`).
///
/// - The chats are the `chat_sessions/*.json` files (one file per chat),
///   found by folder and file name anywhere in the ZIP or folder (it may sit
///   one level down). If `chat_sessions` folders appear in several places
///   (for example a backup copy), only the top-most one is read, so chats are
///   not counted twice. `__MACOSX` folders, hidden files, symlinks and
///   unsafe ZIP paths (absolute, ".."): never read.
/// - ZIPs: session files are unpacked **one at a time** into a private temp
///   file with a random name, parsed, and deleted right away, so memory stays
///   small on iPhone. `ZipExtractor`'s safety checks apply (size caps shared
///   across the whole ZIP, zip-bomb ratio, no "zip slip", CRC check).
/// - A session file that can't be read (bad JSON, not UTF-8) is skipped and
///   counted in `DeepSeekExport.unreadableFileCount`; the scan goes on.
///   If there are such files and no chat could be read at all, the export is
///   damaged: `DeepSeekExportError.invalidJSON` is thrown.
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

    /// Reads one export: a ZIP or an unzipped folder.
    /// Throws `DeepSeekExportError.noChatSessions`, `DeepSeekExportError.invalidJSON`
    /// (at least one session file was unreadable and no chat could be read), or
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
        return try readZip(url, tempDirectory: tempDirectory, limits: limits)
    }

    // MARK: - ZIP

    private static func readZip(_ zipURL: URL, tempDirectory: URL, limits: ZipLimits) throws -> DeepSeekExport {
        let handle = try ZipExtractor.open(zipURL)
        defer { try? handle.close() }
        let entries = try ZipExtractor.readCentralDirectory(handle, limits: limits)
            .filter { ZipExtractor.isUsable($0) && !isMacMetadata($0.path) }

        let sessions = sessionFiles(entries, path: \.path)
        guard !sessions.isEmpty else { throw DeepSeekExportError.noChatSessions }
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        var budget = limits.maxTotalBytes   // shared by every file we unpack

        // The index is only a hint: any problem with it is ignored.
        var hints: [String: Hint] = [:]
        let indexPath = indexPath(for: sessions[0].path)
        if let index = entries.first(where: { $0.path.lowercased() == indexPath.lowercased() }) {
            hints = (try? withUnpacked(index, from: handle, tempDirectory: tempDirectory, limits: limits,
                                       budget: &budget, Self.hints(from:))) ?? [:]
        }

        var collector = Collector(hints: hints)
        for entry in sessions {
            try withUnpacked(entry, from: handle, tempDirectory: tempDirectory, limits: limits, budget: &budget) {
                collector.add($0)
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
        guard !sessions.isEmpty else { throw DeepSeekExportError.noChatSessions }

        // Same size limits as for a ZIP.
        var budget = limits.maxTotalBytes
        func checkSize(_ size: Int) throws {
            let size = UInt64(max(size, 0))
            if size > limits.maxEntryBytes || size > budget { throw ZipError.tooLarge }
            budget -= size
        }

        var hints: [String: Hint] = [:]
        let indexPath = indexPath(for: sessions[0].path)
        if let index = files.first(where: { $0.path.lowercased() == indexPath.lowercased() }),
           (try? checkSize(index.size)) != nil,
           let data = try? Data(contentsOf: index.url, options: .alwaysMapped) {
            hints = Self.hints(from: data)
        }

        var collector = Collector(hints: hints)
        for file in sessions {
            try checkSize(file.size)
            let data: Data
            do {
                data = try Data(contentsOf: file.url, options: .alwaysMapped)
            } catch {
                collector.export.unreadableFileCount += 1 // e.g. no permission
                continue
            }
            collector.add(data)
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

    // MARK: - Collecting sessions

    /// Parses session files one by one and keeps the counts.
    private struct Collector {
        let hints: [String: Hint]
        var export = DeepSeekExport()

        mutating func add(_ data: Data) {
            do {
                guard let conversation = try DeepSeekExportParser.parseSession(data: data, counts: &export) else { return }
                export.conversations.append(filled(conversation))
            } catch {
                export.unreadableFileCount += 1 // bad JSON, not UTF-8, wrong shape
            }
        }

        /// The result, once every file was added. Throws when files were
        /// unreadable and no chat was read: an empty result would look as if
        /// the user had no messages. A valid chat with no messages counts as read.
        func finish() throws -> DeepSeekExport {
            if export.conversations.isEmpty && export.unreadableFileCount > 0 {
                throw DeepSeekExportError.invalidJSON
            }
            return export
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

    /// Reads a DeepSeek export (ZIP or unzipped folder), scans it with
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
