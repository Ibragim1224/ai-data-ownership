import Foundation

/// Entry point for the core library.
///
/// The real work lives in the sub-folders:
/// - `Models`: plain data types (conversations, messages, ...)
/// - `Parsers`: read export files (e.g. ChatGPT `conversations.json`)
/// - `Detectors`: find things in the parsed data
/// - `Report`: turn results into simple stats
///
/// Everything runs locally. This package contains no network code.
public enum AIDataOwnershipCore {
    /// Version of the core library.
    public static let version = "0.1.0"

    /// Every red-level detector that is part of the core library.
    /// Add new detectors here when they are merged.
    public static var redDetectors: [any Detector] {
        [SSNDetector(), CreditCardDetector()]
    }

    /// One call from export to report: parse a ChatGPT `conversations.json`,
    /// scan it with `detectors`, and build a `ScanReport`.
    ///
    /// Throws `ChatGPTExportParserError` if the data isn't a valid export.
    public static func scanChatGPTExport(
        data: Data,
        detectors: [any Detector] = redDetectors,
        includeAssistantMessages: Bool = false,
        calendar: Calendar = ScanReport.utcCalendar
    ) throws -> ScanReport {
        let conversations = try ChatGPTExportParser.parse(data: data)
        return report(for: conversations, detectors: detectors, includeAssistantMessages: includeAssistantMessages, calendar: calendar)
    }

    /// Same as `scanChatGPTExport(data:)`, but reads a file. The file is
    /// memory-mapped instead of copied into RAM.
    public static func scanChatGPTExport(
        contentsOf url: URL,
        detectors: [any Detector] = redDetectors,
        includeAssistantMessages: Bool = false,
        calendar: Calendar = ScanReport.utcCalendar
    ) throws -> ScanReport {
        let conversations = try ChatGPTExportParser.parse(contentsOf: url)
        return report(for: conversations, detectors: detectors, includeAssistantMessages: includeAssistantMessages, calendar: calendar)
    }

    private static func report(
        for conversations: [Conversation],
        detectors: [any Detector],
        includeAssistantMessages: Bool,
        calendar: Calendar
    ) -> ScanReport {
        let scanner = Scanner(detectors: detectors, includeAssistantMessages: includeAssistantMessages)
        return ScanReport(
            conversations: conversations,
            findings: scanner.scan(conversations),
            source: "chatgpt",
            includesAssistantMessages: includeAssistantMessages,
            calendar: calendar,
            // Mask titles with the same detectors that scanned the messages.
            titleDetectors: detectors
        )
    }
}
