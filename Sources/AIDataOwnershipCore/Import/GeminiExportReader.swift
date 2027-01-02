import Foundation

/// Reads a Gemini (Google Takeout "My Activity > Gemini Apps") export fully on
/// the device: a `MyActivity.json` file, a Takeout ZIP, or several of them
/// (multi-part exports) in any mix.
///
/// - Files are recognised by their **content**, because Takeout localises names
///   and folders (for example "Meine Aktivitäten"). The folder ("Gemini Apps")
///   only says whether a broken file can be left out.
/// - ZIPs: each `.json` entry is unpacked one at a time into a private temp
///   file with `ZipExtractor`'s safety checks (size caps shared across the
///   whole ZIP, zip-bomb ratio, no "zip slip", CRC check), parsed, and deleted
///   right away. JSON files that are not My Activity records are ignored.
/// - Several inputs are merged; a record with the same `time` + `title` as an
///   earlier one is dropped (`GeminiExport.duplicateRecordCount`).
/// - The activity of Gemini as a web page (the HTML export) gives
///   `.htmlExportNotSupported`, also next to a ZIP with JSON: those chats would be
///   missing. A `.tgz` archive gives `.tgzNotSupported`. Neither is parsed.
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
        var seen = Seen()
        for url in urls {
            switch try kind(of: url) {
            case .zip:
                try readZip(url, into: &collector, seen: &seen, tempDirectory: tempDirectory, limits: limits)
            case .gzip:
                throw GeminiExportError.tgzNotSupported
            case .html:
                throw GeminiExportError.htmlExportNotSupported
            case .other:
                try collector.read(Data(contentsOf: url, options: .alwaysMapped))
                seen.geminiFile = true
            }
        }
        // Only now: a big Takeout comes in several ZIPs, and only one of them has the chats.
        if seen.geminiHTML { throw GeminiExportError.htmlExportNotSupported }
        if let problem = seen.otherProblem, !seen.geminiFile || !seen.geminiFolder && problem is ZipError { throw problem }
        if !seen.geminiFile, !urls.isEmpty { throw GeminiExportError.noActivityFile }
        return collector.export()
    }

    /// What was in all the files together.
    private struct Seen {
        /// A file with records of Gemini, or its empty list: nothing was asked yet.
        var geminiFile = false
        /// A folder with the name of Gemini. Without it, a file that can not be unpacked could be its activity.
        var geminiFolder = false
        /// The activity of Gemini as a web page, in a ZIP without its JSON file.
        var geminiHTML = false
        /// The first problem of a file that is probably not from Gemini.
        var otherProblem: (any Error)?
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
        seen: inout Seen,
        tempDirectory: URL,
        limits: ZipLimits
    ) throws {
        let handle = try ZipExtractor.open(zipURL)
        defer { try? handle.close() }
        let entries = try ZipExtractor.readCentralDirectory(handle, limits: limits)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        var budget = limits.maxTotalBytes   // shared by every file we unpack
        // A Takeout can hold files of every Google service, also broken ones
        // from the user's Drive. Files that are not the activity of Gemini may
        // fail: they come last, and their problem only counts when nothing else is there.
        let json = candidates(in: entries, withExtension: ".json")
        var hasGeminiFile = false
        if json.contains(where: isForGemini) { seen.geminiFolder = true }
        for entry in json.filter({ isForGemini($0) }) + json.filter({ !isForGemini($0) }) {
            do {
                try withUnpacked(entry, from: handle, tempDirectory: tempDirectory, limits: limits, budget: &budget) { data in
                    do {
                        if try collector.read(data) || isForGemini(entry) { hasGeminiFile = true }
                    } catch GeminiExportError.unsupportedShape {
                        // some other Takeout JSON file
                    } catch GeminiExportError.invalidJSON where !isForGemini(entry) && !namesGemini(data) {
                        seen.otherProblem = seen.otherProblem ?? GeminiExportError.invalidJSON
                    }
                }
            } catch let error as ZipError where !isForGemini(entry) && !isActivity(entry) {
                seen.otherProblem = seen.otherProblem ?? error // too big, or packed in an unusual way
            }
        }
        if hasGeminiFile {
            seen.geminiFile = true
            return
        }

        // No JSON records: was this exported as HTML?
        for entry in candidates(in: entries, withExtension: ".html") {
            try withUnpacked(entry, from: handle, tempDirectory: tempDirectory, limits: limits, budget: &budget) { data in
                if isForGemini(entry) ? namesGemini(data) : isActivityPage(data) { seen.geminiHTML = true }
            }
            if seen.geminiHTML { return }
        }
    }

    /// "Takeout/My Activity/Gemini Apps/MyActivity.json": the name of the product
    /// is in the path in every language. The folder "Gemini" alone holds the Gems.
    private static func isForGemini(_ entry: ZipExtractor.Entry) -> Bool {
        entry.path.split(separator: "/").dropLast().contains { folder in
            let folder = folder.lowercased()
            return folder == "bard" || (folder.contains("gemini") && folder != "gemini")
        }
    }

    /// "MyActivity 2.json", when the user packed only these files again.
    private static func isActivity(_ entry: ZipExtractor.Entry) -> Bool {
        entry.fileName.lowercased().filter { $0 != " " }.hasPrefix("myactivity")
    }

    private static func namesGemini(_ data: Data) -> Bool {
        data.range(of: Data("Gemini".utf8)) != nil || data.range(of: Data("\"Bard\"".utf8)) != nil
    }

    /// A page of My Activity with Gemini in it, and not any page with this word,
    /// like the list of contents that is in every Takeout.
    private static func isActivityPage(_ data: Data) -> Bool {
        data.range(of: Data("content-cell".utf8)) != nil && namesGemini(data)
    }

    /// Usable entries with the given extension (any letter case), sorted by
    /// path, each path once (a ZIP can list a path twice).
    static func candidates(in entries: [ZipExtractor.Entry], withExtension ext: String) -> [ZipExtractor.Entry] {
        var seenPaths = Set<String>()
        return entries
            // "._MyActivity.json" has no chats. A Mac adds such files when it packs a folder again.
            .filter { ZipExtractor.isUsable($0) && $0.fileName.lowercased().hasSuffix(ext) && !$0.fileName.hasPrefix("._") }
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
