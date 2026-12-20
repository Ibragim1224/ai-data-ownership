import AIDataOwnershipCore
import Foundation

/// One masked finding, ready for the UI.
///
/// Holds only the masked value and where it was found (conversation title
/// and date). It never holds the message text.
public struct ScanFinding: Sendable, Identifiable, Hashable {
    public let id: Int
    public let kind: FindingKind
    public let severity: Severity
    public let maskedValue: String
    public let conversationId: String
    public let conversationTitle: String
    /// When the message was sent (falls back to the conversation date).
    public let date: Date?
}

/// What the app shows after a scan.
///
/// `report` is the core `ScanReport`: the one source of truth for counts,
/// months, the score and the top chats. `findings` is the same list sorted
/// for the results screen (worst first, then newest). Only masked values.
public struct ScanSummary: Sendable {
    public let report: ScanReport
    public let findings: [ScanFinding]

    public init(report: ScanReport) {
        self.report = report
        findings = report.findings.enumerated()
            .map { index, finding in
                ScanFinding(
                    id: index,
                    kind: finding.kind,
                    severity: finding.severity,
                    maskedValue: finding.maskedValue,
                    conversationId: finding.conversationId,
                    conversationTitle: finding.conversationTitle,
                    date: finding.messageDate
                )
            }
            .sorted { ($0.severity, $0.date ?? .distantPast, $1.id) > ($1.severity, $1.date ?? .distantPast, $0.id) }
    }

    public var conversationCount: Int { report.conversationCount }
    public var userMessageCount: Int { report.userMessageCount }
    public var firstDate: Date? { report.firstMessageDate }
    public var lastDate: Date? { report.lastMessageDate }

    public func count(_ severity: Severity) -> Int {
        report.findingsBySeverity.first { $0.severity == severity }?.count ?? 0
    }
}

/// Progress while scanning (the total isn't known until the end, the file is streamed).
public struct ScanProgress: Sendable {
    public let conversationsScanned: Int
    public let findingsSoFar: Int
}

/// The detectors the app runs.
///
/// Uses the core's list of merged detectors (`AIDataOwnershipCore.redDetectors`).
/// Chat titles are masked with the same list (`Masker.titleBaselineDetectors`),
/// so the app and the core can't drift apart (checked in ExportImportKitTests).
public enum DetectorRegistry {
    public static var all: [any Detector] {
        AIDataOwnershipCore.redDetectors
    }
}

/// Runs the core parser and detectors over a `conversations.json`.
public enum ScanEngine {

    /// Scans one `conversations.json`.
    public static func scan(
        conversationsAt url: URL,
        detectors: [any Detector] = DetectorRegistry.all,
        calendar: Calendar = .current,
        progress: (ScanProgress) -> Void = { _ in }
    ) throws -> ScanSummary {
        try scan(conversationsAt: [url], detectors: detectors, calendar: calendar, progress: progress)
    }

    /// Scans several conversation files (`conversations-000.json`, ...) as one export.
    ///
    /// Scans one conversation at a time, so memory stays low for big exports.
    /// Checks for cancellation between conversations.
    public static func scan(
        conversationsAt urls: [URL],
        detectors: [any Detector] = DetectorRegistry.all,
        calendar: Calendar = .current,
        progress: (ScanProgress) -> Void = { _ in }
    ) throws -> ScanSummary {
        let scanner = Scanner(detectors: detectors)
        // The report only needs ids, titles, roles and dates, so each chat is
        // kept without its message text once it has been scanned.
        var conversations: [Conversation] = []
        var findings: [Finding] = []

        for url in urls {
            try ChatGPTExportParser.forEachConversation(contentsOf: url) { conversation in
                try Task.checkCancellation()
                findings.append(contentsOf: scanner.scan([conversation]))
                conversations.append(Conversation(
                    id: conversation.id,
                    title: conversation.title,
                    createdAt: conversation.createdAt,
                    updatedAt: conversation.updatedAt,
                    messages: conversation.messages.map {
                        Message(id: $0.id, role: $0.role, text: "", createdAt: $0.createdAt)
                    }
                ))
                if conversations.count % 25 == 0 {
                    progress(ScanProgress(conversationsScanned: conversations.count, findingsSoFar: findings.count))
                }
            }
        }
        progress(ScanProgress(conversationsScanned: conversations.count, findingsSoFar: findings.count))

        let report = ScanReport(
            conversations: conversations,
            findings: findings,
            source: "chatgpt",
            calendar: calendar,
            // Mask titles with the same detectors that scanned the messages
            // (the core always adds its own title baseline on top).
            titleDetectors: detectors
        )
        return ScanSummary(report: report)
    }
}
