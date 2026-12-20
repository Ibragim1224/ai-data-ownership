import Foundation

/// Reads a ChatGPT export ZIP fully on the device.
///
/// It unpacks only the conversation file(s), `conversations.json` or
/// `conversations-000.json`, `conversations-001.json`, ... (newer exports split
/// the chats into numbered files), into a private temporary folder. Every
/// other entry (images, chat.html, ...) is ignored and never unpacked.
///
/// Safety rules (see `ZipLimits` for the numbers):
/// - entries with absolute paths, ".." parts, or symlinks are skipped;
/// - temp files get our own random names (a UUID), never the path from the ZIP;
/// - size caps per file and for all files together, a zip-bomb ratio limit,
///   and a limit on the number of entries; bytes are counted while writing;
/// - the CRC-32 checksum of every file is verified;
/// - temp files are deleted on every error and on cancellation.
/// No network calls and no logging.
public enum ExportZipReader {

    /// The folder for unpacked files: `<system temp>/ai-data-ownership-import`.
    /// `removeLeftovers()` clears it, so call that at app launch.
    public static var defaultTempDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-data-ownership-import", isDirectory: true)
    }

    /// True for "conversations.json" and "conversations-<digits>.json".
    public static func isConversationFileName(_ name: String) -> Bool {
        conversationFileNumber(name) != nil
    }

    /// Unpacks the conversation file(s) from `zipURL` into `tempDirectory`.
    ///
    /// Returns the temp file URLs in reading order (`conversations.json` first,
    /// then numbered files by number). The caller owns the files and must
    /// delete them; `withConversationFiles` does that for you.
    /// Throws `ZipError.entryNotFound` when the ZIP has no conversation file.
    public static func extractConversationFiles(
        from zipURL: URL,
        to tempDirectory: URL = defaultTempDirectory,
        limits: ZipLimits = .default
    ) throws -> [URL] {
        try extractFiles(from: zipURL, to: tempDirectory, limits: limits, pick: conversationEntries)
    }

    /// Unpacks the entries chosen by `pick` (in the order `pick` returns
    /// them) with all the safety checks above. Shared by the ChatGPT reader
    /// and `ClaudeExportReader`, which pick different files.
    static func extractFiles(
        from zipURL: URL,
        to tempDirectory: URL,
        limits: ZipLimits,
        pick: ([ZipExtractor.Entry]) -> [ZipExtractor.Entry]
    ) throws -> [URL] {
        let handle = try ZipExtractor.open(zipURL)
        defer { try? handle.close() }

        let entries = pick(try ZipExtractor.readCentralDirectory(handle, limits: limits))
        guard !entries.isEmpty else { throw ZipError.entryNotFound }

        // Check every limit we can before writing a single byte.
        var declaredTotal: UInt64 = 0
        for entry in entries {
            try ZipExtractor.checkBeforeExtracting(entry, limits: limits)
            declaredTotal += entry.uncompressedSize  // each is <= maxEntryBytes
            if declaredTotal > limits.maxTotalBytes { throw ZipError.tooLarge }
        }

        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        var written: [URL] = []
        var finished = false
        // On any error (or cancellation) delete the files written so far.
        defer {
            if !finished {
                for url in written { try? FileManager.default.removeItem(at: url) }
            }
        }

        var budget = limits.maxTotalBytes
        for entry in entries {
            // Our own name, never the entry's path: no "zip slip" possible.
            let destination = tempDirectory.appendingPathComponent("\(UUID().uuidString).json")
            written.append(destination)
            _ = try ZipExtractor.extract(entry, from: handle, to: destination, limits: limits, totalBudget: &budget)
        }
        finished = true
        return written
    }

    /// Unpacks the conversation file(s), calls `body` with their URLs, and
    /// always deletes them afterwards: on success, on error and on cancellation.
    public static func withConversationFiles<T>(
        from zipURL: URL,
        tempDirectory: URL = defaultTempDirectory,
        limits: ZipLimits = .default,
        _ body: ([URL]) throws -> T
    ) throws -> T {
        let urls = try extractConversationFiles(from: zipURL, to: tempDirectory, limits: limits)
        defer { for url in urls { try? FileManager.default.removeItem(at: url) } }
        return try body(urls)
    }

    /// Like `withConversationFiles`, but for the entries chosen by `pick`.
    static func withFiles<T>(
        from zipURL: URL,
        tempDirectory: URL,
        limits: ZipLimits,
        pick: ([ZipExtractor.Entry]) -> [ZipExtractor.Entry],
        _ body: ([URL]) throws -> T
    ) throws -> T {
        let urls = try extractFiles(from: zipURL, to: tempDirectory, limits: limits, pick: pick)
        defer { for url in urls { try? FileManager.default.removeItem(at: url) } }
        return try body(urls)
    }

    /// Deletes everything left in the temp folder (for example after a crash).
    /// Call it at app launch, when no import is running.
    public static func removeLeftovers(in tempDirectory: URL = defaultTempDirectory) {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    // MARK: - Picking the conversation files

    /// The conversation entries to unpack, in reading order.
    ///
    /// Matches by file name anywhere in the ZIP. If matches sit in several
    /// folders (for example a stray backup copy), only the top-most folder is
    /// used, so the same chats are not read twice.
    static func conversationEntries(in entries: [ZipExtractor.Entry]) -> [ZipExtractor.Entry] {
        let matches = entries.filter { ZipExtractor.isUsable($0) && isConversationFileName($0.fileName) }
        let byFolder = Dictionary(grouping: matches) { folder(of: $0.path) }
        // Fewest folder levels first; ties: shorter path, then alphabetical.
        guard let topFolder = byFolder.keys.min(by: {
            (depth($0), $0.count, $0) < (depth($1), $1.count, $1)
        }) else { return [] }

        var seenNames = Set<String>()
        return byFolder[topFolder, default: []]
            .sorted { (conversationFileNumber($0.fileName) ?? -1) < (conversationFileNumber($1.fileName) ?? -1) }
            .filter { seenNames.insert($0.fileName).inserted }  // a ZIP can list a name twice
    }

    /// -1 for "conversations.json", N for "conversations-N.json", nil otherwise.
    static func conversationFileNumber(_ name: String) -> Int? {
        if name == "conversations.json" { return -1 }
        guard name.hasPrefix("conversations-"), name.hasSuffix(".json") else { return nil }
        let digits = name.dropFirst("conversations-".count).dropLast(".json".count)
        guard (1...6).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    private static func folder(of path: String) -> String {
        let parts = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return parts.dropLast().joined(separator: "/")
    }

    private static func depth(_ folder: String) -> Int {
        folder.isEmpty ? 0 : folder.split(separator: "/").count
    }
}
