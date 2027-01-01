import Foundation

/// Entry point for the core library.
///
/// The real work lives in the sub-folders:
/// - `Models`: plain data types (conversations, messages, ...)
/// - `Parsers`: read export files (ChatGPT and Claude `conversations.json`)
/// - `Detectors`: find things in the parsed data
/// - `Report`: turn results into simple stats
///
/// Everything runs locally. This package contains no network code.
public enum AIDataOwnershipCore {
    /// Version of the core library.
    public static let version = "0.1.0"

    /// Every red-level detector in the core library.
    /// Add new red detectors here when they are merged.
    public static var redDetectors: [any Detector] {
        [
            SSNDetector(),            // #4
            CreditCardDetector(),     // #5
            APIKeyDetector(),         // #6
            PrivateKeyDetector(),     // #6
            PasswordDetector(),       // #6
            IBANDetector(),           // #7
            RoutingNumberDetector(),  // #7 (reported as bankAccount)
            BankAccountDetector(),    // #7
            PassportDetector(),       // #7
            NamedAPIKeyDetector(),    // the last one: the same value stays a password
        ]
    }

    /// Every yellow-level ("caution") detector in the core library.
    /// Add new yellow detectors here when they are merged.
    public static var yellowDetectors: [any Detector] {
        [
            EmailDetector(),          // #49
            PhoneNumberDetector(),    // #50
        ]
    }

    /// All detectors that are switched on: red + yellow. The scan report,
    /// chat-title masking and the app (`DetectorRegistry`) use this list,
    /// so a detector is only active once it is in one of the two lists above.
    public static var defaultDetectors: [any Detector] {
        redDetectors + yellowDetectors
    }

    /// One call from export to report: parse a ChatGPT `conversations.json`,
    /// scan it with `detectors`, and build a `ScanReport`.
    ///
    /// Throws `ChatGPTExportParserError` if the data isn't a valid export.
    public static func scanChatGPTExport(
        data: Data,
        detectors: [any Detector] = defaultDetectors,
        includeAssistantMessages: Bool = false,
        calendar: Calendar = ScanReport.utcCalendar
    ) throws -> ScanReport {
        let conversations = try ChatGPTExportParser.parse(data: data)
        return report(for: conversations, source: "chatgpt", detectors: detectors,
                      includeAssistantMessages: includeAssistantMessages, calendar: calendar)
    }

    /// Same as `scanChatGPTExport(data:)`, but reads a file. The file is
    /// memory-mapped instead of copied into RAM.
    public static func scanChatGPTExport(
        contentsOf url: URL,
        detectors: [any Detector] = defaultDetectors,
        includeAssistantMessages: Bool = false,
        calendar: Calendar = ScanReport.utcCalendar
    ) throws -> ScanReport {
        let conversations = try ChatGPTExportParser.parse(contentsOf: url)
        return report(for: conversations, source: "chatgpt", detectors: detectors,
                      includeAssistantMessages: includeAssistantMessages, calendar: calendar)
    }

    /// One call from export to report for a Claude `conversations.json`.
    /// The report's `source` is "claude".
    ///
    /// Throws `ClaudeExportParserError` if the data isn't a valid export.
    public static func scanClaudeExport(
        data: Data,
        detectors: [any Detector] = defaultDetectors,
        includeAssistantMessages: Bool = false,
        calendar: Calendar = ScanReport.utcCalendar
    ) throws -> ScanReport {
        let export = try ClaudeExportParser.parse(data: data)
        return report(for: export.conversations, source: ClaudeExportParser.source, detectors: detectors,
                      includeAssistantMessages: includeAssistantMessages, calendar: calendar)
    }

    /// Same, but reads one or more files: `conversations*.json` files and/or
    /// export ZIPs. Parts are merged and de-duplicated by conversation uuid
    /// (see `ClaudeExportReader`). Throws `ClaudeExportParserError` or `ZipError`.
    public static func scanClaudeExport(
        contentsOf urls: [URL],
        detectors: [any Detector] = defaultDetectors,
        includeAssistantMessages: Bool = false,
        calendar: Calendar = ScanReport.utcCalendar,
        tempDirectory: URL = ExportZipReader.defaultTempDirectory
    ) throws -> ScanReport {
        let export = try ClaudeExportReader.read(urls, tempDirectory: tempDirectory)
        return report(for: export.conversations, source: ClaudeExportParser.source, detectors: detectors,
                      includeAssistantMessages: includeAssistantMessages, calendar: calendar)
    }

    private static func report(
        for conversations: [Conversation],
        source: String,
        detectors: [any Detector],
        includeAssistantMessages: Bool,
        calendar: Calendar
    ) -> ScanReport {
        let scanner = Scanner(detectors: detectors, includeAssistantMessages: includeAssistantMessages)
        return ScanReport(
            conversations: conversations,
            findings: scanner.scan(conversations),
            source: source,
            includesAssistantMessages: includeAssistantMessages,
            calendar: calendar,
            // Mask titles with the same detectors that scanned the messages.
            titleDetectors: detectors
        )
    }
}
