import Foundation

/// Reads a Gemini (Google Takeout "My Activity > Gemini Apps") export fully on
/// the device: a `MyActivity.json` file, a Takeout ZIP, or several of them
/// (multi-part exports) in any mix.
///
/// - Files are recognised by their **content**, not their name or folder,
///   because Takeout localises both (for example "Meine Aktivitäten").
/// - ZIPs: each `.json` entry is unpacked one at a time into a private temp
///   file with `ZipExtractor`'s safety checks (size caps shared across the
///   whole ZIP, zip-bomb ratio, no "zip slip", CRC check), parsed, and deleted
///   right away. JSON files that are not My Activity records are ignored.
/// - Several inputs are merged; a record with the same `time` + `title` as an
///   earlier one is dropped (`GeminiExport.duplicateRecordCount`).
/// - `MyActivity.html` (the HTML export) gives `.htmlExportNotSupported` and a
///   `.tgz` archive gives `.tgzNotSupported`. Neither is parsed.
/// No network calls and no logging.
public enum GeminiExportReader {

    /// Reads one file (JSON or ZIP).
    public static func read(
        _ url: URL,
        tempDirectory: URL = ExportZipReader.defaultTempDirectory,
        limits: ZipLimits = .default
    ) throws -> GeminiExport {
        try read([url], tempDirectory: tempDirectory, limits: limits)
    }

    /// Reads several files (JSON or ZIP) and merges them into one export.
    public static func read(
        _ urls: [URL],
        tempDirectory: URL = ExportZipReader.defaultTempDirectory,
        limits: ZipLimits = .default
    ) throws -> GeminiExport {
        var collector = GeminiExportParser.RecordCollector()
        for url in urls {
            switch try kind(of: url) {
            case .zip:
                try readZip(url, into: &collector, tempDirectory: tempDirectory, limits: limits)
            case .gzip:
                throw GeminiExportError.tgzNotSupported
            case .html:
                throw GeminiExportError.htmlExportNotSupported
            case .other:
                try collector.read(Data(contentsOf: url, options: .alwaysMapped))
            }
        }
        return collector.export()
    }

    // MARK: - What kind of file is it?

    enum FileKind: Equatable {
        case zip, gzip, html, other
    }

    /// Looks at the first bytes only: "PK" = ZIP, 1F 8B = gzip (a .tgz),
    /// "<" = HTML. Everything else is treated as JSON.
    static func kind(of url: URL) throws -> FileKind {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return kind(ofHead: try handle.read(upToCount: 512) ?? Data())
    }

    static func kind(ofHead data: Data) -> FileKind {
        let head = [UInt8](data)
        if head.count >= 4, head[0] == 0x50, head[1] == 0x4B,
           [(3, 4), (5, 6), (7, 8)].contains(where: { $0 == (head[2], head[3]) }) {
            return .zip
        }
        if head.count >= 2, head[0] == 0x1F, head[1] == 0x8B { return .gzip }
        // Skip a UTF-8 byte order mark and whitespace, then look for "<".
        var i = head.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        while i < head.count, [0x20, 0x09, 0x0A, 0x0D].contains(head[i]) { i += 1 }
        if i < head.count, head[i] == UInt8(ascii: "<") { return .html }
        return .other
    }

    // MARK: - ZIP

    private static func readZip(
        _ zipURL: URL,
        into collector: inout GeminiExportParser.RecordCollector,
        tempDirectory: URL,
        limits: ZipLimits
    ) throws {
        let handle = try ZipExtractor.open(zipURL)
        defer { try? handle.close() }
        let entries = try ZipExtractor.readCentralDirectory(handle, limits: limits)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        var budget = limits.maxTotalBytes   // shared by every file we unpack
        var foundActivityFile = false
        for entry in candidates(in: entries, withExtension: ".json") {
            let isActivityFile = try withUnpacked(entry, from: handle, tempDirectory: tempDirectory,
                                                  limits: limits, budget: &budget) { data -> Bool in
                do {
                    try collector.read(data)
                    return true
                } catch GeminiExportError.unsupportedShape {
                    return false // some other Takeout JSON file
                }
            }
            if isActivityFile { foundActivityFile = true }
        }
        if foundActivityFile { return }

        // No JSON records: was this exported as HTML?
        for entry in candidates(in: entries, withExtension: ".html") {
            let mentionsGemini = try withUnpacked(entry, from: handle, tempDirectory: tempDirectory,
                                                  limits: limits, budget: &budget) { data in
                String(decoding: data, as: UTF8.self).contains("Gemini")
            }
            if mentionsGemini {
                throw GeminiExportError.htmlExportNotSupported
            }
        }
        throw GeminiExportError.noActivityFile
    }

    /// Usable entries with the given extension (any letter case), sorted by
    /// path, each path once (a ZIP can list a path twice).
    static func candidates(in entries: [ZipExtractor.Entry], withExtension ext: String) -> [ZipExtractor.Entry] {
        var seenPaths = Set<String>()
        return entries
            .filter { ZipExtractor.isUsable($0) && $0.fileName.lowercased().hasSuffix(ext) }
            .sorted { $0.path < $1.path }
            .filter { seenPaths.insert($0.path).inserted }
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
}

// MARK: - One call from export to report

extension AIDataOwnershipCore {

    /// Reads a Gemini export (JSON or ZIP files), scans it with `detectors`
    /// and builds a `ScanReport` with `source` "gemini".
    ///
    /// The chats in a Gemini report are mostly **inferred** (see
    /// `GeminiExportParser`); use `GeminiExportReader` directly to get
    /// `inferredConversationCount`.
    /// Throws `GeminiExportError` or `ZipError` if the files can't be read.
    public static func scanGeminiExport(
        _ urls: [URL],
        detectors: [any Detector] = defaultDetectors,
        includeAssistantMessages: Bool = false,
        calendar: Calendar = ScanReport.utcCalendar
    ) throws -> ScanReport {
        let export = try GeminiExportReader.read(urls)
        let scanner = Scanner(detectors: detectors, includeAssistantMessages: includeAssistantMessages)
        return ScanReport(
            conversations: export.conversations,
            findings: scanner.scan(export.conversations),
            source: "gemini",
            includesAssistantMessages: includeAssistantMessages,
            calendar: calendar,
            // Mask titles with the same detectors that scanned the messages.
            titleDetectors: detectors
        )
    }
}
