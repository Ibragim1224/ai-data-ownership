import Foundation

/// Reads a Grok (xAI) data export fully on the device. The input can be:
/// - the export ZIP,
/// - the unzipped export folder, or
/// - a bare `prod-grok-backend.json` file (any name; it is read by content).
///
/// The chats are in `prod-grok-backend.json`, found by file name anywhere in
/// the ZIP or folder (the `ttl/30d/export_data/<uuid>/` part varies). If it
/// appears in several folders (for example a duplicate copy), only the
/// top-most one is read, so chats are not counted twice. `__MACOSX` folders,
/// symlinks and unsafe ZIP paths are ignored.
///
/// Never read: `prod-mc-auth-mgmt-api.json` (profile and sessions),
/// `prod-mc-billing.json`, and any other JSON file. Asset files (images,
/// PDFs, files without an extension, ...) are only counted
/// (`GrokExport.assetFileCount`), never opened.
///
/// ZIPs use `ZipExtractor`'s safety checks (size caps, zip-bomb ratio, no
/// "zip slip", CRC check). Only the one JSON file is unpacked, into a private
/// temp file with a random name, and it is always deleted afterwards.
/// No network calls and no logging.
public enum GrokExportReader {

    /// Reads one export: a ZIP, a folder, or a bare JSON file.
    /// Throws `GrokExportError.fileNotFound` if nothing exists at `url`.
    public static func read(
        _ url: URL,
        tempDirectory: URL = ExportZipReader.defaultTempDirectory,
        limits: ZipLimits = .default
    ) throws -> GrokExport {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else {
            throw GrokExportError.fileNotFound
        }
        if isFolder.boolValue {
            return try readFolder(url, limits: limits)
        }
        if try ClaudeExportReader.isZip(url) {
            return try readZip(url, tempDirectory: tempDirectory, limits: limits)
        }
        return try GrokExportParser.parse(contentsOf: url)
    }

    // MARK: - ZIP

    private static func readZip(_ zipURL: URL, tempDirectory: URL, limits: ZipLimits) throws -> GrokExport {
        let handle = try ZipExtractor.open(zipURL)
        defer { try? handle.close() }
        let entries = try ZipExtractor.readCentralDirectory(handle, limits: limits)
            .filter { ZipExtractor.isUsable($0) && !isMacMetadata($0.path) }

        let assets = entries.filter { isAsset($0.fileName) }.count
        guard let entry = topMost(entries.filter { isConversationFile($0.fileName) }, path: \.path) else {
            throw GrokExportError.conversationFileNotFound
        }

        // Our own random name, never the path from the ZIP; always deleted.
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        let destination = tempDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: destination) }
        var budget = limits.maxTotalBytes
        _ = try ZipExtractor.extract(entry, from: handle, to: destination, limits: limits, totalBudget: &budget)

        var export = try GrokExportParser.parse(contentsOf: destination)
        export.assetFileCount = assets
        return export
    }

    // MARK: - Folder

    private static func readFolder(_ folder: URL, limits: ZipLimits) throws -> GrokExport {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else {
            throw GrokExportError.conversationFileNotFound
        }
        let rootDepth = folder.standardizedFileURL.pathComponents.count

        var matches: [(url: URL, path: String)] = []
        var assets = 0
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

            let name = url.lastPathComponent
            if isConversationFile(name) {
                matches.append((url, relative))
            } else if isAsset(name) {
                assets += 1
            }
        }

        guard let match = topMost(matches, path: \.path) else { throw GrokExportError.conversationFileNotFound }
        var export = try GrokExportParser.parse(contentsOf: match.url)
        export.assetFileCount = assets
        return export
    }

    // MARK: - Picking files

    /// True for "prod-grok-backend.json" (any letter case).
    static func isConversationFile(_ name: String) -> Bool {
        name.lowercased() == GrokExportParser.conversationFileName
    }

    /// Asset files: everything that is not JSON (images, PDFs, files without
    /// an extension, ...), except hidden files such as ".DS_Store".
    static func isAsset(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.lowercased().hasSuffix(".json")
    }

    /// True for anything inside a macOS "__MACOSX" metadata folder.
    static func isMacMetadata(_ path: String) -> Bool {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("__MACOSX")
    }

    /// The match in the top-most folder. Ties: shorter path, then alphabetical.
    static func topMost<T>(_ items: [T], path: (T) -> String) -> T? {
        items.min { a, b in
            let (x, y) = (path(a), path(b))
            return (depth(x), x.count, x) < (depth(y), y.count, y)
        }
    }

    private static func depth(_ path: String) -> Int {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).count
    }
}

// MARK: - One call from export to report

extension AIDataOwnershipCore {

    /// Reads a Grok export (ZIP, folder, or `prod-grok-backend.json`), scans
    /// it with `detectors` and builds a `ScanReport` with `source` "grok".
    ///
    /// Grok's thinking text is an assistant message (see `GrokExportParser`),
    /// so it is only scanned when `includeAssistantMessages` is true.
    /// Throws `GrokExportError` or `ZipError` if the export can't be read.
    public static func scanGrokExport(
        contentsOf url: URL,
        detectors: [any Detector] = defaultDetectors,
        includeAssistantMessages: Bool = false,
        calendar: Calendar = ScanReport.utcCalendar,
        tempDirectory: URL = ExportZipReader.defaultTempDirectory
    ) throws -> ScanReport {
        let export = try GrokExportReader.read(url, tempDirectory: tempDirectory)
        return grokReport(export, detectors: detectors, includeAssistantMessages: includeAssistantMessages,
                          calendar: calendar)
    }

    /// Same, for the bytes of a `prod-grok-backend.json` file.
    public static func scanGrokExport(
        data: Data,
        detectors: [any Detector] = defaultDetectors,
        includeAssistantMessages: Bool = false,
        calendar: Calendar = ScanReport.utcCalendar
    ) throws -> ScanReport {
        let export = try GrokExportParser.parse(data: data)
        return grokReport(export, detectors: detectors, includeAssistantMessages: includeAssistantMessages,
                          calendar: calendar)
    }

    private static func grokReport(
        _ export: GrokExport,
        detectors: [any Detector],
        includeAssistantMessages: Bool,
        calendar: Calendar
    ) -> ScanReport {
        let scanner = Scanner(detectors: detectors, includeAssistantMessages: includeAssistantMessages)
        return ScanReport(
            conversations: export.conversations,
            findings: scanner.scan(export.conversations),
            source: GrokExportParser.source,
            includesAssistantMessages: includeAssistantMessages,
            calendar: calendar,
            // Mask titles with the same detectors that scanned the messages.
            titleDetectors: detectors
        )
    }
}
